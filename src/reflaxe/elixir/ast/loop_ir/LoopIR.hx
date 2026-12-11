package reflaxe.elixir.ast.loop_ir;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.EPattern;

/**
 * Closed builder-local loop plan types and completeness validator.
 *
 * A successful `LoopPlan` carries every lowered source, binder, body, filter,
 * yield, effect, and strategy fact its emitter needs. It never stores a
 * floating confidence score, placeholder `ENil` nodes, or the original
 * `TypedExpr`. Unmatched or unsupported loops return `NoMatch(reason)` so the
 * caller can retain the original `TypedExpr` strictly outside the plan for
 * fallback lowering.
 */
enum LoopPlanResult {
	Matched(plan:LoopPlan);
	NoMatch(reason:LoopNoMatchReason);
}

/**
 * Closed set of validated loop plans consumable by `LoopBuilder.emitFromPlan`.
 */
enum LoopPlan {
	RangeFor(plan:RangeForPlan);
	CollectionFor(plan:CollectionForPlan);
	While(plan:WhilePlan);
}

/**
 * Explicit reasons a loop was not lowered through a closed `LoopPlan`.
 */
enum LoopNoMatchReason {
	NotALoop;
	UnsupportedLoopForm(detail:String);
	NonRangeIterator;
	MissingWhileRangeCondition;
	MissingLoopIncrement(indexVar:String);
	UnknownRangeStart(indexVar:String);
	UnsupportedEarlyExit(kind:String);
	UnsupportedAccumulator(detail:String);
	UnsupportedStrategy(strategy:String);
	InvalidPlan(reason:String);
}

/**
 * Lowered element binder for a loop iteration variable.
 */
typedef LoopBinder = {
	varName:String,
	pattern:EPattern
}

/**
 * Complete plan for a range-based `for` loop.
 */
typedef RangeForPlan = {
	start:ElixirAST,
	end:ElixirAST,
	step:Int,
	isInclusive:Bool,
	element:LoopBinder,
	body:ElixirAST,
	filters:Array<FilterInfo>,
	yield:Null<YieldInfo>,
	effects:BodyEffects,
	strategy:LoopEmissionStrategy
}

/**
 * Complete plan for a collection-based `for` loop.
 */
typedef CollectionForPlan = {
	collection:ElixirAST,
	element:LoopBinder,
	body:ElixirAST,
	filters:Array<FilterInfo>,
	yield:Null<YieldInfo>,
	effects:BodyEffects,
	strategy:LoopEmissionStrategy
}

/**
 * Complete plan for a pre-test `while` loop without unmodeled exits/accumulators.
 */
typedef WhilePlan = {
	condition:ElixirAST,
	body:ElixirAST,
	normalWhile:Bool,
	effects:BodyEffects
}

/**
 * Filter condition information.
 */
typedef FilterInfo = {
	condition:ElixirAST,
	scope:FilterScope
}

/**
 * Where a filter applies.
 */
enum FilterScope {
	PreIteration;
	PostIteration;
	Yield;
}

/**
 * Yield/transformation information.
 */
typedef YieldInfo = {
	expr:ElixirAST,
	isConditional:Bool,
	targetAccumulator:Null<String>
}

/**
 * Summary of loop body effects.
 */
typedef BodyEffects = {
	hasSideEffects:Bool,
	producesValue:Bool,
	modifiesAccumulator:Bool,
	hasNestedLoops:Bool,
	hasComplexControl:Bool
}

/**
 * Explicitly supported emission strategies for `RangeFor` and `CollectionFor`.
 *
 * Unsupported strategies such as `Enum.reduce` or `Enum.reduce_while` are
 * intentionally omitted rather than advertised as stubs that fall back.
 */
enum LoopEmissionStrategy {
	EnumEach;
	EnumMap;
	Comprehension;
	ForGenerator;
}

/**
 * Validation result for a constructed `LoopPlan`.
 */
enum LoopPlanValidation {
	Valid;
	Invalid(reason:String);
}

/**
 * Validates that a `LoopPlan` is complete, placeholder-free, and internally
 * consistent before emission.
 */
class LoopPlanValidator {
	public static function validate(plan:Null<LoopPlan>):LoopPlanValidation {
		if (plan == null) {
			return Invalid("LoopPlan must not be null");
		}

		return switch (plan) {
			case RangeFor(p):
				validateRangeFor(p);
			case CollectionFor(p):
				validateCollectionFor(p);
			case While(p):
				validateWhile(p);
		};
	}

