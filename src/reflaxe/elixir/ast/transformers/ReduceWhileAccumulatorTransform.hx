package reflaxe.elixir.ast.transformers;

import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirASTHelpers.*;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.analyzers.VarUseAnalyzer;
import reflaxe.elixir.ast.naming.ElixirAtom;

using reflaxe.elixir.ast.ElixirASTTransformer;

/**
 * ReduceWhileAccumulatorTransform: Fixes variable shadowing in reduce_while loops
 * 
 * WHY: When variables are mutated inside Enum.reduce_while, Elixir doesn't allow
 * direct reassignment like `result = result <> "x"`. Instead, mutations must be
 * returned as part of the accumulator tuple {:cont, {new_values...}}.
 * 
 * WHAT: Transforms variable assignments inside reduce_while bodies to proper
 * accumulator updates, eliminating "variable unused" warnings from shadowing.
 * 
 * HOW:
 * - Detects Enum.reduce_while calls with tuple accumulators
 * - Finds variable assignments that shadow accumulator variables
 * - Transforms assignments into accumulator updates
 * - Ensures proper tuple return values with {:cont/:halt, updated_accumulator}
 * - Preserves expression results already owned by an assignment. For example,
 *   a Haxe switch that updates a map inside a loop may lower to
 *   `{local, acc} = case ... -> {local, acc} end`; lifting that RHS again
 *   would replace the tuple with a map and crash the enclosing match.
 * 
 * ARCHITECTURE BENEFITS:
 * - Single Responsibility: Only handles reduce_while accumulator threading
 * - Generates idiomatic Elixir: Proper functional accumulator patterns
 * - Eliminates warnings: No more variable shadowing issues
 * - Preserves semantics: Maintains correct execution order
 * 
 * EDGE CASES:
 * - Nested reduce_while calls
 * - Multiple variable mutations in one iteration
 * - Conditional mutations (inside if/case)
 * - Early returns with :halt
 *
 * EXAMPLES
 * Haxe:
 *   var users = [];
 *   for (u in 0...n) users.push(u);
 * Elixir (after lowering, before):
 *   Enum.reduce_while(..., {users}, fn _, {users} -> {:cont, {users}} end)
 * Elixir (after):
 *   {users} = Enum.reduce_while(...)
 */
@:nullSafety(Off)
class ReduceWhileAccumulatorTransform {
	static inline var CONTINUE_TAG:ElixirAtom = ElixirAtom.raw("__reflaxe_continue__");

	/**
	 * Main transformation pass for fixing reduce_while accumulators
	 */
	public static function reduceWhileAccumulatorPass(ast:ElixirAST):ElixirAST {
		#if debug_reduce_while_transform
		#end

		return transformReduceWhile(ast);
	}

	static function transformReduceWhile(node:ElixirAST):ElixirAST {
		// First recursively transform children
		var transformedNode = ElixirASTTransformer.transformAST(node, transformReduceWhile);

		// Handle null nodes (which can indicate removed nodes)
		if (transformedNode == null) {
			return null;
		}

		// Then check if this is a reduce_while that needs transformation
		switch (transformedNode.def) {
			case ERemoteCall(module, "reduce_while", args) if (isEnumModule(module)):
				#if debug_reduce_while_transform
				#end

				if (args.length >= 3) {
					var collection = args[0];
					var initialAcc = args[1];
					var fnArg = args[2];

					// Check if the function has accumulator variables
					switch (fnArg.def) {
						case EFn(clauses):
							var transformedClauses = [];
							for (clause in clauses) {
								var transformedClause = transformReduceWhileClause(clause, initialAcc);
								transformedClauses.push(transformedClause);
							}

							// Return the transformed reduce_while
							return makeAST(ERemoteCall(module, "reduce_while", [collection, initialAcc, makeAST(EFn(transformedClauses))]));

						default:
							// Not a function literal, return as-is
							return transformedNode;
					}
				}

			default:
				// Not a reduce_while call
		}

		return transformedNode;
	}

	/**
	 * Transform a single clause of the reduce_while function
	 */
	static function transformReduceWhileClause(clause:{args:Array<EPattern>, guard:Null<ElixirAST>, body:ElixirAST},
			initialAcc:ElixirAST):{args:Array<EPattern>, guard:Null<ElixirAST>, body:ElixirAST} {
		// Extract accumulator variable names from the pattern
		var accVarNames = extractAccumulatorVars(clause.args);

		if (accVarNames.length == 0) {
			// No accumulator variables to track
			return clause;
		}

		#if debug_reduce_while_transform
		#end

		// Map outer accumulator locals (from the initial accumulator expression) to the reducer's
		// accumulator binder vars (often prefixed like `acc_names`). This lets us treat assignments
		// to the outer locals as accumulator updates instead of unrelated shadowed locals.
		var outerToAccAliases = buildOuterToAccumulatorAliases(initialAcc, accVarNames);

		// Nested loops are lowered to nested Enum.reduce_while calls. Transform those
		// inner reducers first, otherwise the outer reducer pass treats them as opaque
		// function calls and misses loop-local mutations such as an inner `y++`.
		var bodyWithNestedReducers = transformReduceWhile(clause.body);

		// Transform the body to handle variable mutations properly
		var transformedBody = transformClauseBody(bodyWithNestedReducers, accVarNames, outerToAccAliases);

		return {
			args: clause.args,
			guard: clause.guard,
			body: transformedBody
		};
	}

	/**
	 * Extract accumulator variable names from function arguments
	 */
	static function extractAccumulatorVars(args:Array<EPattern>):Array<String> {
		var varNames = [];

		// Usually pattern is [_, {var1, var2, ...}] for reduce_while
		if (args.length >= 2) {
			collectAccumulatorPatternVars(args[1], varNames);
		}

		return varNames;
	}

	static function collectAccumulatorPatternVars(pattern:EPattern, out:Array<String>):Void {
		switch (pattern) {
			case PTuple([PLiteral(tag), payload]) if (isContinueTagAst(tag)):
				collectAccumulatorPatternVars(payload, out);
			case PTuple(patterns):
				for (p in patterns)
					collectAccumulatorPatternVars(p, out);
			case PVar(name):
				out.push(name);
			default:
		}
	}

	/**
	 * Transform the clause body to properly handle accumulator updates
	 */
	static function transformClauseBody(body:ElixirAST, accVarNames:Array<String>, outerToAccAliases:Map<String, String>):ElixirAST {
		// Deep transform to handle nested structures
		return transformBodyRecursive(body, accVarNames, new Map<String, ElixirAST>(), false, outerToAccAliases);
	}

