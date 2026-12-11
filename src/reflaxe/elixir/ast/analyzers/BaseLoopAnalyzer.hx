package reflaxe.elixir.ast.analyzers;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Expr;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.loop_ir.LoopIR;

/**
 * BaseLoopAnalyzer: Shared foundation for builder-local loop plan analyzers.
 *
 * Subclasses inspect a `TypedExpr` and return a closed `LoopPlanResult`
 * (`Matched(plan)` or `NoMatch(reason)`). Successful plans are complete and
 * validated; there is no floating confidence score or shared mutable IR record.
 */
abstract class BaseLoopAnalyzer {
	var buildExpr:TypedExpr->ElixirAST;
	var toSnakeCase:String->String;

	public function new(buildExpr:TypedExpr->ElixirAST, ?toSnakeCase:String->String) {
		this.buildExpr = buildExpr;
		this.toSnakeCase = toSnakeCase != null ? toSnakeCase : function(s:String) return s.toLowerCase();
	}

	/**
	 * Analyze a `TypedExpr` and return a closed `LoopPlanResult`.
	 */
	public abstract function analyze(expr:TypedExpr):LoopPlanResult;

	/**
	 * Check if an expression matches a specific shallow pattern.
	 */
	function matchesPattern(expr:TypedExpr, pattern:ExprPattern):Bool {
		return switch (expr.expr) {
			case TConst(TInt(n)):
				switch (pattern) {
					case IntLiteral(expected): n == expected;
					case AnyExpr: true;
					case _: false;
				}
			case TLocal(v):
				switch (pattern) {
					case LocalVar(name): v.name == name || name == "*";
					case AnyExpr: true;
					case _: false;
				}
			case TBinop(op1, _, _):
				switch (pattern) {
					case BinaryOp(op2): op1 == op2;
					case AnyExpr: true;
					case _: false;
				}
			case TUnop(op1, _, _):
				switch (pattern) {
					case UnaryOp(op2): op1 == op2;
					case AnyExpr: true;
					case _: false;
				}
			case TCall(_, _):
				switch (pattern) {
					case FunctionCall | AnyExpr: true;
					case _: false;
				}
			case TField(_, _):
				switch (pattern) {
					case FieldAccess | AnyExpr: true;
					case _: false;
				}
			case TBlock(_):
				switch (pattern) {
					case BlockExpr | AnyExpr: true;
					case _: false;
				}
			case TIf(_, _, _):
				switch (pattern) {
					case Conditional | AnyExpr: true;
					case _: false;
				}
			case TWhile(_, _, _):
				switch (pattern) {
					case WhileLoop | AnyExpr: true;
					case _: false;
				}
			case TFor(_, _, _):
				switch (pattern) {
					case ForLoop | AnyExpr: true;
					case _: false;
				}
			case _:
				switch (pattern) {
					case AnyExpr: true;
					case _: false;
				}
		}
	}

	/**
	 * Find all expressions matching `pattern` in `expr`.
	 */
	function findAll(expr:TypedExpr, pattern:ExprPattern):Array<TypedExpr> {
		var results:Array<TypedExpr> = [];

		function traverse(e:TypedExpr):Void {
			if (e == null)
				return;
			if (matchesPattern(e, pattern)) {
				results.push(e);
			}

			switch (e.expr) {
				case TBlock(exprs):
					for (child in exprs)
						traverse(child);
				case TVar(_, init):
					if (init != null)
						traverse(init);
				case TBinop(_, e1, e2):
					traverse(e1);
					traverse(e2);
				case TUnop(_, _, inner):
					traverse(inner);
				case TCall(target, args):
					traverse(target);
					for (arg in args)
						traverse(arg);
				case TField(target, _):
					traverse(target);
				case TArray(e1, e2):
					traverse(e1);
					traverse(e2);
				case TIf(cond, thenExpr, elseExpr):
					traverse(cond);
					traverse(thenExpr);
					if (elseExpr != null)
						traverse(elseExpr);
				case TWhile(cond, body, _):
					traverse(cond);
					traverse(body);
				case TFor(_, iter, body):
					traverse(iter);
					traverse(body);
				case TSwitch(target, cases, def):
					traverse(target);
					for (c in cases) {
						for (v in c.values)
							traverse(v);
						traverse(c.expr);
					}
					if (def != null)
						traverse(def);
				case TReturn(ret) if (ret != null):
					traverse(ret);
				case TThrow(thrown):
					traverse(thrown);
				case TTry(tryExpr, catches):
					traverse(tryExpr);
					for (c in catches)
						traverse(c.expr);
				case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
					traverse(inner);
				case TArrayDecl(values):
					for (v in values)
						traverse(v);
				case TObjectDecl(fields):
					for (f in fields)
						traverse(f.expr);
				case _:
			}
		}

		traverse(expr);
		return results;
	}