	static function validateRangeFor(p:Null<RangeForPlan>):LoopPlanValidation {
		if (p == null)
			return Invalid("RangeForPlan must not be null");
		if (isMissingOrNilPlaceholder(p.start))
			return Invalid("RangeForPlan.start must be a concrete non-nil ElixirAST");
		if (isMissingOrNilPlaceholder(p.end))
			return Invalid("RangeForPlan.end must be a concrete non-nil ElixirAST");
		if (p.step == 0)
			return Invalid("RangeForPlan.step must be non-zero");
		if (p.step < 0 && !p.isInclusive)
			return Invalid("RangeForPlan does not support negative step with exclusive end bound");

		return validateIterationCommon("RangeForPlan", p.element, p.body, p.filters, p.yield, p.effects, p.strategy);
	}

	static function validateCollectionFor(p:Null<CollectionForPlan>):LoopPlanValidation {
		if (p == null)
			return Invalid("CollectionForPlan must not be null");
		if (isMissingOrNilPlaceholder(p.collection))
			return Invalid("CollectionForPlan.collection must be a concrete non-nil ElixirAST");

		return validateIterationCommon("CollectionForPlan", p.element, p.body, p.filters, p.yield, p.effects, p.strategy);
	}

	static function validateWhile(p:Null<WhilePlan>):LoopPlanValidation {
		if (p == null)
			return Invalid("WhilePlan must not be null");
		if (!p.normalWhile)
			return Invalid("WhilePlan only supports pre-test while loops");
		if (isMissingOrNilPlaceholder(p.condition))
			return Invalid("WhilePlan.condition must be a concrete non-nil ElixirAST");
		if (p.body == null || p.body.def == null)
			return Invalid("WhilePlan.body must be a non-null ElixirAST");
		if (p.effects == null)
			return Invalid("WhilePlan.effects must not be null");
		if (p.effects.modifiesAccumulator)
			return Invalid("WhilePlan cannot carry unmodeled accumulator mutation");
		if (p.effects.hasComplexControl)
			return Invalid("WhilePlan cannot carry unhandled early-exit control flow");

		return Valid;
	}

	static function validateIterationCommon(label:String, element:Null<LoopBinder>, body:Null<ElixirAST>, filters:Null<Array<FilterInfo>>,
			yieldInfo:Null<YieldInfo>, effects:Null<BodyEffects>, strategy:Null<LoopEmissionStrategy>):LoopPlanValidation {
		if (!isValidBinder(element))
			return Invalid('$label.element must have a non-empty varName and pattern');
		if (body == null || body.def == null)
			return Invalid('$label.body must be a non-null ElixirAST');
		if (filters == null)
			return Invalid('$label.filters must not be null');
		for (i in 0...filters.length) {
			var filter = filters[i];
			if (filter == null || isMissingOrNilPlaceholder(filter.condition))
				return Invalid('$label.filters[$i].condition must be a concrete non-nil ElixirAST');
		}
		if (effects == null)
			return Invalid('$label.effects must not be null');
		if (effects.modifiesAccumulator)
			return Invalid('$label cannot use accumulator mutation without an explicit reduce strategy');
		if (effects.hasComplexControl)
			return Invalid('$label cannot carry unhandled early-exit control flow');
		if (strategy == null)
			return Invalid('$label.strategy must not be null');

		return switch (strategy) {
			case EnumEach | ForGenerator:
				if (filters.length > 0) {
					Invalid('$label with ${Std.string(strategy)} strategy does not support filters');
				} else if (yieldInfo != null) {
					Invalid('$label with ${Std.string(strategy)} strategy does not support yield');
				} else {
					Valid;
				}
			case EnumMap:
				if (filters.length > 0) {
					Invalid('$label with EnumMap strategy does not support filters');
				} else if (yieldInfo == null || yieldInfo.expr == null || yieldInfo.expr.def == null) {
					Invalid('$label with EnumMap strategy requires a concrete yield expression');
				} else if (yieldInfo.targetAccumulator != null) {
					Invalid('$label with EnumMap strategy does not support targetAccumulator');
				} else {
					Valid;
				}
			case Comprehension:
				if (filters.length == 0) {
					Invalid('$label with Comprehension strategy requires at least one filter');
				} else if (yieldInfo == null || yieldInfo.expr == null || yieldInfo.expr.def == null) {
					Invalid('$label with Comprehension strategy requires a concrete yield expression');
				} else if (yieldInfo.targetAccumulator != null) {
					Invalid('$label with Comprehension strategy does not support targetAccumulator');
				} else {
					for (i in 0...filters.length) {
						if (filters[i].scope != PreIteration) {
							return Invalid('$label.filters[$i] with Comprehension strategy only supports PreIteration scope');
						}
					}
					Valid;
				}
		};
	}

	static function isMissingOrNilPlaceholder(ast:Null<ElixirAST>):Bool {
		if (ast == null || ast.def == null)
			return true;
		return switch (ast.def) {
			case ENil: true;
			case _: false;
		};
	}

	static function isValidBinder(binder:Null<LoopBinder>):Bool {
		if (binder == null || binder.varName == null || binder.pattern == null)
			return false;
		return StringTools.trim(binder.varName).length > 0;
	}
}
#end
