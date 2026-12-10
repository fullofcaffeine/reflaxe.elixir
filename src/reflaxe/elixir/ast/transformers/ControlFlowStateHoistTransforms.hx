package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;

/**
 * ControlFlowStateHoistTransforms
 *
 * WHAT
 * - Hoists mutable-style updates inside control-flow statements (`if`/`unless`/`case`/`cond`)
 *   into an outer pattern match so updated values survive Elixir branch scoping.
 *
 * WHY
 * - In Elixir, rebinding inside `if`/`case`/`cond` does not update the outer scope:
 *     x = 0
 *     if cond, do: x = 1
 *     x # => 0 (and a warning)
 *   Haxe code frequently relies on imperative updates in these constructs. When we compile to Elixir,
 *   we must convert those updates into an expression result and bind it outside the control-flow.
 * - This pass fixes both semantics and the associated "variable is unused (same name in context)"
 *   warnings that become fatal under `--warnings-as-errors`.
 *
 * HOW
 * - For each function body (EDef/EDefp) and anonymous function clause (EFn):
 *   - Track which variables are already bound (params + prior assignments in the current block).
 *   - In statement position within a block/do list (all but the last expression):
 *     - If an `if`/`unless`/`case`/`cond` branch body assigns to any already-bound variable(s),
 *       rewrite the statement into a single outer match that binds the updated value(s):
 *         var = if cond do ... end
 *         {a, b} = case expr do ... end
 *     - Ensure each branch/clause returns the updated variable value(s) by appending the return
 *       expression (or tuple) to the end of each branch body.
 *   - A match that keeps the value of such a control flow (`r = case ... end`) needs both the
 *     value and the updates. See `maybeHoistControlFlowValue`.
 * - A branch may have another variable under the name of an updated one: a pattern binder
 *   (`case Ok(value):`) or its own `var`. Haxe keeps the two apart; in Elixir they share a name.
 *   Two rules follow:
 *   - Which writes count. A `var` statement is never an update. An assignment is judged by the
 *     Haxe variable it targets, read from the typed expression that the builder keeps on the
 *     node (`sourceLocal`). A write that the compiler built has no such identity, for example
 *     a loop result match or the rebind of `items.push(v)`; it is judged by name, from the
 *     `var` statements before it in its own branch (`writesOuterVariable`).
 *   - What a branch returns. Where the name belongs to the other variable, the branch returns
 *     the outer value from a capture, `reflaxe_outer_<name>_<n>`, made before the control flow
 *     (pattern binder) or just before the `var` (`readsBehindBinders`, `readsAfterStatements`).
 *   The capture name is one that the function does not use (`freshCaptureName`).
 *   Limits: this depends on the builder's metadata reaching this pass; without it a `var` looks
 *   like an assignment. It follows the statements of the branch and of plain blocks among them
 *   (an unrolled loop body, a `case` arm body), not a `var` inside a nested control flow.
 * - Assignment patterns may bind several values, as in a loop reducer's
 *   `{left, right} = Enum.reduce(...)`. Inspect every binding in the pattern,
 *   not only a single variable. Pinned values are reads, not new bindings.
 *
 * EXAMPLES
 * Haxe:
 *   var min = nums[0];
 *   if (n < min) min = n;
 *
 * Elixir (before):
 *   min = nums[0]
 *   if n < min do
 *     min = n
 *   end
 *
 * Elixir (after):
 *   min = nums[0]
 *   min = if n < min do
 *     min = n
 *     min
 *   else
 *     min
 *   end
 */
/**
 * What the write search knows about Haxe locals at one point of a branch.
 * - `ids`: every local that the control flow declares somewhere inside.
 * - `names`: the Elixir names that, at this point, belong to such a local,
 *   because its `var` statement came earlier in an enclosing statement list.
 */
private typedef BranchLocals = {ids:Map<Int, Bool>, names:Map<String, Bool>};

/**
 * For each updated variable, the name that holds its outer value at one
 * point of a branch: the variable itself, or the temporary that captured it
 * before a pattern binder or a `var` of the same name took the name over.
 */
private typedef OuterReads = Map<String, String>;

/**
 * State of one hoist.
 * - `localIds`: every Haxe local that the control flow declares inside.
 * - `prelude`: captures to run before the control flow starts.
 * - `captured`: the capture temporary of each name whose capture is in `prelude`.
 */
private typedef HoistScope = {localIds:Map<Int, Bool>, prelude:Array<ElixirAST>, captured:Map<String, String>};

/** The Haxe local that a match writes, and whether the match is its `var` declaration. */
private typedef SourceLocal = {declares:Bool, id:Int};

class ControlFlowStateHoistTransforms {
	/** Numbers the `reflaxe_outer_*` temporaries of one module. */
	static var captureCounter:Int = 0;

	/** The function or closure that is being rewritten. `captureOuter` searches it for names in use. */
	static var scopeRoot:Null<ElixirAST> = null;

	/** Names that `scopeRoot` uses, and its string and raw-code texts. Filled on the first capture. */
	static var scopeNames:Null<Map<String, Bool>> = null;

	static var scopeTexts:Null<Array<String>> = null;

	public static function pass(ast:ElixirAST):ElixirAST {
		captureCounter = 0;
		return ElixirASTTransformer.transformNode(ast, function(node:ElixirAST):ElixirAST {
			if (node == null || node.def == null)
				return node;

			return switch (node.def) {
				case EDef(name, args, guards, body):
					enterScope(node);
					var bound = collectBoundFromArgs(args);
					var newGuards = guards != null ? rewriteInScope(guards, bound, true) : null;
					var newBody = rewriteBodyExpr(body, bound, true, true);
					makeASTWithMeta(EDef(name, args, newGuards, newBody), node.metadata, node.pos);

				case EDefp(name, args, guards, body):
					enterScope(node);
					var bound = collectBoundFromArgs(args);
					var newGuards = guards != null ? rewriteInScope(guards, bound, true) : null;
					var newBody = rewriteBodyExpr(body, bound, true, true);
					makeASTWithMeta(EDefp(name, args, newGuards, newBody), node.metadata, node.pos);

				case EFn(clauses):
					enterScope(node);
					var newClauses = [];
					for (cl in clauses) {
						var clauseBound = collectBoundFromArgs(cl.args);
						var newGuard = cl.guard != null ? rewriteInScope(cl.guard, clauseBound, true) : null;
						var newClauseBody = rewriteBodyExpr(cl.body, clauseBound, true, true);
						newClauses.push({args: cl.args, guard: newGuard, body: newClauseBody});
					}
					makeASTWithMeta(EFn(newClauses), node.metadata, node.pos);

				default:
					node;
			};
		});
	}

	// -------------------- Scope rewrite (carries bound-set) --------------------

	/**
	 * Rewrites one node with the bindings that are visible at that point.
	 *
	 * `scopeEnd` is true only for the body of a function or closure: when its
	 * statement list ends, every local binding ends too. `rewriteSeq` uses
	 * that to skip a hoist whose result nothing can read.
	 */
	/**
	 * Rewrites a body expression (function/closure body, branch body, handler body).
	 * Block/do bodies delegate to `rewriteSeq`; single non-block expressions run
	 * subexpression lifting (and statement hoisting when `!valueUsed`) and wrap
	 * in an `EBlock` only when a prelude statement is actually emitted.
	 */
	static function rewriteBodyExpr(body:ElixirAST, bound:Map<String, Bool>, valueUsed:Bool, scopeEnd:Bool = false):ElixirAST {
		if (body == null || body.def == null)
			return body;
		return switch (body.def) {
			case EBlock(stmts):
				makeASTWithMeta(EBlock(rewriteSeq(stmts, bound, valueUsed, scopeEnd)), body.metadata, body.pos);
			case EDo(stmts):
				makeASTWithMeta(EDo(rewriteSeq(stmts, bound, valueUsed, scopeEnd)), body.metadata, body.pos);
			default:
				var rewritten = rewriteInScope(body, bound, valueUsed, scopeEnd);
				var stmtLiveAfter = computeStmtLiveAfter(bound, valueUsed, null);
				var prelude:Array<ElixirAST> = [];
				rewritten = liftStmtSubexpressions(rewritten, bound, stmtLiveAfter, prelude);
				if (!valueUsed) {
					rewritten = maybeHoistControlFlowStatement(rewritten, bound, prelude);
					rewritten = maybeHoistControlFlowValue(rewritten, bound, prelude, null);
				}
				if (prelude.length == 0) {
					rewritten;
				} else {
					prelude.push(rewritten);
					makeASTWithMeta(EBlock(prelude), body.metadata, body.pos);
				}
		};
	}

	static function rewriteInScope(node:ElixirAST, bound:Map<String, Bool>, valueUsed:Bool, scopeEnd:Bool = false):ElixirAST {
		if (node == null || node.def == null)
			return node;

		return switch (node.def) {
			case EBlock(stmts):
				makeASTWithMeta(EBlock(rewriteSeq(stmts, bound, valueUsed, scopeEnd)), node.metadata, node.pos);
			case EDo(stmts):
				makeASTWithMeta(EDo(rewriteSeq(stmts, bound, valueUsed, scopeEnd)), node.metadata, node.pos);

			case EIf(cond, thenB, elseB):
				var newCond = rewriteInScope(cond, bound, true);
				var newThen = rewriteBodyExpr(thenB, clone(bound), true);
				var newElse = elseB != null ? rewriteBodyExpr(elseB, clone(bound), true) : null;
				makeASTWithMeta(EIf(newCond, newThen, newElse), node.metadata, node.pos);

			case EUnless(cond, body, elseBranch):
				var newCond = rewriteInScope(cond, bound, true);
				var newBody = rewriteBodyExpr(body, clone(bound), true);
				var newElse = elseBranch != null ? rewriteBodyExpr(elseBranch, clone(bound), true) : null;
				makeASTWithMeta(EUnless(newCond, newBody, newElse), node.metadata, node.pos);

			case ECase(expr, clauses):
				var newExpr = rewriteInScope(expr, bound, true);
				var newClauses = [];
				for (cl in clauses) {
					var clauseBound = clone(bound);
					bindFromPattern(cl.pattern, clauseBound);
					var newGuard = cl.guard != null ? rewriteInScope(cl.guard, clauseBound, true) : null;
					var newBody = rewriteBodyExpr(cl.body, clauseBound, true);
					newClauses.push({pattern: cl.pattern, guard: newGuard, body: newBody});
				}
				makeASTWithMeta(ECase(newExpr, newClauses), node.metadata, node.pos);

			case ECond(clauses):
				if (condHasControlFlowCondition(clauses, bound)) {
					rewriteInScope(desugarCondToIf(clauses, node), bound, valueUsed, scopeEnd);
				} else {
					var newClauses = [];
					for (cl in clauses) {
						newClauses.push({
							condition: rewriteInScope(cl.condition, bound, true),
							body: rewriteBodyExpr(cl.body, clone(bound), true)
						});
					}
					makeASTWithMeta(ECond(newClauses), node.metadata, node.pos);
				}

			case EWith(clauses, doBlock, elseBlock):
				var withBound = clone(bound);
				var newClauses = [];
				for (c in clauses) {
					newClauses.push({pattern: c.pattern, expr: rewriteInScope(c.expr, withBound, true)});
					bindFromPattern(c.pattern, withBound);
				}
				var newDo = rewriteBodyExpr(doBlock, withBound, true);
				var newElse = elseBlock != null ? rewriteBodyExpr(elseBlock, clone(bound), true) : null;
				makeASTWithMeta(EWith(newClauses, newDo, newElse), node.metadata, node.pos);

			case ETry(body, rescue, catchClauses, afterBlock, elseBlock):
				// Loop break/continue lowering wraps its reducer in try. Branch updates
				// must survive within that body, without leaking bindings between handlers
				// or changing the try's result and exception behavior.
				var newRescue:Array<ERescueClause> = [];
				for (cl in rescue) {
					var handlerBound = clone(bound);
					bindFromPattern(cl.pattern, handlerBound);
					if (cl.varName != null && isBindableName(cl.varName))
						handlerBound.set(cl.varName, true);
					var rewritten:ERescueClause = {pattern: cl.pattern, body: rewriteBodyExpr(cl.body, handlerBound, true)};
					if (cl.varName != null)
						rewritten.varName = cl.varName;
					newRescue.push(rewritten);
				}
				var newCatch:Array<ECatchClause> = [];
				for (cl in catchClauses) {
					var handlerBound = clone(bound);
					bindFromPattern(cl.pattern, handlerBound);
					newCatch.push({kind: cl.kind, pattern: cl.pattern, body: rewriteBodyExpr(cl.body, handlerBound, true)});
				}
				makeASTWithMeta(ETry(rewriteBodyExpr(body, clone(bound), true), newRescue, newCatch,
					afterBlock != null ? rewriteBodyExpr(afterBlock, clone(bound), false) : null,
					elseBlock != null ? rewriteBodyExpr(elseBlock, clone(bound), true) : null),
					node.metadata, node.pos);

			case EReceive(clauses, afterClause):
				var newClauses = [];
				for (cl in clauses) {
					var clauseBound = clone(bound);
					bindFromPattern(cl.pattern, clauseBound);
					var newGuard = cl.guard != null ? rewriteInScope(cl.guard, clauseBound, true) : null;
					var newBody = rewriteBodyExpr(cl.body, clauseBound, true);
					newClauses.push({pattern: cl.pattern, guard: newGuard, body: newBody});
				}
				var newAfter = afterClause != null ? {
					timeout: rewriteInScope(afterClause.timeout, bound, true),
					body: rewriteBodyExpr(afterClause.body, clone(bound), true)
				} : null;
				makeASTWithMeta(EReceive(newClauses, newAfter), node.metadata, node.pos);

			case EFor(generators, filters, body, into, uniq):
				var forBound = clone(bound);
				var newGenerators = [];
				for (g in generators) {
					newGenerators.push({pattern: g.pattern, expr: rewriteInScope(g.expr, forBound, true)});
					bindFromPattern(g.pattern, forBound);
				}
				var newFilters = [for (f in filters) rewriteInScope(f, forBound, true)];
				var newBody = rewriteBodyExpr(body, forBound, true);
				var newInto = into != null ? rewriteInScope(into, bound, true) : null;
				makeASTWithMeta(EFor(newGenerators, newFilters, newBody, newInto, uniq), node.metadata, node.pos);

			case EBinary(op, left, right):
				makeASTWithMeta(EBinary(op, rewriteInScope(left, bound, true), rewriteInScope(right, bound, true)), node.metadata, node.pos);
			case EMatch(p, rhs):
				makeASTWithMeta(EMatch(p, rewriteInScope(rhs, bound, true)), node.metadata, node.pos);
			case EUnary(opU, eU):
				makeASTWithMeta(EUnary(opU, rewriteInScope(eU, bound, true)), node.metadata, node.pos);
			case EParen(inner):
				makeASTWithMeta(EParen(rewriteInScope(inner, bound, valueUsed)), node.metadata, node.pos);
			case EPipe(l, r):
				makeASTWithMeta(EPipe(rewriteInScope(l, bound, true), rewriteInScope(r, bound, true)), node.metadata, node.pos);
			case ECall(tgt, fnName, args):
				var immediateBody = immediateClosureBody(node);
				if (immediateBody != null) {
					withImmediateClosureBody(node, rewriteBodyExpr(immediateBody, clone(bound), true));
				} else {
					makeASTWithMeta(ECall(tgt != null ? rewriteInScope(tgt, bound, true) : null, fnName, [for (a in args) rewriteInScope(a, bound, true)]),
						node.metadata, node.pos);
				}
			case ERemoteCall(target, functionName, args):
				makeASTWithMeta(ERemoteCall(rewriteInScope(target, bound, true), functionName, [for (a in args) rewriteInScope(a, bound, true)]),
					node.metadata, node.pos);
			case EField(obj, fieldName):
				makeASTWithMeta(EField(rewriteInScope(obj, bound, true), fieldName), node.metadata, node.pos);
			case EAccess(obj, key):
				makeASTWithMeta(EAccess(rewriteInScope(obj, bound, true), rewriteInScope(key, bound, true)), node.metadata, node.pos);
			case EKeywordList(pairs):
				makeASTWithMeta(EKeywordList([for (p in pairs) {key: p.key, value: rewriteInScope(p.value, bound, true)}]), node.metadata, node.pos);
			case EMap(pairs):
				makeASTWithMeta(EMap([
					for (p in pairs)
						{key: rewriteInScope(p.key, bound, true), value: rewriteInScope(p.value, bound, true)}
				]), node.metadata, node.pos);
			case EStruct(module, fields):
				makeASTWithMeta(EStruct(module, [for (f in fields) {key: f.key, value: rewriteInScope(f.value, bound, true)}]), node.metadata, node.pos);
			case EStructUpdate(base, fields):
				makeASTWithMeta(EStructUpdate(rewriteInScope(base, bound, true), [for (f in fields) {key: f.key, value: rewriteInScope(f.value, bound, true)}]),
					node.metadata, node.pos);
			case ETuple(elems):
				makeASTWithMeta(ETuple([for (e in elems) rewriteInScope(e, bound, true)]), node.metadata, node.pos);
			case EList(elems):
				makeASTWithMeta(EList([for (e in elems) rewriteInScope(e, bound, true)]), node.metadata, node.pos);
			case ECons(head, tail):
				makeASTWithMeta(ECons(rewriteInScope(head, bound, true), rewriteInScope(tail, bound, true)), node.metadata, node.pos);
			case ERange(start, end, exclusive, step):
				makeASTWithMeta(ERange(rewriteInScope(start, bound, true), rewriteInScope(end, bound, true), exclusive,
					step != null ? rewriteInScope(step, bound, true) : null),
					node.metadata, node.pos);
			case EBitstring(segments):
				var newSegments:Array<EBinarySegment> = [];
				for (seg in segments) {
					var rebuilt:EBinarySegment = {value: rewriteInScope(seg.value, bound, true)};
					if (seg.size != null)
						rebuilt.size = rewriteInScope(seg.size, bound, true);
					if (seg.type != null)
						rebuilt.type = seg.type;
					if (seg.modifiers != null)
						rebuilt.modifiers = seg.modifiers;
					newSegments.push(rebuilt);
				}
				makeASTWithMeta(EBitstring(newSegments), node.metadata, node.pos);
			case EInterpolatedString(parts):
				if (parts == null) {
					node;
				} else {
					var newParts:Array<EInterpolationPart> = [];
					for (part in parts) {
						switch (part) {
							case Literal(_): newParts.push(part);
							case Expr(partExpr): newParts.push(Expr(rewriteInScope(partExpr, bound, true)));
						}
					}
					makeASTWithMeta(EInterpolatedString(newParts), node.metadata, node.pos);
				}
			case ESend(target, message):
				makeASTWithMeta(ESend(rewriteInScope(target, bound, true), rewriteInScope(message, bound, true)), node.metadata, node.pos);
			case ERaise(exception, attributes):
				makeASTWithMeta(ERaise(rewriteInScope(exception, bound, true), attributes != null ? rewriteInScope(attributes, bound, true) : null),
					node.metadata, node.pos);
			case EThrow(value):
				makeASTWithMeta(EThrow(rewriteInScope(value, bound, true)), node.metadata, node.pos);
			case EPin(inner):
				makeASTWithMeta(EPin(rewriteInScope(inner, bound, true)), node.metadata, node.pos);

			// Nested scopes are handled by the outer transformNode walk.
			case EDef(_, _, _, _) | EDefp(_, _, _, _) | EFn(_):
				node;

			default:
				node;
		};
	}

