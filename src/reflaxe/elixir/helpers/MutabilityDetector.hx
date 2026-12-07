package reflaxe.elixir.helpers;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.TypedExprTools;
import reflaxe.elixir.ast.ReceiverReturnConventions;
import reflaxe.elixir.ast.ReceiverReturnConventions.ReceiverReturnConvention;

/**
 * MutabilityDetector: Detects variables that are mutated in expressions
 *
 * WHY: Elixir is immutable, but Haxe allows mutation. We need to detect
 * which variables are mutated so we can generate appropriate rebinding
 * patterns in Elixir (especially important for loops).
 *
 * WHAT: Analyzes TypedExpr trees to find variables that are assigned to
 * after their initial declaration.
 *
 * HOW: Traverses assignments, increments, and instance calls. Calls reuse
 * ReceiverReturnConventions so methods that return updated receiver state
 * participate in loop accumulators just like explicit local assignments.
 *
 * ARCHITECTURE BENEFITS:
 * - Centralized mutation detection logic
 * - Consistent handling across all compilation contexts
 * - Testable in isolation
 *
 * EXAMPLE: `for (byte in bytes) buffer.addByte(byte)` must lower to a reducer
 * that carries the updated buffer, rather than discarding each returned value.
 * This tracks direct local writeback; it does not establish shared alias identity.
 */
class MutabilityDetector {
	/**
	 * Detect variables that are mutated in the given expression
	 *
	 * @param expr The expression to analyze
	 * @return Map of variable ID to TVar for mutated variables
	 */
	public static function detectMutatedVariables(expr:TypedExpr):Map<Int, TVar> {
		var mutatedVars = new Map<Int, TVar>();
		var locallyDeclaredVarIds = new Map<Int, Bool>();
		var syntheticAliasOrigins = new Map<Int, TVar>();

		function isLocallyDeclared(varId:Int):Bool {
			return locallyDeclaredVarIds.exists(varId);
		}

		function markMutated(tvar:TVar):Void {
			if (tvar == null)
				return;
			if (isLocallyDeclared(tvar.id))
				return;
			mutatedVars.set(tvar.id, tvar);
		}

		function isMutatingMethodName(name:String):Bool {
			return switch (name) {
				// Array-like mutation
				case "push" | "pop" | "shift" | "unshift" | "splice" | "insert" | "remove" | "resize" | "reverse" | "sort":
					true;
				// Map/collection mutation
				case "set" | "add" | "delete" | "clear":
					true;
				default:
					false;
			};
		}

		function unwrapTarget(target:TypedExpr):TypedExpr {
			var cur = target;
			while (cur != null) {
				switch (cur.expr) {
					case TParenthesis(inner) | TMeta(_, inner):
						cur = inner;
					default:
						return cur;
				}
			}
			return cur;
		}

		function markMutatedTarget(target:TypedExpr):Void {
			var unwrapped = unwrapTarget(target);
			if (unwrapped == null)
				return;
			switch (unwrapped.expr) {
				case TLocal(v):
					markMutated(v);
				case TArray(base, _):
					var unwrappedBase = unwrapTarget(base);
					if (unwrappedBase != null) {
						switch (unwrappedBase.expr) {
							case TLocal(v):
								if (syntheticAliasOrigins.exists(v.id)) {
									markMutated(syntheticAliasOrigins.get(v.id));
								} else {
									markMutated(v);
								}
							case TField(fieldBase, _):
								var unwrappedFieldBase = unwrapTarget(fieldBase);
								if (unwrappedFieldBase != null) {
									switch (unwrappedFieldBase.expr) {
										case TLocal(v):
											markMutated(v);
										// Note: `this.field[i] = ...` (`TConst(TThis)`) is intentionally
										// not tracked as a loop accumulator because Elixir loops do not
										// thread `struct` across iterations (lost `this` writes inside
										// loops are handled by ReferenceSemanticsDiagnostics).
										default:
									}
								}
							default:
						}
					}
				default:
			}
		}

		function traverse(e:TypedExpr):Void {
			if (e == null)
				return;

			switch (e.expr) {
				case TBinop(OpAssign | OpAssignOp(_), e1, e2):
					traverse(e2);
					traverse(e1);
					markMutatedTarget(e1);
				case TUnop(OpIncrement | OpDecrement, _, target):
					traverse(target);
					markMutatedTarget(target);

				case TVar(v, init):
					// Track locals declared within this expression scope so we don't
					// incorrectly treat them as cross-iteration mutable state.
					locallyDeclaredVarIds.set(v.id, true);
					// Haxe desugars `obj.items[i] += v` to `var base = obj.items; base[i] += v`
					// where the synthetic declaration keeps the exact span of `init`.
					// Remember the underlying local target so array-index writes on `base`
					// still thread the owning local through enclosing loops.
					if (init != null && e.pos != null && init.pos != null) {
						var dPos = haxe.macro.Context.getPosInfos(e.pos);
						var iPos = haxe.macro.Context.getPosInfos(init.pos);
						if (dPos.file == iPos.file && dPos.min == iPos.min && dPos.max == iPos.max) {
							var unwrappedInit = unwrapTarget(init);
							if (unwrappedInit != null) {
								switch (unwrappedInit.expr) {
									case TLocal(orig):
										syntheticAliasOrigins.set(v.id, orig);
									case TField(fieldBase, _):
										var unwrappedFieldBase = unwrapTarget(fieldBase);
										if (unwrappedFieldBase != null) {
											switch (unwrappedFieldBase.expr) {
												case TLocal(orig):
													syntheticAliasOrigins.set(v.id, orig);
												default:
											}
										}
									default:
								}
							}
						}
					}
					// Still traverse init to detect mutations of *other* vars (e.g. `_g++`).
					if (init != null)
						traverse(init);

				case TCall({expr: TField({expr: TLocal(receiver)}, FInstance(classRef, _, cf))}, args):
					var methodName = cf.get().name;
					// Reuse the typed call contract: persistent receiver updates must
					// survive the reducer boundary just like explicit local assignments.
					var receiverConvention = ReceiverReturnConventions.forClassMethod(classRef.get(), methodName);
					if (receiverConvention != PureValue || isMutatingMethodName(methodName)) {
						markMutated(receiver);
					}
					for (a in args)
						traverse(a);

				default:
					TypedExprTools.iter(e, traverse);
			}
		}

		traverse(expr);
		return mutatedVars;
	}

	/**
	 * Check if a specific variable is mutated in an expression
	 *
	 * @param varId The variable ID to check
	 * @param expr The expression to search
	 * @return True if the variable is mutated
	 */
	public static function isVariableMutated(varId:Int, expr:TypedExpr):Bool {
		var mutatedVars = detectMutatedVariables(expr);
		return mutatedVars.exists(varId);
	}
}
#end
