package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EBinaryOp;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.ElixirAST.ReceiverResultShape;
import reflaxe.elixir.ast.ElixirAST.ReceiverValueProjection;
import reflaxe.elixir.ast.ElixirAST.ReceiverWriteback;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirPatternChildren;

private enum ExpressionUse {
	Value;
	Discarded;
	AssignmentRhs;
}

private typedef ExprPlan = {
	prelude:Array<ElixirAST>,
	value:ElixirAST
};

/**
 * ReceiverEffectLoweringTransforms
 *
 * WHAT
 * - Legalizes persistent receiver updates before ordinary AST cleanup/IIFE passes.
 *
 * WHY
 * - Haxe mutation against a map-like receiver has two distinct semantics on Elixir:
 *   the operation produces an updated persistent value, and statement position may
 *   need to rebind the original receiver in the caller scope. Encoding that as an
 *   ordinary block lets later IIFE repair isolate the rebind and lose mutation.
 *
 * HOW
 * - Builders emit `EReceiverEffect` while they still know the receiver l-value.
 * - This pass composes strict expression contexts left-to-right and materializes
 *   receiver rebind preludes in the nearest statement scope.
 *
 * EXAMPLE
 * - Haxe: `(map["foo"] = 1) == 1`
 * - Legalized: `map = ReflectSet(...); 1 == 1` after the inlined setter's final
 *   scalar expression remains the comparison operand.
 */
class ReceiverEffectLoweringTransforms {
	static var tempCounter:Int = 0;

	public static function pass(ast:ElixirAST):ElixirAST {
		tempCounter = 0;
		return lowerStatementScope(ast, Value, new Map<String, Bool>());
	}

	public static function contextualPass(ast:ElixirAST, context:reflaxe.elixir.CompilationContext):ElixirAST {
		return pass(ast);
	}

	static function lowerStatementScope(node:ElixirAST, use:ExpressionUse, bound:Map<String, Bool>):ElixirAST {
		if (node == null)
			return node;
		var effectiveUse = isFromReturnNode(node) ? Value : use;

		return switch (node.def) {
			case EModule(name, attributes, body):
				makeASTWithMeta(EModule(name, attributes, body.map(function(statement) return lowerStatementScope(statement, Discarded, bound))),
					node.metadata, node.pos);
			case EDefmodule(name, doBlock):
				makeASTWithMeta(EDefmodule(name, lowerStatementScope(doBlock, Value, bound)), node.metadata, node.pos);
			case EDef(name, args, guards, body):
				var fnBound = collectPatternVarNames(args);
				makeASTWithMeta(EDef(name, args, guards != null ? lowerExpression(guards, Value, new Map<String, Bool>()).value : null,
					lowerStatementScope(body, Value, fnBound)),
					node.metadata, node.pos);
			case EDefp(name, args, guards, body):
				var fnBound = collectPatternVarNames(args);
				makeASTWithMeta(EDefp(name, args, guards != null ? lowerExpression(guards, Value, new Map<String, Bool>()).value : null,
					lowerStatementScope(body, Value, fnBound)),
					node.metadata, node.pos);
			case EDefmacro(name, args, guards, body):
				var fnBound = collectPatternVarNames(args);
				makeASTWithMeta(EDefmacro(name, args, guards != null ? lowerExpression(guards, Value, new Map<String, Bool>()).value : null,
					lowerStatementScope(body, Value, fnBound)),
					node.metadata, node.pos);
			case EDefmacrop(name, args, guards, body):
				var fnBound = collectPatternVarNames(args);
				makeASTWithMeta(EDefmacrop(name, args, guards != null ? lowerExpression(guards, Value, new Map<String, Bool>()).value : null,
					lowerStatementScope(body, Value, fnBound)),
					node.metadata, node.pos);
			case EBlock(statements):
				makeASTWithMeta(EBlock(lowerStatementList(statements, effectiveUse, bound)), node.metadata, node.pos);
			case EDo(statements):
				makeASTWithMeta(EDo(lowerStatementList(statements, effectiveUse, bound)), node.metadata, node.pos);
			case EFn(clauses):
				makeASTWithMeta(EFn(clauses.map(function(clause) {
					var clauseBound = cloneBound(bound);
					addPatternVarNames(clause.args, clauseBound);
					return {
						args: clause.args,
						guard: clause.guard != null ? lowerExpression(clause.guard, Value, new Map<String, Bool>()).value : null,
						body: lowerStatementScope(clause.body, Value, clauseBound)
					};
				})), node.metadata, node.pos);
			case ECase(expr, clauses):
				var exprPlan = lowerExpression(expr, Value, bound);
				var afterExprBound = boundAfter(bound, exprPlan.prelude, exprPlan.value);
				var branchUse = branchBodyUse(effectiveUse);
				var rebuilt = makeASTWithMeta(ECase(exprPlan.value, clauses.map(function(clause) {
					var clauseBound = cloneBound(afterExprBound);
					addPatternVarName(clause.pattern, clauseBound);
					return {
						pattern: clause.pattern,
						guard: clause.guard != null ? lowerExpression(clause.guard, Value, new Map<String, Bool>()).value : null,
						body: lowerStatementScope(clause.body, branchUse, clauseBound)
					};
				})), node.metadata, node.pos);
				materialize(exprPlan.prelude, rebuilt, node);
			case EIf(condition, thenBranch, elseBranch):
				var conditionPlan = lowerExpression(condition, Value, bound);
				var branchBound = boundAfter(bound, conditionPlan.prelude, conditionPlan.value);
				var branchUse = branchBodyUse(effectiveUse);
				var rebuilt = makeASTWithMeta(EIf(conditionPlan.value, lowerStatementScope(thenBranch, branchUse, cloneBound(branchBound)),
					elseBranch != null ? lowerStatementScope(elseBranch, branchUse, cloneBound(branchBound)) : null),
					node.metadata, node.pos);
				materialize(conditionPlan.prelude, rebuilt, node);
			case EUnless(condition, body, elseBranch):
				var conditionPlan = lowerExpression(condition, Value, bound);
				var branchBound = boundAfter(bound, conditionPlan.prelude, conditionPlan.value);
				var branchUse = branchBodyUse(effectiveUse);
				var rebuilt = makeASTWithMeta(EUnless(conditionPlan.value, lowerStatementScope(body, branchUse, cloneBound(branchBound)),
					elseBranch != null ? lowerStatementScope(elseBranch, branchUse, cloneBound(branchBound)) : null),
					node.metadata, node.pos);
				materialize(conditionPlan.prelude, rebuilt, node);
			case ECond(clauses):
				var branchUse = branchBodyUse(effectiveUse);
				makeASTWithMeta(ECond(clauses.map(function(clause) {
					var conditionPlan = lowerExpression(clause.condition, Value, cloneBound(bound));
					var branchBound = boundAfter(bound, conditionPlan.prelude, conditionPlan.value);
					return {
						condition: materialize(conditionPlan.prelude, conditionPlan.value, clause.condition),
						body: lowerStatementScope(clause.body, branchUse, branchBound)
					};
				})), node.metadata, node.pos);
			case ETry(body, rescueClauses, catchClauses, afterBlock, elseBlock):
				var branchUse = branchBodyUse(effectiveUse);
				makeASTWithMeta(ETry(lowerStatementScope(body, branchUse, cloneBound(bound)), rescueClauses.map(function(clause) {
					var clauseBound = cloneBound(bound);
					if (clause.varName != null)
						clauseBound.set(clause.varName, true);
					addPatternVarName(clause.pattern, clauseBound);
					return {
						pattern: clause.pattern,
						varName: clause.varName,
						body: lowerStatementScope(clause.body, branchUse, clauseBound)
					};
				}), catchClauses.map(function(clause) {
					var clauseBound = cloneBound(bound);
					addPatternVarName(clause.pattern, clauseBound);
					return {
						kind: clause.kind,
						pattern: clause.pattern,
						body: lowerStatementScope(clause.body, branchUse, clauseBound)
					};
				}),
					afterBlock != null ? lowerStatementScope(afterBlock, Discarded, cloneBound(bound)) : null,
					elseBlock != null ? lowerStatementScope(elseBlock, branchUse, cloneBound(bound)) : null), node.metadata, node.pos);
			default:
				var plan = lowerExpression(node, effectiveUse, bound);
				if (effectiveUse == Discarded && isNil(plan.value) && plan.prelude.length > 0) {
					plan.prelude.length == 1 ? plan.prelude[0] : makeASTWithMeta(EBlock(plan.prelude), node.metadata, node.pos);
				} else {
					materialize(plan.prelude, plan.value, node);
				}
		}
	}