	static function rewriteSeq(stmts:Array<ElixirAST>, bound:Map<String, Bool>, blockValueUsed:Bool, scopeEnd:Bool = false):Array<ElixirAST> {
		if (stmts == null)
			return stmts;

		var localBound = clone(bound);
		var out:Array<ElixirAST> = [];

		for (i in 0...stmts.length) {
			var stmt = stmts[i];
			var stmtValueUsed = blockValueUsed && (i == stmts.length - 1);
			var newStmt = rewriteInScope(stmt, localBound, stmtValueUsed, scopeEnd && i == stmts.length - 1);
			var scopeResult = scopeEnd && i == stmts.length - 2 ? stmts[i + 1] : null;
			var remainingTail = scopeEnd && !stmtValueUsed && i + 1 < stmts.length ? stmts.slice(i + 1) : null;
			var stmtLiveAfter = computeStmtLiveAfter(localBound, stmtValueUsed, remainingTail);
			var prelude:Array<ElixirAST> = [];

			// Lift value-position control flows (and short-circuit RHS updates) out of
			// call arguments, operands, and containers in left-to-right evaluation order.
			// When stmtValueUsed is true, only updates read later inside the same statement
			// are lifted so dead bindings are not introduced at scope exit.
			newStmt = liftStmtSubexpressions(newStmt, localBound, stmtLiveAfter, prelude);

			// Hoist top-level control flow only in statement position:
			// - In value-used blocks, that's "all but last".
			// - In statement-only blocks, even the last statement's value is unused.
			// A statement such as `r = case ... end` keeps the value of the control
			// flow, so its branch updates must leave together with that value.
			if (!stmtValueUsed) {
				// A hoist may need the outer value of a variable that a branch
				// shadows. It captures that value in statements that run first.
				newStmt = maybeHoistControlFlowStatement(newStmt, localBound, prelude);
				newStmt = maybeHoistControlFlowValue(newStmt, localBound, prelude, scopeResult);
			}
			for (capture in prelude)
				out.push(capture);

			out.push(newStmt);
			bindFromStatement(newStmt, localBound);
		}

		return out;
	}

	// -------------------- Hoisting logic --------------------

	static function maybeHoistControlFlowStatement(stmt:ElixirAST, bound:Map<String, Bool>, prelude:Array<ElixirAST>):ElixirAST {
		if (stmt == null || stmt.def == null)
			return stmt;

		return switch (stmt.def) {
			case EParen(inner):
				// Parentheses are frequently introduced by other passes for consistent printing.
				// If the inner expression is a hoistable control-flow statement, hoist it.
				maybeHoistControlFlowStatement(inner, bound, prelude);

			// Some pipelines materialize statement-position control-flow as `_ = <expr>`.
			// Only exact `_` discards. Named underscore bindings can be read later.
			case EBinary(Match, left, rhs) if (isDiscardVar(left) && isControlFlowExpr(rhs)):
				maybeHoistControlFlowStatement(rhs, bound, prelude);
			case EMatch(PVar("_"), rhs) if (isControlFlowExpr(rhs)):
				maybeHoistControlFlowStatement(rhs, bound, prelude);

			case EIf(cond, thenB, elseB):
				var updates = collectAssignedToBoundVars([thenB, elseB], bound);
				if (updates.length == 0)
					return stmt;
				var scope = hoistScope([thenB, elseB], prelude);
				var reads = outerReads(updates);

				var newThen = ensureReturns(thenB, updates, reads, scope, null);
				var newElse = ensureReturns(elseB, updates, reads, scope, null);

				// Hoisting the outer `if` can change inner statement positions (e.g. the previous last
				// expression becomes a statement once we append the return expr). Re-run scope rewrite
				// on the new control-flow expression so nested hoists apply.
				var newIf = makeASTWithMeta(EIf(cond, newThen, newElse), stmt.metadata, stmt.pos);
				var rewrittenIf = rewriteInScope(newIf, clone(bound), true);
				makeHoistMatch(updates, rewrittenIf, stmt);

			case EUnless(cond, body, elseBranch):
				var updates = collectAssignedToBoundVars([body, elseBranch], bound);
				if (updates.length == 0)
					return stmt;
				var scope = hoistScope([body, elseBranch], prelude);
				var reads = outerReads(updates);

				var newBody = ensureReturns(body, updates, reads, scope, null);
				var newElse = ensureReturns(elseBranch, updates, reads, scope, null);

				var newUnless = makeASTWithMeta(EUnless(cond, newBody, newElse), stmt.metadata, stmt.pos);
				var rewrittenUnless = rewriteInScope(newUnless, clone(bound), true);
				makeHoistMatch(updates, rewrittenUnless, stmt);

			case ECase(expr, clauses):
				var updates = collectAssignedToBoundVars([stmt], bound);
				if (updates.length == 0)
					return stmt;
				var scope = hoistScope([stmt], prelude);
				var reads = outerReads(updates);

				var newClauses = [];
				for (c in clauses) {
					var binders = patternNames(c.pattern);
					newClauses.push({
						pattern: c.pattern,
						guard: c.guard,
						body: ensureReturns(c.body, updates, readsBehindBinders(binders, reads, scope), scope, binders)
					});
				}
				var newCase = makeASTWithMeta(ECase(expr, newClauses), stmt.metadata, stmt.pos);
				var rewrittenCase = rewriteInScope(newCase, clone(bound), true);
				makeHoistMatch(updates, rewrittenCase, stmt);

			case ECond(clauses):
				var bodies:Array<ElixirAST> = [for (c in clauses) c.body];
				var updates = collectAssignedToBoundVars(bodies, bound);
				if (updates.length == 0)
					return stmt;
				var scope = hoistScope(bodies, prelude);
				var reads = outerReads(updates);

				var newClauses = [];
				for (c in clauses) {
					newClauses.push({condition: c.condition, body: ensureReturns(c.body, updates, reads, scope, null)});
				}
				var newCond = makeASTWithMeta(ECond(newClauses), stmt.metadata, stmt.pos);
				var rewrittenCond = rewriteInScope(newCond, clone(bound), true);
				makeHoistMatch(updates, rewrittenCond, stmt);

			case ETry(body, rescue, catchClauses, null, null):
				// A normally completed try or handler must export its updated locals,
				// just like an if/case branch. Appending the state also makes a final
				// handler case a statement, so the existing nested hoist can export it.
				// Native after/else forms have different scopes and are not handled here.
				// This does not transport writes from a throwing body into its handler.
				var updates = collectAssignedToBoundVars([stmt], bound);
				if (updates.length == 0)
					return stmt;
				var scope = hoistScope([stmt], prelude);
				var reads = outerReads(updates);
				var newRescue:Array<ERescueClause> = [];
				for (cl in rescue) {
					var binders = patternNames(cl.pattern, cl.varName);
					var rewritten:ERescueClause = {
						pattern: cl.pattern,
						body: ensureReturns(cl.body, updates, readsBehindBinders(binders, reads, scope), scope, binders)
					};
					if (cl.varName != null)
						rewritten.varName = cl.varName;
					newRescue.push(rewritten);
				}
				var newCatch:Array<ECatchClause> = [];
				for (cl in catchClauses) {
					var binders = patternNames(cl.pattern);
					newCatch.push({
						kind: cl.kind,
						pattern: cl.pattern,
						body: ensureReturns(cl.body, updates, readsBehindBinders(binders, reads, scope), scope, binders)
					});
				}
				var newTry = makeASTWithMeta(ETry(ensureReturns(body, updates, reads, scope, null), newRescue, newCatch, null, null), stmt.metadata, stmt.pos);
				makeHoistMatch(updates, rewriteInScope(newTry, clone(bound), true), stmt);

			default:
				stmt;
		};
	}

	/**
	 * Hoists branch updates out of a control flow whose value a match keeps.
	 *
	 * WHAT
	 * - Rewrites `r = <if/unless/case/cond>` when a branch assigns a variable
	 *   that was bound before the statement. Each branch then returns a tuple
	 *   of its value and the updated variables, and the match binds them all.
	 *
	 * WHY
	 * - A binding made inside an Elixir branch ends with that branch. The
	 *   statement form (`maybeHoistControlFlowStatement`) returns the updated
	 *   variables as the branch value. Here the branch value is already in
	 *   use, so the updates travel beside it in a tuple. Without this, later
	 *   passes drop the assignment as dead code and the program reads a stale
	 *   value. In a loop reducer the stale value is the loop state.
	 *
	 * HOW
	 * - `r = E` becomes `{r, a, b} = E'`. In `E'`, a branch that ended with
	 *   `value` ends with `{value, a, b}`. Names that the match itself binds
	 *   are not updates, because the match overwrites them.
	 * - `E` may be a block of statements, such as `_g = find(k)` followed by
	 *   `case _g do ... end`. The builder emits one when the switch subject
	 *   needs a temporary, and the printer turns a block that is still there
	 *   into `(fn -> ... end).()`. Receiver-effect lowering builds the same
	 *   closure itself for a block that declares locals. A closure cannot
	 *   rebind an outer variable, so both forms are treated as a control flow
	 *   with one branch.
	 * - The rewritten control flow goes through `rewriteInScope` again, so a
	 *   statement inside a branch that now needs the same rule gets it.
	 * - `scopeResult` is set when only one more statement follows and the
	 *   function or closure ends there. If that statement is a plain variable
	 *   or a constant, an update it does not read is dead and is left out.
	 *   This keeps `return switch e { case A: socket = f(socket); socket; ... }`
	 *   as it was: the compiler emits it as `r = case ... end` followed by
	 *   `r`, and nothing reads `socket` after that.
	 *
	 * EXAMPLES
	 * Haxe:
	 *   var out = "d";
	 *   var r = switch o { case Some(v): out = v; 1; case None: 0; };
	 *
	 * Elixir (before):
	 *   r = case o do
	 *     {:some, v} ->
	 *       out = v
	 *       1
	 *     {:none} -> 0
	 *   end
	 *
	 * Elixir (after):
	 *   {r, out} = case o do
	 *     {:some, v} ->
	 *       out = v
	 *       {1, out}
	 *     {:none} -> {0, out}
	 *   end
	 */
	static function maybeHoistControlFlowValue(stmt:ElixirAST, bound:Map<String, Bool>, prelude:Array<ElixirAST>, ?scopeResult:ElixirAST):ElixirAST {
		if (stmt == null || stmt.def == null)
			return stmt;

		var targetPattern:EPattern;
		var rhs:ElixirAST;
		switch (stmt.def) {
			case EMatch(pat, value):
				targetPattern = pat;
				rhs = value;
			case EBinary(Match, {def: EVar(name)}, value) if (isBindableName(name)):
				targetPattern = PVar(name);
				rhs = value;
			default:
				return stmt;
		}
		if (targetPattern == null || rhs == null || rhs.def == null)
			return stmt;

		var bodies = valueBranchBodies(rhs);
		if (bodies == null)
			return stmt;

		// The match overwrites its own targets after the branch ends, so a
		// branch write to one of them is never visible and is not an update.
		var targets = new Map<String, Bool>();
		bindFromPattern(targetPattern, targets);
		var updates = [
			for (name in collectAssignedToBoundVars(bodies, bound))
				if (!targets.exists(name) && !endsUnread(name, scopeResult)) name
		];
		if (updates.length == 0)
			return stmt;

		var scope = hoistScope(bodies, prelude);
		var newRhs = rewriteValueScopes(returnValueWithUpdates(rhs, updates, outerReads(updates), scope, null), bound);
		var pattern = PTuple([targetPattern].concat([for (name in updates) PVar(name)]));
		return makeASTWithMeta(EMatch(pattern, newRhs), stmt.metadata, stmt.pos);
	}

	/**
	 * True when the scope ends with `scopeResult` and that statement cannot
	 * read `name`: a different plain variable, a constant, or a `case` whose
	 * subject, guards, and unshadowed clause bodies do not read `name`.
	 */
	static function endsUnread(name:String, scopeResult:Null<ElixirAST>):Bool {
		if (scopeResult == null || scopeResult.def == null)
			return false;
		return switch (scopeResult.def) {
			case EParen(inner): endsUnread(name, inner);
			case EVar(other): other != name;
			case ENil | EAtom(_) | EInteger(_) | EFloat(_) | EBoolean(_): true;
			case ECase(_, _): !mayReadVar(scopeResult, name);
			default: false;
		};
	}

	// -------------------- Subexpression control-flow lifting --------------------

	/**
	 * Computes which currently bound variables may still be read after the
	 * current statement finishes.
	 */
	static function computeStmtLiveAfter(bound:Map<String, Bool>, stmtValueUsed:Bool, remainingTail:Null<Array<ElixirAST>>):Map<String, Bool> {
		var live = new Map<String, Bool>();
		if (stmtValueUsed)
			return live;
		var tailBlock = remainingTail != null ? makeAST(EBlock(remainingTail)) : null;
		for (name in bound.keys()) {
			if (tailBlock == null || mayReadVar(tailBlock, name))
				live.set(name, true);
		}
		return live;
	}

