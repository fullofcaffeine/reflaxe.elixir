package reflaxe.elixir.ast.analyzers;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Expr;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.loop_ir.LoopIR;

/**
 * RangeIterationAnalyzer: Detects simple range `for (i in start...end)` loops
 * and constructs a complete, validated `RangeFor` `LoopPlan`.
 *
 * For `while` loops, it inspects the condition and increment accurately via
 * `findIncrement` (without the legacy `FunctionCall` mismatch) and returns an
 * explicit `NoMatch` reason rather than fabricating an unverified start bound.
 */
class RangeIterationAnalyzer extends BaseLoopAnalyzer {
	public function analyze(expr:TypedExpr):LoopPlanResult {
		if (expr == null)
			return NoMatch(NotALoop);

		return switch (expr.expr) {
			case TFor(v, iterator, body):
				analyzeForLoop(v, iterator, body);
			case TWhile(cond, body, true):
				analyzeWhileLoop(cond, body);
			case TWhile(_, _, false):
				NoMatch(UnsupportedLoopForm("do-while"));
			case _:
				NoMatch(NotALoop);
		};
	}

	function analyzeForLoop(v:TVar, iterator:TypedExpr, body:TypedExpr):LoopPlanResult {
		return switch (iterator.expr) {
			case TBinop(OpInterval, startExpr, endExpr):
				var earlyExit = detectEarlyExit(body);
				if (earlyExit != null) {
					return NoMatch(UnsupportedEarlyExit(earlyExit));
				}

				var outerMutation = detectOuterMutation(body, v.id);
				if (outerMutation != null) {
					return NoMatch(UnsupportedAccumulator(outerMutation));
				}

				var startAst = buildExpr(startExpr);
				var endAst = buildExpr(endExpr);
				var bodyAst = buildExpr(body);
				var binderName = toSnakeCase(v.name);

				var plan:LoopPlan = RangeFor({
					start: startAst,
					end: endAst,
					step: 1,
					isInclusive: false,
					element: {
						varName: v.name,
						pattern: PVar(binderName)
					},
					body: bodyAst,
					filters: [],
					yield: null,
					effects: {
						hasSideEffects: hasSideEffects(body),
						producesValue: false,
						modifiesAccumulator: false,
						hasNestedLoops: hasNestedLoop(body),
						hasComplexControl: false
					},
					strategy: EnumEach
				});

				switch (LoopPlanValidator.validate(plan)) {
					case Valid:
						Matched(plan);
					case Invalid(reason):
						NoMatch(InvalidPlan(reason));
				}

			case _:
				NoMatch(NonRangeIterator);
		};
	}

	function analyzeWhileLoop(cond:TypedExpr, body:TypedExpr):LoopPlanResult {
		var condPattern = extractWhileCondition(cond);
		if (condPattern == null) {
			return NoMatch(MissingWhileRangeCondition);
		}

		var increment = findIncrement(body, condPattern.indexVar);
		if (increment == null) {
			return NoMatch(MissingLoopIncrement(condPattern.indexVar));
		}

		var earlyExit = detectEarlyExit(body);
		if (earlyExit != null) {
			return NoMatch(UnsupportedEarlyExit(earlyExit));
		}

		// A standalone TWhile does not own the loop counter's initial value.
		// Never fabricate a start bound (such as 0); keep fallback lowering
		// explicit until a surrounding block/binding proves the start value.
		return NoMatch(UnknownRangeStart(condPattern.indexVar));
	}

	function extractWhileCondition(cond:TypedExpr):Null<{
		indexVar:String,
		limit:TypedExpr,
		isInclusive:Bool,
		type:Type
	}> {
		var actualCond = switch (cond.expr) {
			case TParenthesis(e): e;
			case _: cond;
		};

		return switch (actualCond.expr) {
			case TBinop(OpLt, {expr: TLocal(v)}, limitExpr):
				{
					indexVar: v.name,
					limit: limitExpr,
					isInclusive: false,
					type: v.t
				};
			case TBinop(OpLte, {expr: TLocal(v)}, limitExpr):
				{
					indexVar: v.name,
					limit: limitExpr,
					isInclusive: true,
					type: v.t
				};
			case _:
				null;
		};
	}

	/**
	 * Find a constant positive increment of `varName` inside `body`
	 * (`i++`, `++i`, `i += n`, `i = i + n`, or `i = n + i` with `n > 0`).
	 * Does not descend into nested functions or nested loops.
	 */
	public static function findIncrement(body:TypedExpr, varName:String):Null<{step:Int}> {
		function scan(e:TypedExpr):Null<{step:Int}> {
			if (e == null)
				return null;

			return switch (e.expr) {
				case TUnop(OpIncrement, _, {expr: TLocal(v)}) if (v.name == varName):
					{step: 1};

				case TBinop(OpAssignOp(OpAdd), {expr: TLocal(v)}, {expr: TConst(TInt(n))}) if (v.name == varName && n > 0):
					{step: n};

				case TBinop(OpAssign, {expr: TLocal(v1)}, {expr: TBinop(OpAdd, {expr: TLocal(v2)}, {expr: TConst(TInt(n))})})
					if (v1.name == varName && v2.name == varName && n > 0):
					{step: n};

				case TBinop(OpAssign, {expr: TLocal(v1)}, {expr: TBinop(OpAdd, {expr: TConst(TInt(n))}, {expr: TLocal(v2)})})
					if (v1.name == varName && v2.name == varName && n > 0):
					{step: n};

				case TFunction(_) | TFor(_, _, _) | TWhile(_, _, _):
					null;

				case TBlock(exprs):
					for (child in exprs) {
						var found = scan(child);
						if (found != null)
							return found;
					}
					null;

				case TVar(_, init):
					init != null ? scan(init) : null;

				case TBinop(_, e1, e2) | TArray(e1, e2):
					var left = scan(e1);
					left != null ? left : scan(e2);

				case TUnop(_, _, inner) | TField(inner, _) | TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
					scan(inner);

				case TCall(target, args):
					var t = scan(target);
					if (t != null)
						return t;
					for (arg in args) {
						var found = scan(arg);
						if (found != null)
							return found;
					}
					null;

				case TIf(cond, thenExpr, elseExpr):
					var c = scan(cond);
					if (c != null)
						return c;
					var t = scan(thenExpr);
					if (t != null)
						return t;
					elseExpr != null ? scan(elseExpr) : null;

				case TSwitch(target, cases, def):
					var t = scan(target);
					if (t != null)
						return t;
					for (c in cases) {
						var ce = scan(c.expr);
						if (ce != null)
							return ce;
					}
					def != null ? scan(def) : null;

				case TTry(tryExpr, catches):
					var te = scan(tryExpr);
					if (te != null)
						return te;
					for (c in catches) {
						var ce = scan(c.expr);
						if (ce != null)
							return ce;
					}
					null;

				case _:
					null;
			};
		}

		return scan(body);
	}
}
#end