	static function isFromReturnNode(node:Null<ElixirAST>):Bool {
		return node != null && node.metadata != null && node.metadata.fromReturn == true;
	}

	static function branchBodyUse(use:ExpressionUse):ExpressionUse {
		// A control-flow statement does not need the value produced by its branches.
		// Passing `Discarded` into branch bodies lets local mutations like `score++`
		// lower to plain rebinding instead of preserving an unused postfix value.
		return use == Discarded ? Discarded : Value;
	}

	static function lowerStatementList(statements:Array<ElixirAST>, finalUse:ExpressionUse, bound:Map<String, Bool>):Array<ElixirAST> {
		var out:Array<ElixirAST> = [];
		var currentBound = cloneBound(bound);
		for (i in 0...statements.length) {
			var statementUse = isFromReturnNode(statements[i]) ? Value : (i == statements.length - 1 ? finalUse : Discarded);
			var plan = lowerExpression(statements[i], statementUse, currentBound);
			for (preludeStatement in plan.prelude) {
				out.push(preludeStatement);
				addTopLevelBindings(preludeStatement, currentBound);
			}
			if (!(statementUse == Discarded && isNil(plan.value) && plan.prelude.length > 0)) {
				out.push(plan.value);
				addTopLevelBindings(plan.value, currentBound);
			}
		}
		return out;
	}