	/**
	 * Lifts value-position control flows out of subexpressions of `stmt` into
	 * `prelude`, preserving left-to-right evaluation order.
	 *
	 * Top-level control-flow statements and top-level control-flow match RHS
	 * nodes stay in place so `maybeHoistControlFlowStatement` and
	 * `maybeHoistControlFlowValue` can hoist them directly without an extra temp,
	 * while still lifting any control flows inside their condition/subject.
	 */
	static function liftStmtSubexpressions(stmt:ElixirAST, bound:Map<String, Bool>, liveAfter:Map<String, Bool>, prelude:Array<ElixirAST>):ElixirAST {
		if (stmt == null || stmt.def == null)
			return stmt;
		return switch (stmt.def) {
			case EParen(inner):
				var rewritten = liftStmtSubexpressions(inner, bound, liveAfter, prelude);
				rewritten == inner ? stmt : makeASTWithMeta(EParen(rewritten), stmt.metadata, stmt.pos);
			case EIf(cond, thenB, elseB):
				var condLive = liveAfterWithExprs(liveAfter, bound, [thenB, elseB]);
				var newCond = liftExpr(cond, bound, condLive, prelude);
				newCond == cond ? stmt : makeASTWithMeta(EIf(newCond, thenB, elseB), stmt.metadata, stmt.pos);
			case EUnless(cond, body, elseBranch):
				var condLive = liveAfterWithExprs(liveAfter, bound, [body, elseBranch]);
				var newCond = liftExpr(cond, bound, condLive, prelude);
				newCond == cond ? stmt : makeASTWithMeta(EUnless(newCond, body, elseBranch), stmt.metadata, stmt.pos);
			case ECase(subject, clauses):
				var subjectLive = liveAfterWithCaseClauses(liveAfter, bound, clauses);
				var newSubject = liftExpr(subject, bound, subjectLive, prelude);
				newSubject == subject ? stmt : makeASTWithMeta(ECase(newSubject, clauses), stmt.metadata, stmt.pos);
			case ECond(clauses):
				if (condHasControlFlowCondition(clauses, bound)) {
					var desugared = desugarCondToIf(clauses, stmt);
					liftStmtSubexpressions(rewriteInScope(desugared, clone(bound), true), bound, liveAfter, prelude);
				} else {
					stmt;
				}
			case ETry(_, _, _, null, null) | EBlock(_) | EDo(_):
				stmt;
			case EBinary(op, left, right) if (isShortCircuitOp(op)):
				var leftLive = liveAfterWithExprs(liveAfter, bound, [right]);
				var newLeft = liftExpr(left, bound, leftLive, prelude);
				if (shouldDesugarShortCircuitRhs(right, bound, liveAfter)) {
					desugarShortCircuit(op, newLeft, rewriteShortCircuitRhs(right, bound), stmt);
				} else {
					newLeft == left ? stmt : makeASTWithMeta(EBinary(op, newLeft, right), stmt.metadata, stmt.pos);
				}
			case EMatch(pat, rhs):
				var rhsLive = liveAfterWithoutPattern(liveAfter, pat);
				var newRhs = liftMatchRhs(rhs, bound, rhsLive, prelude);
				newRhs == rhs ? stmt : makeASTWithMeta(EMatch(pat, newRhs), stmt.metadata, stmt.pos);
			case EBinary(Match, left, rhs):
				var rhsLive = liveAfterWithoutMatchTarget(liveAfter, left);
				var newRhs = liftMatchRhs(rhs, bound, rhsLive, prelude);
				newRhs == rhs ? stmt : makeASTWithMeta(EBinary(Match, left, newRhs), stmt.metadata, stmt.pos);
			default:
				if (immediateClosureBody(stmt) != null) stmt; else liftExpr(stmt, bound, liveAfter, prelude);
		}
	}

	/**
	 * Lifts subexpressions inside the direct RHS of a top-level match statement.
	 * If the RHS is itself a value-position control flow, leaves it for
	 * `maybeHoistControlFlowValue` after lifting its condition/subject.
	 */
	static function liftMatchRhs(rhs:ElixirAST, bound:Map<String, Bool>, liveAfter:Map<String, Bool>, prelude:Array<ElixirAST>):ElixirAST {
		if (rhs == null || rhs.def == null)
			return rhs;
		return switch (rhs.def) {
			case EParen(inner):
				var rewritten = liftMatchRhs(inner, bound, liveAfter, prelude);
				rewritten == inner ? rhs : makeASTWithMeta(EParen(rewritten), rhs.metadata, rhs.pos);
			case EIf(cond, thenB, elseB):
				var condLive = liveAfterWithExprs(liveAfter, bound, [thenB, elseB]);
				var newCond = liftExpr(cond, bound, condLive, prelude);
				newCond == cond ? rhs : makeASTWithMeta(EIf(newCond, thenB, elseB), rhs.metadata, rhs.pos);
			case EUnless(cond, body, elseBranch):
				var condLive = liveAfterWithExprs(liveAfter, bound, [body, elseBranch]);
				var newCond = liftExpr(cond, bound, condLive, prelude);
				newCond == cond ? rhs : makeASTWithMeta(EUnless(newCond, body, elseBranch), rhs.metadata, rhs.pos);
			case ECase(subject, clauses):
				var subjectLive = liveAfterWithCaseClauses(liveAfter, bound, clauses);
				var newSubject = liftExpr(subject, bound, subjectLive, prelude);
				newSubject == subject ? rhs : makeASTWithMeta(ECase(newSubject, clauses), rhs.metadata, rhs.pos);
			case ECond(clauses):
				if (condHasControlFlowCondition(clauses, bound)) {
					var desugared = desugarCondToIf(clauses, rhs);
					liftMatchRhs(rewriteInScope(desugared, clone(bound), true), bound, liveAfter, prelude);
				} else {
					rhs;
				}
			case ETry(_, _, _, null, null) | EBlock(_) | EDo(_):
				rhs;
			case EBinary(op, left, right) if (isShortCircuitOp(op)):
				var leftLive = liveAfterWithExprs(liveAfter, bound, [right]);
				var newLeft = liftExpr(left, bound, leftLive, prelude);
				if (shouldDesugarShortCircuitRhs(right, bound, liveAfter)) {
					desugarShortCircuit(op, newLeft, rewriteShortCircuitRhs(right, bound), rhs);
				} else {
					newLeft == left ? rhs : makeASTWithMeta(EBinary(op, newLeft, right), rhs.metadata, rhs.pos);
				}
			default:
				if (immediateClosureBody(rhs) != null) rhs; else liftExpr(rhs, bound, liveAfter, prelude);
		}
	}

	/**
	 * Lifts any nested control flow inside `expr` that updates a variable in
	 * `liveAfter`, returning the rewritten expression with lifted values replaced
	 * by fresh temporaries bound in `prelude`.
	 */
	static function liftExpr(expr:ElixirAST, bound:Map<String, Bool>, liveAfter:Map<String, Bool>, prelude:Array<ElixirAST>):ElixirAST {
		if (expr == null || expr.def == null)
			return expr;

		switch (expr.def) {
			case EParen(inner):
				var rewritten = liftExpr(inner, bound, liveAfter, prelude);
				if (rewritten == inner)
					return expr;
				return switch (rewritten.def) {
					case EVar(_): rewritten;
					default: makeASTWithMeta(EParen(rewritten), expr.metadata, expr.pos);
				};

			case EIf(cond, thenB, elseB):
				var condLive = liveAfterWithExprs(liveAfter, bound, [thenB, elseB]);
				var newCond = liftExpr(cond, bound, condLive, prelude);
				var updatedExpr = newCond == cond ? expr : makeASTWithMeta(EIf(newCond, thenB, elseB), expr.metadata, expr.pos);
				var updates = collectNeededUpdates([thenB, elseB], bound, liveAfter);
				return updates.length > 0 ? hoistValueSubexpr(updatedExpr, [thenB, elseB], updates, bound, prelude) : updatedExpr;

			case EUnless(cond, body, elseBranch):
				var condLive = liveAfterWithExprs(liveAfter, bound, [body, elseBranch]);
				var newCond = liftExpr(cond, bound, condLive, prelude);
				var updatedExpr = newCond == cond ? expr : makeASTWithMeta(EUnless(newCond, body, elseBranch), expr.metadata, expr.pos);
				var updates = collectNeededUpdates([body, elseBranch], bound, liveAfter);
				return updates.length > 0 ? hoistValueSubexpr(updatedExpr, [body, elseBranch], updates, bound, prelude) : updatedExpr;

			case ECase(subject, clauses):
				var subjectLive = liveAfterWithCaseClauses(liveAfter, bound, clauses);
				var newSubject = liftExpr(subject, bound, subjectLive, prelude);
				var updatedExpr = newSubject == subject ? expr : makeASTWithMeta(ECase(newSubject, clauses), expr.metadata, expr.pos);
				var updates = collectNeededUpdates([updatedExpr], bound, liveAfter);
				return updates.length > 0 ? hoistValueSubexpr(updatedExpr, [updatedExpr], updates, bound, prelude) : updatedExpr;

			case ECond(clauses):
				if (condHasControlFlowCondition(clauses, bound)) {
					var desugared = desugarCondToIf(clauses, expr);
					return liftExpr(rewriteInScope(desugared, clone(bound), true), bound, liveAfter, prelude);
				}
				var bodies = valueBranchBodies(expr);
				if (bodies == null)
					return expr;
				var updates = collectNeededUpdates(bodies, bound, liveAfter);
				return updates.length > 0 ? hoistValueSubexpr(expr, bodies, updates, bound, prelude) : expr;

			case ETry(_, _, _, null, null) | EBlock(_) | EDo(_):
				var bodies = valueBranchBodies(expr);
				if (bodies == null)
					return expr;
				var updates = collectNeededUpdates(bodies, bound, liveAfter);
				return updates.length > 0 ? hoistValueSubexpr(expr, bodies, updates, bound, prelude) : expr;

			case EBinary(op, left, right) if (isShortCircuitOp(op)):
				var leftLive = liveAfterWithExprs(liveAfter, bound, [right]);
				var newLeft = liftExpr(left, bound, leftLive, prelude);
				if (shouldDesugarShortCircuitRhs(right, bound, liveAfter)) {
					var desugared = desugarShortCircuit(op, newLeft, rewriteShortCircuitRhs(right, bound), expr);
					var bodies = valueBranchBodies(desugared);
					var updates = bodies != null ? collectNeededUpdates(bodies, bound, liveAfter) : [];
					return updates.length > 0 ? hoistValueSubexpr(desugared, bodies, updates, bound, prelude) : desugared;
				}
				return newLeft == left ? expr : makeASTWithMeta(EBinary(op, newLeft, right), expr.metadata, expr.pos);

			case EBinary(Match, left, rhs):
				var liftedMatch = maybeLiftSubexprMatch(expr, bound, liveAfter, prelude);
				if (liftedMatch != null)
					return liftedMatch;
				var rhsLive = liveAfterWithoutMatchTarget(liveAfter, left);
				var newRhs = liftExpr(rhs, bound, rhsLive, prelude);
				return newRhs == rhs ? expr : makeASTWithMeta(EBinary(Match, left, newRhs), expr.metadata, expr.pos);

			case EMatch(pat, rhs):
				var liftedMatch = maybeLiftSubexprMatch(expr, bound, liveAfter, prelude);
				if (liftedMatch != null)
					return liftedMatch;
				var rhsLive = liveAfterWithoutPattern(liveAfter, pat);
				var newRhs = liftExpr(rhs, bound, rhsLive, prelude);
				return newRhs == rhs ? expr : makeASTWithMeta(EMatch(pat, newRhs), expr.metadata, expr.pos);

			case EBinary(op, left, right):
				var pair = liftExprList([left, right], bound, liveAfter, prelude);
				return pair == null ? expr : makeASTWithMeta(EBinary(op, pair[0], pair[1]), expr.metadata, expr.pos);

			case EPipe(left, right):
				var pair = liftExprList([left, right], bound, liveAfter, prelude);
				return pair == null ? expr : makeASTWithMeta(EPipe(pair[0], pair[1]), expr.metadata, expr.pos);

			case EUnary(op, inner):
				var rewritten = liftExpr(inner, bound, liveAfter, prelude);
				return rewritten == inner ? expr : makeASTWithMeta(EUnary(op, rewritten), expr.metadata, expr.pos);

			case EField(target, fieldName):
				var rewritten = liftExpr(target, bound, liveAfter, prelude);
				return rewritten == target ? expr : makeASTWithMeta(EField(rewritten, fieldName), expr.metadata, expr.pos);

			case EAccess(target, key):
				var pair = liftExprList([target, key], bound, liveAfter, prelude);
				return pair == null ? expr : makeASTWithMeta(EAccess(pair[0], pair[1]), expr.metadata, expr.pos);

			case ECall(target, fnName, args):
				var immediateBody = immediateClosureBody(expr);
				if (immediateBody != null) {
					var bodies = [immediateBody];
					var updates = collectNeededUpdates(bodies, bound, liveAfter);
					return updates.length > 0 ? hoistValueSubexpr(expr, bodies, updates, bound, prelude) : expr;
				}
				if (target == null || isStaticModuleRef(target)) {
					var newArgs = liftExprList(args, bound, liveAfter, prelude);
					return newArgs == null ? expr : makeASTWithMeta(ECall(target, fnName, newArgs), expr.metadata, expr.pos);
				}
				var items = [target].concat(args);
				var rewrittenItems = liftExprList(items, bound, liveAfter, prelude);
				if (rewrittenItems == null)
					return expr;
				return makeASTWithMeta(ECall(rewrittenItems[0], fnName, rewrittenItems.slice(1)), expr.metadata, expr.pos);

			case ERemoteCall(module, fnName, args):
				if (isStaticModuleRef(module)) {
					var newArgs = liftExprList(args, bound, liveAfter, prelude);
					return newArgs == null ? expr : makeASTWithMeta(ERemoteCall(module, fnName, newArgs), expr.metadata, expr.pos);
				}
				var items = [module].concat(args);
				var rewrittenItems = liftExprList(items, bound, liveAfter, prelude);
				if (rewrittenItems == null)
					return expr;
				return makeASTWithMeta(ERemoteCall(rewrittenItems[0], fnName, rewrittenItems.slice(1)), expr.metadata, expr.pos);

			case EList(elems):
				var rewritten = liftExprList(elems, bound, liveAfter, prelude);
				return rewritten == null ? expr : makeASTWithMeta(EList(rewritten), expr.metadata, expr.pos);

			case ECons(head, tail):
				var pair = liftExprList([head, tail], bound, liveAfter, prelude);
				return pair == null ? expr : makeASTWithMeta(ECons(pair[0], pair[1]), expr.metadata, expr.pos);

			case ETuple(elems):
				var rewritten = liftExprList(elems, bound, liveAfter, prelude);
				return rewritten == null ? expr : makeASTWithMeta(ETuple(rewritten), expr.metadata, expr.pos);

			case EKeywordList(pairs):
				var values = [for (p in pairs) p.value];
				var rewritten = liftExprList(values, bound, liveAfter, prelude);
				if (rewritten == null)
					return expr;
				return makeASTWithMeta(EKeywordList([for (idx in 0...pairs.length) {key: pairs[idx].key, value: rewritten[idx]}]), expr.metadata, expr.pos);

			case EMap(pairs):
				var flat:Array<ElixirAST> = [];
				for (p in pairs) {
					flat.push(p.key);
					flat.push(p.value);
				}
				var rewritten = liftExprList(flat, bound, liveAfter, prelude);
				if (rewritten == null)
					return expr;
				var newPairs:Array<EMapPair> = [];
				for (idx in 0...pairs.length)
					newPairs.push({key: rewritten[idx * 2], value: rewritten[idx * 2 + 1]});
				return makeASTWithMeta(EMap(newPairs), expr.metadata, expr.pos);

			case EStruct(module, fields):
				var values = [for (f in fields) f.value];
				var rewritten = liftExprList(values, bound, liveAfter, prelude);
				if (rewritten == null)
					return expr;
				return makeASTWithMeta(EStruct(module, [for (idx in 0...fields.length) {key: fields[idx].key, value: rewritten[idx]}]), expr.metadata,
					expr.pos);

			case EStructUpdate(base, fields):
				var items = [base].concat([for (f in fields) f.value]);
				var rewritten = liftExprList(items, bound, liveAfter, prelude);
				if (rewritten == null)
					return expr;
				return makeASTWithMeta(EStructUpdate(rewritten[0], [for (idx in 0...fields.length) {key: fields[idx].key, value: rewritten[idx + 1]}]),
					expr.metadata, expr.pos);

			case ERange(start, end, exclusive, step):
				var items = step != null ? [start, end, step] : [start, end];
				var rewritten = liftExprList(items, bound, liveAfter, prelude);
				if (rewritten == null)
					return expr;
				return makeASTWithMeta(ERange(rewritten[0], rewritten[1], exclusive, step != null ? rewritten[2] : null), expr.metadata, expr.pos);

			case EInterpolatedString(parts):
				if (parts == null)
					return expr;
				var items:Array<ElixirAST> = [];
				for (part in parts)
					switch (part) {
						case Literal(_):
						case Expr(partExpr): items.push(partExpr);
					}
				var rewritten = liftExprList(items, bound, liveAfter, prelude);
				if (rewritten == null)
					return expr;
				var rebuiltParts:Array<EInterpolationPart> = [];
				var cursor = 0;
				for (part in parts)
					switch (part) {
						case Literal(_): rebuiltParts.push(part);
						case Expr(_): rebuiltParts.push(Expr(rewritten[cursor++]));
					}
				return makeASTWithMeta(EInterpolatedString(rebuiltParts), expr.metadata, expr.pos);

			case EBitstring(segments):
				var items:Array<ElixirAST> = [];
				var hasSize:Array<Bool> = [];
				for (seg in segments) {
					items.push(seg.value);
					if (seg.size != null) {
						items.push(seg.size);
						hasSize.push(true);
					} else {
						hasSize.push(false);
					}
				}
				var rewritten = liftExprList(items, bound, liveAfter, prelude);
				if (rewritten == null)
					return expr;
				var newSegments:Array<EBinarySegment> = [];
				var cursor = 0;
				for (idx in 0...segments.length) {
					var seg = segments[idx];
					var newVal = rewritten[cursor++];
					var newSize = hasSize[idx] ? rewritten[cursor++] : null;
					var rebuilt:EBinarySegment = {value: newVal};
					if (newSize != null)
						rebuilt.size = newSize;
					if (seg.type != null)
						rebuilt.type = seg.type;
					if (seg.modifiers != null)
						rebuilt.modifiers = seg.modifiers;
					newSegments.push(rebuilt);
				}
				return makeASTWithMeta(EBitstring(newSegments), expr.metadata, expr.pos);

			case ESend(target, message):
				var pair = liftExprList([target, message], bound, liveAfter, prelude);
				return pair == null ? expr : makeASTWithMeta(ESend(pair[0], pair[1]), expr.metadata, expr.pos);

			case ERaise(exception, attributes):
				if (attributes != null) {
					if (isStaticModuleRef(exception)) {
						var rewrittenAttr = liftExpr(attributes, bound, liveAfter, prelude);
						return rewrittenAttr == attributes ? expr : makeASTWithMeta(ERaise(exception, rewrittenAttr), expr.metadata, expr.pos);
					}
					var pair = liftExprList([exception, attributes], bound, liveAfter, prelude);
					return pair == null ? expr : makeASTWithMeta(ERaise(pair[0], pair[1]), expr.metadata, expr.pos);
				}
				if (isStaticModuleRef(exception))
					return expr;
				var rewrittenExc = liftExpr(exception, bound, liveAfter, prelude);
				return rewrittenExc == exception ? expr : makeASTWithMeta(ERaise(rewrittenExc, null), expr.metadata, expr.pos);

			case EThrow(value):
				var rewritten = liftExpr(value, bound, liveAfter, prelude);
				return rewritten == value ? expr : makeASTWithMeta(EThrow(rewritten), expr.metadata, expr.pos);

			default:
				return expr;
		}
	}