	static function transformBodyRecursive(body:ElixirAST, accVarNames:Array<String>, accUpdates:Map<String, ElixirAST>, preserveAssignments:Bool = false,
			outerToAccAliases:Map<String, String> = null):ElixirAST {
		if (body == null)
			return null;

		function resolveAccumulatorName(varName:String):Null<String> {
			if (varName == null)
				return null;
			if (accVarNames.indexOf(varName) >= 0)
				return varName;
			var baseVarName = varName.length > 1 && varName.charAt(0) == "_" ? varName.substr(1) : varName;
			if (accVarNames.indexOf(baseVarName) >= 0)
				return baseVarName;
			if (outerToAccAliases != null && outerToAccAliases.exists(varName)) {
				var mapped = outerToAccAliases.get(varName);
				if (mapped != null && accVarNames.indexOf(mapped) >= 0)
					return mapped;
			}
			if (outerToAccAliases != null && baseVarName != varName && outerToAccAliases.exists(baseVarName)) {
				var mapped = outerToAccAliases.get(baseVarName);
				if (mapped != null && accVarNames.indexOf(mapped) >= 0)
					return mapped;
			}
			return null;
		}

		function rewriteAliasedVarRefs(expr:ElixirAST):ElixirAST {
			if (expr == null || outerToAccAliases == null)
				return expr;
			return ElixirASTTransformer.transformAST(expr, function(n:ElixirAST):ElixirAST {
				return switch (n.def) {
					case EVar(name) if (outerToAccAliases.exists(name)):
						var mapped = outerToAccAliases.get(name);
						mapped != null ? makeAST(EVar(mapped)) : n;
					default:
						n;
				}
			});
		}

		function rewriteAccumulatorVarRefs(expr:ElixirAST, sourceName:String, accName:String):ElixirAST {
			var aliased = rewriteAliasedVarRefs(expr);
			if (aliased == null || sourceName == null || accName == null)
				return aliased;
			var sourceBaseName = sourceName.length > 1 && sourceName.charAt(0) == "_" ? sourceName.substr(1) : sourceName;
			return ElixirASTTransformer.transformAST(aliased, function(n:ElixirAST):ElixirAST {
				return switch (n.def) {
					case EVar(name) if (name == sourceName || name == sourceBaseName):
						makeAST(EVar(accName));
					default:
						n;
				}
			});
		}

		function rewritePostfixValue(expr:ElixirAST, sourceName:String, accName:String):ElixirAST {
			var sourceBaseName = sourceName.length > 1 && sourceName.charAt(0) == "_" ? sourceName.substr(1) : sourceName;
			return switch (expr.def) {
				case EVar(name) if (name == sourceName || name == sourceBaseName):
					makeAST(EVar(accName));
				default:
					rewriteAccumulatorVarRefs(expr, sourceName, accName);
			};
		}

		// Convert a branch body into an expression that yields the updated accumulator variable,
		// while preserving side effects and without leaving rebinding assignments behind.
		inline function branchToAccumulatorValue(branchBody:ElixirAST, accVarName:String):ElixirAST {
			var branchUpdates = new Map<String, ElixirAST>();
			var transformedBranch = transformBodyRecursive(branchBody, accVarNames, branchUpdates, false, outerToAccAliases);
			var updatedValue = branchUpdates.exists(accVarName) ? branchUpdates.get(accVarName) : makeAST(EVar(accVarName));
			return switch (transformedBranch.def) {
				case EBlock(stmts):
					makeAST(EBlock(stmts.concat([updatedValue])));
				case EDo(stmts2):
					makeAST(EBlock(stmts2.concat([updatedValue])));
				case ENil:
					updatedValue;
				default:
					makeAST(EBlock([transformedBranch, updatedValue]));
			};
		}

		switch (body.def) {
			case EParen(inner):
				var transformedInner = transformBodyRecursive(inner, accVarNames, accUpdates, preserveAssignments, outerToAccAliases);
				return makeASTWithMeta(EParen(transformedInner), body.metadata, body.pos);

			case ETry(tryBody, rescueClauses, catchClauses, afterBlock, elseBlock):
				// Preserve try/catch structure while still rewriting accumulator assignments
				// inside the try body (common for break/continue lowering).
				//
				// IMPORTANT:
				// Reducer bodies lowered from `for` loops are typically wrapped in `try/catch` to
				// support break/continue semantics. In that shape, we must preserve explicit
				// accumulator rebindings inside the try body; relying on "update substitution" into
				// the final `{:cont/:halt, acc}` tuple is brittle and can erase the reducer body when
				// nested control-flow is involved.
				//
				// So inside ETry we always preserve assignments, and allow the final return tuple to
				// simply reference the accumulator vars (which now hold the updated values).
				var transformedTryBody = transformBodyRecursive(tryBody, accVarNames, accUpdates.copy(), true, outerToAccAliases);
				var transformedRescue = rescueClauses == null ? [] : [
					for (r in rescueClauses)
						{
							pattern: r.pattern,
							varName: r.varName,
							body: transformBodyRecursive(r.body, accVarNames, accUpdates.copy(), true, outerToAccAliases)
						}
				];
				var transformedCatch = catchClauses == null ? [] : [
					for (c in catchClauses)
						{
							kind: c.kind,
							pattern: c.pattern,
							body: transformBodyRecursive(c.body, accVarNames, accUpdates.copy(), true, outerToAccAliases)
						}
				];
				var transformedAfter = afterBlock != null ? transformBodyRecursive(afterBlock, accVarNames, accUpdates.copy(), true, outerToAccAliases) : null;
				var transformedElse = elseBlock != null ? transformBodyRecursive(elseBlock, accVarNames, accUpdates.copy(), true, outerToAccAliases) : null;
				return makeAST(ETry(transformedTryBody, transformedRescue, transformedCatch, transformedAfter, transformedElse));

			case EIf(condition, thenBranch, elseBranch):
				// Do not value-lift assignments across reducer control transfer. Return tuples and
				// carried break/continue throws terminate the current reducer path.
				var hasReturnTuple = containsReducerControlTransfer(thenBranch)
					|| (elseBranch != null && containsReducerControlTransfer(elseBranch));

				#if debug_ast_transformer trace('[DEBUG] EIf processing - hasReturnTuple: $hasReturnTuple'); #end
				#if debug_ast_transformer trace('[DEBUG] thenBranch containsReducerControlTransfer: ${containsReducerControlTransfer(thenBranch)}'); #end
				if (elseBranch != null) {
					#if debug_ast_transformer trace('[DEBUG] elseBranch containsReducerControlTransfer: ${containsReducerControlTransfer(elseBranch)}'); #end
				}

				if (hasReturnTuple) {
					// This if-expression is the lambda's main control flow
					// Preserve it and recursively transform branches WITHOUT removing assignments
					#if debug_ast_transformer trace('[XRay ReduceWhile] Preserving if-expression with return tuples (main control flow)'); #end

					var transformedThen = transformBodyRecursive(thenBranch, accVarNames, accUpdates.copy(), true, outerToAccAliases);
					var transformedElse = elseBranch != null ? transformBodyRecursive(elseBranch, accVarNames, accUpdates.copy(), true,
						outerToAccAliases) : null;
					return makeAST(EIf(condition, transformedThen, transformedElse));
				}

				// Check if this if statement contains accumulator assignments
				var hasAccAssignments = checkForAccumulatorAssignments(thenBranch, accVarNames, outerToAccAliases)
					|| (elseBranch != null && checkForAccumulatorAssignments(elseBranch, accVarNames, outerToAccAliases));

				if (hasAccAssignments) {
					// This if contains accumulator updates (often nested). Rewrite it into an explicit
					// accumulator rebinding:
					//
					//   acc = if cond do ... updated acc ... else acc end
					//
					// This avoids erasing the reducer body (no "empty block" placeholders) and is robust
					// inside ETry-wrapped reducers.
					var resultVarName = findAccumulatorVarInIf(thenBranch, elseBranch, accVarNames, outerToAccAliases);
					if (resultVarName != null) {
						var rhs = makeAST(EIf(condition, branchToAccumulatorValue(thenBranch, resultVarName),
							elseBranch != null ? branchToAccumulatorValue(elseBranch, resultVarName) : makeAST(EVar(resultVarName))));
						return makeAST(EBinary(Match, makeAST(EVar(resultVarName)), rhs));
					}
				}

				// Regular if without accumulator assignments
				var transformedThen = transformBodyRecursive(thenBranch, accVarNames, accUpdates.copy(), false, outerToAccAliases);
				var transformedElse = elseBranch != null ? transformBodyRecursive(elseBranch, accVarNames, accUpdates.copy(), false, outerToAccAliases) : null;
				return makeAST(EIf(condition, transformedThen, transformedElse));

			case ECase(expr, branches):
				var caseHasReturnTuple = false;
				for (branch in branches) {
					if (containsReducerControlTransfer(branch.body)) {
						caseHasReturnTuple = true;
						break;
					}
				}
				if (caseHasReturnTuple) {
					var transformedBranches = [];
					for (branch in branches) {
						transformedBranches.push({
							pattern: branch.pattern,
							guard: branch.guard,
							body: transformBodyRecursive(branch.body, accVarNames, accUpdates.copy(), true, outerToAccAliases)
						});
					}
					return makeAST(ECase(expr, transformedBranches));
				}

				// Handle case statements with accumulator updates
				var hasAccAssignments = false;
				var accVarName:String = null;

				// Check if any branch contains accumulator assignments
				for (branch in branches) {
					if (checkForAccumulatorAssignments(branch.body, accVarNames, outerToAccAliases)) {
						hasAccAssignments = true;
						// Find which accumulator variable is being assigned
						accVarName = findAssignedAccumulator(branch.body, accVarNames, outerToAccAliases);
						if (accVarName != null)
							break;
					}
				}

				if (hasAccAssignments && accVarName != null) {
					// Transform case branches to return values instead of assigning.
					// When we are preserving assignments (main control-flow with return tuples),
					// we cannot rely on update-substitution into {:cont/:halt, acc} because that
					// would double-apply updates. Instead, rewrite to a direct rebinding:
					//
					//   acc = case ... do
					//     {:some, v} -> Map.put(acc, k, v)
					//     {:none} -> acc
					//   end
					//
					// This avoids Elixir's "unused/shadowed variable" warnings inside clause bodies
					// and keeps the accumulator threaded correctly within the reducer.
					var transformedBranches = [];
					for (branch in branches) {
						var extracted = extractValueFromAssignment(branch.body, accVarName);
						var transformedBody = extracted;
						if (transformedBody == branch.body) {
							// No assignment in this branch: preserve side effects, but ensure we
							// return the accumulator unchanged so all branches unify.
							var inner = transformBodyRecursive(branch.body, accVarNames, accUpdates.copy(), preserveAssignments, outerToAccAliases);
							if (preserveAssignments) {
								transformedBody = switch (inner.def) {
									case EBlock(sts): makeAST(EBlock(sts.concat([makeAST(EVar(accVarName))])));
									case EDo(sts2): makeAST(EBlock(sts2.concat([makeAST(EVar(accVarName))])));
									case ENil: makeAST(EVar(accVarName));
									default: makeAST(EBlock([inner, makeAST(EVar(accVarName))]));
								};
							} else {
								transformedBody = inner;
							}
						}
						transformedBranches.push({
							pattern: branch.pattern,
							guard: branch.guard,
							body: transformedBody
						});
					}

					var transformedCase = makeAST(ECase(expr, transformedBranches));

					if (preserveAssignments) {
						return makeAST(EBinary(Match, makeAST(EVar(accVarName)), transformedCase));
					}

					// Non-control-flow context: store the case expression as an update and splice it
					// into the next {:cont/:halt, acc} tuple.
					accUpdates.set(accVarName, transformedCase);

					#if debug_reduce_while_transform
					#end

					return makeAST(EBlock([]));
				} else {
					// Regular case without accumulator assignments
					var transformedBranches = [];
					for (branch in branches) {
						transformedBranches.push({
							pattern: branch.pattern,
							guard: branch.guard,
							body: transformBodyRecursive(branch.body, accVarNames, accUpdates.copy(), false, outerToAccAliases)
						});
					}
					return makeAST(ECase(expr, transformedBranches));
				}

			case EMatch(pattern, value):
				// The assignment already owns its result, including a state tuple from
				// ControlFlowStateHoist. Do not lift its RHS again as a statement:
				// {local, acc} = case ... -> {local, acc} end must not return only acc.
				// Nested reducers still need their own independently scoped processing.
				return makeAST(EMatch(pattern, transformReduceWhile(value)));

			case EBinary(Match, left, value):
				return makeAST(EBinary(Match, left, transformReduceWhile(value)));

			case ERemoteCall(module, "reduce_while", args) if (isEnumModule(module)):
				return transformReduceWhile(body);

			case EBlock(exprs) | EDo(exprs):
				var isDo = switch (body.def) {
					case EDo(_): true;
					default: false;
				};
				// Process block expressions
				var transformedExprs = [];
				var blockPreserveAssignments = preserveAssignments
					|| shouldPreserveAssignmentsInBlock(exprs, accVarNames, outerToAccAliases, resolveAccumulatorName);
				// IMPORTANT:
				// `accUpdates` is the mutable "thread" used to communicate accumulator updates to
				// enclosing transforms (notably `branchToAccumulatorValue`). Copying here prevents
				// nested transforms from observing updates, which can erase reducer logic by making
				// branches appear to leave the accumulator unchanged.
				var localUpdates = accUpdates;

				for (i in 0...exprs.length) {
					var expr = exprs[i];
					var coreExpr = unwrapParens(expr);

					// Check if this is an assignment to an accumulator variable
					switch (coreExpr.def) {
						case EReceiverEffect(effect):
							var accNameEffect = resolveAccumulatorName(effect.receiver.name);
							if (accNameEffect == null || effect.resultShape != UpdatedReceiverAndValue) {
								var transformedEffect = transformBodyRecursive(expr, accVarNames, localUpdates, blockPreserveAssignments, outerToAccAliases);
								if (transformedEffect != null)
									transformedExprs.push(transformedEffect);
								continue;
							}

							switch (effect.operation.def) {
								case ETuple([updatedValue, expressionValue]):
									// Some receiver effects reach this pass before ReceiverEffectLowering
									// has turned them into a match. Handle that semantic node directly,
									// otherwise a loop-local `i++` can update the outer `i` instead of the
									// reducer accumulator `acc_i`.
									var rewrittenUpdatedValue = rewriteAccumulatorVarRefs(updatedValue, effect.receiver.name, accNameEffect);
									if (blockPreserveAssignments) {
										localUpdates.remove(accNameEffect);
										transformedExprs.push(makeAST(EMatch(PVar(accNameEffect), rewrittenUpdatedValue)));
									} else {
										localUpdates.set(accNameEffect, rewrittenUpdatedValue);
									}
								default:
									var transformedEffect = transformBodyRecursive(expr, accVarNames, localUpdates, blockPreserveAssignments,
										outerToAccAliases);
									if (transformedEffect != null) transformedExprs.push(transformedEffect);
							}

						case EMatch(PTuple([PVar(varName), PVar(valueName)]), {def: ETuple([updatedValue, expressionValue])}):
							var accNameTuple = resolveAccumulatorName(varName);
							if (accNameTuple == null) {
								var transformedTuple = transformBodyRecursive(expr, accVarNames, localUpdates, blockPreserveAssignments, outerToAccAliases);
								if (transformedTuple != null)
									transformedExprs.push(transformedTuple);
								continue;
							}

							// Haxe postfix mutation in a value expression lowers to:
							//   {outer_var, value_tmp} = {outer_var + 1, outer_var}
							// Inside Enum.reduce_while, `outer_var` is really part of the
							// accumulator tuple. Keep the expression temp as a local binding,
							// and thread the updated value through the reducer accumulator.
							var rewrittenUpdatedValue = rewriteAccumulatorVarRefs(updatedValue, varName, accNameTuple);
							var rewrittenExpressionValue = rewritePostfixValue(expressionValue, varName, accNameTuple);

							transformedExprs.push(makeAST(EMatch(PVar(valueName), rewrittenExpressionValue)));
							if (blockPreserveAssignments) {
								localUpdates.remove(accNameTuple);
								transformedExprs.push(makeAST(EMatch(PVar(accNameTuple), rewrittenUpdatedValue)));
							} else {
								localUpdates.set(accNameTuple, rewrittenUpdatedValue);
							}

						case EBinary(Match, {def: ETuple([{def: EVar(varName)}, {def: EVar(valueName)}])}, {def: ETuple([updatedValue, expressionValue])}):
							var accNameTuple = resolveAccumulatorName(varName);
							if (accNameTuple == null) {
								var transformedTuple = transformBodyRecursive(expr, accVarNames, localUpdates, blockPreserveAssignments, outerToAccAliases);
								if (transformedTuple != null)
									transformedExprs.push(transformedTuple);
								continue;
							}

							// Some cleanup passes represent the same postfix mutation as a binary
							// match instead of an EMatch pattern. Treat both shapes the same so a
							// loop-local `i++` updates the reducer accumulator, not the outer `i`.
							var rewrittenUpdatedValue = rewriteAccumulatorVarRefs(updatedValue, varName, accNameTuple);
							var rewrittenExpressionValue = rewritePostfixValue(expressionValue, varName, accNameTuple);

							transformedExprs.push(makeAST(EMatch(PVar(valueName), rewrittenExpressionValue)));
							if (blockPreserveAssignments) {
								localUpdates.remove(accNameTuple);
								transformedExprs.push(makeAST(EMatch(PVar(accNameTuple), rewrittenUpdatedValue)));
							} else {
								localUpdates.set(accNameTuple, rewrittenUpdatedValue);
							}

						case EMatch(PVar(varName), value):
							var accName = resolveAccumulatorName(varName);
							if (accName == null) {
								var transformed = transformBodyRecursive(expr, accVarNames, localUpdates, blockPreserveAssignments, outerToAccAliases);
								if (transformed != null)
									transformedExprs.push(transformed);
								continue;
							}
							var rewrittenValue = rewriteAliasedVarRefs(value);

							if (blockPreserveAssignments) {
								localUpdates.remove(accName);
								transformedExprs.push(makeAST(EMatch(PVar(accName), rewrittenValue)));
							} else {
								// Store the update - we'll use it when we see the return tuple
								localUpdates.set(accName, rewrittenValue);
							}
						case EBinary(Match, {def: EVar(varName)}, value):
							var accName2 = resolveAccumulatorName(varName);
							if (accName2 == null) {
								var transformed2 = transformBodyRecursive(expr, accVarNames, localUpdates, blockPreserveAssignments, outerToAccAliases);
								if (transformed2 != null)
									transformedExprs.push(transformed2);
								continue;
							}
							var rewrittenValue2 = rewriteAliasedVarRefs(value);
							if (blockPreserveAssignments) {
								localUpdates.remove(accName2);
								transformedExprs.push(makeAST(EBinary(Match, makeAST(EVar(accName2)), rewrittenValue2)));
							} else {
								localUpdates.set(accName2, rewrittenValue2);
							}

						case ETuple([atom, accTuple]):
							// This is a return statement {:cont, acc} or {:halt, acc}
							switch (atom.def) {
								// OR patterns like "cont" | "halt" don't work with abstract types, use guard clause instead
								case EAtom(atom) if (atom == "cont" || atom == "halt"):
									// Build new accumulator with updates
									// IMPORTANT:
									// When `blockPreserveAssignments` is true, accumulator assignments were kept in the
									// block (to preserve control-flow shapes). In that case the accumulator vars
									// already hold the updated values, and substituting RHS expressions into the
									// return tuple can silently change semantics:
									//   acc_len = acc_len + n
									//   {:cont, {acc_len}}  -- correct
									// would become:
									//   {:cont, {acc_len + n}} -- double-add (incorrect)
									// So only apply RHS-substitution when we *removed* the assignments.
									var newAcc = blockPreserveAssignments ? accTuple : applyAccumulatorUpdates(accTuple, accVarNames, localUpdates);
									var updatedTuple = makeAST(ETuple([makeAST(EAtom(atom)), newAcc]));
									transformedExprs.push(rewrapParens(expr, updatedTuple));

								default:
									transformedExprs.push(expr);
							}

						default:
							// Recursively transform other expressions
							var transformed = transformBodyRecursive(expr, accVarNames, localUpdates, blockPreserveAssignments, outerToAccAliases);
							// Only add non-null results
							if (transformed != null) {
								transformedExprs.push(transformed);
							}
					}
				}

				return isDo ? makeASTWithMeta(EDo(transformedExprs), body.metadata,
					body.pos) : makeASTWithMeta(EBlock(transformedExprs), body.metadata, body.pos);

			case ETuple([atom, accTuple]):
				// Direct return of {:cont/:halt, accumulator}
				switch (atom.def) {
					// OR patterns like "cont" | "halt" don't work with abstract types, use guard clause instead
					case EAtom(atom) if (atom == "cont" || atom == "halt"):
						// Apply any accumulated updates
						var newAcc = preserveAssignments ? accTuple : applyAccumulatorUpdates(accTuple, accVarNames, accUpdates);
						return makeAST(ETuple([makeAST(EAtom(atom)), newAcc]));
					default:
						return body;
				}

			default:
				// For other patterns, return as-is
				return body;
		}
	}