	/**
	 * Detect unhandled early exits (`break`, `continue`, or `return`) owned by
	 * this loop body. Ignores exits inside nested functions, and ignores
	 * `break`/`continue` owned by nested loops.
	 */
	function detectEarlyExit(expr:TypedExpr):Null<String> {
		function scan(e:TypedExpr, inNestedLoop:Bool):Null<String> {
			if (e == null)
				return null;
			return switch (e.expr) {
				case TBreak:
					inNestedLoop ? null : "break";
				case TContinue:
					inNestedLoop ? null : "continue";
				case TReturn(_):
					"return";
				case TFunction(_):
					null;
				case TFor(_, iter, body):
					var iterExit = scan(iter, inNestedLoop);
					iterExit != null ? iterExit : scan(body, true);
				case TWhile(cond, body, _):
					var condExit = scan(cond, inNestedLoop);
					condExit != null ? condExit : scan(body, true);
				case TBlock(exprs):
					for (child in exprs) {
						var found = scan(child, inNestedLoop);
						if (found != null)
							return found;
					}
					null;
				case TVar(_, init):
					init != null ? scan(init, inNestedLoop) : null;
				case TBinop(_, e1, e2) | TArray(e1, e2):
					var left = scan(e1, inNestedLoop);
					left != null ? left : scan(e2, inNestedLoop);
				case TUnop(_, _, inner) | TField(inner, _) | TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _) | TThrow(inner):
					scan(inner, inNestedLoop);
				case TCall(target, args):
					var targetExit = scan(target, inNestedLoop);
					if (targetExit != null)
						return targetExit;
					for (arg in args) {
						var found = scan(arg, inNestedLoop);
						if (found != null)
							return found;
					}
					null;
				case TIf(cond, thenExpr, elseExpr):
					var c = scan(cond, inNestedLoop);
					if (c != null)
						return c;
					var t = scan(thenExpr, inNestedLoop);
					if (t != null)
						return t;
					elseExpr != null ? scan(elseExpr, inNestedLoop) : null;
				case TSwitch(target, cases, def):
					var t = scan(target, inNestedLoop);
					if (t != null)
						return t;
					for (c in cases) {
						var ce = scan(c.expr, inNestedLoop);
						if (ce != null)
							return ce;
					}
					def != null ? scan(def, inNestedLoop) : null;
				case TTry(tryExpr, catches):
					var te = scan(tryExpr, inNestedLoop);
					if (te != null)
						return te;
					for (c in catches) {
						var ce = scan(c.expr, inNestedLoop);
						if (ce != null)
							return ce;
					}
					null;
				case TArrayDecl(values):
					for (v in values) {
						var found = scan(v, inNestedLoop);
						if (found != null)
							return found;
					}
					null;
				case TObjectDecl(fields):
					for (f in fields) {
						var found = scan(f.expr, inNestedLoop);
						if (found != null)
							return found;
					}
					null;
				case _:
					null;
			};
		}