	/**
	 * Lifts subexpression control flows across a left-to-right ordered list of
	 * sibling expressions. Returns `null` when nothing in `items` changes.
	 *
	 * Any non-literal sibling before the last lifting sibling is captured into a
	 * temporary first so reads and side effects observe pre-update state.
	 */
	static function liftExprList(items:Array<ElixirAST>, bound:Map<String, Bool>, liveAfter:Map<String, Bool>,
			prelude:Array<ElixirAST>):Null<Array<ElixirAST>> {
		if (items == null || items.length == 0)
			return null;

		var itemLives:Array<Map<String, Bool>> = [];
		var lastLiftIdx = -1;
		for (idx in 0...items.length) {
			var tail = idx + 1 < items.length ? items.slice(idx + 1) : [];
			var childLive = tail.length > 0 ? liveAfterWithExprs(liveAfter, bound, tail) : liveAfter;
			itemLives.push(childLive);
			if (willLiftExpr(items[idx], bound, childLive))
				lastLiftIdx = idx;
		}

		// Always rewrite each item even when `lastLiftIdx == -1`, because an item
		// may rewrite in place (for example, desugaring a short-circuit RHS or
		// dropping a dead chained match target) without emitting into `prelude`.
		// Capture earlier siblings only when a later sibling lifts into `prelude`.
		var rewritten:Array<ElixirAST> = [];
		var changed = false;
		for (idx in 0...items.length) {
			var orig = items[idx];
			var cur = liftExpr(orig, bound, itemLives[idx], prelude);
			if (cur != orig)
				changed = true;
			if (idx < lastLiftIdx) {
				var laterWrites = new Map<String, Bool>();
				for (laterIdx in (idx + 1)...(lastLiftIdx + 1)) {
					for (name in collectAssignedToBoundVars([items[laterIdx]], bound))
						laterWrites.set(name, true);
				}
				if (needsCaptureBeforeLaterLift(cur, laterWrites)) {
					var argTemp = freshCaptureName("arg");
					prelude.push(makeAST(EMatch(PVar(argTemp), cur)));
					cur = makeASTWithMeta(EVar(argTemp), cur.metadata, cur.pos);
					changed = true;
				}
			}
			rewritten.push(cur);
		}
		return changed ? rewritten : null;
	}

	/**
	 * Hoists a single value-position control flow `expr` into `prelude`, binding
	 * `{reflaxe_outer_val_N, updates...} = expr'` and returning `EVar(temp)`.
	 */
	static function hoistValueSubexpr(expr:ElixirAST, bodies:Array<ElixirAST>, updates:Array<String>, bound:Map<String, Bool>,
			prelude:Array<ElixirAST>):ElixirAST {
		var scope = hoistScope(bodies, prelude);
		var newRhs = rewriteValueScopes(returnValueWithUpdates(expr, updates, outerReads(updates), scope, null), bound);
		var valTemp = freshCaptureName("val");
		var pattern = PTuple([PVar(valTemp)].concat([for (name in updates) PVar(name)]));
		prelude.push(makeASTWithMeta(EMatch(pattern, newRhs), expr.metadata, expr.pos));
		return makeASTWithMeta(EVar(valTemp), expr.metadata, expr.pos);
	}

	/**
	 * True when `liftExpr(expr, bound, liveAfter, ...)` will emit at least one
	 * lifted statement into `prelude`. Mirrors `liftExpr` exactly.
	 */
	static function willLiftExpr(expr:ElixirAST, bound:Map<String, Bool>, liveAfter:Map<String, Bool>):Bool {
		if (expr == null || expr.def == null)
			return false;
		return switch (expr.def) {
			case EParen(inner):
				willLiftExpr(inner, bound, liveAfter);
			case EIf(cond, thenB, elseB): willLiftExpr(cond, bound,
					liveAfterWithExprs(liveAfter, bound, [thenB, elseB])) || collectNeededUpdates([thenB, elseB], bound, liveAfter).length > 0;
			case EUnless(cond, body, elseBranch): willLiftExpr(cond, bound,
					liveAfterWithExprs(liveAfter, bound, [body, elseBranch])) || collectNeededUpdates([body, elseBranch], bound, liveAfter).length > 0;
			case ECase(subject, clauses): willLiftExpr(subject, bound,
					liveAfterWithCaseClauses(liveAfter, bound, clauses)) || collectNeededUpdates([expr], bound, liveAfter).length > 0;
			case ECond(clauses):
				if (condHasControlFlowCondition(clauses, bound)) {
					willLiftExpr(desugarCondToIf(clauses, expr), bound, liveAfter);
				} else {
					var bodies = valueBranchBodies(expr);
					bodies != null && collectNeededUpdates(bodies, bound, liveAfter).length > 0
					;
				}
			case ETry(_, _, _, null, null) | EBlock(_) | EDo(_): var bodies = valueBranchBodies(expr); bodies != null && collectNeededUpdates(bodies, bound,
					liveAfter).length > 0;
			case EBinary(op, left, right) if (isShortCircuitOp(op)): willLiftExpr(left, bound,
					liveAfterWithExprs(liveAfter, bound, [right])) || collectNeededUpdates([right], bound, liveAfter).length > 0;
			case EBinary(Match, left, rhs):
				var chain = collectSimpleMatchChain(expr, bound);
				if (chain != null) {
					willLiftSimpleMatchChain(chain, bound, liveAfter);
				} else {
					willLiftExpr(rhs, bound, liveAfterWithoutMatchTarget(liveAfter, left));
				}
			case EMatch(pat, rhs):
				var chain = collectSimpleMatchChain(expr, bound);
				if (chain != null) {
					willLiftSimpleMatchChain(chain, bound, liveAfter);
				} else {
					willLiftExpr(rhs, bound, liveAfterWithoutPattern(liveAfter, pat));
				}
			case EBinary(_, left, right) | EPipe(left, right) | EAccess(left, right) | ECons(left, right) | ESend(left, right):
				willLiftList([left, right], bound, liveAfter);
			case EUnary(_, inner) | EField(inner, _) | EThrow(inner):
				willLiftExpr(inner, bound, liveAfter);
			case ECall(target, _, args):
				var immediateBody = immediateClosureBody(expr);
				if (immediateBody != null) {
					collectNeededUpdates([immediateBody], bound, liveAfter).length > 0;
				} else if (target == null || isStaticModuleRef(target)) {
					willLiftList(args, bound, liveAfter);
				} else {
					willLiftList([target].concat(args), bound, liveAfter);
				}
			case ERemoteCall(module, _, args):
				if (isStaticModuleRef(module)) willLiftList(args, bound, liveAfter) else willLiftList([module].concat(args), bound, liveAfter);
			case EList(elems) | ETuple(elems):
				willLiftList(elems, bound, liveAfter);
			case EKeywordList(pairs):
				willLiftList([for (p in pairs) p.value], bound, liveAfter);
			case EMap(pairs):
				var flat:Array<ElixirAST> = [];
				for (p in pairs) {
					flat.push(p.key);
					flat.push(p.value);
				}
				willLiftList(flat, bound, liveAfter);
			case EStruct(_, fields):
				willLiftList([for (f in fields) f.value], bound, liveAfter);
			case EStructUpdate(base, fields):
				willLiftList([base].concat([for (f in fields) f.value]), bound, liveAfter);
			case ERange(start, end, _, step):
				willLiftList(step != null ? [start, end, step] : [start, end], bound, liveAfter);
			case EInterpolatedString(parts):
				var items:Array<ElixirAST> = [];
				if (parts != null)
					for (part in parts)
						switch (part) {
							case Literal(_):
							case Expr(partExpr): items.push(partExpr);
						}
				willLiftList(items, bound, liveAfter);
			case EBitstring(segments):
				var items:Array<ElixirAST> = [];
				for (seg in segments) {
					items.push(seg.value);
					if (seg.size != null)
						items.push(seg.size);
				}
				willLiftList(items, bound, liveAfter);
			case ERaise(exception, attributes):
				if (attributes != null) {
					if (isStaticModuleRef(exception))
						willLiftExpr(attributes, bound, liveAfter)
					else
						willLiftList([exception, attributes], bound, liveAfter);
				} else {
					!isStaticModuleRef(exception) && willLiftExpr(exception, bound, liveAfter)
					;
				}
			default:
				false;
		};
	}

	static function willLiftList(items:Array<ElixirAST>, bound:Map<String, Bool>, liveAfter:Map<String, Bool>):Bool {
		if (items == null || items.length == 0)
			return false;
		for (idx in 0...items.length) {
			var tail = idx + 1 < items.length ? items.slice(idx + 1) : [];
			var childLive = tail.length > 0 ? liveAfterWithExprs(liveAfter, bound, tail) : liveAfter;
			if (willLiftExpr(items[idx], bound, childLive))
				return true;
		}
		return false;
	}

	static function collectNeededUpdates(bodies:Array<ElixirAST>, bound:Map<String, Bool>, liveAfter:Map<String, Bool>):Array<String> {
		var updates:Array<String> = [];
		for (name in collectAssignedToBoundVars(bodies, bound)) {
			if (liveAfter.exists(name))
				updates.push(name);
		}
		return updates;
	}

	static inline function isShortCircuitOp(op:EBinaryOp):Bool {
		return switch (op) {
			case And | Or | AndAlso | OrElse: true;
			default: false;
		};
	}

	/**
	 * True when the right-hand side of a short-circuit operator must run inside
	 * an explicit conditional branch rather than directly on the RHS of `and`/`or`:
	 * either it writes an outer variable (live or dead, so `AssignmentExtraction`
	 * can extract it safely inside the branch without WAE warnings) or it needs
	 * internal subexpression lifting (e.g., a nested control flow read by a later
	 * sibling inside the RHS).
	 */
	static function shouldDesugarShortCircuitRhs(right:ElixirAST, bound:Map<String, Bool>, liveAfter:Map<String, Bool>):Bool {
		return collectAssignedToBoundVars([right], bound).length > 0 || willLiftExpr(right, bound, liveAfter);
	}

	/**
	 * Rewrites the right-hand branch of a desugared short-circuit operator:
	 * runs `rewriteBodyExpr` and extracts any inline `EBinary(Match, EVar(x), val)`
	 * / `EMatch(PVar(x), val)` embedded inside a comparison or call operand into
	 * a preceding branch statement so the variable is bound cleanly without
	 * unused-variable warnings when dead after the short-circuit expression.
	 */
	static function rewriteShortCircuitRhs(right:ElixirAST, bound:Map<String, Bool>):ElixirAST {
		var rewritten = rewriteBodyExpr(right, clone(bound), true);
		if (rewritten == null || rewritten.def == null)
			return rewritten;
		switch (rewritten.def) {
			case EBlock(stmts) if (stmts != null && stmts.length > 0):
				var last = stmts[stmts.length - 1];
				var tailPrelude:Array<ElixirAST> = [];
				var cleanLast = extractInlineSimpleMatches(last, tailPrelude);
				if (tailPrelude.length == 0)
					return rewritten;
				var rebuilt = stmts.slice(0, stmts.length - 1);
				for (stmt in tailPrelude)
					rebuilt.push(stmt);
				rebuilt.push(cleanLast);
				return makeASTWithMeta(EBlock(rebuilt), rewritten.metadata, rewritten.pos);
			case EDo(stmts) if (stmts != null && stmts.length > 0):
				var last = stmts[stmts.length - 1];
				var tailPrelude:Array<ElixirAST> = [];
				var cleanLast = extractInlineSimpleMatches(last, tailPrelude);
				if (tailPrelude.length == 0)
					return rewritten;
				var rebuilt = stmts.slice(0, stmts.length - 1);
				for (stmt in tailPrelude)
					rebuilt.push(stmt);
				rebuilt.push(cleanLast);
				return makeASTWithMeta(EDo(rebuilt), rewritten.metadata, rewritten.pos);
			case ECond(_) | ETry(_, _, _, _, _):
				return rewritten;
			default:
		}
		var prelude:Array<ElixirAST> = [];
		var cleaned = extractInlineSimpleMatches(rewritten, prelude);
		if (prelude.length == 0)
			return rewritten;
		prelude.push(cleaned);
		return makeASTWithMeta(EBlock(prelude), rewritten.metadata, rewritten.pos);
	}