	static function buildOuterToAccumulatorAliases(initialAcc:ElixirAST, accVarNames:Array<String>):Map<String, String> {
		var out:Map<String, String> = new Map();
		if (initialAcc == null || initialAcc.def == null)
			return out;
		if (accVarNames == null || accVarNames.length == 0)
			return out;

		var initialPayload = unwrapContinueState(initialAcc);
		var elems:Array<ElixirAST> = switch (initialPayload.def) {
			case ETuple(items): items;
			default: [initialPayload];
		};
		if (elems == null || elems.length != accVarNames.length)
			return out;

		for (i in 0...elems.length) {
			var e = elems[i];
			if (e == null || e.def == null)
				continue;
			switch (e.def) {
				case EVar(name):
					var mapped = accVarNames[i];
					if (name != null && mapped != null && name != mapped)
						out.set(name, mapped);
				default:
			}
		}

		return out;
	}

	static function unwrapContinueState(ast:ElixirAST):ElixirAST {
		if (ast == null || ast.def == null)
			return ast;
		return switch (ast.def) {
			case ETuple([tag, payload]) if (isContinueTagAst(tag)):
				payload;
			default:
				ast;
		};
	}

	static function isContinueTagAst(ast:ElixirAST):Bool {
		if (ast == null || ast.def == null)
			return false;
		return switch (ast.def) {
			case EAtom(v): v == CONTINUE_TAG;
			default: false;
		};
	}