	static function lowerExpression(node:ElixirAST, use:ExpressionUse, bound:Map<String, Bool>):ExprPlan {
		if (node == null)
			return {prelude: [], value: node};

		return switch (node.def) {
			case EReceiverEffect(effect):
				lowerReceiverEffect(effect, use, node, bound);
			case EParen(inner):
				var plan = lowerExpression(inner, use, bound);
				if (plan.prelude.length == 0) {
					{prelude: [], value: makeASTWithMeta(EParen(plan.value), node.metadata, node.pos)};
				} else {
					{prelude: plan.prelude, value: preserveReturnMeta(plan.value, node)};
				}
			case EBlock(statements):
				lowerBlockExpression(statements, use, bound, function(lowered) return makeASTWithMeta(EBlock(lowered), node.metadata, node.pos));
			case EDo(statements):
				lowerBlockExpression(statements, use, bound, function(lowered) return makeASTWithMeta(EDo(lowered), node.metadata, node.pos));
			case EMatch(pattern, expr):
				var exprPlan = lowerExpression(expr, AssignmentRhs, bound);
				{prelude: exprPlan.prelude, value: makeASTWithMeta(EMatch(pattern, exprPlan.value), node.metadata, node.pos)};
			case EBinary(Match, left, right):
				var rightPlan = lowerExpression(right, AssignmentRhs, bound);
				{prelude: rightPlan.prelude, value: makeASTWithMeta(EBinary(Match, left, rightPlan.value), node.metadata, node.pos)};
			case EWith(clauses, doBlock, elseBlock):
				var prelude:Array<ElixirAST> = [];
				var withBound = cloneBound(bound);
				var loweredClauses = clauses.map(function(clause) {
					var plan = lowerExpression(clause.expr, Value, withBound);
					prelude = prelude.concat(plan.prelude);
					addBoundFromStatements(plan.prelude, withBound);
					addTopLevelBindings(plan.value, withBound);
					addPatternVarName(clause.pattern, withBound);
					return {pattern: clause.pattern, expr: plan.value};
				});
				var elseBound = boundAfter(bound, prelude, null);
				{
					prelude: prelude,
					value: makeASTWithMeta(EWith(loweredClauses, lowerStatementScope(doBlock, Value, withBound),
						elseBlock != null ? lowerStatementScope(elseBlock, Value, elseBound) : null),
						node.metadata, node.pos)
				};
			case EBinary(op, left, right) if (isStrictBinary(op)):
				var leftPlan = lowerExpression(left, Value, bound);
				var rightBound = boundAfter(bound, leftPlan.prelude, leftPlan.value);
				var rightPlan = lowerExpression(right, Value, rightBound);
				var prelude = leftPlan.prelude.copy();
				var leftValue = leftPlan.value;
				if (rightPlan.prelude.length > 0 && needsOrderedBindingForPrelude(leftValue, rightPlan.prelude)) {
					leftValue = bindOrderedValue(leftValue, prelude);
				}
				{
					prelude: prelude.concat(rightPlan.prelude),
					value: makeASTWithMeta(EBinary(op, leftValue, rightPlan.value), node.metadata, node.pos)
				};
			case EBinary(op = And | AndAlso | Or | OrElse, left, right):
				lowerShortCircuitBinary(op, left, right, bound, node);
			case EBinary(op, left, right):
				var leftPlan = lowerExpression(left, Value, bound);
				var rightPlan = lowerExpression(right, Value, boundAfter(bound, leftPlan.prelude, leftPlan.value));
				{
					prelude: leftPlan.prelude.concat(rightPlan.prelude),
					value: makeASTWithMeta(EBinary(op, leftPlan.value, rightPlan.value), node.metadata, node.pos)
				};
			case EUnary(op, expr):
				var plan = lowerExpression(expr, Value, bound);
				{prelude: plan.prelude, value: makeASTWithMeta(EUnary(op, plan.value), node.metadata, node.pos)};
			case EMacroCall(macroName, args, doBlock):
				var prelude:Array<ElixirAST> = [];
				var newArgs:Array<ElixirAST> = [];
				var currentBound = cloneBound(bound);
				for (arg in args) {
					var argPlan = lowerExpression(arg, Value, currentBound);
					prelude = prelude.concat(argPlan.prelude);
					addBoundFromStatements(argPlan.prelude, currentBound);
					addTopLevelBindings(argPlan.value, currentBound);
					newArgs.push(argPlan.value);
				}
				{
					prelude: prelude,
					value: makeASTWithMeta(EMacroCall(macroName, newArgs, lowerStatementScope(doBlock, Value, currentBound)), node.metadata, node.pos)
				};
			case ECall({def: EFn(clauses)}, "", []) if (clauses.length == 1 && clauses[0].args.length == 0 && clauses[0].guard == null):
				var plan = lowerExpression(clauses[0].body, use, bound);
				if (plan.prelude.length > 0) {
					plan;
				} else {
					{
						prelude: [],
						value: makeASTWithMeta(ECall(makeASTWithMeta(EFn([
							{
								args: [],
								guard: null,
								body: plan.value
							}
						]), node.metadata, node.pos), "", []), node.metadata, node.pos)
					};
				}
			case ECall(target, functionName, args):
				var prelude:Array<ElixirAST> = [];
				var currentBound = cloneBound(bound);
				var newTarget:Null<ElixirAST> = null;
				var targetFrozen = false;
				if (target != null) {
					var targetPlan = lowerExpression(target, Value, currentBound);
					prelude = prelude.concat(targetPlan.prelude);
					addBoundFromStatements(targetPlan.prelude, currentBound);
					addTopLevelBindings(targetPlan.value, currentBound);
					newTarget = targetPlan.value;
				}
				var newArgs:Array<ElixirAST> = [];
				var frozenArgs:Array<Bool> = [];
				for (arg in args) {
					var argPlan = lowerExpression(arg, Value, currentBound);
					if (argPlan.prelude.length > 0) {
						if (newTarget != null && !targetFrozen) {
							newTarget = bindOrderedValue(newTarget, prelude);
							targetFrozen = true;
						}
						for (i in 0...newArgs.length) {
							if (!frozenArgs[i]) {
								newArgs[i] = bindOrderedValue(newArgs[i], prelude);
								frozenArgs[i] = true;
							}
						}
					}
					prelude = prelude.concat(argPlan.prelude);
					addBoundFromStatements(argPlan.prelude, currentBound);
					addTopLevelBindings(argPlan.value, currentBound);
					newArgs.push(argPlan.value);
					frozenArgs.push(false);
				}
				{prelude: prelude, value: makeASTWithMeta(ECall(newTarget, functionName, newArgs), node.metadata, node.pos)};
			case ERemoteCall(module, functionName, args):
				var currentBound = cloneBound(bound);
				var modulePlan = lowerExpression(module, Value, currentBound);
				var prelude = modulePlan.prelude.copy();
				addBoundFromStatements(modulePlan.prelude, currentBound);
				addTopLevelBindings(modulePlan.value, currentBound);
				var moduleValue = modulePlan.value;
				var moduleFrozen = false;
				var newArgs:Array<ElixirAST> = [];
				var frozenArgs:Array<Bool> = [];
				for (arg in args) {
					var argPlan = lowerExpression(arg, Value, currentBound);
					if (argPlan.prelude.length > 0) {
						if (!moduleFrozen && needsOrderedBinding(moduleValue)) {
							moduleValue = bindOrderedValue(moduleValue, prelude);
							moduleFrozen = true;
						} else if (!moduleFrozen) {
							moduleFrozen = true;
						}
						for (i in 0...newArgs.length) {
							if (!frozenArgs[i]) {
								newArgs[i] = bindOrderedValue(newArgs[i], prelude);
								frozenArgs[i] = true;
							}
						}
					}
					prelude = prelude.concat(argPlan.prelude);
					addBoundFromStatements(argPlan.prelude, currentBound);
					addTopLevelBindings(argPlan.value, currentBound);
					newArgs.push(argPlan.value);
					frozenArgs.push(false);
				}
				{prelude: prelude, value: makeASTWithMeta(ERemoteCall(moduleValue, functionName, newArgs), node.metadata, node.pos)};
			case EPipe(left, right):
				var leftPlan = lowerExpression(left, Value, bound);
				var rightBound = boundAfter(bound, leftPlan.prelude, leftPlan.value);
				var rightPlan = lowerExpression(right, Value, rightBound);
				{
					prelude: leftPlan.prelude.concat(rightPlan.prelude),
					value: makeASTWithMeta(EPipe(leftPlan.value, rightPlan.value), node.metadata, node.pos)
				};
			case EAccess(target, key):
				var targetPlan = lowerExpression(target, Value, bound);
				var keyBound = boundAfter(bound, targetPlan.prelude, targetPlan.value);
				var keyPlan = lowerExpression(key, Value, keyBound);
				{
					prelude: targetPlan.prelude.concat(keyPlan.prelude),
					value: makeASTWithMeta(EAccess(targetPlan.value, keyPlan.value), node.metadata, node.pos)
				};
			case EField(target, field):
				var targetPlan = lowerExpression(target, Value, bound);
				{prelude: targetPlan.prelude, value: makeASTWithMeta(EField(targetPlan.value, field), node.metadata, node.pos)};
			case EList(elements):
				lowerElementList(elements, bound, function(values) return makeASTWithMeta(EList(values), node.metadata, node.pos));
			case ECons(head, tail):
				lowerElementList([head, tail], bound, function(values) return makeASTWithMeta(ECons(values[0], values[1]), node.metadata, node.pos));
			case ETuple(elements):
				lowerElementList(elements, bound, function(values) return makeASTWithMeta(ETuple(values), node.metadata, node.pos));
			case EMap(pairs):
				var prelude:Array<ElixirAST> = [];
				var currentBound = cloneBound(bound);
				var newPairs = [];
				for (pair in pairs) {
					var keyPlan = lowerExpression(pair.key, Value, currentBound);
					addBoundFromStatements(keyPlan.prelude, currentBound);
					addTopLevelBindings(keyPlan.value, currentBound);
					var valuePlan = lowerExpression(pair.value, Value, currentBound);
					addBoundFromStatements(valuePlan.prelude, currentBound);
					addTopLevelBindings(valuePlan.value, currentBound);
					prelude = prelude.concat(keyPlan.prelude).concat(valuePlan.prelude);
					newPairs.push({key: keyPlan.value, value: valuePlan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EMap(newPairs), node.metadata, node.pos)};
			case EStruct(module, fields):
				var prelude:Array<ElixirAST> = [];
				var currentBound = cloneBound(bound);
				var newFields = [];
				for (field in fields) {
					var plan = lowerExpression(field.value, Value, currentBound);
					addBoundFromStatements(plan.prelude, currentBound);
					addTopLevelBindings(plan.value, currentBound);
					prelude = prelude.concat(plan.prelude);
					newFields.push({key: field.key, value: plan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EStruct(module, newFields), node.metadata, node.pos)};
			case EStructUpdate(struct, fields):
				var currentBound = cloneBound(bound);
				var structPlan = lowerExpression(struct, Value, currentBound);
				var prelude = structPlan.prelude.copy();
				addBoundFromStatements(structPlan.prelude, currentBound);
				addTopLevelBindings(structPlan.value, currentBound);
				var newFields = [];
				for (field in fields) {
					var plan = lowerExpression(field.value, Value, currentBound);
					addBoundFromStatements(plan.prelude, currentBound);
					addTopLevelBindings(plan.value, currentBound);
					prelude = prelude.concat(plan.prelude);
					newFields.push({key: field.key, value: plan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EStructUpdate(structPlan.value, newFields), node.metadata, node.pos)};
			case EKeywordList(pairs):
				var prelude:Array<ElixirAST> = [];
				var currentBound = cloneBound(bound);
				var newPairs = [];
				for (pair in pairs) {
					var plan = lowerExpression(pair.value, Value, currentBound);
					addBoundFromStatements(plan.prelude, currentBound);
					addTopLevelBindings(plan.value, currentBound);
					prelude = prelude.concat(plan.prelude);
					newPairs.push({key: pair.key, value: plan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EKeywordList(newPairs), node.metadata, node.pos)};
			case EBitstring(segments):
				var prelude:Array<ElixirAST> = [];
				var currentBound = cloneBound(bound);
				var newSegments = [];
				for (segment in segments) {
					var valuePlan = lowerExpression(segment.value, Value, currentBound);
					addBoundFromStatements(valuePlan.prelude, currentBound);
					addTopLevelBindings(valuePlan.value, currentBound);
					prelude = prelude.concat(valuePlan.prelude);
					var loweredSize = segment.size;
					if (segment.size != null) {
						var sizePlan = lowerExpression(segment.size, Value, currentBound);
						addBoundFromStatements(sizePlan.prelude, currentBound);
						addTopLevelBindings(sizePlan.value, currentBound);
						prelude = prelude.concat(sizePlan.prelude);
						loweredSize = sizePlan.value;
					}
					newSegments.push({
						value: valuePlan.value,
						size: loweredSize,
						type: segment.type,
						modifiers: segment.modifiers
					});
				}
				{prelude: prelude, value: makeASTWithMeta(EBitstring(newSegments), node.metadata, node.pos)};
			case ERange(start, end, exclusive, step):
				var currentBound = cloneBound(bound);
				var startPlan = lowerExpression(start, Value, currentBound);
				addBoundFromStatements(startPlan.prelude, currentBound);
				addTopLevelBindings(startPlan.value, currentBound);
				var endPlan = lowerExpression(end, Value, currentBound);
				addBoundFromStatements(endPlan.prelude, currentBound);
				addTopLevelBindings(endPlan.value, currentBound);
				var prelude = startPlan.prelude.concat(endPlan.prelude);
				var loweredStep = null;
				if (step != null) {
					var stepPlan = lowerExpression(step, Value, currentBound);
					prelude = prelude.concat(stepPlan.prelude);
					loweredStep = stepPlan.value;
				}
				{prelude: prelude, value: makeASTWithMeta(ERange(startPlan.value, endPlan.value, exclusive, loweredStep), node.metadata, node.pos)};
			case EFor(generators, filters, body, into, uniq):
				var prelude:Array<ElixirAST> = [];
				var forBound = cloneBound(bound);
				var loweredGenerators = generators.map(function(generator) {
					var plan = lowerExpression(generator.expr, Value, forBound);
					prelude = prelude.concat(plan.prelude);
					addBoundFromStatements(plan.prelude, forBound);
					addTopLevelBindings(plan.value, forBound);
					addPatternVarName(generator.pattern, forBound);
					return {pattern: generator.pattern, expr: plan.value};
				});
				var loweredFilters = [];
				for (filter in filters) {
					var plan = lowerExpression(filter, Value, forBound);
					prelude = prelude.concat(plan.prelude);
					addBoundFromStatements(plan.prelude, forBound);
					addTopLevelBindings(plan.value, forBound);
					loweredFilters.push(plan.value);
				}
				var loweredInto = into;
				if (into != null) {
					var intoPlan = lowerExpression(into, Value, forBound);
					prelude = prelude.concat(intoPlan.prelude);
					loweredInto = intoPlan.value;
				}
				{
					prelude: prelude,
					value: makeASTWithMeta(EFor(loweredGenerators, loweredFilters, lowerStatementScope(body, Value, forBound), loweredInto, uniq),
						node.metadata, node.pos)
				};
			case ECapture(expr, arity):
				var plan = lowerExpression(expr, Value, bound);
				{prelude: plan.prelude, value: makeASTWithMeta(ECapture(plan.value, arity), node.metadata, node.pos)};
			case EQuote(options, expr):
				var optionsPlan = lowerElementList(options, bound, function(values) return makeASTWithMeta(EList(values), node.metadata, node.pos));
				var exprPlan = lowerExpression(expr, Value, boundAfter(bound, optionsPlan.prelude, optionsPlan.value));
				{
					prelude: optionsPlan.prelude.concat(exprPlan.prelude),
					value: makeASTWithMeta(EQuote(switch (optionsPlan.value.def) {
						case EList(values): values;
						default: options;
					}, exprPlan.value), node.metadata, node.pos)
				};
			case EUnquote(expr):
				var plan = lowerExpression(expr, Value, bound);
				{prelude: plan.prelude, value: makeASTWithMeta(EUnquote(plan.value), node.metadata, node.pos)};
			case EUnquoteSplicing(expr):
				var plan = lowerExpression(expr, Value, bound);
				{prelude: plan.prelude, value: makeASTWithMeta(EUnquoteSplicing(plan.value), node.metadata, node.pos)};
			case EReceive(clauses, afterClause):
				{
					prelude: [],
					value: makeASTWithMeta(EReceive(clauses.map(function(clause) {
						var clauseBound = cloneBound(bound);
						addPatternVarName(clause.pattern, clauseBound);
						return {
							pattern: clause.pattern,
							guard: clause.guard != null ? lowerExpression(clause.guard, Value, new Map<String, Bool>()).value : null,
							body: lowerStatementScope(clause.body, Value, clauseBound)
						};
					}), afterClause != null ? {
						timeout: lowerExpression(afterClause.timeout, Value, bound).value,
						body: lowerStatementScope(afterClause.body, Value, cloneBound(bound))
					} : null), node.metadata, node.pos)
				};
			case ESend(target, message):
				var targetPlan = lowerExpression(target, Value, bound);
				var messagePlan = lowerExpression(message, Value, boundAfter(bound, targetPlan.prelude, targetPlan.value));
				{
					prelude: targetPlan.prelude.concat(messagePlan.prelude),
					value: makeASTWithMeta(ESend(targetPlan.value, messagePlan.value), node.metadata, node.pos)
				};
			case EModuleAttribute(name, value):
				var plan = lowerExpression(value, Value, bound);
				{prelude: plan.prelude, value: makeASTWithMeta(EModuleAttribute(name, plan.value), node.metadata, node.pos)};
			case EFragment(tag, attributes, children):
				var prelude:Array<ElixirAST> = [];
				var currentBound = cloneBound(bound);
				var loweredAttributes = attributes.map(function(attribute) {
					var plan = lowerExpression(attribute.value, Value, currentBound);
					addBoundFromStatements(plan.prelude, currentBound);
					addTopLevelBindings(plan.value, currentBound);
					prelude = prelude.concat(plan.prelude);
					return {
						name: attribute.name,
						value: plan.value,
						nameSpanStart: attribute.nameSpanStart,
						nameSpanEnd: attribute.nameSpanEnd,
						valueSpanStart: attribute.valueSpanStart,
						valueSpanEnd: attribute.valueSpanEnd
					};
				});
				var loweredChildren = [];
				for (child in children) {
					var plan = lowerExpression(child, Value, currentBound);
					addBoundFromStatements(plan.prelude, currentBound);
					addTopLevelBindings(plan.value, currentBound);
					prelude = prelude.concat(plan.prelude);
					loweredChildren.push(plan.value);
				}
				{prelude: prelude, value: makeASTWithMeta(EFragment(tag, loweredAttributes, loweredChildren), node.metadata, node.pos)};
			case EIf(condition, thenBranch, elseBranch):
				var conditionPlan = lowerExpression(condition, Value, bound);
				var branchBound = boundAfter(bound, conditionPlan.prelude, conditionPlan.value);
				var branchUse = branchBodyUse(use);
				{
					prelude: conditionPlan.prelude,
					value: makeASTWithMeta(EIf(conditionPlan.value, lowerStatementScope(thenBranch, branchUse, cloneBound(branchBound)),
						elseBranch != null ? lowerStatementScope(elseBranch, branchUse, cloneBound(branchBound)) : null),
						node.metadata, node.pos)
				};
			case EUnless(condition, body, elseBranch):
				var conditionPlan = lowerExpression(condition, Value, bound);
				var branchBound = boundAfter(bound, conditionPlan.prelude, conditionPlan.value);
				var branchUse = branchBodyUse(use);
				{
					prelude: conditionPlan.prelude,
					value: makeASTWithMeta(EUnless(conditionPlan.value, lowerStatementScope(body, branchUse, cloneBound(branchBound)),
						elseBranch != null ? lowerStatementScope(elseBranch, branchUse, cloneBound(branchBound)) : null),
						node.metadata, node.pos)
				};
			case ECase(expr, clauses):
				var exprPlan = lowerExpression(expr, Value, bound);
				var afterExprBound = boundAfter(bound, exprPlan.prelude, exprPlan.value);
				var branchUse = branchBodyUse(use);
				{
					prelude: exprPlan.prelude,
					value: makeASTWithMeta(ECase(exprPlan.value, clauses.map(function(clause) {
						var clauseBound = cloneBound(afterExprBound);
						addPatternVarName(clause.pattern, clauseBound);
						return {
							pattern: clause.pattern,
							guard: clause.guard != null ? lowerExpression(clause.guard, Value, new Map<String, Bool>()).value : null,
							body: lowerStatementScope(clause.body, branchUse, clauseBound)
						};
					})), node.metadata, node.pos)
				};
			case ECond(_) | ETry(_, _, _, _, _):
				// Keep the caller's value-use context when a control-flow node appears in
				// expression lowering. An `if` used as a standalone statement should lower
				// branch mutations as side effects, while an `if` used as a value must keep
				// each branch result intact.
				{prelude: [], value: lowerStatementScope(node, use, bound)};
			case EFn(_):
				{prelude: [], value: lowerStatementScope(node, Value, bound)};
			default:
				{prelude: [], value: node};
		}
	}

	static function lowerReceiverEffect(effect:ReceiverEffectData, use:ExpressionUse, source:ElixirAST, bound:Map<String, Bool>):ExprPlan {
		var effectiveUse = isFromReturnNode(source) ? Value : use;
		var operationPlan = lowerExpression(effect.operation, Value, bound);
		var prelude = operationPlan.prelude.copy();
		var operationValue = operationPlan.value;
		if (operationValue != null && operationValue.def != null) {
			switch (operationValue.def) {
				case EBlock(opStatements) | EDo(opStatements) if (opStatements != null && opStatements.length > 1 && !containsEarlyReturn(opStatements)):
					for (idx in 0...opStatements.length - 1)
						prelude.push(opStatements[idx]);
					operationValue = opStatements[opStatements.length - 1];
				default:
			}
		}
		var preludeMeta = withoutFromReturn(source != null ? source.metadata : null);
		var shouldWriteBack = switch (effect.writeback) {
			case Never: false;
			case Always: true;
			case WhenDiscarded: effectiveUse == Discarded;
		};

		return switch (effect.resultShape) {
			case UpdatedReceiver:
				var receiverValue = operationValue;
				if (shouldWriteBack) {
					prelude.push(makeASTWithMeta(EMatch(PVar(effect.receiver.name), receiverValue), preludeMeta, source.pos));
					receiverValue = effectiveUse == Discarded ? makeAST(ENil) : makeAST(EVar(effect.receiver.name));
				}
				var projectedUpdated = shouldWriteBack ? makeAST(EVar(effect.receiver.name)) : receiverValue;
				var finalValue = if (effectiveUse == Discarded) {
					if (shouldWriteBack) {
						makeAST(ENil);
					} else {
						discardedNonWritebackValue(receiverValue, preludeMeta, source.pos);
					}
				} else {
					preserveReturnMeta(projectValue(effect.valueProjection, projectedUpdated, receiverValue, makeAST(ENil)), source);
				};
				{prelude: prelude, value: finalValue};
			case UpdatedReceiverAndValue:
				var tempId = tempCounter++;
				if (effectiveUse == Discarded
					&& shouldWriteBack
					&& effect.receiver.varId == -1
					&& effect.valueProjection == CompanionValue) {
					switch (operationValue.def) {
						case ETuple(items) if (items.length == 2):
							// Local postfix mutations such as `score++` produce `{updated, old}` so
							// expression contexts can use the old value. In statement position the old
							// value is unused, and matching `{score, old}` inside an `if` branch makes
							// Elixir warn about a shadowing pattern. Assign only the updated binding so
							// later control-flow passes can hoist the state change correctly.
							prelude.push(makeASTWithMeta(EMatch(PVar(effect.receiver.name), items[0]), preludeMeta, source.pos));
							return {prelude: prelude, value: makeAST(ENil)};
						default:
					}
				}
				var updatedName = shouldWriteBack ? effect.receiver.name : 'reflaxe_receiver_updated_${tempId}';
				var companionName = 'reflaxe_receiver_value_${tempId}';
				prelude.push(makeASTWithMeta(EMatch(PTuple([PVar(updatedName), PVar(companionName)]), operationValue), preludeMeta, source.pos));
				var updatedValue = makeAST(EVar(updatedName));
				var companionValue = makeAST(EVar(companionName));
				var finalValue = effectiveUse == Discarded ? makeAST(ENil) : preserveReturnMeta(projectValue(effect.valueProjection, updatedValue,
					updatedValue, companionValue), source);
				{prelude: prelude, value: finalValue};
		}
	}

	static function withoutFromReturn(meta:Null<ElixirMetadata>):ElixirMetadata {
		if (meta == null)
			return {};
		var copy = Reflect.copy(meta);
		copy.fromReturn = null;
		return copy;
	}

	static function preserveReturnMeta(node:ElixirAST, source:Null<ElixirAST>):ElixirAST {
		if (node == null || source == null || source.metadata == null || source.metadata.fromReturn != true)
			return node;
		var meta = node.metadata != null ? Reflect.copy(node.metadata) : {};
		meta.fromReturn = true;
		return makeASTWithMeta(node.def, meta, source.pos);
	}

	static function discardedNonWritebackValue(value:ElixirAST, meta:ElixirMetadata, pos:haxe.macro.Expr.Position):ElixirAST {
		if (value == null || value.def == null)
			return value;
		// Suppress Elixir 1.18's "result of evaluating operator '++'/2 is ignored"
		// warning when a non-local `push`/`unshift` runs in statement position.
		return switch (value.def) {
			case EBinary(Concat, _, _):
				makeASTWithMeta(EMatch(PWildcard, value), meta, pos);
			default:
				value;
		};
	}

	static function projectValue(projection:ReceiverValueProjection, updatedValue:ElixirAST, receiverValue:ElixirAST, companionValue:ElixirAST):ElixirAST {
		return switch (projection) {
			case ReceiverValue: receiverValue;
			case CompanionValue: companionValue;
			case NoValue: makeAST(ENil);
			case ReceiverLength: makeAST(ECall(null, "length", [updatedValue]));
			case ReceiverFieldLength(fieldName): makeAST(ECall(null, "length", [makeAST(EField(updatedValue, fieldName))]));
		}
	}

	static function lowerElementList(elements:Array<ElixirAST>, bound:Map<String, Bool>, rebuild:Array<ElixirAST>->ElixirAST):ExprPlan {
		var prelude:Array<ElixirAST> = [];
		var values:Array<ElixirAST> = [];
		var frozen:Array<Bool> = [];
		var currentBound = cloneBound(bound);
		for (element in elements) {
			var plan = lowerExpression(element, Value, currentBound);
			if (plan.prelude.length > 0) {
				for (i in 0...values.length) {
					if (!frozen[i] && needsOrderedBindingForPrelude(values[i], plan.prelude)) {
						values[i] = bindOrderedValue(values[i], prelude);
						frozen[i] = true;
					}
				}
			}
			prelude = prelude.concat(plan.prelude);
			addBoundFromStatements(plan.prelude, currentBound);
			addTopLevelBindings(plan.value, currentBound);
			values.push(plan.value);
			frozen.push(false);
		}
		return {prelude: prelude, value: rebuild(values)};
	}

	static function isCompilerArrayTemp(name:String):Bool {
		return StringTools.startsWith(name, "array_push_item_")
			|| StringTools.startsWith(name, "array_pop_value_")
			|| StringTools.startsWith(name, "array_pop_rest_")
			|| StringTools.startsWith(name, "array_shift_head_")
			|| StringTools.startsWith(name, "array_shift_tail_")
			|| StringTools.startsWith(name, "array_unshift_item_")
			|| StringTools.startsWith(name, "array_remove_item_");
	}

	static function collectPreludeCallerBinders(prelude:Array<ElixirAST>):Array<String> {
		var out:Array<String> = [];
		var seen:Map<String, Bool> = new Map();
		function recordName(name:Null<String>):Void {
			if (name == null
				|| name.length == 0
				|| StringTools.startsWith(name, "_")
				|| StringTools.startsWith(name, "reflaxe_")
				|| isCompilerArrayTemp(name))
				return;
			if (!seen.exists(name)) {
				seen.set(name, true);
				out.push(name);
			}
		}
		function walkPattern(pattern:Null<EPattern>):Void {
			if (pattern == null)
				return;
			switch (pattern) {
				case PPin(_):
					return;
				case PVar(name):
					recordName(name);
				case PAlias(name, inner):
					recordName(name);
					walkPattern(inner);
				default:
					ElixirPatternChildren.forEachImmediate(pattern, _ -> {}, walkPattern);
			}
		}
		for (stmt in prelude) {
			var unwrapped = unwrapParens(stmt);
			if (unwrapped == null || unwrapped.def == null)
				continue;
			switch (unwrapped.def) {
				case EMatch(pattern, _):
					walkPattern(pattern);
				case EBinary(Match, lhs, _):
					var unwrappedLhs = unwrapParens(lhs);
					if (unwrappedLhs != null) {
						switch (unwrappedLhs.def) {
							case EVar(name): recordName(name);
							default:
						}
					}
				default:
			}
		}
		return out;
	}

	static function lowerBlockExpression(statements:Array<ElixirAST>, finalUse:ExpressionUse, bound:Map<String, Bool>,
			rebuild:Array<ElixirAST>->ElixirAST):ExprPlan {
		var flattened:Array<ElixirAST> = [];
		var declaredHere:Map<String, Bool> = new Map();
		var hasLocalDecls = false;
		var sawCallerPrelude = false;
		var currentBound = cloneBound(bound);
		for (i in 0...statements.length) {
			var stmt = statements[i];
			if (isSourceLocalDeclaration(stmt)) {
				var declBinder = directBinderName(stmt);
				if (declBinder != null) {
					declaredHere.set(declBinder, true);
					hasLocalDecls = true;
				}
			}

			var statementUse = isFromReturnNode(stmt) ? Value : (i == statements.length - 1 ? finalUse : Discarded);
			var plan = lowerExpression(stmt, statementUse, currentBound);
			if (plan.prelude.length > 0) {
				var preludeBinders = collectPreludeCallerBinders(plan.prelude);
				if (!hasLocalDecls) {
					sawCallerPrelude = true;
				}
				for (binderName in preludeBinders) {
					if (!declaredHere.exists(binderName))
						sawCallerPrelude = true;
				}
			}
			for (preludeStatement in plan.prelude) {
				flattened.push(preludeStatement);
				addTopLevelBindings(preludeStatement, currentBound);
			}
			if (!(statementUse == Discarded && isNil(plan.value) && plan.prelude.length > 0)) {
				flattened.push(plan.value);
				addTopLevelBindings(plan.value, currentBound);
			}
		}

		if (flattened.length == 0)
			return {prelude: [], value: rebuild(flattened)};

		if (finalUse == Discarded || containsEarlyReturn(flattened))
			return {prelude: [], value: rebuild(flattened)};

		if (!sawCallerPrelude) {
			var callerReassignments = callerVisibleReassignmentNames(flattened);
			if (callerReassignments.length == 0)
				return {prelude: [], value: rebuild(flattened)};

			if (!hasCallerVisibleReassignmentPrelude(flattened))
				return exportCallerReassignments(flattened, callerReassignments);
		}

		return {
			prelude: flattened.slice(0, flattened.length - 1),
			value: flattened[flattened.length - 1]
		};
	}

	/**
	 * Lowers a short-circuit boolean operator (`and`, `or`, `&&`, `||`) whose right
	 * operand updates one or more caller-visible variables into a state-threaded
	 * `{cond_value, var...} = if left do ... else ... end` prelude.
	 *
	 * WHY: Elixir expands `and`/`or`/`&&`/`||` into `case` expressions that do not
	 * export bindings from the right operand. Leaving `n++`, `n = expr`, or `n += 1`
	 * inside the right operand silently discards the update in the enclosing scope.
	 */
	static function lowerShortCircuitBinary(op:EBinaryOp, left:ElixirAST, right:ElixirAST, bound:Map<String, Bool>, source:ElixirAST):ExprPlan {
		var leftPlan = lowerExpression(left, Value, bound);
		var rightBound = boundAfter(bound, leftPlan.prelude, leftPlan.value);
		var rightPlan = lowerExpression(right, Value, rightBound);
		var exportedVars = collectShortCircuitExportedVars(rightPlan.prelude, rightPlan.value, rightBound);
		if (exportedVars.length == 0) {
			return {
				prelude: leftPlan.prelude,
				value: makeASTWithMeta(EBinary(op, leftPlan.value, materialize(rightPlan.prelude, rightPlan.value, right)), source.metadata, source.pos)
			};
		}

		var prelude = leftPlan.prelude.copy();
		var leftValue = leftPlan.value;
		var preserveLeftValue = (op == OrElse || op == AndAlso);
		if (containsMatchOrReassignment(leftValue) || (preserveLeftValue && needsOrderedBinding(leftValue))) {
			var leftTemp = 'reflaxe_cond_left_${tempCounter++}';
			prelude.push(makeASTWithMeta(EMatch(PVar(leftTemp), leftValue), withoutFromReturn(left != null ? left.metadata : null),
				left != null ? left.pos : null));
			leftValue = makeAST(EVar(leftTemp));
		}

		var rightStatements = rightPlan.prelude.copy();
		var rightValue = rightPlan.value;
		if (rightValue != null && rightValue.def != null) {
			switch (rightValue.def) {
				case EBlock(blockStatements) | EDo(blockStatements)
					if (blockStatements != null && blockStatements.length >= 1 && !containsEarlyReturn(blockStatements)):
					for (idx in 0...blockStatements.length - 1)
						rightStatements.push(blockStatements[idx]);
					rightValue = blockStatements[blockStatements.length - 1];
				default:
			}
		}
		if (containsMatchOrReassignment(rightValue)) {
			var rightTemp = 'reflaxe_cond_rhs_${tempCounter++}';
			rightStatements.push(makeASTWithMeta(EMatch(PVar(rightTemp), rightValue), withoutFromReturn(right != null ? right.metadata : null),
				right != null ? right.pos : null));
			rightValue = makeAST(EVar(rightTemp));
		}
		var rightTupleItems:Array<ElixirAST> = [rightValue];
		for (name in exportedVars)
			rightTupleItems.push(makeAST(EVar(name)));
		rightStatements.push(makeAST(ETuple(rightTupleItems)));
		var rightBranch:ElixirAST = rightStatements.length == 1 ? rightStatements[0] : makeAST(EBlock(rightStatements));

		var shortCircuitValue:ElixirAST = switch (op) {
			case Or: makeAST(EBoolean(true));
			case And: makeAST(EBoolean(false));
			case OrElse | AndAlso: leftValue;
			default: makeAST(EBoolean(false));
		};
		var shortCircuitTupleItems:Array<ElixirAST> = [shortCircuitValue];
		for (name in exportedVars)
			shortCircuitTupleItems.push(makeAST(EVar(name)));
		var shortCircuitBranch = makeAST(ETuple(shortCircuitTupleItems));

		var isOr = (op == Or || op == OrElse);
		var thenBranch = isOr ? shortCircuitBranch : rightBranch;
		var elseBranch = isOr ? rightBranch : shortCircuitBranch;

		var condVar = 'reflaxe_cond_value_${tempCounter++}';
		var patternItems:Array<EPattern> = [PVar(condVar)];
		for (name in exportedVars)
			patternItems.push(PVar(name));
		var preludeMeta = withoutFromReturn(source != null ? source.metadata : null);
		prelude.push(makeASTWithMeta(EMatch(PTuple(patternItems), makeASTWithMeta(EIf(leftValue, thenBranch, elseBranch), preludeMeta, source.pos)),
			preludeMeta, source.pos));
		return {
			prelude: prelude,
			value: makeASTWithMeta(EVar(condVar), source != null ? source.metadata : null, source != null ? source.pos : null)
		};
	}

	static function withoutFromReturn(meta:Null<ElixirMetadata>):ElixirMetadata {
		if (meta == null)
			return {};
		var copy = Reflect.copy(meta);
		copy.fromReturn = null;
		return copy;
	}

	static function preserveReturnMeta(node:ElixirAST, source:Null<ElixirAST>):ElixirAST {
		if (node == null || source == null || source.metadata == null || source.metadata.fromReturn != true)
			return node;
		var meta = node.metadata != null ? Reflect.copy(node.metadata) : {};
		meta.fromReturn = true;
		return makeASTWithMeta(node.def, meta, source.pos);
	}

	static function isExportableLocalName(name:Null<String>):Bool {
		return name != null
			&& name.length > 0
			&& name != "_"
			&& !StringTools.startsWith(name, "reflaxe_")
			&& !StringTools.startsWith(name, "_reflaxe_");
	}

	/**
	 * Collects caller-visible variable names bound while evaluating the right
	 * operand of a short-circuit operator.
	 *
	 * Only names already bound in `outerBound` (and not shadowed by a source-local
	 * `var` declaration or pattern binder inside the right operand) are exported,
	 * guaranteeing that the short-circuit branch can always return their existing
	 * values without introducing undefined variables.
	 */
	static function collectShortCircuitExportedVars(rightPrelude:Array<ElixirAST>, rightValue:ElixirAST, outerBound:Map<String, Bool>):Array<String> {
		if (outerBound == null)
			return [];
		var exported:Array<String> = [];
		var seen = new Map<String, Bool>();

		function recordCandidate(name:Null<String>, declaredLocal:Map<String, Bool>):Void {
			if (!isExportableLocalName(name))
				return;
			if (!outerBound.exists(name) || declaredLocal.exists(name) || seen.exists(name))
				return;
			seen.set(name, true);
			exported.push(name);
		}

		function recordPatternCandidates(pattern:EPattern, declaredLocal:Map<String, Bool>):Void {
			if (pattern == null)
				return;
			switch (pattern) {
				case PPin(_):
					return;
				case PVar(name):
					recordCandidate(name, declaredLocal);
				case PAlias(name, inner):
					recordCandidate(name, declaredLocal);
					recordPatternCandidates(inner, declaredLocal);
				default:
					ElixirPatternChildren.forEachImmediate(pattern, _ -> {}, child -> recordPatternCandidates(child, declaredLocal));
			}
		}

		function scan(node:ElixirAST, declaredLocal:Map<String, Bool>):Void {
			if (node == null || node.def == null)
				return;
			switch (node.def) {
				case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _) | EDefmacro(_, _, _, _) | EDefmacrop(_, _, _, _):
					return;
				case EBlock(stmts) | EDo(stmts):
					var blockDeclared = cloneBound(declaredLocal);
					for (stmt in stmts)
						scan(stmt, blockDeclared);
					return;
				case EMatch(pattern, rhs):
					if (isSourceLocalDeclaration(node)) {
						scan(rhs, declaredLocal);
						addPatternVarName(pattern, declaredLocal);
						return;
					}
					scan(rhs, declaredLocal);
					recordPatternCandidates(pattern, declaredLocal);
					return;
				case EBinary(Match, lhs, rhs):
					if (isSourceLocalDeclaration(node)) {
						scan(rhs, declaredLocal);
						switch (unwrapParens(lhs).def) {
							case EVar(name): declaredLocal.set(name, true);
							default:
						}
						return;
					}
					scan(rhs, declaredLocal);
					switch (unwrapParens(lhs).def) {
						case EVar(name): recordCandidate(name, declaredLocal);
						default:
					}
					return;
				case EIf(cond, thenBranch, elseBranch):
					scan(cond, declaredLocal);
					scan(thenBranch, cloneBound(declaredLocal));
					if (elseBranch != null)
						scan(elseBranch, cloneBound(declaredLocal));
					return;
				case EUnless(cond, body, elseBranch):
					scan(cond, declaredLocal);
					scan(body, cloneBound(declaredLocal));
					if (elseBranch != null)
						scan(elseBranch, cloneBound(declaredLocal));
					return;
				case ECond(clauses):
					for (clause in clauses) {
						var clauseDeclared = cloneBound(declaredLocal);
						scan(clause.condition, clauseDeclared);
						scan(clause.body, clauseDeclared);
					}
					return;
				case ECase(scrutinee, clauses):
					scan(scrutinee, declaredLocal);
					for (clause in clauses) {
						var clauseDeclared = cloneBound(declaredLocal);
						addPatternVarName(clause.pattern, clauseDeclared);
						scan(clause.body, clauseDeclared);
					}
					return;
				case EReceive(clauses, afterClause):
					for (clause in clauses) {
						var clauseDeclared = cloneBound(declaredLocal);
						addPatternVarName(clause.pattern, clauseDeclared);
						scan(clause.body, clauseDeclared);
					}
					if (afterClause != null)
						scan(afterClause.body, cloneBound(declaredLocal));
					return;
				case EWith(clauses, doBlock, elseBlock):
					var withDeclared = cloneBound(declaredLocal);
					for (clause in clauses) {
						scan(clause.expr, withDeclared);
						addPatternVarName(clause.pattern, withDeclared);
					}
					scan(doBlock, withDeclared);
					if (elseBlock != null)
						scan(elseBlock, cloneBound(declaredLocal));
					return;
				case ETry(body, rescueClauses, catchClauses, afterBlock, elseBlock):
					// Only hoist outer writes from `try` forms that ControlFlowStateHoistTransforms
					// supports in value position (`after` and `else` blocks stay scoped).
					if (afterBlock != null || elseBlock != null)
						return;
					scan(body, cloneBound(declaredLocal));
					for (clause in rescueClauses) {
						var clauseDeclared = cloneBound(declaredLocal);
						if (clause.varName != null)
							clauseDeclared.set(clause.varName, true);
						addPatternVarName(clause.pattern, clauseDeclared);
						scan(clause.body, clauseDeclared);
					}
					for (clause in catchClauses) {
						var clauseDeclared = cloneBound(declaredLocal);
						addPatternVarName(clause.pattern, clauseDeclared);
						scan(clause.body, clauseDeclared);
					}
					return;
				case EFor(generators, filters, _, into, _):
					// Elixir `for` bodies do not export variable rebindings; scan only
					// generator sources, filters, and `:into` expressions.
					var forDeclared = cloneBound(declaredLocal);
					for (generator in generators) {
						scan(generator.expr, forDeclared);
						addPatternVarName(generator.pattern, forDeclared);
					}
					for (filter in filters)
						scan(filter, forDeclared);
					if (into != null)
						scan(into, forDeclared);
					return;
				default:
			}
			reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(node, child -> scan(child, declaredLocal));
		}

		var declaredTop = new Map<String, Bool>();
		if (rightPrelude != null)
			for (stmt in rightPrelude)
				scan(stmt, declaredTop);
		scan(rightValue, declaredTop);
		return exported;
	}

	static function cloneBound(bound:Null<Map<String, Bool>>):Map<String, Bool> {
		var copy = new Map<String, Bool>();
		if (bound != null)
			for (key in bound.keys())
				copy.set(key, true);
		return copy;
	}

	static function boundAfter(bound:Map<String, Bool>, prelude:Array<ElixirAST>, value:Null<ElixirAST>):Map<String, Bool> {
		var next = cloneBound(bound);
		addBoundFromStatements(prelude, next);
		if (value != null)
			addTopLevelBindings(value, next);
		return next;
	}

	static function collectPatternVarNames(patterns:Null<Array<EPattern>>):Map<String, Bool> {
		var names = new Map<String, Bool>();
		addPatternVarNames(patterns, names);
		return names;
	}

	static function addPatternVarNames(patterns:Null<Array<EPattern>>, out:Map<String, Bool>):Void {
		if (patterns == null)
			return;
		for (pattern in patterns)
			addPatternVarName(pattern, out);
	}

	static function addPatternVarName(pattern:Null<EPattern>, out:Map<String, Bool>):Void {
		if (pattern == null)
			return;
		switch (pattern) {
			case PPin(_):
				return;
			case PVar(name) if (name != null && name.length > 0 && name != "_"):
				out.set(name, true);
			case PAlias(name, inner):
				if (name != null && name.length > 0 && name != "_")
					out.set(name, true);
				addPatternVarName(inner, out);
			default:
				ElixirPatternChildren.forEachImmediate(pattern, _ -> {}, child -> addPatternVarName(child, out));
		}
	}

	static function addBoundFromStatements(statements:Null<Array<ElixirAST>>, out:Map<String, Bool>):Void {
		if (statements == null)
			return;
		for (stmt in statements)
			addTopLevelBindings(stmt, out);
	}

	/**
	 * Records bindings introduced in the enclosing Elixir scope by `expr`
	 * (matches evaluated directly in the statement or left-hand strict operands,
	 * never inside nested `fn`/`case`/`try`/`if` branch scopes).
	 */
	static function addTopLevelBindings(expr:Null<ElixirAST>, out:Map<String, Bool>):Void {
		if (expr == null || expr.def == null)
			return;
		switch (expr.def) {
			case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _) | ECase(_, _) | EReceive(_, _) | EWith(_, _, _) | ETry(_, _, _, _, _) | EFor(_, _, _, _, _) |
				ECond(_) | EIf(_, _, _) | EUnless(_, _, _):
				return;
			case EBinary(And | AndAlso | Or | OrElse, left, _):
				addTopLevelBindings(left, out);
				return;
			case EMatch(pattern, rhs):
				addTopLevelBindings(rhs, out);
				addPatternVarName(pattern, out);
				return;
			case EBinary(Match, lhs, rhs):
				addTopLevelBindings(rhs, out);
				var unwrapped = unwrapParens(lhs);
				if (unwrapped != null) {
					switch (unwrapped.def) {
						case EVar(name) if (name != null && name.length > 0 && name != "_"):
							out.set(name, true);
						default:
					}
				}
				return;
			default:
		}
		reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(expr, child -> addTopLevelBindings(child, out));
	}

	/**
	 * Collects every variable name bound anywhere inside `statements` (including
	 * inside nested control-flow branches that ControlFlowStateHoistTransforms will
	 * hoist, stopping only at nested function boundaries).
	 */
	static function collectAllAssignedNames(statements:Null<Array<ElixirAST>>, out:Map<String, Bool>):Void {
		if (statements == null)
			return;
		function scan(node:ElixirAST):Void {
			if (node == null || node.def == null)
				return;
			switch (node.def) {
				case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _) | EDefmacro(_, _, _, _) | EDefmacrop(_, _, _, _):
					return;
				case EMatch(pattern, rhs):
					scan(rhs);
					addPatternVarName(pattern, out);
					return;
				case EBinary(Match, lhs, rhs):
					scan(rhs);
					var unwrapped = unwrapParens(lhs);
					if (unwrapped != null) {
						switch (unwrapped.def) {
							case EVar(name) if (name != null && name.length > 0 && name != "_"):
								out.set(name, true);
							default:
						}
					}
					return;
				default:
			}
			reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(node, scan);
		}
		for (stmt in statements)
			scan(stmt);
	}

	static function needsOrderedBindingForPrelude(value:ElixirAST, laterPrelude:Array<ElixirAST>):Bool {
		if (!needsOrderedBinding(value) || laterPrelude == null || laterPrelude.length == 0)
			return false;
		var boundByPrelude = new Map<String, Bool>();
		collectAllAssignedNames(laterPrelude, boundByPrelude);
		var overlaps = false;
		function scan(node:ElixirAST):Void {
			if (overlaps || node == null || node.def == null)
				return;
			switch (node.def) {
				case EVar(name) if (boundByPrelude.exists(name)):
					overlaps = true;
					return;
				case ECall(_, _, _) | ERemoteCall(_, _, _) | EReceiverEffect(_):
					overlaps = true;
					return;
				default:
			}
			reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(node, scan);
		}
		scan(value);
		return overlaps;
	}

	/**
	 * Report whether a block's leading expressions only reassign Haxe locals that
	 * already exist in the caller.
	 *
	 * Haxe lets a block used as a value update an outer local. Elixir anonymous
	 * functions do not export bindings, so the printer's normal block-argument
	 * wrapper would hide that update. The node's source metadata distinguishes a
	 * local reassignment from a `var` declaration. We lift only this narrow,
	 * declaration-free sequence. If an inline expansion also declares temporary
	 * locals, `exportCallerReassignments` keeps those locals inside an IIFE and
	 * returns only the updated caller bindings plus the expression value.
	 */
	static function hasCallerVisibleReassignmentPrelude(statements:Array<ElixirAST>):Bool {
		if (statements == null || statements.length < 2)
			return false;

		for (i in 0...statements.length - 1) {
			var statement = statements[i];
			if (!isSourceLocalReassignment(statement))
				return false;
			switch (statement.def) {
				case EMatch(_, _):
				default:
					return false;
			}
		}

		return true;
	}

	/**
	 * Find caller locals that a value block reassigns.
	 *
	 * A declaration in the same block is local to that expression and must not be
	 * exported. Source metadata distinguishes those declarations from assignments,
	 * while the emitted pattern supplies the final Elixir variable name.
	 */
	static function callerVisibleReassignmentNames(statements:Array<ElixirAST>):Array<String> {
		if (statements == null || statements.length < 2)
			return [];

		var declaredHere:Map<String, Bool> = new Map();
		var seen:Map<String, Bool> = new Map();
		var result:Array<String> = [];

		for (i in 0...statements.length) {
			var statement = statements[i];
			var binder = directBinderName(statement);
			if (binder == null)
				continue;

			if (isSourceLocalDeclaration(statement)) {
				declaredHere.set(binder, true);
				continue;
			}

			if (isSourceLocalReassignment(statement) && !declaredHere.exists(binder) && !seen.exists(binder)) {
				seen.set(binder, true);
				result.push(binder);
			}
		}

		return result;
	}

	/** Keep expression-local declarations private while exporting caller updates. */
	static function exportCallerReassignments(statements:Array<ElixirAST>, names:Array<String>):ExprPlan {
		var valueName = 'reflaxe_call_value_${tempCounter++}';
		var innerStatements = statements.slice(0, statements.length - 1);
		var lastStatement = statements[statements.length - 1];
		var unwrappedLast = unwrapParens(lastStatement);
		var lastValue:ElixirAST = switch (unwrappedLast != null ? unwrappedLast.def : null) {
			case EMatch(PVar(lhs), _) | EBinary(Match, {def: EVar(lhs)}, _) if (lhs != null && lhs.length > 0 && !StringTools.startsWith(lhs, "_")):
				// Execute a trailing reassignment before building the exported tuple so
				// every exported variable reads its post-assignment value and downstream
				// tuple-assignment extraction or nested-assign collapse never drops the binding.
				innerStatements.push(unwrappedLast);
				makeAST(EVar(lhs));
			case _ if (containsMatchOrReassignment(lastStatement)):
				var innerValueName = 'reflaxe_call_value_${tempCounter++}';
				innerStatements.push(makeAST(EMatch(PVar(innerValueName), lastStatement)));
				makeAST(EVar(innerValueName));
			default:
				lastStatement;
		};
		var tupleValues = [for (name in names) makeAST(EVar(name))];
		tupleValues.push(lastValue);
		innerStatements.push(makeAST(ETuple(tupleValues)));

		var body = makeAST(EBlock(innerStatements));
		var iife = makeAST(ECall(makeAST(EFn([{args: [], guard: null, body: body}])), "", []));
		var patternItems:Array<EPattern> = [for (name in names) PVar(name)];
		patternItems.push(PVar(valueName));

		return {
			prelude: [makeAST(EMatch(PTuple(patternItems), iife))],
			value: makeAST(EVar(valueName))
		};
	}

	static function unwrapParens(node:ElixirAST):Null<ElixirAST> {
		var current = node;
		while (current != null && current.def != null) {
			switch (current.def) {
				case EParen(inner):
					current = inner;
				default:
					return current;
			}
		}
		return current;
	}

	static function containsEarlyReturn(statements:Array<ElixirAST>):Bool {
		if (statements == null || statements.length == 0)
			return false;
		var found = false;
		function scan(node:ElixirAST):Void {
			if (found || node == null || node.def == null)
				return;
			switch (node.def) {
				case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _):
					return;
				default:
			}
			if (node.metadata != null && node.metadata.fromReturn == true) {
				found = true;
				return;
			}
			reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(node, scan);
		}
		for (statement in statements) {
			scan(statement);
			if (found)
				return true;
		}
		return false;
	}