	static function extractInlineSimpleMatches(expr:ElixirAST, prelude:Array<ElixirAST>):ElixirAST {
		if (expr == null || expr.def == null)
			return expr;
		return switch (expr.def) {
			case EParen(inner):
				var extracted = extractInlineSimpleMatches(inner, prelude);
				if (extracted == inner) expr; else switch (extracted.def) {
					case EVar(_): extracted;
					default: makeASTWithMeta(EParen(extracted), expr.metadata, expr.pos);
				};
			case EBinary(Match, {def: EVar(name)}, rhs) if (isBindableName(name)):
				var cleanRhs = extractInlineSimpleMatches(rhs, prelude);
				prelude.push(makeASTWithMeta(EMatch(PVar(name), cleanRhs), expr.metadata, expr.pos));
				makeASTWithMeta(EVar(name), expr.metadata, expr.pos);
			case EMatch(PVar(name), rhs) if (isBindableName(name)):
				var cleanRhs = extractInlineSimpleMatches(rhs, prelude);
				prelude.push(makeASTWithMeta(EMatch(PVar(name), cleanRhs), expr.metadata, expr.pos));
				makeASTWithMeta(EVar(name), expr.metadata, expr.pos);
			case EBinary(op, left, right) if (isShortCircuitOp(op)):
				// Only `left` executes unconditionally; never extract from short-circuited `right`.
				var cleanLeft = extractInlineSimpleMatches(left, prelude);
				cleanLeft == left ? expr : makeASTWithMeta(EBinary(op, cleanLeft, right), expr.metadata, expr.pos);
			case EBinary(op, left, right):
				var pair = extractInlineSimpleMatchList([left, right], prelude);
				pair == null ? expr : makeASTWithMeta(EBinary(op, pair[0], pair[1]), expr.metadata, expr.pos);
			case EPipe(left, right):
				var pair = extractInlineSimpleMatchList([left, right], prelude);
				pair == null ? expr : makeASTWithMeta(EPipe(pair[0], pair[1]), expr.metadata, expr.pos);
			case EUnary(op, inner):
				var cleanInner = extractInlineSimpleMatches(inner, prelude);
				cleanInner == inner ? expr : makeASTWithMeta(EUnary(op, cleanInner), expr.metadata, expr.pos);
			case EField(target, fieldName):
				var cleanTarget = extractInlineSimpleMatches(target, prelude);
				cleanTarget == target ? expr : makeASTWithMeta(EField(cleanTarget, fieldName), expr.metadata, expr.pos);
			case EAccess(target, key):
				var pair = extractInlineSimpleMatchList([target, key], prelude);
				pair == null ? expr : makeASTWithMeta(EAccess(pair[0], pair[1]), expr.metadata, expr.pos);
			case EIf(cond, thenB, elseB):
				var cleanCond = extractInlineSimpleMatches(cond, prelude);
				cleanCond == cond ? expr : makeASTWithMeta(EIf(cleanCond, thenB, elseB), expr.metadata, expr.pos);
			case EUnless(cond, body, elseB):
				var cleanCond = extractInlineSimpleMatches(cond, prelude);
				cleanCond == cond ? expr : makeASTWithMeta(EUnless(cleanCond, body, elseB), expr.metadata, expr.pos);
			case ECase(subject, clauses):
				var cleanSubject = extractInlineSimpleMatches(subject, prelude);
				cleanSubject == subject ? expr : makeASTWithMeta(ECase(cleanSubject, clauses), expr.metadata, expr.pos);
			case ECall(target, fnName, args) if (immediateClosureBody(expr) == null):
				if (target == null || isStaticModuleRef(target)) {
					var cleanArgs = extractInlineSimpleMatchList(args, prelude);
					cleanArgs == null ? expr : makeASTWithMeta(ECall(target, fnName, cleanArgs), expr.metadata, expr.pos);
				} else {
					var items = extractInlineSimpleMatchList([target].concat(args), prelude);
					items == null ? expr : makeASTWithMeta(ECall(items[0], fnName, items.slice(1)), expr.metadata, expr.pos);
				}
			case ERemoteCall(module, fnName, args):
				if (isStaticModuleRef(module)) {
					var cleanArgs = extractInlineSimpleMatchList(args, prelude);
					cleanArgs == null ? expr : makeASTWithMeta(ERemoteCall(module, fnName, cleanArgs), expr.metadata, expr.pos);
				} else {
					var items = extractInlineSimpleMatchList([module].concat(args), prelude);
					items == null ? expr : makeASTWithMeta(ERemoteCall(items[0], fnName, items.slice(1)), expr.metadata, expr.pos);
				}
			case EList(elems):
				var cleanElems = extractInlineSimpleMatchList(elems, prelude);
				cleanElems == null ? expr : makeASTWithMeta(EList(cleanElems), expr.metadata, expr.pos);
			case ECons(head, tail):
				var pair = extractInlineSimpleMatchList([head, tail], prelude);
				pair == null ? expr : makeASTWithMeta(ECons(pair[0], pair[1]), expr.metadata, expr.pos);
			case ETuple(elems):
				var cleanElems = extractInlineSimpleMatchList(elems, prelude);
				cleanElems == null ? expr : makeASTWithMeta(ETuple(cleanElems), expr.metadata, expr.pos);
			case EKeywordList(pairs):
				var cleanVals = extractInlineSimpleMatchList([for (p in pairs) p.value], prelude);
				cleanVals == null ? expr : makeASTWithMeta(EKeywordList([for (idx in 0...pairs.length) {key: pairs[idx].key, value: cleanVals[idx]}]),
					expr.metadata, expr.pos);
			case EMap(pairs):
				var flat:Array<ElixirAST> = [];
				for (p in pairs) {
					flat.push(p.key);
					flat.push(p.value);
				}
				var cleanFlat = extractInlineSimpleMatchList(flat, prelude);
				if (cleanFlat == null) expr; else {
					var newPairs:Array<EMapPair> = [];
					for (idx in 0...pairs.length)
						newPairs.push({key: cleanFlat[idx * 2], value: cleanFlat[idx * 2 + 1]});
					makeASTWithMeta(EMap(newPairs), expr.metadata, expr.pos);
				}
			case EStruct(module, fields):
				var cleanVals = extractInlineSimpleMatchList([for (f in fields) f.value], prelude);
				cleanVals == null ? expr : makeASTWithMeta(EStruct(module, [for (idx in 0...fields.length) {key: fields[idx].key, value: cleanVals[idx]}]),
					expr.metadata, expr.pos);
			case EStructUpdate(base, fields):
				var cleanItems = extractInlineSimpleMatchList([base].concat([for (f in fields) f.value]), prelude);
				cleanItems == null ? expr : makeASTWithMeta(EStructUpdate(cleanItems[0], [
					for (idx in 0...fields.length)
						{key: fields[idx].key, value: cleanItems[idx + 1]}
				]), expr.metadata, expr.pos);
			case ERange(start, end, exclusive, step):
				var items = step != null ? [start, end, step] : [start, end];
				var cleanItems = extractInlineSimpleMatchList(items, prelude);
				cleanItems == null ? expr : makeASTWithMeta(ERange(cleanItems[0], cleanItems[1], exclusive, step != null ? cleanItems[2] : null),
					expr.metadata, expr.pos);
			case EInterpolatedString(parts):
				if (parts == null) {
					expr;
				} else {
					var items:Array<ElixirAST> = [];
					for (part in parts)
						switch (part) {
							case Literal(_):
							case Expr(partExpr): items.push(partExpr);
						}
					var cleanItems = extractInlineSimpleMatchList(items, prelude);
					if (cleanItems == null) {
						expr;
					} else {
						var rebuiltParts:Array<EInterpolationPart> = [];
						var cursor = 0;
						for (part in parts)
							switch (part) {
								case Literal(_): rebuiltParts.push(part);
								case Expr(_): rebuiltParts.push(Expr(cleanItems[cursor++]));
							}
						makeASTWithMeta(EInterpolatedString(rebuiltParts), expr.metadata, expr.pos);
					}
				}
			case EBitstring(segments):
				var items:Array<ElixirAST> = [];
				var hasSize:Array<Bool> = [];
				for (seg in segments) {
					items.push(seg.value);
					if (seg.size != null) {
						items.push(seg.size);
						hasSize.push(true);
					} else {
						hasSize.push(false);
					}
				}
				var cleanItems = extractInlineSimpleMatchList(items, prelude);
				if (cleanItems == null) expr; else {
					var newSegments:Array<EBinarySegment> = [];
					var cursor = 0;
					for (idx in 0...segments.length) {
						var seg = segments[idx];
						var newVal = cleanItems[cursor++];
						var newSize = hasSize[idx] ? cleanItems[cursor++] : null;
						var rebuilt:EBinarySegment = {value: newVal};
						if (newSize != null)
							rebuilt.size = newSize;
						if (seg.type != null)
							rebuilt.type = seg.type;
						if (seg.modifiers != null)
							rebuilt.modifiers = seg.modifiers;
						newSegments.push(rebuilt);
					}
					makeASTWithMeta(EBitstring(newSegments), expr.metadata, expr.pos);
				}
			case ESend(target, message):
				var pair = extractInlineSimpleMatchList([target, message], prelude);
				pair == null ? expr : makeASTWithMeta(ESend(pair[0], pair[1]), expr.metadata, expr.pos);
			case ERaise(exception, attributes):
				if (attributes != null) {
					if (isStaticModuleRef(exception)) {
						var cleanAttr = extractInlineSimpleMatches(attributes, prelude);
						cleanAttr == attributes ? expr : makeASTWithMeta(ERaise(exception, cleanAttr), expr.metadata, expr.pos);
					} else {
						var pair = extractInlineSimpleMatchList([exception, attributes], prelude);
						pair == null ? expr : makeASTWithMeta(ERaise(pair[0], pair[1]), expr.metadata, expr.pos);
					}
				} else if (isStaticModuleRef(exception)) {
					expr;
				} else {
					var cleanExc = extractInlineSimpleMatches(exception, prelude);
					cleanExc == exception ? expr : makeASTWithMeta(ERaise(cleanExc, null), expr.metadata, expr.pos);
				}
			case EThrow(value):
				var cleanVal = extractInlineSimpleMatches(value, prelude);
				cleanVal == value ? expr : makeASTWithMeta(EThrow(cleanVal), expr.metadata, expr.pos);
			default:
				expr;
		};
	}

	static function extractInlineSimpleMatchList(items:Array<ElixirAST>, prelude:Array<ElixirAST>):Null<Array<ElixirAST>> {
		if (items == null || items.length == 0)
			return null;
		var lastExtractIdx = -1;
		for (idx in 0...items.length) {
			if (containsInlineSimpleMatch(items[idx]))
				lastExtractIdx = idx;
		}
		if (lastExtractIdx == -1)
			return null;
		var out:Array<ElixirAST> = [];
		for (idx in 0...items.length) {
			var cur = extractInlineSimpleMatches(items[idx], prelude);
			if (idx < lastExtractIdx && !isPureLiteral(cur)) {
				var argTemp = freshCaptureName("arg");
				prelude.push(makeAST(EMatch(PVar(argTemp), cur)));
				cur = makeASTWithMeta(EVar(argTemp), cur.metadata, cur.pos);
			}
			out.push(cur);
		}
		return out;
	}

	static function containsInlineSimpleMatch(expr:ElixirAST):Bool {
		if (expr == null || expr.def == null)
			return false;
		return switch (expr.def) {
			case EParen(inner): containsInlineSimpleMatch(inner);
			case EBinary(Match, {def: EVar(name)}, _) if (isBindableName(name)): true;
			case EMatch(PVar(name), _) if (isBindableName(name)): true;
			case EBinary(op, left, _) if (isShortCircuitOp(op)): containsInlineSimpleMatch(left);
			case EBinary(_, left, right) | EPipe(left, right) | EAccess(left, right) | ECons(left, right) | ESend(left, right): containsInlineSimpleMatch(left) || containsInlineSimpleMatch(right);
			case EUnary(_, inner) | EField(inner, _) | EThrow(inner): containsInlineSimpleMatch(inner);
			case EIf(cond, _, _) | EUnless(cond, _, _) | ECase(cond, _): containsInlineSimpleMatch(cond);
			case ECall(target, _, args) if (immediateClosureBody(expr) == null):
				if (target != null && !isStaticModuleRef(target) && containsInlineSimpleMatch(target))
					return true;
				containsInlineSimpleMatchInList(args);
			case ERemoteCall(module, _, args):
				if (!isStaticModuleRef(module) && containsInlineSimpleMatch(module))
					return true;
				containsInlineSimpleMatchInList(args);
			case EList(elems) | ETuple(elems): containsInlineSimpleMatchInList(elems);
			case EKeywordList(pairs): containsInlineSimpleMatchInList([for (p in pairs) p.value]);
			case EMap(pairs):
				var hit = false;
				for (p in pairs) {
					if (containsInlineSimpleMatch(p.key) || containsInlineSimpleMatch(p.value)) {
						hit = true;
						break;
					}
				}
				hit;
			case EStruct(_, fields): containsInlineSimpleMatchInList([for (f in fields) f.value]);
			case EStructUpdate(base, fields): containsInlineSimpleMatch(base) || containsInlineSimpleMatchInList([for (f in fields) f.value]);
			case ERange(start, end, _, step): containsInlineSimpleMatch(start) || containsInlineSimpleMatch(end) || (step != null
					&& containsInlineSimpleMatch(step));
			case EInterpolatedString(parts):
				var hit = false;
				if (parts != null)
					for (part in parts)
						switch (part) {
							case Literal(_):
							case Expr(partExpr):
								if (containsInlineSimpleMatch(partExpr)) {
									hit = true;
									break;
								}
						}
				hit;
			case EBitstring(segments):
				var hit = false;
				for (seg in segments) {
					if (containsInlineSimpleMatch(seg.value) || (seg.size != null && containsInlineSimpleMatch(seg.size))) {
						hit = true;
						break;
					}
				}
				hit;
			case ERaise(exception, attributes): (!isStaticModuleRef(exception) && containsInlineSimpleMatch(exception)) || (attributes != null
					&& containsInlineSimpleMatch(attributes));
			default: false;
		};
	}

	static function containsInlineSimpleMatchInList(items:Array<ElixirAST>):Bool {
		if (items == null)
			return false;
		for (item in items) {
			if (containsInlineSimpleMatch(item))
				return true;
		}
		return false;
	}

	static function matchVarNameFromPattern(pattern:EPattern):Null<String> {
		return switch (pattern) {
			case PVar(name) if (isBindableName(name)): name;
			default: null;
		};
	}

	static function matchVarNameFromExpr(left:ElixirAST):Null<String> {
		if (left == null || left.def == null)
			return null;
		return switch (left.def) {
			case EVar(name) if (isBindableName(name)): name;
			default: null;
		};
	}

	static function isControlFlowOrDesugaredShortCircuitRhs(rhs:ElixirAST, bound:Map<String, Bool>, rhsLive:Map<String, Bool>):Bool {
		if (rhs == null || rhs.def == null)
			return false;
		return switch (rhs.def) {
			case EParen(inner): isControlFlowOrDesugaredShortCircuitRhs(inner, bound, rhsLive);
			case EBinary(op, _, right) if (isShortCircuitOp(op)): shouldDesugarShortCircuitRhs(right, bound, rhsLive);
			default: valueBranchBodies(rhs) != null;
		};
	}

	/**
	 * Collects a chain of simple subexpression assignments `t1 = t2 = ... = leaf`
	 * targeting already-bound locals (`bound.exists(name)`). Returns `null` when
	 * the outermost expression is not a simple match to a bound local.
	 */
	static function collectSimpleMatchChain(expr:ElixirAST, bound:Map<String, Bool>):Null<{targets:Array<String>, leaf:ElixirAST}> {
		var targets:Array<String> = [];
		var seen = new Map<String, Bool>();
		var cur = expr;
		while (cur != null && cur.def != null) {
			switch (cur.def) {
				case EParen(inner) if (targets.length > 0):
					cur = inner;
				case EBinary(Match, left, rhs):
					var name = matchVarNameFromExpr(left);
					if (name == null || !bound.exists(name))
						break;
					if (!seen.exists(name)) {
						seen.set(name, true);
						targets.push(name);
					}
					cur = rhs;
				case EMatch(pat, rhs):
					var name = matchVarNameFromPattern(pat);
					if (name == null || !bound.exists(name))
						break;
					if (!seen.exists(name)) {
						seen.set(name, true);
						targets.push(name);
					}
					cur = rhs;
				default:
					break;
			}
		}
		if (targets.length == 0 || cur == null || cur.def == null)
			return null;
		return {targets: targets, leaf: cur};
	}