	/**
	 * Apply accumulator updates to the return tuple
	 */
	static function applyAccumulatorUpdates(accTuple:ElixirAST, varNames:Array<String>, updates:Map<String, ElixirAST>):ElixirAST {
		// Check if updates map has any entries
		var hasUpdates = false;
		for (key in updates.keys()) {
			hasUpdates = true;
			break;
		}

		if (!hasUpdates) {
			return accTuple;
		}

		switch (accTuple.def) {
			case ETuple([tag, payload]) if (isContinueTagAst(tag)):
				return makeAST(ETuple([tag, applyAccumulatorUpdates(payload, varNames, updates)]));

			case ETuple(elements):
				// Update tuple elements
				var newElements = [];
				for (i in 0...elements.length) {
					if (i < varNames.length && updates.exists(varNames[i])) {
						newElements.push(updates.get(varNames[i]));
					} else {
						newElements.push(elements[i]);
					}
				}
				return makeAST(ETuple(newElements));

			case EVar(name) if (updates.exists(name)):
				// Single variable accumulator
				return updates.get(name);

			default:
				return accTuple;
		}
	}

	/**
	 * Build an updated accumulator tuple with new values
	 */
	static function buildUpdatedAccumulator(varNames:Array<String>, updates:Map<String, ElixirAST>):ElixirAST {
		var accValues = [];

		for (varName in varNames) {
			if (updates.exists(varName)) {
				// Use the updated value
				accValues.push(updates.get(varName));
			} else {
				// Use the original variable
				accValues.push(makeAST(EVar(varName)));
			}
		}

		// Handle the simple case of a single variable
		if (accValues.length == 1) {
			return accValues[0];
		}

		// Return as tuple for multiple values
		return makeAST(ETuple(accValues));
	}