	static function containsMatchOrReassignment(node:ElixirAST):Bool {
		if (node == null || node.def == null)
			return false;
		var found = false;
		function scan(current:ElixirAST):Void {
			if (found || current == null || current.def == null)
				return;
			switch (current.def) {
				case EMatch(_, _) | EBinary(Match, _, _):
					found = true;
					return;
				case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _):
					// Bindings inside an anonymous function are scoped to the closure, not the enclosing IIFE.
					return;
				default:
			}
			reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(current, scan);
		}
		scan(node);
		return found;
	}

	static function directBinderName(statement:ElixirAST):Null<String> {
		var unwrapped = unwrapParens(statement);
		if (unwrapped == null || unwrapped.def == null)
			return null;
		return switch (unwrapped.def) {
			case EMatch(PVar(name), _): name;
			case EBinary(Match, {def: EVar(name)}, _): name;
			default: null;
		}
	}

	static function sourceExprOf(statement:ElixirAST):Null<TypedExpr> {
		if (statement == null)
			return null;
		if (statement.metadata != null && statement.metadata.sourceExpr != null)
			return statement.metadata.sourceExpr;
		var unwrapped = unwrapParens(statement);
		if (unwrapped != null && unwrapped != statement && unwrapped.metadata != null)
			return unwrapped.metadata.sourceExpr;
		return null;
	}

	static function isSourceLocalDeclaration(statement:ElixirAST):Bool {
		var sourceExpr = sourceExprOf(statement);
		if (sourceExpr == null)
			return false;
		return switch (sourceExpr.expr) {
			case TVar(_, _): true;
			default: false;
		}
	}

	static function bindOrderedValue(value:ElixirAST, prelude:Array<ElixirAST>):ElixirAST {
		var name = 'reflaxe_call_value_${tempCounter++}';
		prelude.push(makeASTWithMeta(EMatch(PVar(name), value), withoutFromReturn(value != null ? value.metadata : null), value != null ? value.pos : null));
		return makeAST(EVar(name));
	}

	static function needsOrderedBindingForPrelude(value:ElixirAST, prelude:Array<ElixirAST>):Bool {
		if (!needsOrderedBinding(value) || prelude == null || prelude.length == 0)
			return false;

		var boundNames:Map<String, Bool> = new Map();
		function collectPatternNames(pattern:EPattern):Void {
			if (pattern == null)
				return;
			reflaxe.elixir.ast.ElixirPatternChildren.walk(pattern, _ -> {}, function(pat) {
				switch (pat) {
					case PVar(name) if (name != null && name.length > 0 && name != "_"):
						boundNames.set(name, true);
					case PAlias(name, _) if (name != null && name.length > 0 && name != "_"):
						boundNames.set(name, true);
					default:
				}
			});
		}
		for (stmt in prelude) {
			var unwrapped = unwrapParens(stmt);
			if (unwrapped == null || unwrapped.def == null)
				continue;
			switch (unwrapped.def) {
				case EMatch(pat, _):
					collectPatternNames(pat);
				case EBinary(Match, {def: EVar(name)}, _) if (name != null && name.length > 0 && name != "_"):
					boundNames.set(name, true);
				default:
			}
		}

		var needsFreeze = false;
		function scan(node:ElixirAST):Void {
			if (needsFreeze || node == null || node.def == null)
				return;
			switch (node.def) {
				case EVar(name) if (boundNames.exists(name)):
					needsFreeze = true;
					return;
				case ECall(target, fnName, _)
					if (target != null
						|| (fnName != "length" && fnName != "elem" && fnName != "tuple_size" && fnName != "map_size" && fnName != "byte_size")):
					needsFreeze = true;
					return;
				case ERemoteCall(_, _, _) | ERaw(_) | EThrow(_) | ERaise(_, _) | ESend(_, _):
					needsFreeze = true;
					return;
				default:
			}
			reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(node, scan);
		}
		scan(value);
		return needsFreeze;
	}

	static function needsOrderedBinding(value:ElixirAST):Bool {
		if (value == null)
			return false;
		return switch (value.def) {
			case EAtom(_) | EInteger(_) | EFloat(_) | EString(_) | EStringLiteral(_) | EBoolean(_) | ENil:
				false;
			case EVar(name) if (name != null && name.length > 0 && name.charAt(0) == name.charAt(0).toUpperCase()):
				false;
			default:
				true;
		}
	}

	static function isSourceLocalReassignment(statement:ElixirAST):Bool {
		var sourceExpr = sourceExprOf(statement);
		if (sourceExpr == null)
			return false;

		function isLocalTarget(expr:TypedExpr):Bool {
			return switch (expr.expr) {
				case TLocal(_):
					true;
				case TField(base, _):
					isLocalTarget(base);
				case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
					isLocalTarget(inner);
				default:
					false;
			}
		}

		return switch (sourceExpr.expr) {
			case TBinop(OpAssign, lhs, _) | TBinop(OpAssignOp(_), lhs, _):
				isLocalTarget(lhs);
			default:
				false;
		}
	}

	static function materialize(prelude:Array<ElixirAST>, value:ElixirAST, source:ElixirAST):ElixirAST {
		if (prelude == null || prelude.length == 0)
			return value;
		var statements = prelude.copy();
		statements.push(value);
		return makeASTWithMeta(EBlock(statements), source != null ? source.metadata : null, source != null ? source.pos : null);
	}

	static function isStrictBinary(op:EBinaryOp):Bool {
		return switch (op) {
			case AndAlso | OrElse | And | Or | Match | When | TypeCheck:
				false;
			default:
				true;
		}
	}

	static function isNil(node:ElixirAST):Bool {
		return node != null && switch (node.def) {
			case ENil: true;
			default: false;
		};
	}
}
#end