	static function liveAfterWithoutNames(liveAfter:Map<String, Bool>, names:Array<String>):Map<String, Bool> {
		var result = clone(liveAfter);
		for (name in names)
			result.remove(name);
		return result;
	}

	static function collectLiveTargets(targets:Array<String>, liveAfter:Map<String, Bool>):Array<String> {
		var live:Array<String> = [];
		for (name in targets) {
			if (liveAfter.exists(name))
				live.push(name);
		}
		return live;
	}

	static function willLiftSimpleMatchChain(chain:{targets:Array<String>, leaf:ElixirAST}, bound:Map<String, Bool>, liveAfter:Map<String, Bool>):Bool {
		var leafLive = liveAfterWithoutNames(liveAfter, chain.targets);
		var leafIsCf = isControlFlowOrDesugaredShortCircuitRhs(chain.leaf, bound, leafLive);
		var leafWillLift = willLiftExpr(chain.leaf, bound, leafLive);
		if (collectLiveTargets(chain.targets, liveAfter).length > 0 && (leafIsCf || leafWillLift))
			return true;
		return leafWillLift;
	}

	/**
	 * Lifts a chained subexpression assignment `t1 = t2 = ... = <leaf>` when
	 * `<leaf>` is a value-position control flow (or lifts into `prelude`).
	 * Dead targets are dropped so Elixir does not warn on unused inline bindings;
	 * live targets are bound in `prelude` before returning the primary target.
	 */
	static function maybeLiftSubexprMatch(original:ElixirAST, bound:Map<String, Bool>, liveAfter:Map<String, Bool>, prelude:Array<ElixirAST>):Null<ElixirAST> {
		var chain = collectSimpleMatchChain(original, bound);
		if (chain == null)
			return null;
		var leafLive = liveAfterWithoutNames(liveAfter, chain.targets);
		var leafIsCf = isControlFlowOrDesugaredShortCircuitRhs(chain.leaf, bound, leafLive);
		var leafWillLift = willLiftExpr(chain.leaf, bound, leafLive);
		if (!leafIsCf && !leafWillLift)
			return null;

		var liveTargets = collectLiveTargets(chain.targets, liveAfter);
		if (liveTargets.length == 0) {
			return liftExpr(chain.leaf, bound, leafLive, prelude);
		}

		var primary = liveTargets[0];
		if (leafIsCf) {
			var preparedLeaf = liftMatchRhs(chain.leaf, bound, leafLive, prelude);
			var bodies = valueBranchBodies(preparedLeaf);
			var updates = bodies != null ? collectNeededUpdates(bodies, bound, leafLive) : [];
			if (updates.length > 0) {
				var scope = hoistScope(bodies, prelude);
				var newRhs = rewriteValueScopes(returnValueWithUpdates(preparedLeaf, updates, outerReads(updates), scope, null), bound);
				var pattern = PTuple([PVar(primary)].concat([for (name in updates) PVar(name)]));
				prelude.push(makeASTWithMeta(EMatch(pattern, newRhs), original.metadata, original.pos));
			} else {
				prelude.push(makeASTWithMeta(EMatch(PVar(primary), preparedLeaf), original.metadata, original.pos));
			}
		} else {
			var liftedLeaf = liftExpr(chain.leaf, bound, leafLive, prelude);
			prelude.push(makeASTWithMeta(EMatch(PVar(primary), liftedLeaf), original.metadata, original.pos));
		}

		for (idx in 1...liveTargets.length) {
			prelude.push(makeASTWithMeta(EMatch(PVar(liveTargets[idx]), makeAST(EVar(primary))), original.metadata, original.pos));
		}
		return makeASTWithMeta(EVar(primary), original.metadata, original.pos);
	}

	static function condHasControlFlowCondition(clauses:Array<ECondClause>, bound:Map<String, Bool>):Bool {
		if (clauses == null)
			return false;
		for (cl in clauses) {
			if (exprContainsControlFlow(cl.condition)
				&& (collectAssignedToBoundVars([cl.condition], bound).length > 0 || willLiftExpr(cl.condition, bound, bound)))
				return true;
		}
		return false;
	}

	static function exprContainsControlFlow(expr:ElixirAST):Bool {
		if (expr == null || expr.def == null)
			return false;
		var found = false;
		function walk(cur:ElixirAST):Void {
			if (found || cur == null || cur.def == null)
				return;
			switch (cur.def) {
				case EFn(_):
					return;
				case EIf(_, _, _) | EUnless(_, _, _) | ECase(_, _) | ECond(_) | ETry(_, _, _, null, null) | EBlock(_) | EDo(_):
					found = true;
				case EBinary(op, _, right) if (isShortCircuitOp(op) && containsInlineSimpleMatch(right)):
					found = true;
				case ECall(_, "", []) if (immediateClosureBody(cur) != null):
					found = true;
				default:
					ElixirASTTransformer.transformAST(cur, function(child:ElixirAST):ElixirAST {
						walk(child);
						return child;
					});
			}
		}
		walk(expr);
		return found;
	}

	static function isAlwaysTrueCondition(expr:ElixirAST):Bool {
		if (expr == null || expr.def == null)
			return false;
		return switch (expr.def) {
			case EParen(inner): isAlwaysTrueCondition(inner);
			case EBoolean(true): true;
			case EAtom(atom) if (Std.string(atom) == "true"): true;
			default: false;
		};
	}

	/**
	 * Converts an `ECond` whose clause condition contains a control flow into
	 * nested `EIf` expressions so each condition can lift its control flow in
	 * place without running later conditions eagerly or emitting invalid `->`.
	 */
	static function desugarCondToIf(clauses:Array<ECondClause>, original:ElixirAST):ElixirAST {
		if (clauses == null || clauses.length == 0)
			return original;
		var acc:ElixirAST = makeAST(ERaise(makeAST(EVar("CondClauseError")), null));
		var idx = clauses.length - 1;
		while (idx >= 0) {
			var cl = clauses[idx];
			if (idx == clauses.length - 1 && isAlwaysTrueCondition(cl.condition)) {
				acc = cl.body;
			} else {
				acc = makeASTWithMeta(EIf(cl.condition, cl.body, acc), original.metadata, original.pos);
			}
			idx--;
		}
		return acc;
	}

	/**
	 * Converts a short-circuit operator whose RHS updates an outer variable into
	 * an equivalent `if`/`case` control flow so updates are exported only along
	 * the branch where the RHS actually executes.
	 */
	static function desugarShortCircuit(op:EBinaryOp, left:ElixirAST, right:ElixirAST, original:ElixirAST):ElixirAST {
		return switch (op) {
			case And:
				makeASTWithMeta(EIf(left, right, makeAST(EBoolean(false))), original.metadata, original.pos);
			case Or:
				makeASTWithMeta(EIf(left, makeAST(EBoolean(true)), right), original.metadata, original.pos);
			case AndAlso:
				makeASTWithMeta(ECase(left, [
					{pattern: PLiteral(makeAST(EBoolean(false))), guard: null, body: makeAST(EBoolean(false))},
					{pattern: PLiteral(makeAST(ENil)), guard: null, body: makeAST(ENil)},
					{pattern: PWildcard, guard: null, body: right}
				]), original.metadata, original.pos);
			case OrElse:
				var keepName = freshCaptureName("or");
				makeASTWithMeta(ECase(left, [
					{pattern: PLiteral(makeAST(EBoolean(false))), guard: null, body: right},
					{pattern: PLiteral(makeAST(ENil)), guard: null, body: right},
					{pattern: PVar(keepName), guard: null, body: makeAST(EVar(keepName))}
				]), original.metadata, original.pos);
			default:
				makeASTWithMeta(EBinary(op, left, right), original.metadata, original.pos);
		};
	}

	static function isStaticModuleRef(expr:ElixirAST):Bool {
		if (expr == null || expr.def == null)
			return false;
		return switch (expr.def) {
			case EParen(inner): isStaticModuleRef(inner);
			case EAtom(_): true;
			case EVar(name) if (name != null && name.length > 0): var firstCode = name.charCodeAt(0); firstCode >= "A".code && firstCode <= "Z".code;
			default: false;
		};
	}

	static function isPureLiteral(expr:ElixirAST):Bool {
		if (expr == null || expr.def == null)
			return true;
		return switch (expr.def) {
			case EParen(inner): isPureLiteral(inner);
			case ENil | EAtom(_) | EInteger(_) | EFloat(_) | EBoolean(_) | ECharlist(_) | EStringLiteral(_): true;
			case EString(text): text == null || text.indexOf("#{") == -1;
			default: false;
		};
	}

	static function needsCaptureBeforeLaterLift(expr:ElixirAST, laterWrites:Map<String, Bool>):Bool {
		if (expr == null || expr.def == null || isPureLiteral(expr))
			return false;
		return switch (expr.def) {
			case EParen(inner): needsCaptureBeforeLaterLift(inner, laterWrites);
			case EVar(name): laterWrites.exists(name);
			default: true;
		};
	}

	static function liveAfterWithoutPattern(liveAfter:Map<String, Bool>, pattern:EPattern):Map<String, Bool> {
		var result = clone(liveAfter);
		var targets = new Map<String, Bool>();
		bindFromPattern(pattern, targets);
		for (name in targets.keys())
			result.remove(name);
		return result;
	}

	static function liveAfterWithoutMatchTarget(liveAfter:Map<String, Bool>, left:ElixirAST):Map<String, Bool> {
		if (left == null || left.def == null)
			return liveAfter;
		return switch (left.def) {
			case EVar(name) if (isBindableName(name)):
				var result = clone(liveAfter);
				result.remove(name);
				result;
			default:
				liveAfter;
		};
	}

	static function liveAfterWithExprs(liveAfter:Map<String, Bool>, bound:Map<String, Bool>, exprs:Array<ElixirAST>):Map<String, Bool> {
		var missing:Array<String> = [];
		for (name in bound.keys()) {
			if (!liveAfter.exists(name))
				missing.push(name);
		}
		if (missing.length == 0)
			return liveAfter;
		var result = liveAfter;
		for (name in missing) {
			var found = false;
			for (expr in exprs) {
				if (mayReadVar(expr, name)) {
					found = true;
					break;
				}
			}
			if (found) {
				if (result == liveAfter)
					result = clone(liveAfter);
				result.set(name, true);
			}
		}
		return result;
	}

	static function liveAfterWithCaseClauses(liveAfter:Map<String, Bool>, bound:Map<String, Bool>, clauses:Array<ECaseClause>):Map<String, Bool> {
		var missing:Array<String> = [];
		for (name in bound.keys()) {
			if (!liveAfter.exists(name))
				missing.push(name);
		}
		if (missing.length == 0)
			return liveAfter;
		var result = liveAfter;
		for (name in missing) {
			var found = false;
			for (cl in clauses) {
				if (patternReadsVar(cl.pattern, name)) {
					found = true;
					break;
				}
				var binders = patternNames(cl.pattern);
				if (!binders.exists(name) && (mayReadVar(cl.guard, name) || mayReadVar(cl.body, name))) {
					found = true;
					break;
				}
			}
			if (found) {
				if (result == liveAfter)
					result = clone(liveAfter);
				result.set(name, true);
			}
		}
		return result;
	}

	/** Conservative check for whether `node` may read `name` (respecting shadowing patterns). */
	static function mayReadVar(node:ElixirAST, name:String):Bool {
		if (node == null || node.def == null)
			return false;
		var found = false;
		function walk(cur:ElixirAST):Void {
			if (found || cur == null || cur.def == null)
				return;
			switch (cur.def) {
				case EVar(v):
					if (v == name)
						found = true;
				case EString(text) | ECharlist(text) if (text != null && text.indexOf("#{") != -1):
					if (interpolatedSegmentsMentionIdent(text, name))
						found = true;
				case ESigil(sigil, content, _):
					if (cur.metadata != null && cur.metadata.heexAST != null) {
						for (child in cur.metadata.heexAST)
							walk(child);
					}
					if (content != null) {
						if (sigil == "H") {
							if (containsIdentifier(content, name))
								found = true;
						} else if (content.indexOf("#{") != -1 && interpolatedSegmentsMentionIdent(content, name)) {
							found = true;
						}
					}
				case ERaw(code) if (code != null):
					if (containsIdentifier(code, name))
						found = true;
				case EMatch(pat, rhs):
					if (patternReadsVar(pat, name)) {
						found = true;
						return;
					}
					walk(rhs);
				case EBinary(Match, left, rhs):
					function walkPinnedReads(patExpr:ElixirAST):Void {
						if (found || patExpr == null || patExpr.def == null)
							return;
						switch (patExpr.def) {
							case EPin(inner):
								walk(inner);
							default:
								ElixirASTTransformer.transformAST(patExpr, function(child:ElixirAST):ElixirAST {
									walkPinnedReads(child);
									return child;
								});
						}
					}
					walkPinnedReads(left);
					walk(rhs);
				case EBlock(stmts) | EDo(stmts) if (stmts != null):
					for (stmt in stmts) {
						if (found)
							return;
						if (stmt == null || stmt.def == null)
							continue;
						switch (stmt.def) {
							case EMatch(PVar(binder), rhs) if (binder == name):
								walk(rhs);
								return;
							case EBinary(Match, {def: EVar(binder)}, rhs) if (binder == name):
								walk(rhs);
								return;
							default:
								walk(stmt);
						}
					}
				case ECase(subject, clauses):
					walk(subject);
					for (cl in clauses) {
						if (patternReadsVar(cl.pattern, name)) {
							found = true;
							return;
						}
						var binders = patternNames(cl.pattern);
						if (!binders.exists(name)) {
							walk(cl.guard);
							walk(cl.body);
						}
					}
				case ETry(body, rescue, catchClauses, afterBlock, elseBlock):
					walk(body);
					for (cl in rescue) {
						var binders = patternNames(cl.pattern, cl.varName);
						if (!binders.exists(name))
							walk(cl.body);
					}
					for (cl in catchClauses) {
						var binders = patternNames(cl.pattern);
						if (!binders.exists(name))
							walk(cl.body);
					}
					walk(afterBlock);
					walk(elseBlock);
				case EFn(clauses):
					for (cl in clauses) {
						var binders = collectBoundFromArgs(cl.args);
						if (!binders.exists(name)) {
							walk(cl.guard);
							walk(cl.body);
						}
					}
				default:
					ElixirASTTransformer.transformAST(cur, function(child:ElixirAST):ElixirAST {
						walk(child);
						return child;
					});
			}
		}
		walk(node);
		return found;
	}

	static function patternReadsVar(pattern:EPattern, name:String):Bool {
		if (pattern == null)
			return false;
		return switch (pattern) {
			case PPin(inner):
				patternBindsName(inner, name);
			case PAlias(_, inner):
				patternReadsVar(inner, name);
			case PTuple(items) | PList(items):
				var hit = false;
				for (item in items)
					if (patternReadsVar(item, name)) {
						hit = true;
						break;
					}
				hit;
			case PCons(h, t): patternReadsVar(h, name) || patternReadsVar(t, name);
			case PMap(fields):
				var hit = false;
				for (f in fields)
					if (patternReadsVar(f.value, name)) {
						hit = true;
						break;
					}
				hit;
			case PStruct(_, fields):
				var hit = false;
				for (f in fields)
					if (patternReadsVar(f.value, name)) {
						hit = true;
						break;
					}
				hit;
			case PBinary(segs):
				var hit = false;
				for (s in segs)
					if (patternReadsVar(s.pattern, name) || (s.size != null && mayReadVar(s.size, name))) {
						hit = true;
						break;
					}
				hit;
			default:
				false;
		};
	}