	/**
	 * Detect a reducer control transfer that forbids moving prior state updates past it.
	 *
	 * WHAT
	 * - Recognizes `{:cont/:halt, state}` returns and compiler-owned break/continue throws.
	 *
	 * WHY
	 * - Accumulator value lifting normally turns branch assignments into one terminal expression.
	 * - Moving an update after `throw({:continue, state})` makes it unreachable and carries stale
	 *   state, violating Haxe source order.
	 *
	 * HOW
	 * - Recurses through blocks, conditionals, and cases used as reducer branch bodies.
	 * - Matches only the compiler loop-control atom/tuple payloads; ordinary raised Haxe exceptions
	 *   remain on the normal exception path.
	 *
	 * EXAMPLES
	 * - `errors.push(message); continue;` keeps the `errors` rebind before the carrier throw.
	 * - `{:halt, state}` remains a terminal reducer path.
	 */
	static function unwrapParens(node:ElixirAST):ElixirAST {
		var current = node;
		while (current != null && current.def != null) {
			switch (current.def) {
				case EParen(inner) if (inner != null):
					current = inner;
				default:
					return current;
			}
		}
		return current;
	}

	static function rewrapParens(original:ElixirAST, replacement:ElixirAST):ElixirAST {
		if (original == null || original.def == null)
			return replacement;
		return switch (original.def) {
			case EParen(inner):
				makeASTWithMeta(EParen(rewrapParens(inner, replacement)), original.metadata, original.pos);
			default:
				replacement;
		};
	}