		return scan(expr, false);
	}

	/**
	 * Detect mutations of outer local variables (variables not declared inside
	 * the loop body and not equal to the loop binder).
	 */
	function detectOuterMutation(expr:TypedExpr, loopBinderId:Int):Null<String> {
		var localIds = new Map<Int, Bool>();
		localIds.set(loopBinderId, true);

		function collectDeclaredLocals(e:TypedExpr):Void {
			if (e == null)
				return;
			switch (e.expr) {
				case TVar(v, init):
					localIds.set(v.id, true);
					if (init != null)
						collectDeclaredLocals(init);
				case TFor(v, iter, body):
					localIds.set(v.id, true);
					collectDeclaredLocals(iter);
					collectDeclaredLocals(body);
				case TWhile(cond, body, _):
					collectDeclaredLocals(cond);
					collectDeclaredLocals(body);
				case TBlock(exprs):
					for (child in exprs)
						collectDeclaredLocals(child);
				case TIf(cond, thenExpr, elseExpr):
					collectDeclaredLocals(cond);
					collectDeclaredLocals(thenExpr);
					if (elseExpr != null)
						collectDeclaredLocals(elseExpr);
				case TSwitch(target, cases, def):
					collectDeclaredLocals(target);
					for (c in cases)
						collectDeclaredLocals(c.expr);
					if (def != null)
						collectDeclaredLocals(def);
				case TTry(tryExpr, catches):
					collectDeclaredLocals(tryExpr);
					for (c in catches) {
						localIds.set(c.v.id, true);
						collectDeclaredLocals(c.expr);
					}
				case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
					collectDeclaredLocals(inner);
				case TFunction(_):
					// Do not treat nested function locals as loop-body locals
				case _:
			}
		}

		function scanMutation(e:TypedExpr):Null<String> {
			if (e == null)
				return null;
			return switch (e.expr) {
				case TBinop(OpAssign | OpAssignOp(_), {expr: TLocal(v)}, rhs):
					if (!localIds.exists(v.id)) {
						v.name;
					} else {
						scanMutation(rhs);
					}
				case TUnop(OpIncrement | OpDecrement, _, {expr: TLocal(v)}):
					!localIds.exists(v.id) ? v.name : null;
				case TFunction(_):
					null;
				case TBlock(exprs):
					for (child in exprs) {
						var found = scanMutation(child);
						if (found != null)
							return found;
					}
					null;
				case TVar(_, init):
					init != null ? scanMutation(init) : null;
				case TBinop(_, e1, e2) | TArray(e1, e2):
					var left = scanMutation(e1);
					left != null ? left : scanMutation(e2);
				case TUnop(_, _, inner) | TField(inner, _) | TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _) | TThrow(inner):
					scanMutation(inner);
				case TCall(target, args):
					var t = scanMutation(target);
					if (t != null)
						return t;
					for (arg in args) {
						var found = scanMutation(arg);
						if (found != null)
							return found;
					}
					null;
				case TIf(cond, thenExpr, elseExpr):
					var c = scanMutation(cond);
					if (c != null)
						return c;
					var t = scanMutation(thenExpr);
					if (t != null)
						return t;
					elseExpr != null ? scanMutation(elseExpr) : null;
				case TWhile(cond, body, _):
					var c = scanMutation(cond);
					c != null ? c : scanMutation(body);
				case TFor(_, iter, body):
					var it = scanMutation(iter);
					it != null ? it : scanMutation(body);
				case TSwitch(target, cases, def):
					var t = scanMutation(target);
					if (t != null)
						return t;
					for (c in cases) {
						var ce = scanMutation(c.expr);
						if (ce != null)
							return ce;
					}
					def != null ? scanMutation(def) : null;
				case TTry(tryExpr, catches):
					var te = scanMutation(tryExpr);
					if (te != null)
						return te;
					for (c in catches) {
						var ce = scanMutation(c.expr);
						if (ce != null)
							return ce;
					}
					null;
				case TReturn(ret):
					ret != null ? scanMutation(ret) : null;
				case TArrayDecl(values):
					for (v in values) {
						var found = scanMutation(v);
						if (found != null)
							return found;
					}
					null;
				case TObjectDecl(fields):
					for (f in fields) {
						var found = scanMutation(f.expr);
						if (found != null)
							return found;
					}
					null;
				case _:
					null;
			};
		}

		collectDeclaredLocals(expr);
		return scanMutation(expr);
	}

	/**
	 * Check whether `expr` contains a nested loop (outside nested functions).
	 */
	function hasNestedLoop(expr:TypedExpr):Bool {
		if (expr == null)
			return false;
		return switch (expr.expr) {
			case TFor(_, _, _) | TWhile(_, _, _):
				true;
			case TFunction(_):
				false;
			case TBlock(exprs):
				for (child in exprs)
					if (hasNestedLoop(child))
						return true;
				false;
			case TVar(_, init): init != null && hasNestedLoop(init);
			case TBinop(_, e1, e2) | TArray(e1, e2): hasNestedLoop(e1) || hasNestedLoop(e2);
			case TUnop(_, _, inner) | TField(inner, _) | TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _) | TThrow(inner):
				hasNestedLoop(inner);
			case TCall(target, args):
				if (hasNestedLoop(target))
					return true;
				for (arg in args)
					if (hasNestedLoop(arg))
						return true;
				false;
			case TIf(cond, thenExpr, elseExpr): hasNestedLoop(cond) || hasNestedLoop(thenExpr) || (elseExpr != null && hasNestedLoop(elseExpr));
			case TSwitch(target, cases, def): if (hasNestedLoop(target)) return true; for (c in cases) if (hasNestedLoop(c.expr)) return true; def != null && hasNestedLoop(def);
			case TTry(tryExpr, catches):
				if (hasNestedLoop(tryExpr))
					return true;
				for (c in catches)
					if (hasNestedLoop(c.expr))
						return true;
				false;
			case TReturn(ret): ret != null && hasNestedLoop(ret);
			case TArrayDecl(values):
				for (v in values)
					if (hasNestedLoop(v))
						return true;
				false;
			case TObjectDecl(fields):
				for (f in fields)
					if (hasNestedLoop(f.expr))
						return true;
				false;
			case _:
				false;
		};
	}

	/**
	 * Check if expression has side effects.
	 */
	function hasSideEffects(expr:TypedExpr):Bool {
		if (expr == null)
			return false;
		return switch (expr.expr) {
			case TCall(e, _):
				switch (e.expr) {
					case TField(_, FStatic(_, cf)): var name = cf.get()
							.name; name == "trace" || name == "print" || name == "println" || name == "push" || name == "add" || name == "remove";
					case _:
						true;
				}
			case TBinop(OpAssign | OpAssignOp(_), _, _):
				true;
			case TUnop(OpIncrement | OpDecrement, _, _):
				true;
			case _:
				for (child in findAll(expr, FunctionCall)) {
					if (hasSideEffects(child))
						return true;
				}
				for (child in findAll(expr, BinaryOp(OpAssign))) {
					return true;
				}
				for (child in findAll(expr, UnaryOp(OpIncrement))) {
					return true;
				}
				for (child in findAll(expr, UnaryOp(OpDecrement))) {
					return true;
				}
				false;
		};
	}
}

/**
 * Pattern types for matching.
 */
enum ExprPattern {
	IntLiteral(value:Int);
	LocalVar(name:String); // "*" matches any name
	BinaryOp(op:Binop);
	UnaryOp(op:Unop);
	FunctionCall;
	FieldAccess;
	BlockExpr;
	Conditional;
	WhileLoop;
	ForLoop;
	AnyExpr;
}
#end