	static function patternBindsName(pattern:EPattern, name:String):Bool {
		if (pattern == null)
			return false;
		var names = new Map<String, Bool>();
		bindFromPattern(pattern, names);
		return names.exists(name);
	}

	/** Checks only `#{...}` interpolation segments inside an Elixir string/sigil for whole-identifier reads of `name`. */
	static function interpolatedSegmentsMentionIdent(text:String, name:String):Bool {
		var len = text.length;
		var cursor = 0;
		while (cursor + 1 < len) {
			var open = text.indexOf("#{", cursor);
			if (open < 0)
				return false;
			// Skip escaped `\#{`.
			var slashCount = 0;
			var back = open - 1;
			while (back >= 0 && text.charCodeAt(back) == "\\".code) {
				slashCount++;
				back--;
			}
			if (slashCount % 2 == 1) {
				cursor = open + 2;
				continue;
			}
			var scan = open + 2;
			var depth = 1;
			var quote = 0;
			while (scan < len && depth > 0) {
				var ch = text.charCodeAt(scan);
				if (quote != 0) {
					if (ch == "\\".code) {
						scan += 2;
						continue;
					}
					if (ch == quote)
						quote = 0;
				} else {
					if (ch == "\"".code || ch == "'".code) {
						quote = ch;
					} else if (ch == "{".code) {
						depth++;
					} else if (ch == "}".code) {
						depth--;
					}
				}
				scan++;
			}
			var segmentEnd = depth == 0 ? scan - 1 : len;
			if (containsIdentifier(text.substr(open + 2, segmentEnd - (open + 2)), name))
				return true;
			cursor = scan;
		}
		return false;
	}

	static function containsIdentifier(text:String, ident:String):Bool {
		if (text == null || ident == null || ident.length == 0)
			return false;
		var textLen = text.length;
		var identLen = ident.length;
		var start = 0;
		while (start <= textLen - identLen) {
			var idx = text.indexOf(ident, start);
			if (idx < 0)
				return false;
			var beforeOk = idx == 0 || !isIdentChar(text.charCodeAt(idx - 1));
			var afterIdx = idx + identLen;
			var afterOk = afterIdx >= textLen || !isIdentChar(text.charCodeAt(afterIdx));
			if (beforeOk && afterOk)
				return true;
			start = idx + 1;
		}
		return false;
	}

	static inline function isIdentChar(code:Int):Bool {
		return (code >= "a".code && code <= "z".code)
			|| (code >= "A".code && code <= "Z".code)
			|| (code >= "0".code && code <= "9".code)
			|| code == "_".code;
	}

	/**
	 * Returns the branch bodies of a value-position control flow, or null when
	 * `expr` is not one. Branch bodies are the places where a binding ends
	 * with the branch. A `case` returns itself, because its clause patterns
	 * decide which names a clause can update.
	 */
	static function valueBranchBodies(expr:ElixirAST):Null<Array<ElixirAST>> {
		if (expr == null || expr.def == null)
			return null;
		return switch (expr.def) {
			case EParen(inner): valueBranchBodies(inner);
			case EIf(_, thenB, elseB): [thenB, elseB];
			case EUnless(_, body, elseBranch): [body, elseBranch];
			case ECase(_, _): [expr];
			case ECond(clauses): [for (c in clauses) c.body];
			case ETry(_, _, _, null, null): [expr];
			case EBlock(stmts) | EDo(stmts) if (stmts != null && stmts.length > 0): [expr];
			default:
				var body = immediateClosureBody(expr);
				body != null ? [body] : null;
		}
	}

	/**
	 * Returns the body of `(fn -> body end).()`, or null for any other node.
	 *
	 * The closure takes no argument and runs once, in place. For this pass it
	 * is a branch, not a callback: a write inside it is a write of the
	 * enclosing function that the closure scope would otherwise hide.
	 */
	static function immediateClosureBody(expr:ElixirAST):Null<ElixirAST> {
		if (expr == null || expr.def == null)
			return null;
		return switch (expr.def) {
			case ECall(target, "", []) if (target != null && target.def != null):
				switch (target.def) {
					case EFn([{args: [], guard: null, body: body}]): body;
					case EParen({def: EFn([{args: [], guard: null, body: body}])}): body;
					default: null;
				}
			default: null;
		}
	}

	/** Rebuilds `(fn -> ... end).()` around a new body; keeps the wrappers of `expr`. */
	static function withImmediateClosureBody(expr:ElixirAST, body:ElixirAST):ElixirAST {
		return switch (expr.def) {
			case ECall(target, name, args):
				var closure = switch (target.def) {
					case EParen(inner):
						makeASTWithMeta(EParen(makeASTWithMeta(EFn([{args: [], guard: null, body: body}]), inner.metadata, inner.pos)), target.metadata,
							target.pos);
					default:
						makeASTWithMeta(EFn([{args: [], guard: null, body: body}]), target.metadata, target.pos);
				};
				makeASTWithMeta(ECall(closure, name, args), expr.metadata, expr.pos);
			default: expr;
		}
	}

	/**
	 * Runs the scope rewrite on a control flow that `returnValueWithUpdates`
	 * built. `rewriteInScope` does not enter a closure, so the body of an
	 * immediate closure is rewritten here with the bindings of the enclosing
	 * scope, which it can read.
	 */
	static function rewriteValueScopes(expr:ElixirAST, bound:Map<String, Bool>):ElixirAST {
		return switch (expr.def) {
			case EParen(inner):
				makeASTWithMeta(EParen(rewriteValueScopes(inner, bound)), expr.metadata, expr.pos);
			default:
				var body = immediateClosureBody(expr);
				body != null ? withImmediateClosureBody(expr, rewriteInScope(body, clone(bound), true)) : rewriteInScope(expr, clone(bound), true);
		}
	}

	/**
	 * Rebuilds a value-position control flow so that every branch returns
	 * `{value, update1, update2, ...}`. `expr` must satisfy `valueBranchBodies`.
	 */
	static function returnValueWithUpdates(expr:ElixirAST, updates:Array<String>, reads:OuterReads, scope:HoistScope,
			binders:Null<Map<String, Bool>>):ElixirAST {
		inline function branch(body:ElixirAST):ElixirAST
			return ensureValueReturns(body, updates, reads, scope, binders);
		return switch (expr.def) {
			case EParen(inner):
				makeASTWithMeta(EParen(returnValueWithUpdates(inner, updates, reads, scope, binders)), expr.metadata, expr.pos);
			case EIf(cond, thenB, elseB):
				makeASTWithMeta(EIf(cond, branch(thenB), branch(elseB)), expr.metadata, expr.pos);
			case EUnless(cond, body, elseBranch):
				makeASTWithMeta(EUnless(cond, branch(body), branch(elseBranch)), expr.metadata, expr.pos);
			case ECase(subject, clauses):
				makeASTWithMeta(ECase(subject, [
					for (c in clauses) {
						var clauseBinders = patternNames(c.pattern, null, binders);
						{
							pattern: c.pattern,
							guard: c.guard,
							body: ensureValueReturns(c.body, updates, readsBehindBinders(clauseBinders, reads, scope), scope, clauseBinders)
						};
					}
				]), expr.metadata, expr.pos);
			case ECond(clauses):
				makeASTWithMeta(ECond([for (c in clauses) {condition: c.condition, body: branch(c.body)}]), expr.metadata, expr.pos);
			case ETry(body, rescue, catchClauses, null, null):
				var newRescue:Array<ERescueClause> = [];
				for (cl in rescue) {
					var clauseBinders = patternNames(cl.pattern, cl.varName, binders);
					var rewritten:ERescueClause = {
						pattern: cl.pattern,
						body: ensureValueReturns(cl.body, updates, readsBehindBinders(clauseBinders, reads, scope), scope, clauseBinders)
					};
					if (cl.varName != null)
						rewritten.varName = cl.varName;
					newRescue.push(rewritten);
				}
				var newCatch:Array<ECatchClause> = [];
				for (cl in catchClauses) {
					var clauseBinders = patternNames(cl.pattern, null, binders);
					newCatch.push({
						kind: cl.kind,
						pattern: cl.pattern,
						body: ensureValueReturns(cl.body, updates, readsBehindBinders(clauseBinders, reads, scope), scope, clauseBinders)
					});
				}
				makeASTWithMeta(ETry(branch(body), newRescue, newCatch, null, null), expr.metadata, expr.pos);
			case EBlock(_) | EDo(_):
				// A block of statements is its own single branch.
				branch(expr);
			default:
				withImmediateClosureBody(expr, branch(immediateClosureBody(expr)));
		}
	}

	/**
	 * Returns a branch body that ends with `{value, update1, update2, ...}`.
	 *
	 * The branch value is the last expression of the body; an empty or absent
	 * body has the value `nil`, as in Elixir.
	 * - A control flow in that last position gets the tuple in each of its own
	 *   branches, so `a ? x : (b ? y : z)` needs no temporary.
	 * - A body that ends with `raise` or `throw` has no value and stays as it
	 *   is. `{raise Module, [value: x], out}` is also not valid Elixir.
	 * - Tuple elements cannot see each other's bindings. A value that itself
	 *   binds an update is therefore bound first: `v = 2` stays a statement
	 *   and the tuple reads `v`; any other such value goes through
	 *   `reflaxe_branch_value`. That temporary is read by the next expression
	 *   only, so nested branches can reuse the name.
	 */
	static function ensureValueReturns(body:ElixirAST, updates:Array<String>, reads:OuterReads, scope:HoistScope, binders:Null<Map<String, Bool>>):ElixirAST {
		var stmts:Array<ElixirAST> = [];
		var isDo = false;
		if (body != null && body.def != null) {
			switch (body.def) {
				case EBlock(inner):
					stmts = inner == null ? [] : inner.copy();
				case EDo(inner):
					stmts = inner == null ? [] : inner.copy();
					isDo = true;
				default:
					stmts = [body];
			}
		}

		var value:ElixirAST = stmts.length > 0 ? stmts.pop() : makeAST(ENil);
		if (neverReturns(value))
			return body;
		var here = readsAfterStatements(stmts, reads, scope, binders);
		stmts = here.stmts;
		if (valueBranchBodies(value) != null) {
			// A `case` in last position may bind a name that this branch must
			// return. Its captures run here, just before it.
			var inner:HoistScope = {localIds: scope.localIds, prelude: [], captured: new Map<String, String>()};
			var nested = returnValueWithUpdates(value, updates, here.reads, inner, binders);
			for (capture in inner.prelude)
				stmts.push(capture);
			stmts.push(nested);
		} else {
			var valueRead:ElixirAST = switch (value.def) {
				case EMatch(PVar(name), _) | EBinary(Match, {def: EVar(name)}, _) if (isBindableName(name)):
					here = readsAfterStatements([value], here.reads, scope, binders);
					for (stmt in here.stmts)
						stmts.push(stmt);
					makeAST(EVar(name));
				case _ if (bindsAny(value, updates)):
					stmts.push(makeAST(EMatch(PVar(BRANCH_VALUE_NAME), value)));
					makeAST(EVar(BRANCH_VALUE_NAME));
				default:
					value;
			};
			stmts.push(makeAST(ETuple([valueRead].concat([for (name in updates) makeAST(EVar(here.reads.get(name)))]))));
		}

		if (body == null || body.def == null)
			return makeAST(EBlock(stmts));
		return makeASTWithMeta(isDo ? EDo(stmts) : EBlock(stmts), body.metadata, body.pos);
	}

	/** True when `expr` leaves the branch by `raise` or `throw`, so it has no value to pair with updates. */
	static function neverReturns(expr:ElixirAST):Bool {
		return switch (expr.def) {
			case EParen(inner) if (inner != null && inner.def != null): neverReturns(inner);
			case ERaise(_, _) | EThrow(_): true;
			case ECall(null, "throw" | "raise" | "reraise" | "exit", _): true;
			default: false;
		}
	}

	/** Temporary that holds a branch value while the branch builds its result tuple. */
	static inline var BRANCH_VALUE_NAME = "reflaxe_branch_value";

	/** True when `node` binds one of `names` outside an inner closure. */
	static function bindsAny(node:ElixirAST, names:Array<String>):Bool {
		var wanted = new Map<String, Bool>();
		for (name in names)
			wanted.set(name, true);
		return collectAssignedToBoundVars([node], wanted).length > 0;
	}

	static inline function isDiscardVar(lhs:ElixirAST):Bool {
		if (lhs == null || lhs.def == null)
			return false;
		return switch (lhs.def) {
			case EVar("_"): true;
			default: false;
		}
	}

	static function isControlFlowExpr(e:ElixirAST):Bool {
		if (e == null || e.def == null)
			return false;
		var cur = e;
		while (true) {
			switch (cur.def) {
				case EParen(inner):
					cur = inner;
					continue;
				default:
					break;
			}
		}
		return switch (cur.def) {
			case EIf(_, _, _) | EUnless(_, _, _) | ECase(_, _) | ECond(_) | ETry(_, _, _, null, null): true;
			default: false;
		}
	}

	static function makeHoistMatch(updates:Array<String>, rhs:ElixirAST, originalStmt:ElixirAST):ElixirAST {
		if (updates.length == 1) {
			return makeASTWithMeta(EMatch(PVar(updates[0]), rhs), originalStmt.metadata, originalStmt.pos);
		}
		var pat = PTuple([for (n in updates) PVar(n)]);
		return makeASTWithMeta(EMatch(pat, rhs), originalStmt.metadata, originalStmt.pos);
	}

	/**
	 * Returns a branch body that ends with the outer value of each update: one
	 * variable, or a tuple of them. An absent body is just that result.
	 */
	static function ensureReturns(body:ElixirAST, updates:Array<String>, reads:OuterReads, scope:HoistScope, binders:Null<Map<String, Bool>>):ElixirAST {
		if (body == null || body.def == null)
			return makeReturnExpr([for (name in updates) reads.get(name)]);

		var isDo = false;
		var stmts:Array<ElixirAST> = switch (body.def) {
			case EBlock(inner): inner == null ? [] : inner;
			case EDo(inner):
				isDo = true;
				inner == null ? [] : inner;
			default: [body];
		};
		var here = readsAfterStatements(stmts, reads, scope, binders);
		here.stmts.push(makeReturnExpr([for (name in updates) here.reads.get(name)]));
		return makeASTWithMeta(isDo ? EDo(here.stmts) : EBlock(here.stmts), body.metadata, body.pos);
	}

	// -------------------- Outer values behind a shadow --------------------

	/** Starts one hoist: finds the locals that `bodies` declare; captures go to `prelude`. */
	static function hoistScope(bodies:Array<ElixirAST>, prelude:Array<ElixirAST>):HoistScope {
		var localIds = new Map<Int, Bool>();
		for (body in bodies)
			if (body != null)
				collectDeclaredLocals(body, localIds);
		return {localIds: localIds, prelude: prelude, captured: new Map<String, String>()};
	}

	/** At the start of a branch, each updated variable holds its own outer value. */
	static function outerReads(updates:Array<String>):OuterReads {
		var reads = new Map<String, String>();
		for (name in updates)
			reads.set(name, name);
		return reads;
	}

	/** Appends `temporary = name` to `into` and returns the new temporary. */
	static function captureOuter(name:String, into:Array<ElixirAST>):String {
		var temporary = freshCaptureName(name);
		into.push(makeAST(EMatch(PVar(temporary), makeAST(EVar(name)))));
		return temporary;
	}

	/** Starts the rewrite of one function or closure; its names are collected only if a capture needs them. */
	static function enterScope(root:ElixirAST):Void {
		scopeRoot = root;
		scopeNames = null;
		scopeTexts = null;
	}