	static function isDirectControlTuple(node:ElixirAST):Bool {
		var core = unwrapParens(node);
		if (core == null || core.def == null)
			return false;
		return switch (core.def) {
			case ETuple([atom, _]):
				switch (atom.def) {
					case EAtom(a) if (a == "cont" || a == "halt"): true;
					default: false;
				}
			default:
				false;
		};
	}

	static function resolveAccName(varName:String, accVarNames:Array<String>, outerToAccAliases:Map<String, String>):Null<String> {
		if (varName == null)
			return null;
		if (accVarNames.indexOf(varName) >= 0)
			return varName;
		var baseVarName = varName.length > 1 && varName.charAt(0) == "_" ? varName.substr(1) : varName;
		if (accVarNames.indexOf(baseVarName) >= 0)
			return baseVarName;
		if (outerToAccAliases != null && outerToAccAliases.exists(varName)) {
			var mapped = outerToAccAliases.get(varName);
			if (mapped != null && accVarNames.indexOf(mapped) >= 0)
				return mapped;
		}
		if (outerToAccAliases != null && baseVarName != varName && outerToAccAliases.exists(baseVarName)) {
			var mappedBase = outerToAccAliases.get(baseVarName);
			if (mappedBase != null && accVarNames.indexOf(mappedBase) >= 0)
				return mappedBase;
		}
		return null;
	}

	static function collectPatternAssignedAccumulators(pattern:EPattern, accVarNames:Array<String>, outerToAccAliases:Map<String, String>,
			out:Map<String, Bool>):Void {
		if (pattern == null)
			return;
		switch (pattern) {
			case PVar(name):
				var acc = resolveAccName(name, accVarNames, outerToAccAliases);
				if (acc != null)
					out.set(acc, true);
			case PAlias(name, inner):
				var acc = resolveAccName(name, accVarNames, outerToAccAliases);
				if (acc != null)
					out.set(acc, true);
				collectPatternAssignedAccumulators(inner, accVarNames, outerToAccAliases, out);
			case PTuple(elems) | PList(elems):
				if (elems != null)
					for (elem in elems)
						collectPatternAssignedAccumulators(elem, accVarNames, outerToAccAliases, out);
			case PCons(head, tail):
				collectPatternAssignedAccumulators(head, accVarNames, outerToAccAliases, out);
				collectPatternAssignedAccumulators(tail, accVarNames, outerToAccAliases, out);
			case PMap(pairs):
				if (pairs != null)
					for (pair in pairs)
						collectPatternAssignedAccumulators(pair.value, accVarNames, outerToAccAliases, out);
			case PStruct(_, fields):
				if (fields != null)
					for (field in fields)
						collectPatternAssignedAccumulators(field.value, accVarNames, outerToAccAliases, out);
			case PBinary(segments):
				if (segments != null)
					for (seg in segments)
						collectPatternAssignedAccumulators(seg.pattern, accVarNames, outerToAccAliases, out);
			default:
		}
	}

	static function collectLhsAssignedAccumulators(lhs:ElixirAST, accVarNames:Array<String>, outerToAccAliases:Map<String, String>,
			out:Map<String, Bool>):Void {
		if (lhs == null || lhs.def == null)
			return;
		switch (lhs.def) {
			case EParen(inner):
				collectLhsAssignedAccumulators(inner, accVarNames, outerToAccAliases, out);
			case EVar(name):
				var acc = resolveAccName(name, accVarNames, outerToAccAliases);
				if (acc != null)
					out.set(acc, true);
			case ETuple(elems) | EList(elems):
				if (elems != null)
					for (elem in elems)
						collectLhsAssignedAccumulators(elem, accVarNames, outerToAccAliases, out);
			case EBinary(Match, left, right):
				collectLhsAssignedAccumulators(left, accVarNames, outerToAccAliases, out);
				collectLhsAssignedAccumulators(right, accVarNames, outerToAccAliases, out);
			default:
		}
	}

