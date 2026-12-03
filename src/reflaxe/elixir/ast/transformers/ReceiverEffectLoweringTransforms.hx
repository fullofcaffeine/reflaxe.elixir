package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EBinaryOp;
import reflaxe.elixir.ast.ElixirAST.ReceiverResultShape;
import reflaxe.elixir.ast.ElixirAST.ReceiverValueProjection;
import reflaxe.elixir.ast.ElixirAST.ReceiverWriteback;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;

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
		return lowerStatementScope(ast, Value);
	}

	public static function contextualPass(ast:ElixirAST, context:reflaxe.elixir.CompilationContext):ElixirAST {
		return pass(ast);
	}

	static function lowerStatementScope(node:ElixirAST, use:ExpressionUse):ElixirAST {
		if (node == null)
			return node;

		return switch (node.def) {
			case EModule(name, attributes, body):
				makeASTWithMeta(EModule(name, attributes, body.map(function(statement) return lowerStatementScope(statement, Discarded))), node.metadata,
					node.pos);
			case EDefmodule(name, doBlock):
				makeASTWithMeta(EDefmodule(name, lowerStatementScope(doBlock, Value)), node.metadata, node.pos);
			case EDef(name, args, guards, body):
				makeASTWithMeta(EDef(name, args, guards != null ? lowerExpression(guards, Value).value : null, lowerStatementScope(body, Value)),
					node.metadata, node.pos);
			case EDefp(name, args, guards, body):
				makeASTWithMeta(EDefp(name, args, guards != null ? lowerExpression(guards, Value).value : null, lowerStatementScope(body, Value)),
					node.metadata, node.pos);
			case EDefmacro(name, args, guards, body):
				makeASTWithMeta(EDefmacro(name, args, guards != null ? lowerExpression(guards, Value).value : null, lowerStatementScope(body, Value)),
					node.metadata, node.pos);
			case EDefmacrop(name, args, guards, body):
				makeASTWithMeta(EDefmacrop(name, args, guards != null ? lowerExpression(guards, Value).value : null, lowerStatementScope(body, Value)),
					node.metadata, node.pos);
			case EBlock(statements):
				makeASTWithMeta(EBlock(lowerStatementList(statements, use)), node.metadata, node.pos);
			case EDo(statements):
				makeASTWithMeta(EDo(lowerStatementList(statements, use)), node.metadata, node.pos);
			case EFn(clauses):
				makeASTWithMeta(EFn(clauses.map(function(clause) {
					return {
						args: clause.args,
						guard: clause.guard != null ? lowerExpression(clause.guard, Value).value : null,
						body: lowerStatementScope(clause.body, Value)
					};
				})), node.metadata, node.pos);
			case ECase(expr, clauses):
				var exprPlan = lowerExpression(expr, Value);
				var branchUse = branchBodyUse(use);
				var rebuilt = makeASTWithMeta(ECase(exprPlan.value, clauses.map(function(clause) {
					return {
						pattern: clause.pattern,
						guard: clause.guard != null ? lowerExpression(clause.guard, Value).value : null,
						body: lowerStatementScope(clause.body, branchUse)
					};
				})), node.metadata, node.pos);
				materialize(exprPlan.prelude, rebuilt, node);
			case EIf(condition, thenBranch, elseBranch):
				var conditionPlan = lowerExpression(condition, Value);
				var branchUse = branchBodyUse(use);
				var rebuilt = makeASTWithMeta(EIf(conditionPlan.value, lowerStatementScope(thenBranch, branchUse),
					elseBranch != null ? lowerStatementScope(elseBranch, branchUse) : null),
					node.metadata, node.pos);
				materialize(conditionPlan.prelude, rebuilt, node);
			case EUnless(condition, body, elseBranch):
				var conditionPlan = lowerExpression(condition, Value);
				var branchUse = branchBodyUse(use);
				var rebuilt = makeASTWithMeta(EUnless(conditionPlan.value, lowerStatementScope(body, branchUse),
					elseBranch != null ? lowerStatementScope(elseBranch, branchUse) : null),
					node.metadata, node.pos);
				materialize(conditionPlan.prelude, rebuilt, node);
			case ECond(clauses):
				var branchUse = branchBodyUse(use);
				makeASTWithMeta(ECond(clauses.map(function(clause) {
					var conditionPlan = lowerExpression(clause.condition, Value);
					return {
						condition: materialize(conditionPlan.prelude, conditionPlan.value, clause.condition),
						body: lowerStatementScope(clause.body, branchUse)
					};
				})), node.metadata, node.pos);
			case ETry(body, rescueClauses, catchClauses, afterBlock, elseBlock):
				var branchUse = branchBodyUse(use);
				makeASTWithMeta(ETry(lowerStatementScope(body, branchUse), rescueClauses.map(function(clause) {
					return {
						pattern: clause.pattern,
						varName: clause.varName,
						body: lowerStatementScope(clause.body, branchUse)
					};
				}), catchClauses.map(function(clause) {
					return {
						kind: clause.kind,
						pattern: clause.pattern,
						body: lowerStatementScope(clause.body, branchUse)
					};
				}),
					afterBlock != null ? lowerStatementScope(afterBlock, Discarded) : null,
					elseBlock != null ? lowerStatementScope(elseBlock, branchUse) : null), node.metadata, node.pos);
			default:
				var plan = lowerExpression(node, use);
				materialize(plan.prelude, plan.value, node);
		}
	}

	static function branchBodyUse(use:ExpressionUse):ExpressionUse {
		// A control-flow statement does not need the value produced by its branches.
		// Passing `Discarded` into branch bodies lets local mutations like `score++`
		// lower to plain rebinding instead of preserving an unused postfix value.
		return use == Discarded ? Discarded : Value;
	}

	static function lowerStatementList(statements:Array<ElixirAST>, finalUse:ExpressionUse):Array<ElixirAST> {
		var out:Array<ElixirAST> = [];
		for (i in 0...statements.length) {
			var statementUse = i == statements.length - 1 ? finalUse : Discarded;
			var plan = lowerExpression(statements[i], statementUse);
			for (preludeStatement in plan.prelude)
				out.push(preludeStatement);
			if (!(statementUse == Discarded && isNil(plan.value) && plan.prelude.length > 0))
				out.push(plan.value);
		}
		return out;
	}

	static function lowerExpression(node:ElixirAST, use:ExpressionUse):ExprPlan {
		if (node == null)
			return {prelude: [], value: node};

		return switch (node.def) {
			case EReceiverEffect(effect):
				lowerReceiverEffect(effect, use, node);
			case EParen(inner):
				var plan = lowerExpression(inner, use);
				plan.prelude.length == 0 ? {prelude: [], value: makeASTWithMeta(EParen(plan.value), node.metadata, node.pos)} : plan;
			case EBlock(statements):
				lowerBlockExpression(statements, use, function(lowered) return makeASTWithMeta(EBlock(lowered), node.metadata, node.pos));
			case EDo(statements):
				lowerBlockExpression(statements, use, function(lowered) return makeASTWithMeta(EDo(lowered), node.metadata, node.pos));
			case EMatch(pattern, expr):
				var exprPlan = lowerExpression(expr, AssignmentRhs);
				{prelude: exprPlan.prelude, value: makeASTWithMeta(EMatch(pattern, exprPlan.value), node.metadata, node.pos)};
			case EWith(clauses, doBlock, elseBlock):
				var prelude:Array<ElixirAST> = [];
				var loweredClauses = clauses.map(function(clause) {
					var plan = lowerExpression(clause.expr, Value);
					prelude = prelude.concat(plan.prelude);
					return {pattern: clause.pattern, expr: plan.value};
				});
				{
					prelude: prelude,
					value: makeASTWithMeta(EWith(loweredClauses, lowerStatementScope(doBlock, Value),
						elseBlock != null ? lowerStatementScope(elseBlock, Value) : null),
						node.metadata, node.pos)
				};
			case EBinary(op, left, right) if (isStrictBinary(op)):
				var leftPlan = lowerExpression(left, Value);
				var rightPlan = lowerExpression(right, Value);
				{
					prelude: leftPlan.prelude.concat(rightPlan.prelude),
					value: makeASTWithMeta(EBinary(op, leftPlan.value, rightPlan.value), node.metadata, node.pos)
				};
			case EBinary(op, left, right):
				var leftPlan = lowerExpression(left, Value);
				var rightPlan = lowerExpression(right, Value);
				{
					prelude: leftPlan.prelude,
					value: makeASTWithMeta(EBinary(op, leftPlan.value, materialize(rightPlan.prelude, rightPlan.value, right)), node.metadata, node.pos)
				};
			case EUnary(op, expr):
				var plan = lowerExpression(expr, Value);
				{prelude: plan.prelude, value: makeASTWithMeta(EUnary(op, plan.value), node.metadata, node.pos)};
			case EMacroCall(macroName, args, doBlock):
				var prelude:Array<ElixirAST> = [];
				var newArgs:Array<ElixirAST> = [];
				for (arg in args) {
					var argPlan = lowerExpression(arg, Value);
					prelude = prelude.concat(argPlan.prelude);
					newArgs.push(argPlan.value);
				}
				{prelude: prelude, value: makeASTWithMeta(EMacroCall(macroName, newArgs, lowerStatementScope(doBlock, Value)), node.metadata, node.pos)};
			case ECall({def: EFn(clauses)}, "", []) if (clauses.length == 1 && clauses[0].args.length == 0 && clauses[0].guard == null):
				var plan = lowerExpression(clauses[0].body, use);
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
				var newTarget:Null<ElixirAST> = null;
				var targetFrozen = false;
				if (target != null) {
					var targetPlan = lowerExpression(target, Value);
					prelude = prelude.concat(targetPlan.prelude);
					newTarget = targetPlan.value;
				}
				var newArgs:Array<ElixirAST> = [];
				var frozenArgs:Array<Bool> = [];
				for (arg in args) {
					var argPlan = lowerExpression(arg, Value);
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
					newArgs.push(argPlan.value);
					frozenArgs.push(false);
				}
				{prelude: prelude, value: makeASTWithMeta(ECall(newTarget, functionName, newArgs), node.metadata, node.pos)};
			case ERemoteCall(module, functionName, args):
				var modulePlan = lowerExpression(module, Value);
				var prelude = modulePlan.prelude.copy();
				var moduleValue = modulePlan.value;
				var moduleFrozen = false;
				var newArgs:Array<ElixirAST> = [];
				var frozenArgs:Array<Bool> = [];
				for (arg in args) {
					var argPlan = lowerExpression(arg, Value);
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
					newArgs.push(argPlan.value);
					frozenArgs.push(false);
				}
				{prelude: prelude, value: makeASTWithMeta(ERemoteCall(moduleValue, functionName, newArgs), node.metadata, node.pos)};
			case EPipe(left, right):
				var leftPlan = lowerExpression(left, Value);
				var rightPlan = lowerExpression(right, Value);
				{
					prelude: leftPlan.prelude.concat(rightPlan.prelude),
					value: makeASTWithMeta(EPipe(leftPlan.value, rightPlan.value), node.metadata, node.pos)
				};
			case EAccess(target, key):
				var targetPlan = lowerExpression(target, Value);
				var keyPlan = lowerExpression(key, Value);
				{
					prelude: targetPlan.prelude.concat(keyPlan.prelude),
					value: makeASTWithMeta(EAccess(targetPlan.value, keyPlan.value), node.metadata, node.pos)
				};
			case EField(target, field):
				var targetPlan = lowerExpression(target, Value);
				{prelude: targetPlan.prelude, value: makeASTWithMeta(EField(targetPlan.value, field), node.metadata, node.pos)};
			case EList(elements):
				lowerElementList(elements, function(values) return makeASTWithMeta(EList(values), node.metadata, node.pos));
			case ECons(head, tail):
				lowerElementList([head, tail], function(values) return makeASTWithMeta(ECons(values[0], values[1]), node.metadata, node.pos));
			case ETuple(elements):
				lowerElementList(elements, function(values) return makeASTWithMeta(ETuple(values), node.metadata, node.pos));
			case EMap(pairs):
				var prelude:Array<ElixirAST> = [];
				var newPairs = [];
				for (pair in pairs) {
					var keyPlan = lowerExpression(pair.key, Value);
					var valuePlan = lowerExpression(pair.value, Value);
					prelude = prelude.concat(keyPlan.prelude).concat(valuePlan.prelude);
					newPairs.push({key: keyPlan.value, value: valuePlan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EMap(newPairs), node.metadata, node.pos)};
			case EStruct(module, fields):
				var prelude:Array<ElixirAST> = [];
				var newFields = [];
				for (field in fields) {
					var plan = lowerExpression(field.value, Value);
					prelude = prelude.concat(plan.prelude);
					newFields.push({key: field.key, value: plan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EStruct(module, newFields), node.metadata, node.pos)};
			case EStructUpdate(struct, fields):
				var structPlan = lowerExpression(struct, Value);
				var prelude = structPlan.prelude.copy();
				var newFields = [];
				for (field in fields) {
					var plan = lowerExpression(field.value, Value);
					prelude = prelude.concat(plan.prelude);
					newFields.push({key: field.key, value: plan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EStructUpdate(structPlan.value, newFields), node.metadata, node.pos)};
			case EKeywordList(pairs):
				var prelude:Array<ElixirAST> = [];
				var newPairs = [];
				for (pair in pairs) {
					var plan = lowerExpression(pair.value, Value);
					prelude = prelude.concat(plan.prelude);
					newPairs.push({key: pair.key, value: plan.value});
				}
				{prelude: prelude, value: makeASTWithMeta(EKeywordList(newPairs), node.metadata, node.pos)};
			case EBitstring(segments):
				var prelude:Array<ElixirAST> = [];
				var newSegments = [];
				for (segment in segments) {
					var valuePlan = lowerExpression(segment.value, Value);
					prelude = prelude.concat(valuePlan.prelude);
					var loweredSize = segment.size;
					if (segment.size != null) {
						var sizePlan = lowerExpression(segment.size, Value);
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
				var startPlan = lowerExpression(start, Value);
				var endPlan = lowerExpression(end, Value);
				var prelude = startPlan.prelude.concat(endPlan.prelude);
				var loweredStep = null;
				if (step != null) {
					var stepPlan = lowerExpression(step, Value);
					prelude = prelude.concat(stepPlan.prelude);
					loweredStep = stepPlan.value;
				}
				{prelude: prelude, value: makeASTWithMeta(ERange(startPlan.value, endPlan.value, exclusive, loweredStep), node.metadata, node.pos)};
			case EFor(generators, filters, body, into, uniq):
				var prelude:Array<ElixirAST> = [];
				var loweredGenerators = generators.map(function(generator) {
					var plan = lowerExpression(generator.expr, Value);
					prelude = prelude.concat(plan.prelude);
					return {pattern: generator.pattern, expr: plan.value};
				});
				var loweredFilters = [];
				for (filter in filters) {
					var plan = lowerExpression(filter, Value);
					prelude = prelude.concat(plan.prelude);
					loweredFilters.push(plan.value);
				}
				var loweredInto = into;
				if (into != null) {
					var intoPlan = lowerExpression(into, Value);
					prelude = prelude.concat(intoPlan.prelude);
					loweredInto = intoPlan.value;
				}
				{
					prelude: prelude,
					value: makeASTWithMeta(EFor(loweredGenerators, loweredFilters, lowerStatementScope(body, Value), loweredInto, uniq), node.metadata,
						node.pos)
				};
			case ECapture(expr, arity):
				var plan = lowerExpression(expr, Value);
				{prelude: plan.prelude, value: makeASTWithMeta(ECapture(plan.value, arity), node.metadata, node.pos)};
			case EQuote(options, expr):
				var optionsPlan = lowerElementList(options, function(values) return makeASTWithMeta(EList(values), node.metadata, node.pos));
				var exprPlan = lowerExpression(expr, Value);
				{
					prelude: optionsPlan.prelude.concat(exprPlan.prelude),
					value: makeASTWithMeta(EQuote(switch (optionsPlan.value.def) {
						case EList(values): values;
						default: options;
					}, exprPlan.value), node.metadata, node.pos)
				};
			case EUnquote(expr):
				var plan = lowerExpression(expr, Value);
				{prelude: plan.prelude, value: makeASTWithMeta(EUnquote(plan.value), node.metadata, node.pos)};
			case EUnquoteSplicing(expr):
				var plan = lowerExpression(expr, Value);
				{prelude: plan.prelude, value: makeASTWithMeta(EUnquoteSplicing(plan.value), node.metadata, node.pos)};
			case EReceive(clauses, afterClause):
				{
					prelude: [],
					value: makeASTWithMeta(EReceive(clauses.map(function(clause) {
						return {
							pattern: clause.pattern,
							guard: clause.guard != null ? lowerExpression(clause.guard, Value).value : null,
							body: lowerStatementScope(clause.body, Value)
						};
					}), afterClause != null ? {
						timeout: lowerExpression(afterClause.timeout, Value).value,
						body: lowerStatementScope(afterClause.body, Value)
					} : null), node.metadata, node.pos)
				};
			case ESend(target, message):
				var targetPlan = lowerExpression(target, Value);
				var messagePlan = lowerExpression(message, Value);
				{
					prelude: targetPlan.prelude.concat(messagePlan.prelude),
					value: makeASTWithMeta(ESend(targetPlan.value, messagePlan.value), node.metadata, node.pos)
				};
			case EModuleAttribute(name, value):
				var plan = lowerExpression(value, Value);
				{prelude: plan.prelude, value: makeASTWithMeta(EModuleAttribute(name, plan.value), node.metadata, node.pos)};
			case EFragment(tag, attributes, children):
				var prelude:Array<ElixirAST> = [];
				var loweredAttributes = attributes.map(function(attribute) {
					var plan = lowerExpression(attribute.value, Value);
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
					var plan = lowerExpression(child, Value);
					prelude = prelude.concat(plan.prelude);
					loweredChildren.push(plan.value);
				}
				{prelude: prelude, value: makeASTWithMeta(EFragment(tag, loweredAttributes, loweredChildren), node.metadata, node.pos)};
			case EIf(_, _, _) | EUnless(_, _, _) | ECase(_, _) | ECond(_) | ETry(_, _, _, _, _):
				// Keep the caller's value-use context when a control-flow node appears in
				// expression lowering. An `if` used as a standalone statement should lower
				// branch mutations as side effects, while an `if` used as a value must keep
				// each branch result intact.
				{prelude: [], value: lowerStatementScope(node, use)};
			case EFn(_):
				{prelude: [], value: lowerStatementScope(node, Value)};
			default:
				{prelude: [], value: node};
		}
	}

	static function lowerReceiverEffect(effect:ReceiverEffectData, use:ExpressionUse, source:ElixirAST):ExprPlan {
		var operationPlan = lowerExpression(effect.operation, Value);
		var shouldWriteBack = switch (effect.writeback) {
			case Never: false;
			case Always: true;
			case WhenDiscarded: use == Discarded;
		};

		return switch (effect.resultShape) {
			case UpdatedReceiver:
				var prelude = operationPlan.prelude.copy();
				var receiverValue = operationPlan.value;
				if (shouldWriteBack) {
					prelude.push(makeASTWithMeta(EMatch(PVar(effect.receiver.name), receiverValue), source.metadata, source.pos));
					receiverValue = use == Discarded ? makeAST(ENil) : makeAST(EVar(effect.receiver.name));
				}
				{prelude: prelude, value: projectValue(effect.valueProjection, makeAST(EVar(effect.receiver.name)), receiverValue, makeAST(ENil))};
			case UpdatedReceiverAndValue:
				var prelude = operationPlan.prelude.copy();
				var tempId = tempCounter++;
				if (use == Discarded && shouldWriteBack && effect.receiver.varId == -1 && effect.valueProjection == CompanionValue) {
					switch (operationPlan.value.def) {
						case ETuple(items) if (items.length == 2):
							// Local postfix mutations such as `score++` produce `{updated, old}` so
							// expression contexts can use the old value. In statement position the old
							// value is unused, and matching `{score, old}` inside an `if` branch makes
							// Elixir warn about a shadowing pattern. Assign only the updated binding so
							// later control-flow passes can hoist the state change correctly.
							prelude.push(makeASTWithMeta(EMatch(PVar(effect.receiver.name), items[0]), source.metadata, source.pos));
							return {prelude: prelude, value: makeAST(ENil)};
						default:
					}
				}
				var updatedName = shouldWriteBack ? effect.receiver.name : 'reflaxe_receiver_updated_${tempId}';
				var companionName = 'reflaxe_receiver_value_${tempId}';
				prelude.push(makeASTWithMeta(EMatch(PTuple([PVar(updatedName), PVar(companionName)]), operationPlan.value), source.metadata, source.pos));
				var updatedValue = makeAST(EVar(updatedName));
				var companionValue = makeAST(EVar(companionName));
				{prelude: prelude, value: use == Discarded ? makeAST(ENil) : projectValue(effect.valueProjection, updatedValue, updatedValue, companionValue)};
		}
	}

	static function projectValue(projection:ReceiverValueProjection, updatedValue:ElixirAST, receiverValue:ElixirAST, companionValue:ElixirAST):ElixirAST {
		return switch (projection) {
			case ReceiverValue: receiverValue;
			case CompanionValue: companionValue;
			case NoValue: makeAST(ENil);
		}
	}

	static function lowerElementList(elements:Array<ElixirAST>, rebuild:Array<ElixirAST>->ElixirAST):ExprPlan {
		var prelude:Array<ElixirAST> = [];
		var values:Array<ElixirAST> = [];
		for (element in elements) {
			var plan = lowerExpression(element, Value);
			prelude = prelude.concat(plan.prelude);
			values.push(plan.value);
		}
		return {prelude: prelude, value: rebuild(values)};
	}

	static function lowerBlockExpression(statements:Array<ElixirAST>, finalUse:ExpressionUse, rebuild:Array<ElixirAST>->ElixirAST):ExprPlan {
		var flattened:Array<ElixirAST> = [];
		var sawPrelude = false;
		for (i in 0...statements.length) {
			var statementUse = i == statements.length - 1 ? finalUse : Discarded;
			var plan = lowerExpression(statements[i], statementUse);
			if (plan.prelude.length > 0)
				sawPrelude = true;
			for (preludeStatement in plan.prelude)
				flattened.push(preludeStatement);
			if (!(statementUse == Discarded && isNil(plan.value) && plan.prelude.length > 0))
				flattened.push(plan.value);
		}

		if (flattened.length == 0)
			return {prelude: [], value: rebuild(flattened)};

		if (!sawPrelude) {
			if (finalUse == Discarded || containsEarlyReturn(flattened))
				return {prelude: [], value: rebuild(flattened)};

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
		prelude.push(makeASTWithMeta(EMatch(PVar(name), value), value != null ? value.metadata : null, value != null ? value.pos : null));
		return makeAST(EVar(name));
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
			case AndAlso | OrElse | And | Or:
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