	/**
	 * Returns a capture name, `reflaxe_outer_<name>_<n>`, that the function
	 * being rewritten does not use.
	 *
	 * A program may have a variable with exactly such a name. Binding the
	 * capture would overwrite it. The search covers every variable node and
	 * every pattern of the function, closures included. A variable can also
	 * appear only inside the text of an interpolated string or of raw Elixir
	 * code; a candidate that occurs anywhere in such a text is skipped.
	 */
	static function freshCaptureName(name:String):String {
		if (scopeNames == null) {
			var names = new Map<String, Bool>();
			var texts:Array<String> = [];
			if (scopeRoot != null)
				collectScopeNames(scopeRoot, names, texts);
			scopeNames = names;
			scopeTexts = texts;
		}
		while (true) {
			var candidate = 'reflaxe_outer_${name}_${++captureCounter}';
			var taken = scopeNames.exists(candidate);
			if (!taken) {
				for (text in scopeTexts) {
					if (text.indexOf(candidate) != -1) {
						taken = true;
						break;
					}
				}
			}
			if (!taken) {
				scopeNames.set(candidate, true);
				return candidate;
			}
		}
	}

	/** Collects the variable names and the text fragments of `root`, at any depth. */
	static function collectScopeNames(root:ElixirAST, names:Map<String, Bool>, texts:Array<String>):Void {
		ElixirASTTransformer.transformNode(root, function(node:ElixirAST):ElixirAST {
			if (node == null || node.def == null)
				return node;
			switch (node.def) {
				case EVar(name):
					names.set(name, true);
				case EString(text) | ERaw(text):
					if (text != null)
						texts.push(text);
				case EMatch(pattern, _):
					bindFromPattern(pattern, names);
				case ECase(_, clauses):
					for (clause in clauses)
						bindFromPattern(clause.pattern, names);
				case EDef(_, args, _, _) | EDefp(_, args, _, _):
					for (arg in args)
						bindFromPattern(arg, names);
				case EFn(clauses):
					for (clause in clauses)
						for (arg in clause.args)
							bindFromPattern(arg, names);
				default:
			}
			return node;
		});
	}

	/**
	 * Returns the names that a clause binds for its whole body: those of its
	 * `pattern`, the rescue variable `extraName`, and the binders of the
	 * clauses around it (`enclosing`).
	 */
	static function patternNames(pattern:EPattern, ?extraName:String, ?enclosing:Map<String, Bool>):Map<String, Bool> {
		var names = enclosing != null ? clone(enclosing) : new Map<String, Bool>();
		bindFromPattern(pattern, names);
		if (extraName != null && isBindableName(extraName))
			names.set(extraName, true);
		return names;
	}

	/**
	 * Returns where a clause reads the outer values, given the names its
	 * pattern binds.
	 *
	 * WHY
	 * - A hoisted clause ends with the value of each updated variable. A clause
	 *   whose pattern binds that name would return the pattern value instead:
	 *     var value = 100;
	 *     switch r { case Ok(value): ...; case Error(_): value = value + 1; }
	 *   The `Ok` clause must give back 100, not its payload.
	 *
	 * HOW
	 * - The outer value is captured once, before the control flow
	 *   (`reflaxe_outer_value_1 = value`), and the clause returns the capture.
	 */
	static function readsBehindBinders(binders:Map<String, Bool>, reads:OuterReads, scope:HoistScope):OuterReads {
		var result = reads;
		for (name => read in reads) {
			if (read != name || !binders.exists(name))
				continue;
			if (!scope.captured.exists(name))
				scope.captured.set(name, captureOuter(name, scope.prelude));
			if (result == reads)
				result = reads.copy();
			result.set(name, scope.captured.get(name));
		}
		return result;
	}

	/**
	 * Follows the statements of a branch and returns where the outer value of
	 * each update is at the end, with the statements to use.
	 *
	 * WHY
	 * - A `var` in a branch may reuse the name of an updated outer variable:
	 *     var v = 1;
	 *     if (c) { var v = id(5); r = v + 1; } else { v = 2; }
	 *   Both are `v` in Elixir. After `v = id(5)` the name holds the local, so
	 *   returning `v` from that branch would overwrite the outer variable.
	 *
	 * HOW
	 * - Just before such a `var`, the branch captures the outer value
	 *   (`reflaxe_outer_v_1 = v`) and returns the capture. Earlier writes of
	 *   the same branch to the outer variable are in it.
	 * - If a later statement assigns the outer variable again, the name holds
	 *   the outer value again and the branch returns the name. That needs the
	 *   Haxe identity of the write (`sourceLocal`). A name that the clause
	 *   pattern binds (`binders`) never goes back.
	 * - A plain block that is itself a statement, such as the body of an
	 *   unrolled loop or the body of a `case` arm behind its binder aliases,
	 *   prints inline and shares the scope of the branch. A `var` inside it
	 *   keeps the name after the block ends, so such blocks are followed too.
	 *   The capture still goes just before the `var`; the block that holds it
	 *   is merged into the statement list around it (see `followStatements`).
	 * - A `var` inside a nested control flow or closure ends with that Elixir
	 *   scope and is not followed here; a nested hoist handles it.
	 */
	static function readsAfterStatements(stmts:Array<ElixirAST>, reads:OuterReads, scope:HoistScope,
			binders:Null<Map<String, Bool>>):{stmts:Array<ElixirAST>, reads:OuterReads} {
		var current = reads.copy();
		return {stmts: followStatements(stmts, current, scope, binders), reads: current};
	}

	/** Does the work of `readsAfterStatements`; updates `current` in place and returns the statements to use. */
	static function followStatements(stmts:Array<ElixirAST>, current:OuterReads, scope:HoistScope, binders:Null<Map<String, Bool>>):Array<ElixirAST> {
		var out:Array<ElixirAST> = [];
		for (stmt in stmts) {
			if (stmt != null && stmt.def != null) {
				switch (stmt.def) {
					case EBlock(inner) | EDo(inner) if (inner != null):
						var capturesBefore = captureCounter;
						var followed = followStatements(inner, current, scope, binders);
						if (captureCounter == capturesBefore) {
							out.push(stmt);
						} else {
							// The block got a capture that the end of the branch reads.
							// Later cleanup passes look for the reads of a binding in
							// its own statement list, and would drop the capture as
							// unused. The block prints inline anyway, so its statements
							// move into this list.
							for (inlined in followed)
								out.push(inlined);
						}
						continue;
					default:
				}
			}
			var binder = stmt != null && stmt.def != null ? sourceBinderName(stmt) : null;
			var source = binder != null && current.exists(binder) ? sourceLocal(stmt) : null;
			if (source != null) {
				if (source.declares) {
					if (current.get(binder) == binder)
						current.set(binder, captureOuter(binder, out));
				} else if (!scope.localIds.exists(source.id) && (binders == null || !binders.exists(binder))) {
					current.set(binder, binder);
				}
			}
			out.push(stmt);
		}
		return out;
	}

	static function makeReturnExpr(names:Array<String>):ElixirAST {
		if (names.length == 1)
			return makeAST(EVar(names[0]));
		return makeAST(ETuple([for (n in names) makeAST(EVar(n))]));
	}

	static function collectAssignedToBoundVars(bodies:Array<ElixirAST>, bound:Map<String, Bool>):Array<String> {
		var found = new Map<String, Bool>();
		var ids = new Map<Int, Bool>();
		for (b in bodies)
			if (b != null)
				collectDeclaredLocals(b, ids);
		for (b in bodies)
			if (b != null)
				collectAssignedVars(b, bound, found, {ids: ids, names: new Map<String, Bool>()});

		var out = [];
		for (k in found.keys())
			out.push(k);
		out.sort(Reflect.compare);
		return out;
	}

	static function collectAssignedVars(node:ElixirAST, bound:Map<String, Bool>, out:Map<String, Bool>, locals:BranchLocals):Void {
		if (node == null || node.def == null)
			return;

		switch (node.def) {
			// Stop at inner closures; they are separate scopes.
			case EFn(_):
				return;

			// A closure that runs in place is a branch of this scope.
			case ECall(_, "", []) if (immediateClosureBody(node) != null):
				collectAssignedVars(immediateClosureBody(node), bound, out, locals);

			// A `var` takes its name over for the statements that follow it,
			// here and in nested blocks, but not in a sibling branch.
			case EBlock(stmts) | EDo(stmts):
				var scope = locals;
				if (stmts != null) {
					for (stmt in stmts) {
						collectAssignedVars(stmt, bound, out, scope);
						var declared = declaredName(stmt);
						if (declared != null && !scope.names.exists(declared)) {
							var names = clone(scope.names);
							names.set(declared, true);
							scope = {ids: scope.ids, names: names};
						}
					}
				}

			case ECase(expr, clauses):
				collectAssignedVars(expr, bound, out, locals);
				for (cl in clauses)
					collectAssignedVars(cl.body, withoutPatternBindings(bound, cl.pattern), out, locals);

			case ETry(body, rescue, catchClauses, _, elseBlock):
				collectAssignedVars(body, bound, out, locals);
				for (cl in rescue) {
					var handlerBound = withoutPatternBindings(bound, cl.pattern);
					if (cl.varName != null)
						handlerBound.remove(cl.varName);
					collectAssignedVars(cl.body, handlerBound, out, locals);
				}
				for (cl in catchClauses)
					collectAssignedVars(cl.body, withoutPatternBindings(bound, cl.pattern), out, locals);
				if (elseBlock != null)
					collectAssignedVars(elseBlock, bound, out, locals);

			case EMatch(pat, rhs):
				var assigned = new Map<String, Bool>();
				bindFromPattern(pat, assigned);
				var binder = sourceBinderName(node);
				for (name in assigned.keys()) {
					if (bound.exists(name) && writesOuterVariable(name, name == binder ? sourceLocal(node) : null, locals))
						out.set(name, true);
				}
				collectAssignedVars(rhs, bound, out, locals);

			case EBinary(Match, left, rhs):
				switch (left.def) {
					case EVar(name) if (isBindableName(name)
						&& bound.exists(name)
						&& writesOuterVariable(name, sourceLocal(node), locals)):
						out.set(name, true);
					default:
				}
				collectAssignedVars(rhs, bound, out, locals);

			default:
				reflaxe.elixir.ast.ElixirASTTransformer.transformAST(node, function(n:ElixirAST):ElixirAST {
					collectAssignedVars(n, bound, out, locals);
					return n;
				});
		}
	}

	// -------------------- Branch-local variables --------------------

	/**
	 * Decides whether a branch write to `name` targets the variable that was
	 * bound before the control flow.
	 *
	 * WHY
	 * - Haxe lets a branch declare a local with the name of an outer variable:
	 *     var v = 1;
	 *     var r = if (c) { var v = id(5); v + 1; } else 0;   // outer v stays 1
	 *   Both become `v` in Elixir, where the branch scope keeps them apart.
	 *   Hoisting the inner `v` would overwrite the outer one.
	 *
	 * HOW
	 * - When the write still knows its Haxe variable (`source`), compare
	 *   identities: a declaration is never an outer write, and an assignment
	 *   is one unless it targets a local that the same branch declares.
	 * - A write without that knowledge was built by the compiler, for example
	 *   a loop result match or the rebind of `items.push(v)`. It writes
	 *   whatever its name means at that point: the local if a `var` of that
	 *   name came earlier in an enclosing statement list (`locals.names`),
	 *   the outer variable otherwise. A `var` in a sibling branch, or later
	 *   in the same branch, does not change that.
	 */
	static function writesOuterVariable(name:String, source:Null<SourceLocal>, locals:BranchLocals):Bool {
		if (source != null)
			return !source.declares && !locals.ids.exists(source.id);
		return !locals.names.exists(name);
	}

	/** Records the ids of the Haxe locals that `node` declares outside an inner closure. */
	static function collectDeclaredLocals(node:ElixirAST, ids:Map<Int, Bool>):Void {
		if (node == null || node.def == null)
			return;
		switch (node.def) {
			case EFn(_):
				return;
			case ECall(_, "", []) if (immediateClosureBody(node) != null):
				collectDeclaredLocals(immediateClosureBody(node), ids);
				return;
			case EMatch(_, _) | EBinary(Match, _, _):
				var source = sourceLocal(node);
				if (source != null && source.declares && sourceBinderName(node) != null)
					ids.set(source.id, true);
			default:
		}
		reflaxe.elixir.ast.ElixirASTTransformer.transformAST(node, function(n:ElixirAST):ElixirAST {
			collectDeclaredLocals(n, ids);
			return n;
		});
	}

	/** Returns the Elixir name that `stmt` declares as a Haxe `var`, or null. */
	static function declaredName(stmt:ElixirAST):Null<String> {
		if (stmt == null || stmt.def == null)
			return null;
		return switch (stmt.def) {
			case EMatch(_, _) | EBinary(Match, _, _): var source = sourceLocal(stmt); source != null && source.declares ? sourceBinderName(stmt) : null;
			default: null;
		}
	}

	/**
	 * Returns the Haxe local that a match writes, read from the typed
	 * expression the builder kept on the node, or null when the node has no
	 * such source (the compiler built it) or writes something else.
	 */
	static function sourceLocal(node:ElixirAST):Null<SourceLocal> {
		if (node.metadata == null || node.metadata.sourceExpr == null)
			return null;
		return switch (node.metadata.sourceExpr.expr) {
			case TVar(v, _): {declares: true, id: v.id};
			case TBinop(OpAssign, lhs, _) | TBinop(OpAssignOp(_), lhs, _) | TUnop(OpIncrement | OpDecrement, _, lhs):
				var target = lhs;
				while (true) {
					switch (target.expr) {
						case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
							target = inner;
							continue;
						default:
					}
					break;
				}
				switch (target.expr) {
					case TLocal(v): {declares: false, id: v.id};
					default: null;
				}
			default: null;
		}
	}

	/**
	 * Returns the Elixir name that the source of a match refers to. For
	 * `name = value` that is `name`. For `{name, update, ...} = value`, the
	 * form `maybeHoistControlFlowValue` builds, it is the first element.
	 */
	static function sourceBinderName(node:ElixirAST):Null<String> {
		return switch (node.def) {
			case EMatch(PVar(name), _) | EBinary(Match, {def: EVar(name)}, _): name;
			case EMatch(PTuple(items), _) if (items.length > 1):
				switch (items[0]) {
					case PVar(name): name;
					default: null;
				}
			default: null;
		}
	}

	// -------------------- Bound tracking --------------------

	/** Handler and case binders shadow outer names; their writes are not outer updates. */
	static function withoutPatternBindings(bound:Map<String, Bool>, pattern:EPattern):Map<String, Bool> {
		var local = clone(bound);
		var introduced = new Map<String, Bool>();
		bindFromPattern(pattern, introduced);
		for (name in introduced.keys())
			local.remove(name);
		return local;
	}

	static function bindFromStatement(stmt:ElixirAST, bound:Map<String, Bool>):Void {
		if (stmt == null || stmt.def == null)
			return;
		switch (stmt.def) {
			case EMatch(pat, _):
				bindFromPattern(pat, bound);
			case EBinary(Match, left, _):
				switch (left.def) {
					case EVar(name): if (isBindableName(name)) bound.set(name, true);
					default:
				}
			default:
		}
	}

	static function collectBoundFromArgs(args:Array<EPattern>):Map<String, Bool> {
		var m = new Map<String, Bool>();
		if (args == null)
			return m;
		for (a in args)
			bindFromPattern(a, m);
		return m;
	}

	static function bindFromPattern(p:EPattern, out:Map<String, Bool>):Void {
		if (p == null)
			return;
		switch (p) {
			case PVar(name):
				if (isBindableName(name))
					out.set(name, true);
			case PAlias(aliasName, pat):
				if (isBindableName(aliasName))
					out.set(aliasName, true);
				bindFromPattern(pat, out);
			case PTuple(items) | PList(items):
				for (i in items)
					bindFromPattern(i, out);
			case PCons(h, t):
				bindFromPattern(h, out);
				bindFromPattern(t, out);
			case PMap(fields):
				for (f in fields)
					bindFromPattern(f.value, out);
			case PStruct(_, structFields):
				for (f in structFields)
					bindFromPattern(f.value, out);
			case PBinary(segs):
				for (s in segs)
					bindFromPattern(s.pattern, out);
			case PPin(_):
				// A pin matches a prior value; it cannot introduce or update a binding.
			default:
		}
	}

	static inline function isBindableName(name:String):Bool {
		return name != null && name.length > 0 && name != "_";
	}

	static function clone(m:Map<String, Bool>):Map<String, Bool> {
		var out = new Map<String, Bool>();
		if (m != null)
			for (k in m.keys())
				out.set(k, true);
		return out;
	}
}
#end