	static function collectAssignedAccumulators(node:ElixirAST, accVarNames:Array<String>, outerToAccAliases:Map<String, String>, out:Map<String, Bool>):Void {
		if (node == null || node.def == null)
			return;
		switch (node.def) {
			case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _):
				return;
			case EParen(inner):
				collectAssignedAccumulators(inner, accVarNames, outerToAccAliases, out);
			case EMatch(pattern, _):
				collectPatternAssignedAccumulators(pattern, accVarNames, outerToAccAliases, out);
			case EBinary(Match, lhs, _):
				collectLhsAssignedAccumulators(lhs, accVarNames, outerToAccAliases, out);
			case EReceiverEffect(effect) if (effect.resultShape == UpdatedReceiverAndValue):
				var acc = resolveAccName(effect.receiver.name, accVarNames, outerToAccAliases);
				if (acc != null)
					out.set(acc, true);
			case EBlock(exprs) | EDo(exprs):
				if (exprs != null)
					for (expr in exprs)
						collectAssignedAccumulators(expr, accVarNames, outerToAccAliases, out);
			case EIf(_, thenBranch, elseBranch):
				collectAssignedAccumulators(thenBranch, accVarNames, outerToAccAliases, out);
				if (elseBranch != null)
					collectAssignedAccumulators(elseBranch, accVarNames, outerToAccAliases, out);
			case EUnless(_, branch, elseBranch):
				collectAssignedAccumulators(branch, accVarNames, outerToAccAliases, out);
				if (elseBranch != null)
					collectAssignedAccumulators(elseBranch, accVarNames, outerToAccAliases, out);
			case ECase(_, branches):
				if (branches != null)
					for (branch in branches)
						collectAssignedAccumulators(branch.body, accVarNames, outerToAccAliases, out);
			case ECond(clauses):
				if (clauses != null)
					for (clause in clauses)
						collectAssignedAccumulators(clause.body, accVarNames, outerToAccAliases, out);
			case ETry(tryBody, rescueClauses, catchClauses, afterBlock, elseBlock):
				collectAssignedAccumulators(tryBody, accVarNames, outerToAccAliases, out);
				if (rescueClauses != null)
					for (r in rescueClauses)
						collectAssignedAccumulators(r.body, accVarNames, outerToAccAliases, out);
				if (catchClauses != null)
					for (c in catchClauses)
						collectAssignedAccumulators(c.body, accVarNames, outerToAccAliases, out);
				if (afterBlock != null)
					collectAssignedAccumulators(afterBlock, accVarNames, outerToAccAliases, out);
				if (elseBlock != null)
					collectAssignedAccumulators(elseBlock, accVarNames, outerToAccAliases, out);
			default:
		}
	}

	/**
	 * Decide whether accumulator assignments in `exprs` must stay materialized as Elixir rebindings
	 * instead of being elided into a deferred `localUpdates` map.
	 *
	 * WHAT
	 * - Returns true when any non-tuple statement in `exprs` owns a `try` or reducer control transfer
	 *   (such as an early-return `if`/`case` producing `{:halt, {:__reflaxe_return__, ...}}` or
	 *   `{:cont, ...}`), when the same accumulator is assigned twice, or when a later statement
	 *   reads or branches on a previously assigned accumulator.
	 *
	 * WHY
	 * - Nested `EIf`, `ECase`, and `ETry` with control transfers switch recursive traversal to
	 *   `preserveAssignments = true` and skip `applyAccumulatorUpdates`. Eliding an earlier
	 *   accumulator assignment before them drops the update silently (e.g. `n++; if (x > 5) return ...`).
	 * - A subsequent condition, return expression, or second update that reads the accumulator
	 *   likewise needs the binding materialized in source order.
	 */
	static function shouldPreserveAssignmentsInBlock(exprs:Array<ElixirAST>, accVarNames:Array<String>, outerToAccAliases:Map<String, String>,
			resolveAccumulatorName:String->Null<String>):Bool {
		if (exprs == null || exprs.length == 0)
			return false;

		var pendingAccs:Map<String, Bool> = new Map();
		var pendingNames:Map<String, Bool> = new Map();
		var hasPending = false;

		function recordPending(accName:String, rawName:String):Void {
			pendingAccs.set(accName, true);
			pendingNames.set(accName, true);
			if (rawName != null && rawName.length > 0)
				pendingNames.set(rawName, true);
			if (outerToAccAliases != null) {
				for (outer => mapped in outerToAccAliases) {
					if (mapped == accName)
						pendingNames.set(outer, true);
				}
			}
			hasPending = true;
		}

		function readsPending(node:ElixirAST):Bool {
			if (!hasPending || node == null)
				return false;
			for (name in pendingNames.keys()) {
				if (VarUseAnalyzer.stmtUsesVar(node, name))
					return true;
			}
			return false;
		}

		for (expr in exprs) {
			if (expr == null || expr.def == null)
				continue;

			var coreExpr = unwrapParens(expr);
			if (coreExpr == null || coreExpr.def == null)
				continue;

			if (!isDirectControlTuple(coreExpr)) {
				switch (coreExpr.def) {
					case ETry(_, _, _, _, _):
						return true;
					default:
						if (containsReducerControlTransfer(coreExpr))
							return true;
				}
			}

			var assignedAcc:Null<String> = null;
			var assignedRaw:Null<String> = null;
			var rhsToCheck:Null<ElixirAST> = null;
			switch (coreExpr.def) {
				case EReceiverEffect(effect) if (effect.resultShape == UpdatedReceiverAndValue):
					var acc = resolveAccumulatorName(effect.receiver.name);
					if (acc != null) {
						assignedAcc = acc;
						assignedRaw = effect.receiver.name;
						rhsToCheck = effect.operation;
					}
				case EMatch(PTuple([PVar(varName), PVar(_)]), {def: ETuple([updatedValue, expressionValue])}):
					var acc = resolveAccumulatorName(varName);
					if (acc != null) {
						assignedAcc = acc;
						assignedRaw = varName;
						rhsToCheck = makeAST(ETuple([updatedValue, expressionValue]));
					}
				case EBinary(Match, {def: ETuple([{def: EVar(varName)}, {def: EVar(_)}])}, {def: ETuple([updatedValue, expressionValue])}):
					var acc = resolveAccumulatorName(varName);
					if (acc != null) {
						assignedAcc = acc;
						assignedRaw = varName;
						rhsToCheck = makeAST(ETuple([updatedValue, expressionValue]));
					}
				case EMatch(PVar(varName), value):
					var acc = resolveAccumulatorName(varName);
					if (acc != null) {
						assignedAcc = acc;
						assignedRaw = varName;
						rhsToCheck = value;
					}
				case EBinary(Match, {def: EVar(varName)}, value):
					var acc = resolveAccumulatorName(varName);
					if (acc != null) {
						assignedAcc = acc;
						assignedRaw = varName;
						rhsToCheck = value;
					}
				default:
			}

			if (assignedAcc != null) {
				if (pendingAccs.exists(assignedAcc) || readsPending(rhsToCheck))
					return true;
				recordPending(assignedAcc, assignedRaw);
			} else if (!isDirectControlTuple(coreExpr)) {
				if (hasPending && readsPending(coreExpr))
					return true;
				var nestedWrites:Map<String, Bool> = new Map();
				collectAssignedAccumulators(coreExpr, accVarNames, outerToAccAliases, nestedWrites);
				var hadPendingBefore = hasPending;
				for (writtenAcc in nestedWrites.keys()) {
					if (hadPendingBefore)
						return true;
					recordPending(writtenAcc, writtenAcc);
				}
			}
		}

		return false;
	}

	static function containsReducerControlTransfer(node:ElixirAST):Bool {
		if (node == null || node.def == null)
			return false;

		switch (node.def) {
			case EParen(inner):
				return containsReducerControlTransfer(inner);

			case ETuple([atom, _]):
				// Check if this is a {:cont/:halt, acc} tuple
				switch (atom.def) {
					case EAtom(a) if (a == "cont" || a == "halt"):
						return true;
					default:
				}

			case EThrow(value):
				return switch (value.def) {
					case EAtom(atom) if (atom == "break" || atom == "continue"):
						true;
					case ETuple([{def: EAtom(atom)}, _]) if (atom == "break" || atom == "continue"):
						true;
					default:
						false;
				};

			case EBlock(exprs) | EDo(exprs):
				// Check if any expression in the block is a return tuple
				if (exprs != null) {
					for (expr in exprs) {
						if (containsReducerControlTransfer(expr)) {
							return true;
						}
					}
				}

			case EIf(_, thenBranch, elseBranch):
				// Recursively check branches
				if (containsReducerControlTransfer(thenBranch))
					return true;
				if (elseBranch != null && containsReducerControlTransfer(elseBranch))
					return true;

			case EUnless(_, branch, elseBranch):
				if (containsReducerControlTransfer(branch))
					return true;
				if (elseBranch != null && containsReducerControlTransfer(elseBranch))
					return true;

			case ECase(_, branches):
				if (branches != null) {
					for (branch in branches) {
						if (containsReducerControlTransfer(branch.body))
							return true;
					}
				}

			case ECond(clauses):
				if (clauses != null) {
					for (clause in clauses) {
						if (containsReducerControlTransfer(clause.body))
							return true;
					}
				}

			case ETry(tryBody, rescueClauses, catchClauses, afterBlock, elseBlock):
				if (containsReducerControlTransfer(tryBody))
					return true;
				if (rescueClauses != null) {
					for (r in rescueClauses) {
						if (containsReducerControlTransfer(r.body))
							return true;
					}
				}
				if (catchClauses != null) {
					for (c in catchClauses) {
						if (containsReducerControlTransfer(c.body))
							return true;
					}
				}
				if (afterBlock != null && containsReducerControlTransfer(afterBlock))
					return true;
				if (elseBlock != null && containsReducerControlTransfer(elseBlock))
					return true;

			default:
		}

		return false;
	}

	/**
	 * Check if an AST node represents the Enum module
	 */
	static function isEnumModule(module:ElixirAST):Bool {
		return switch (module.def) {
			case EVar("Enum"): true;
			case EAtom(atom) if (atom == "Elixir.Enum"): true;
			default: false;
		};
	}

	/**
	 * Check if an AST node contains assignments to accumulator variables
	 */
	static function checkForAccumulatorAssignments(node:ElixirAST, accVarNames:Array<String>, outerToAccAliases:Map<String, String>):Bool {
		if (node == null)
			return false;
		var written:Map<String, Bool> = new Map();
		collectAssignedAccumulators(node, accVarNames, outerToAccAliases, written);
		for (_ in written.keys())
			return true;
		return false;
	}

	/**
	 * Find which accumulator variable is being assigned in an if statement
	 */
	static function findAccumulatorVarInIf(thenBranch:ElixirAST, elseBranch:ElixirAST, accVarNames:Array<String>,
			outerToAccAliases:Map<String, String>):Null<String> {
		// Check then branch for assignments
		var varName = findAssignedAccumulator(thenBranch, accVarNames, outerToAccAliases);
		if (varName != null)
			return varName;

		// Check else branch if it exists
		if (elseBranch != null) {
			return findAssignedAccumulator(elseBranch, accVarNames, outerToAccAliases);
		}

		return null;
	}

	/**
	 * Find an accumulator variable being assigned in an AST node
	 */
	static function findAssignedAccumulator(node:ElixirAST, accVarNames:Array<String>, outerToAccAliases:Map<String, String>):Null<String> {
		if (node == null)
			return null;

		var core = unwrapParens(node);
		switch (core.def) {
			case EMatch(PVar(varName), _):
				if (accVarNames.indexOf(varName) >= 0)
					return varName;
				if (outerToAccAliases != null && outerToAccAliases.exists(varName)) {
					var mapped = outerToAccAliases.get(varName);
					if (mapped != null && accVarNames.indexOf(mapped) >= 0)
						return mapped;
				}
				return null;
			case EBinary(Match, {def: EVar(varName)}, _):
				if (accVarNames.indexOf(varName) >= 0)
					return varName;
				if (outerToAccAliases != null && outerToAccAliases.exists(varName)) {
					var mapped2 = outerToAccAliases.get(varName);
					if (mapped2 != null && accVarNames.indexOf(mapped2) >= 0)
						return mapped2;
				}
				return null;
			case EBlock(exprs):
				for (expr in exprs) {
					var result = findAssignedAccumulator(expr, accVarNames, outerToAccAliases);
					if (result != null)
						return result;
				}
				return null;
			case EDo(exprsDo):
				for (exprDo in exprsDo) {
					var resultDo = findAssignedAccumulator(exprDo, accVarNames, outerToAccAliases);
					if (resultDo != null)
						return resultDo;
				}
				return null;
			case EIf(_, thenBranch, elseBranch):
				var inThen = findAssignedAccumulator(thenBranch, accVarNames, outerToAccAliases);
				if (inThen != null)
					return inThen;
				if (elseBranch != null)
					return findAssignedAccumulator(elseBranch, accVarNames, outerToAccAliases);
				return null;
			case ECase(_, branches):
				for (branch in branches) {
					var inBranch = findAssignedAccumulator(branch.body, accVarNames, outerToAccAliases);
					if (inBranch != null)
						return inBranch;
				}
				return null;
			case ETry(tryBody, rescueClauses, catchClauses, afterBlock, elseBlock):
				var inTry = findAssignedAccumulator(tryBody, accVarNames, outerToAccAliases);
				if (inTry != null)
					return inTry;
				if (rescueClauses != null)
					for (r in rescueClauses) {
						var inR = findAssignedAccumulator(r.body, accVarNames, outerToAccAliases);
						if (inR != null)
							return inR;
					}
				if (catchClauses != null)
					for (c in catchClauses) {
						var inC = findAssignedAccumulator(c.body, accVarNames, outerToAccAliases);
						if (inC != null)
							return inC;
					}
				if (afterBlock != null) {
					var inAfter = findAssignedAccumulator(afterBlock, accVarNames, outerToAccAliases);
					if (inAfter != null)
						return inAfter;
				}
				if (elseBlock != null) {
					var inElse = findAssignedAccumulator(elseBlock, accVarNames, outerToAccAliases);
					if (inElse != null)
						return inElse;
				}
				return null;
			default:
				return null;
		}
	}

	/**
	 * Extract the value being assigned from an assignment statement
	 */
	static function extractValueFromAssignment(node:ElixirAST, varName:String):ElixirAST {
		if (node == null)
			return null;

		var core = unwrapParens(node);
		switch (core.def) {
			case EMatch(PVar(name), value) if (name == varName):
				return value;
			case EBinary(Match, {def: EVar(name)}, value) if (name == varName):
				return value;
			case EBlock(exprs) | EDo(exprs):
				// Preserve any prefix statements required to compute the assigned value.
				// We return a block that evaluates the prefix, then yields the RHS as the
				// final expression (or yields the accumulator var unchanged if no assignment).
				var prefix:Array<ElixirAST> = [];
				for (expr in exprs) {
					var coreExpr = unwrapParens(expr);
					switch (coreExpr.def) {
						case EMatch(PVar(name2), value2) if (name2 == varName):
							return makeAST(EBlock(prefix.concat([value2])));
						case EBinary(Match, {def: EVar(name3)}, value3) if (name3 == varName):
							return makeAST(EBlock(prefix.concat([value3])));
						default:
							prefix.push(expr);
					}
				}
				return makeAST(EBlock(prefix.concat([makeAST(EVar(varName))])));
			default:
				return node;
		}
	}
}
