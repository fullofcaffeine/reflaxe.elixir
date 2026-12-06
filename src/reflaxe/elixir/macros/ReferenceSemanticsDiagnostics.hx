package reflaxe.elixir.macros;

#if (macro || reflaxe_runtime)
import haxe.io.Path;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import haxe.macro.TypeTools;
import haxe.macro.TypedExprTools;
import reflaxe.elixir.ast.ReceiverReturnConventions;
import sys.FileSystem;

private typedef ArrayAliasCandidate = {
	final root:TVar;
	final alias:TVar;
	var mutated:Null<TVar>;
	var mutationPos:Null<Position>;
}

private typedef CanonicalArrayPush = {
	final receiver:TVar;
	final position:Position;
}

private enum LostThisWriteContext {
	MethodReturn;
	LoopBody;
	NestedFunction;
	AliasBinding;
}

private typedef LostThisFieldWrite = {
	final fieldName:String;
	final position:Position;
	final writeContext:LostThisWriteContext;
}

private typedef ThisLiveState = {
	var thisLive:Bool;
	var mayContinueLoop:Bool;
	final liveLocals:Map<Int, Bool>;
}

private typedef ThisAliasSets = {
	final gthisIds:Map<Int, Bool>;
	final userAliasIds:Map<Int, Bool>;
}

private typedef ThisFieldWriteTarget = {
	final fieldName:String;
	final isUserAlias:Bool;
}

/**
 * Rejects narrowly proven Haxe reference-semantics mismatches before code generation.
 *
 * WHAT
 * - Detects one straight-line Array pattern: a fresh literal, one direct local alias,
 *   `push` through either binding, and a later `length` read through the other binding.
 * - Detects instance-method writes to `this.<field>` (`=`, compound `<op>=`, `++`, `--`)
 *   whose updated struct cannot reach the caller because Elixir structs are immutable
 *   (including writes in `Void` methods, methods returning another value, writes inside
 *   loops that do not return `this` in the same iteration, and writes inside closures).
 *
 * WHY
 * - Haxe requires both bindings to observe the append. The current Elixir lowering
 *   rebinds one immutable list, so the peer binding would read a stale length.
 * - Haxe instance methods mutate `this` in place, whereas the current Elixir lowering
 *   rebinds a local immutable `struct` parameter (`%{struct | field: ...}`). When the
 *   updated `struct` does not reach a return value, the write is silently discarded.
 * - A compile-time error is safer than generated code with silently different behavior.
 *
 * HOW
 * - Reads canonical typed identities during `Context.onAfterTyping`.
 * - Scans fields, constructors, and class initialization one lexical block at a time
 *   for the Array-alias check.
 * - Runs a backward liveness pass on each ordinary non-constructor instance method for
 *   `this` to verify whether a write to `this.<field>` can reach a return value carrying
 *   the updated `this`.
 * - Treats source below the compilation root as owned. Exact compiler and framework
 *   classpaths are excluded through marker files, not user directory names.
 *
 * This checker does not rewrite code, infer an authoring profile, or claim general
 * alias analysis. Managed reference support remains the complete future solution.
 */
class ReferenceSemanticsDiagnostics {
	/** Wall time of this request's check, read by the compiler's opt-in phase report. */
	public static var lastDurationMs(default, null):Float = 0.0;

	/** Classes whose bodies this request scanned, and the time spent on them. */
	public static var lastScannedClassCount(default, null):Int = 0;

	public static var lastScanDurationMs(default, null):Float = 0.0;

	/**
	 * Project classes that a published request scanned without a diagnostic.
	 * A class that Haxe does not type again keeps the same typed body, so the
	 * scan would give the same result; it is skipped (see `ClassResultCache`).
	 * A class with a diagnostic stops the request, so it is never kept.
	 */
	@:persistent static var cleanClasses:Null<reflaxe.elixir.ClassResultCache<Bool>> = null;

	public static function init():Void {
		if (!isElixirBuild()) {
			return;
		}

		var projectRoot = normalizePath(Sys.getCwd());
		var compilerOwnedRoots = findCompilerOwnedRoots(projectRoot);
		reflaxe.elixir.debug.CompilerPhaseTimings.onAfterTyping("reference_semantics", types -> diagnose(types, projectRoot, compilerOwnedRoots));
	}

	/**
	 * True after the first after-typing call of this request. Haxe calls the
	 * callback again with only the types that a callback added (for example
	 * the runtime-support load of `TypingPhaseTypes`); those calls add to the
	 * same request.
	 */
	static var requestStarted = false;

	static function diagnose(types:Array<ModuleType>, projectRoot:String, compilerOwnedRoots:Array<String>):Void {
		var started = Sys.time();
		final firstCall = !requestStarted;
		requestStarted = true;
		scanTypes(types, projectRoot, compilerOwnedRoots, firstCall);
		final durationMs = (Sys.time() - started) * 1000.0;
		lastDurationMs = firstCall ? durationMs : lastDurationMs + durationMs;
	}

	/**
	 * Makes the classes that this request scanned without a diagnostic the kept
	 * clean classes for the next request. The compiler calls this after it has
	 * published the output of the request.
	 */
	public static function commitRequest():Void {
		if (cleanClasses != null)
			cleanClasses.commit();
	}

	/**
	 * Scans the project classes of `types`. `beginRequest` is true for the first
	 * call of a request: only that call starts the request of `cleanClasses`.
	 * A second `begin` would drop the classes that the first call kept, and
	 * the next request would scan every class again.
	 */
	static function scanTypes(types:Array<ModuleType>, projectRoot:String, compilerOwnedRoots:Array<String>, beginRequest:Bool):Void {
		var clean = cleanClasses;
		if (clean == null) {
			clean = new reflaxe.elixir.ClassResultCache();
			cleanClasses = clean;
		}
		if (beginRequest)
			clean.begin();
		for (moduleType in types) {
			switch (moduleType) {
				case TClassDecl(classRef):
					var classType = classRef.get();
					if (!isProjectSource(classType.pos, projectRoot, compilerOwnedRoots)) {
						continue;
					}
					clean.resultFor(classType, scanClass);

				case _:
			}
		}
	}

	/** Scans one class and returns true; a diagnostic stops compilation instead. */
	static function scanClass(classType:ClassType):Bool {
		var started = Sys.time();
		var scannedFields = new Map<String, Bool>();
		final checkLostThisWrites = !classType.isExtern && !classType.isInterface && !classType.meta.has(":exunit");
		for (field in classType.fields.get()) {
			var fieldExpr = scanFieldExpression(field, scannedFields);
			if (checkLostThisWrites && fieldExpr != null) {
				scanInstanceMethodForLostThisWrites(classType, field, fieldExpr);
			}
		}
		for (field in classType.statics.get()) {
			scanFieldExpression(field, scannedFields);
		}

		if (classType.constructor != null) {
			scanFieldExpression(classType.constructor.get(), scannedFields);
		}

		if (classType.init != null) {
			scanExpression(classType.init);
		}
		lastScannedClassCount++;
		lastScanDurationMs += (Sys.time() - started) * 1000.0;
		return true;
	}

	/** Scans each class expression once, including constructors that Haxe stores separately. */
	static function scanFieldExpression(field:ClassField, scannedFields:Map<String, Bool>):Null<TypedExpr> {
		var position = Context.getPosInfos(field.pos);
		var key = '${position.file}:${position.min}:${position.max}:${field.name}';
		if (scannedFields.exists(key)) {
			return null;
		}
		scannedFields.set(key, true);

		var expression = field.expr();
		if (expression != null) {
			scanExpression(expression);
		}
		return expression;
	}

	/** Scans each typed block independently so candidate state never crosses a control-flow boundary. */
	static function scanExpression(expression:TypedExpr):Void {
		switch (expression.expr) {
			case TBlock(expressions):
				scanStraightLineBlock(expressions);
			case _:
		}

		TypedExprTools.iter(expression, scanExpression);
	}

	/**
	 * Tracks only direct local facts whose order is explicit in one block.
	 * Unknown uses remove the related candidate instead of guessing about effects.
	 */
	static function scanStraightLineBlock(expressions:Array<TypedExpr>):Void {
		var freshArrays:Array<TVar> = [];
		var candidates:Array<ArrayAliasCandidate> = [];

		for (expression in expressions) {
			var direct = unwrap(expression);

			if (isAmbiguousControlFlowBoundary(direct) || containsNestedSequencingBoundary(direct)) {
				freshArrays = [];
				candidates = [];
				continue;
			}

			for (receiver in findCanonicalArrayLengthReceivers(expression)) {
				for (candidate in candidates) {
					if (candidate.mutated == null || candidate.mutationPos == null) {
						continue;
					}

					var peer = sameVariable(candidate.mutated, candidate.root) ? candidate.alias : candidate.root;
					if (sameVariable(receiver, peer) && candidateUseIsOnly(expression, candidate, peer)) {
						reportStaleAlias(candidate, peer);
					}
				}
			}

			if (isTerminalControlFlow(direct)) {
				freshArrays = [];
				candidates = [];
				continue;
			}

			var push = canonicalArrayPush(direct);
			if (push != null) {
				var kept:Array<ArrayAliasCandidate> = [];
				for (candidate in candidates) {
					if (!candidateContains(candidate, push.receiver)) {
						if (!expressionReferencesCandidate(expression, candidate)) {
							kept.push(candidate);
						}
						continue;
					}

					if (candidate.mutated == null && candidateUseIsOnly(expression, candidate, push.receiver)) {
						candidate.mutated = push.receiver;
						candidate.mutationPos = push.position;
						kept.push(candidate);
					}
				}
				candidates = kept;
				invalidateReferencedFreshArrays(expression, freshArrays);
				continue;
			}

			switch (direct.expr) {
				case TVar(variable, initializer) if (initializer != null && isFreshArrayLiteral(initializer)):
					invalidateReferencedFreshArrays(expression, freshArrays);
					invalidateReferencedCandidates(expression, candidates);
					freshArrays.push(variable);
					continue;

				case TVar(alias, initializer) if (initializer != null):
					var root = directLocal(initializer);
					if (root != null && containsVariable(freshArrays, root)) {
						candidates.push({
							root: root,
							alias: alias,
							mutated: null,
							mutationPos: null
						});
						freshArrays = freshArrays.filter(variable -> !sameVariable(variable, root));
						continue;
					}

					invalidateReferencedCandidates(expression, candidates);

				case _:
					invalidateReferencedFreshArrays(expression, freshArrays);
					invalidateReferencedCandidates(expression, candidates);
			}
		}
	}

	static function reportStaleAlias(candidate:ArrayAliasCandidate, peer:TVar):Void {
		var mutated = candidate.mutated;
		var position = candidate.mutationPos;
		if (mutated == null || position == null) {
			return;
		}

		Context.error('Reflaxe.Elixir cannot preserve this shared Array mutation. The current lowering would update only `${mutated.name}`, '
			+ 'so `${peer.name}.length` would read the old Array. Avoid the shared alias. For example, compute a new Array with `concat(...)` '
			+ 'and use that binding. This diagnostic covers one narrow pattern. Other shared aliases remain unsupported.',
			position);
	}

	static function invalidateReferencedFreshArrays(expression:TypedExpr, freshArrays:Array<TVar>):Void {
		var kept = freshArrays.filter(variable -> !expressionReferencesVariable(expression, variable));
		freshArrays.resize(0);
		for (variable in kept) {
			freshArrays.push(variable);
		}
	}

	static function invalidateReferencedCandidates(expression:TypedExpr, candidates:Array<ArrayAliasCandidate>):Void {
		var kept = candidates.filter(candidate -> !expressionReferencesCandidate(expression, candidate));
		candidates.resize(0);
		for (candidate in kept) {
			candidates.push(candidate);
		}
	}

	static function expressionReferencesCandidate(expression:TypedExpr, candidate:ArrayAliasCandidate):Bool {
		return expressionReferencesVariable(expression, candidate.root) || expressionReferencesVariable(expression, candidate.alias);
	}

	static function expressionReferencesVariable(expression:TypedExpr, expected:TVar):Bool {
		var found = false;
		function visit(current:TypedExpr):Void {
			if (found) {
				return;
			}

			switch (current.expr) {
				case TLocal(actual) if (sameVariable(actual, expected)):
					found = true;
				case _:
					TypedExprTools.iter(current, visit);
			}
		}
		visit(expression);
		return found;
	}

	/** Requires one candidate-local occurrence, which must be the recognized receiver. */
	static function candidateUseIsOnly(expression:TypedExpr, candidate:ArrayAliasCandidate, expected:TVar):Bool {
		var rootUses = countVariableReferences(expression, candidate.root);
		var aliasUses = countVariableReferences(expression, candidate.alias);
		return sameVariable(expected, candidate.root) ? rootUses == 1 && aliasUses == 0 : aliasUses == 1 && rootUses == 0;
	}

	static function countVariableReferences(expression:TypedExpr, expected:TVar):Int {
		var count = 0;
		function visit(current:TypedExpr):Void {
			switch (current.expr) {
				case TLocal(actual) if (sameVariable(actual, expected)):
					count++;
				case _:
			}
			TypedExprTools.iter(current, visit);
		}
		visit(expression);
		return count;
	}

	static function findCanonicalArrayLengthReceivers(expression:TypedExpr):Array<TVar> {
		var receivers:Array<TVar> = [];
		function visit(current:TypedExpr):Void {
			var direct = unwrap(current);
			switch (direct.expr) {
				case TField(receiverExpression, FInstance(classRef, _, fieldRef)) if (isCanonicalArrayClass(classRef.get())
					&& fieldRef.get().name == "length"):
					var receiver = directLocal(receiverExpression);
					if (receiver != null) {
						receivers.push(receiver);
					}
				case _:
			}
			TypedExprTools.iter(direct, visit);
		}
		visit(expression);
		return receivers;
	}

	static function canonicalArrayPush(expression:TypedExpr):Null<CanonicalArrayPush> {
		return switch (expression.expr) {
			case TCall({expr: TField(receiverExpression, FInstance(classRef, _, fieldRef))}, [_])
				if (isCanonicalArrayClass(classRef.get()) && fieldRef.get().name == "push"):
				var receiver = directLocal(receiverExpression);
				receiver == null ? null : {receiver: receiver, position: expression.pos};
			case TVar(_, initializer) if (initializer != null):
				canonicalArrayPush(unwrap(initializer));
			case TBinop(OpAssign, _, value):
				canonicalArrayPush(unwrap(value));
			case _:
				null;
		}
	}

	static function directLocal(expression:TypedExpr):Null<TVar> {
		return switch (unwrap(expression).expr) {
			case TLocal(variable): variable;
			case _: null;
		}
	}

	static function isFreshArrayLiteral(expression:TypedExpr):Bool {
		return switch (unwrap(expression).expr) {
			case TArrayDecl(_): true;
			case _: false;
		}
	}

	static function isAmbiguousControlFlowBoundary(expression:TypedExpr):Bool {
		return switch (expression.expr) {
			case TIf(_, _, _) | TSwitch(_, _, _) | TWhile(_, _, _) | TFor(_, _, _) | TTry(_, _) | TFunction(_) | TBlock(_) | TBreak | TContinue:
				true;
			case _:
				false;
		}
	}

	/** Finds sequencing boundaries below a statement so parent alias facts never enter them. */
	static function containsNestedSequencingBoundary(expression:TypedExpr):Bool {
		var found = false;
		function visit(current:TypedExpr):Void {
			if (found) {
				return;
			}

			var direct = unwrap(current);
			if (isAmbiguousControlFlowBoundary(direct) || isShortCircuitExpression(direct)) {
				found = true;
				return;
			}
			TypedExprTools.iter(direct, visit);
		}
		TypedExprTools.iter(expression, visit);
		return found;
	}

	static function isShortCircuitExpression(expression:TypedExpr):Bool {
		return switch (expression.expr) {
			case TBinop(OpBoolAnd | OpBoolOr, _, _): true;
			case _: false;
		}
	}

	static function isTerminalControlFlow(expression:TypedExpr):Bool {
		return switch (expression.expr) {
			case TReturn(_) | TThrow(_): true;
			case _: false;
		}
	}

	static function unwrap(expression:TypedExpr):TypedExpr {
		return switch (expression.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _): unwrap(inner);
			case _: expression;
		}
	}

	static function candidateContains(candidate:ArrayAliasCandidate, variable:TVar):Bool {
		return sameVariable(candidate.root, variable) || sameVariable(candidate.alias, variable);
	}

	static function containsVariable(variables:Array<TVar>, expected:TVar):Bool {
		for (variable in variables) {
			if (sameVariable(variable, expected)) {
				return true;
			}
		}
		return false;
	}

	static inline function sameVariable(left:TVar, right:TVar):Bool {
		return left.id == right.id;
	}

	static function isCanonicalArrayClass(classType:ClassType):Bool {
		return classType.pack.length == 0 && classType.name == "Array";
	}

	/**
	 * Reports a compile error when an ordinary instance method writes to a field
	 * of `this` (`=`, `<op>=`, `++`, `--`) and the updated `this` cannot reach
	 * the caller.
	 *
	 * On the Elixir target, ordinary class instances are immutable structs passed
	 * into each method as `struct`. Rebinding `struct = %{struct | field: ...}`
	 * stays local to the method (or loop/closure body) unless the updated `this`
	 * flows into a return value.
	 */
	static function scanInstanceMethodForLostThisWrites(classType:ClassType, field:ClassField, fieldExpr:TypedExpr):Void {
		switch (field.kind) {
			case FMethod(MethNormal | MethInline | MethDynamic):
			case _:
				return;
		}
		if (ReceiverReturnConventions.forClassMethod(classType, field.name) != PureValue) {
			return;
		}
		switch (unwrap(fieldExpr).expr) {
			case TFunction(func):
				var aliases = collectThisAliasSets(func.expr);
				var lostWrites:Array<LostThisFieldWrite> = [];
				scanFunctionForLostThisWrites(classType, func, aliases, false, lostWrites);
				reportLostThisFieldWrites(classType, field.name, lostWrites);
			case _:
		}
	}

	/**
	 * Separates Haxe's synthetic closure capture (`var _gthis = this`) from
	 * user-declared local aliases of `this` (`var self = this`, `self = this`,
	 * and transitive copies) to a fixpoint across the method body.
	 *
	 * Inside closures, `_gthis` acts as the closure's own `this` binding, while
	 * writes through user aliases never update `struct` (and Haxe's analyzer
	 * copy-propagates reads of single-assignment aliases back to `this`).
	 */
	static function collectThisAliasSets(root:TypedExpr):ThisAliasSets {
		var gthisIds = new Map<Int, Bool>();
		var userAliasIds = new Map<Int, Bool>();
		var changed = true;
		while (changed) {
			changed = false;
			function visit(expr:TypedExpr):Void {
				switch (expr.expr) {
					case TVar(variable, initializer) if (initializer != null):
						if (variable.name == "`this" && unwrap(initializer).expr.match(TConst(TThis))) {
							if (!gthisIds.exists(variable.id)) {
								gthisIds.set(variable.id, true);
								changed = true;
							}
						} else if (exprMayYieldThisAlias(initializer, gthisIds, userAliasIds)) {
							if (!gthisIds.exists(variable.id) && !userAliasIds.exists(variable.id)) {
								userAliasIds.set(variable.id, true);
								changed = true;
							}
						}
					case TBinop(OpAssign, lhs, rhs):
						var assignedLocal = directLocal(lhs);
						if (assignedLocal != null
							&& !gthisIds.exists(assignedLocal.id)
							&& !userAliasIds.exists(assignedLocal.id)
							&& exprMayYieldThisAlias(rhs, gthisIds, userAliasIds)) {
							userAliasIds.set(assignedLocal.id, true);
							changed = true;
						}
					case _:
				}
				TypedExprTools.iter(expr, visit);
			}
			visit(root);
		}
		return {
			gthisIds: gthisIds,
			userAliasIds: userAliasIds
		};
	}

	static function exprMayYieldThisAlias(expr:TypedExpr, gthisIds:Map<Int, Bool>, userAliasIds:Map<Int, Bool>):Bool {
		return switch (unwrap(expr).expr) {
			case TConst(TThis): true;
			case TLocal(other): gthisIds.exists(other.id) || userAliasIds.exists(other.id);
			case TIf(_, eif, eelse): exprMayYieldThisAlias(eif, gthisIds,
					userAliasIds) || (eelse != null && exprMayYieldThisAlias(eelse, gthisIds, userAliasIds));
			case TSwitch(_, cases, edef): var matched = false; for (switchCase in cases) {
					if (exprMayYieldThisAlias(switchCase.expr, gthisIds, userAliasIds)) {
						matched = true;
						break;
					}
				} matched || (edef != null && exprMayYieldThisAlias(edef, gthisIds, userAliasIds));
			case TBinop(OpNullCoal, left, right): exprMayYieldThisAlias(left, gthisIds, userAliasIds) || exprMayYieldThisAlias(right, gthisIds, userAliasIds);
			case TBlock(expressions) if (expressions.length > 0): exprMayYieldThisAlias(expressions[expressions.length - 1], gthisIds, userAliasIds);
			case _: false;
		};
	}

	static function scanFunctionForLostThisWrites(owner:ClassType, func:TFunc, aliases:ThisAliasSets, inNestedFunction:Bool,
			lostWrites:Array<LostThisFieldWrite>):Void {
		if (func.expr == null) {
			return;
		}
		var returnsVoid = isVoidType(func.t);
		scanThisLivenessBackward(func.expr, emptyThisLiveState(), owner, returnsVoid, aliases, inNestedFunction, false, lostWrites);
	}

	/**
	 * Walks `expr` backward with `liveAfter`, where `liveAfter.thisLive` is true
	 * iff the current value of `this` after `expr` finishes normally can still
	 * reach a return expression that carries `this`.
	 */
	static function scanThisLivenessBackward(expr:TypedExpr, liveAfter:ThisLiveState, owner:ClassType, returnsVoid:Bool, aliases:ThisAliasSets,
			inNestedFunction:Bool, inLoop:Bool, lostWrites:Array<LostThisFieldWrite>):ThisLiveState {
		return switch (expr.expr) {
			case TBlock(expressions):
				var state = liveAfter;
				var index = expressions.length - 1;
				while (index >= 0) {
					state = scanThisLivenessBackward(expressions[index], state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					index--;
				}
				state;

			case TReturn(value):
				if (value == null) {
					emptyThisLiveState();
				} else if (returnsVoid) {
					scanThisLivenessBackward(value, emptyThisLiveState(), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				} else {
					scanValueFlowBackward(value, emptyThisLiveState(), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				}

			case TThrow(value):
				scanValueFlowBackward(value, emptyThisLiveState(), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TBreak:
				emptyThisLiveState();

			case TContinue:
				emptyLoopContinueState();

			case TIf(econd, eif, eelse):
				var thenState = scanThisLivenessBackward(eif, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				var elseState = eelse != null ? scanThisLivenessBackward(eelse, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction,
					inLoop, lostWrites) : cloneThisLiveState(liveAfter);
				var merged = joinThisLiveStates(thenState, elseState);
				scanThisLivenessBackward(econd, merged, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TSwitch(target, cases, edef):
				var merged:Null<ThisLiveState> = null;
				for (switchCase in cases) {
					var caseState = scanThisLivenessBackward(switchCase.expr, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction,
						inLoop, lostWrites);
					merged = merged == null ? caseState : joinThisLiveStates(merged, caseState);
				}
				if (edef != null) {
					var defState = scanThisLivenessBackward(edef, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop,
						lostWrites);
					merged = merged == null ? defState : joinThisLiveStates(merged, defState);
				} else {
					var fallthroughState = cloneThisLiveState(liveAfter);
					merged = merged == null ? fallthroughState : joinThisLiveStates(merged, fallthroughState);
				}
				scanThisLivenessBackward(target, merged, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TTry(body, catches):
				var merged = scanThisLivenessBackward(body, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				for (handler in catches) {
					var catchState = scanThisLivenessBackward(handler.expr, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction,
						inLoop, lostWrites);
					merged = joinThisLiveStates(merged, catchState);
				}
				merged;

			case TWhile(econd, ebody, _):
				// Loops do not thread `struct` rebindings out of the loop body or across
				// iterations on the Elixir target: neither `this` nor any local assigned
				// inside the loop carries mutations across iterations, and writes in
				// `econd` reset on the next iteration even if `ebody` conditionally returns.
				var bodyState = scanThisLivenessBackward(ebody, emptyLoopContinueState(), owner, returnsVoid, aliases, inNestedFunction, true, lostWrites);
				var condState = scanThisLivenessBackward(econd, emptyLoopContinueState(), owner, returnsVoid, aliases, inNestedFunction, true, lostWrites);
				var beforeLoop = joinThisLiveStates(liveAfter, joinThisLiveStates(bodyState, condState));
				beforeLoop.mayContinueLoop = liveAfter.mayContinueLoop;
				beforeLoop;

			case TFor(_, eiter, ebody):
				var bodyState = scanThisLivenessBackward(ebody, emptyLoopContinueState(), owner, returnsVoid, aliases, inNestedFunction, true, lostWrites);
				var beforeLoop = joinThisLiveStates(liveAfter, bodyState);
				beforeLoop.mayContinueLoop = liveAfter.mayContinueLoop;
				scanThisLivenessBackward(eiter, beforeLoop, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TFunction(innerFunc):
				scanFunctionForLostThisWrites(owner, innerFunc, aliases, true, lostWrites);
				liveAfter;

			case TVar(variable, initializer):
				var state = cloneThisLiveState(liveAfter);
				if (initializer != null) {
					if (state.liveLocals.exists(variable.id)) {
						state.liveLocals.remove(variable.id);
						scanValueFlowBackward(initializer, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					} else {
						scanThisLivenessBackward(initializer, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					}
				} else {
					state.liveLocals.remove(variable.id);
					state;
				}

			case TBinop(OpAssign, lhs, rhs):
				var writeTarget = thisFieldWriteTarget(lhs, aliases, inNestedFunction);
				if (writeTarget != null) {
					recordIfLostWrite(writeTarget, expr.pos, liveAfter, inNestedFunction, inLoop, lostWrites);
					scanThisLivenessBackward(rhs, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				} else {
					var assignedLocal = directLocal(lhs);
					if (assignedLocal != null) {
						var state = cloneThisLiveState(liveAfter);
						if (state.liveLocals.exists(assignedLocal.id)) {
							state.liveLocals.remove(assignedLocal.id);
							scanValueFlowBackward(rhs, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
						} else {
							scanThisLivenessBackward(rhs, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
						}
					} else {
						var state = scanThisLivenessBackward(rhs, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
						scanThisLivenessBackward(lhs, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					}
				}

			case TBinop(OpAssignOp(_), lhs, rhs):
				var writeTarget = thisFieldWriteTarget(lhs, aliases, inNestedFunction);
				if (writeTarget != null) {
					recordIfLostWrite(writeTarget, expr.pos, liveAfter, inNestedFunction, inLoop, lostWrites);
					scanThisLivenessBackward(rhs, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				} else {
					var state = scanThisLivenessBackward(rhs, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					scanThisLivenessBackward(lhs, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				}

			case TBinop(OpBoolAnd | OpBoolOr, left, right):
				var rightState = scanThisLivenessBackward(right, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop,
					lostWrites);
				var merged = joinThisLiveStates(liveAfter, rightState);
				scanThisLivenessBackward(left, merged, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TBinop(_, left, right):
				var state = scanThisLivenessBackward(right, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				scanThisLivenessBackward(left, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TUnop(OpIncrement | OpDecrement, _, target):
				var writeTarget = thisFieldWriteTarget(target, aliases, inNestedFunction);
				if (writeTarget != null) {
					recordIfLostWrite(writeTarget, expr.pos, liveAfter, inNestedFunction, inLoop, lostWrites);
					liveAfter;
				} else {
					scanThisLivenessBackward(target, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				}

			case TUnop(_, _, inner) | TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner) | TField(inner, _) | TEnumParameter(inner, _, _) |
				TEnumIndex(inner):
				scanThisLivenessBackward(inner, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TArray(arr, indexExpr):
				var state = scanThisLivenessBackward(indexExpr, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				scanThisLivenessBackward(arr, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TCall(callee, args):
				var state = liveAfter;
				var index = args.length - 1;
				while (index >= 0) {
					state = scanThisLivenessBackward(args[index], state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					index--;
				}
				scanThisLivenessBackward(callee, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TNew(_, _, args) | TArrayDecl(args):
				var state = liveAfter;
				var index = args.length - 1;
				while (index >= 0) {
					state = scanThisLivenessBackward(args[index], state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					index--;
				}
				state;

			case TObjectDecl(fields):
				var state = liveAfter;
				var index = fields.length - 1;
				while (index >= 0) {
					state = scanThisLivenessBackward(fields[index].expr, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					index--;
				}
				state;

			case TConst(_) | TLocal(_) | TTypeExpr(_) | TIdent(_):
				liveAfter;
		};
	}

	/**
	 * Scans a value expression flowing into a return, throw, or live local in
	 * exact right-to-left evaluation order so:
	 * - branches of `if`, `switch`, `try`, and `block` stay separate, and
	 * - writes in later call arguments or object/array elements evaluated after
	 *   an earlier `this` capture (`pair(this, this.index++)`) are still reported.
	 */
	static function scanValueFlowBackward(value:TypedExpr, liveAfter:ThisLiveState, owner:ClassType, returnsVoid:Bool, aliases:ThisAliasSets,
			inNestedFunction:Bool, inLoop:Bool, lostWrites:Array<LostThisFieldWrite>):ThisLiveState {
		if (isPrimitiveOrVoidType(value.t)) {
			return scanThisLivenessBackward(value, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
		}
		return switch (value.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
				scanValueFlowBackward(inner, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TConst(TThis | TSuper):
				var state = cloneThisLiveState(liveAfter);
				state.thisLive = true;
				state;

			case TLocal(variable):
				var state = cloneThisLiveState(liveAfter);
				if (inNestedFunction && aliases.gthisIds.exists(variable.id)) {
					state.thisLive = true;
				} else if (!isPrimitiveOrVoidType(variable.t)) {
					state.liveLocals.set(variable.id, true);
				}
				state;

			case TBlock(expressions) if (expressions.length > 0):
				var state = scanValueFlowBackward(expressions[expressions.length - 1], liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop,
					lostWrites);
				var index = expressions.length - 2;
				while (index >= 0) {
					state = scanThisLivenessBackward(expressions[index], state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					index--;
				}
				state;

			case TIf(econd, eif, eelse):
				var thenState = scanValueFlowBackward(eif, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				var elseState = eelse != null ? scanValueFlowBackward(eelse, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction,
					inLoop, lostWrites) : cloneThisLiveState(liveAfter);
				var merged = joinThisLiveStates(thenState, elseState);
				scanThisLivenessBackward(econd, merged, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TSwitch(target, cases, edef):
				var merged:Null<ThisLiveState> = null;
				for (switchCase in cases) {
					var caseState = scanValueFlowBackward(switchCase.expr, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction,
						inLoop, lostWrites);
					merged = merged == null ? caseState : joinThisLiveStates(merged, caseState);
				}
				if (edef != null) {
					var defState = scanValueFlowBackward(edef, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop,
						lostWrites);
					merged = merged == null ? defState : joinThisLiveStates(merged, defState);
				}
				if (merged == null) {
					merged = cloneThisLiveState(liveAfter);
				}
				scanThisLivenessBackward(target, merged, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TTry(body, catches):
				var merged = scanValueFlowBackward(body, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				for (handler in catches) {
					var catchState = scanValueFlowBackward(handler.expr, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop,
						lostWrites);
					merged = joinThisLiveStates(merged, catchState);
				}
				merged;

			case TField(receiver, FClosure(_, _)):
				if (isDirectThisReceiver(receiver, aliases, inNestedFunction)) {
					var state = cloneThisLiveState(liveAfter);
					state.thisLive = true;
					state;
				} else {
					scanValueFlowBackward(receiver, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				}

			case TField(receiver, _):
				if (isDirectThisReceiver(receiver, aliases, inNestedFunction)) {
					// Reading a data field on `this` (`this.next`) does not carry `this`.
					scanThisLivenessBackward(receiver, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				} else {
					scanValueFlowBackward(receiver, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				}

			case TCall(callee, args):
				if (!typeCanCarryClass(value.t, owner)) {
					scanThisLivenessBackward(value, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				} else {
					var state = cloneThisLiveState(liveAfter);
					var receiverPassedAtCall = switch (unwrap(callee).expr) {
						case TField(receiver, FInstance(_, _, _)) if (isDirectThisReceiver(receiver, aliases, inNestedFunction)):
							// `this.method(args...)` and `super.method(args...)` evaluate arguments
							// first and then pass the current `struct` into the target method.
							state.thisLive = true;
							true;
						case _:
							false;
					};
					var index = args.length - 1;
					while (index >= 0) {
						state = scanValueFlowBackward(args[index], state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
						index--;
					}
					if (receiverPassedAtCall) {
						state;
					} else {
						switch (unwrap(callee).expr) {
							case TField(receiver, _):
								if (isDirectThisReceiver(receiver, aliases, inNestedFunction)) {
									scanThisLivenessBackward(receiver, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
								} else {
									scanValueFlowBackward(receiver, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
								}
							case _:
								scanValueFlowBackward(callee, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
						}
					}
				}

			case TNew(_, _, args) | TArrayDecl(args):
				var state = cloneThisLiveState(liveAfter);
				var index = args.length - 1;
				while (index >= 0) {
					state = scanValueFlowBackward(args[index], state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					index--;
				}
				state;

			case TObjectDecl(fields):
				var state = cloneThisLiveState(liveAfter);
				var index = fields.length - 1;
				while (index >= 0) {
					state = scanValueFlowBackward(fields[index].expr, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					index--;
				}
				state;

			case TArray(arr, indexExpr):
				var state = scanThisLivenessBackward(indexExpr, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				scanValueFlowBackward(arr, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TEnumParameter(enumExpr, _, _):
				scanValueFlowBackward(enumExpr, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TBinop(OpAssign, lhs, rhs):
				var writeTarget = thisFieldWriteTarget(lhs, aliases, inNestedFunction);
				if (writeTarget != null) {
					recordIfLostWrite(writeTarget, value.pos, liveAfter, inNestedFunction, inLoop, lostWrites);
					scanValueFlowBackward(rhs, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				} else {
					var assignedLocal = directLocal(lhs);
					if (assignedLocal != null) {
						var state = cloneThisLiveState(liveAfter);
						state.liveLocals.remove(assignedLocal.id);
						scanValueFlowBackward(rhs, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					} else {
						var state = scanValueFlowBackward(rhs, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
						scanThisLivenessBackward(lhs, state, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
					}
				}

			case TBinop(OpNullCoal, left, right):
				var rightState = scanValueFlowBackward(right, cloneThisLiveState(liveAfter), owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
				var merged = joinThisLiveStates(liveAfter, rightState);
				scanValueFlowBackward(left, merged, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);

			case TFunction(innerFunc):
				scanFunctionForLostThisWrites(owner, innerFunc, aliases, true, lostWrites);
				var state = cloneThisLiveState(liveAfter);
				if (innerFunc.expr != null) {
					addCapturedClosureFlow(innerFunc.expr, state, aliases, inNestedFunction);
				}
				state;

			case _:
				scanThisLivenessBackward(value, liveAfter, owner, returnsVoid, aliases, inNestedFunction, inLoop, lostWrites);
		};
	}

	/**
	 * Marks locals captured by a returned closure. In an outer method, Haxe's
	 * synthetic `_gthis = this` is hoisted at method entry (before any
	 * `this.<field>` write), so `_gthis` must stay in `liveLocals` rather than
	 * setting `thisLive = true` at the closure creation site.
	 */
	static function addCapturedClosureFlow(closureBody:TypedExpr, state:ThisLiveState, aliases:ThisAliasSets, inNestedFunction:Bool):Void {
		function visit(expr:TypedExpr):Void {
			switch (expr.expr) {
				case TConst(TThis):
					state.thisLive = true;
				case TLocal(variable):
					if (inNestedFunction && aliases.gthisIds.exists(variable.id)) {
						state.thisLive = true;
					} else if (!isPrimitiveOrVoidType(variable.t)) {
						state.liveLocals.set(variable.id, true);
					}
				case _:
			}
			TypedExprTools.iter(expr, visit);
		}
		visit(closureBody);
	}

	static function recordIfLostWrite(writeTarget:ThisFieldWriteTarget, position:Position, liveAfter:ThisLiveState, inNestedFunction:Bool, inLoop:Bool,
			lostWrites:Array<LostThisFieldWrite>):Void {
		if (writeTarget.isUserAlias) {
			lostWrites.push({
				fieldName: writeTarget.fieldName,
				position: position,
				writeContext: AliasBinding
			});
		} else if (!liveAfter.thisLive || (inLoop && liveAfter.mayContinueLoop)) {
			lostWrites.push({
				fieldName: writeTarget.fieldName,
				position: position,
				writeContext: currentWriteContext(inNestedFunction, inLoop)
			});
		}
	}

	static function thisFieldWriteTarget(target:TypedExpr, aliases:ThisAliasSets, inNestedFunction:Bool):Null<ThisFieldWriteTarget> {
		return switch (unwrap(target).expr) {
			case TField(receiver, fa) if (!isHaxeTimerRunField(receiver, fa)):
				var fieldName = switch (fa) {
					case FInstance(_, _, fieldRef):
						var field = fieldRef.get();
						switch (field.kind) {
							case FVar(_, _) | FMethod(MethDynamic): field.name;
							case _: null;
						}
					case FDynamic(name):
						name;
					case _:
						null;
				};
				if (fieldName == null) {
					return null;
				}
				switch (unwrap(receiver).expr) {
					case TConst(TThis | TSuper):
						{fieldName: fieldName, isUserAlias: false};
					case TLocal(variable) if (aliases.gthisIds.exists(variable.id)):
						{fieldName: fieldName, isUserAlias: !inNestedFunction};
					case TLocal(variable) if (aliases.userAliasIds.exists(variable.id)):
						{fieldName: fieldName, isUserAlias: true};
					case _:
						null;
				}
			case _:
				null;
		};
	}

	static function isDirectThisReceiver(expr:TypedExpr, aliases:ThisAliasSets, inNestedFunction:Bool):Bool {
		return switch (unwrap(expr).expr) {
			case TConst(TThis | TSuper): true;
			case TLocal(variable) if (inNestedFunction && aliases.gthisIds.exists(variable.id)): true;
			case _: false;
		};
	}

	static function isHaxeTimerRunField(receiver:TypedExpr, fa:FieldAccess):Bool {
		var name = switch (fa) {
			case FInstance(_, _, cf) | FClosure(_, cf): cf.get().name;
			case FDynamic(s): s;
			case _: "";
		};
		if (name != "run") {
			return false;
		}
		return switch (TypeTools.follow(receiver.t)) {
			case TInst(classRef, _): var cls = classRef.get(); cls.name == "Timer" && cls.pack.length == 1 && (cls.pack[0] == "haxe" || cls.pack[0] == "Haxe");
			case _:
				false;
		};
	}

	static function currentWriteContext(inNestedFunction:Bool, inLoop:Bool):LostThisWriteContext {
		return if (inNestedFunction) {
			NestedFunction;
		} else if (inLoop) {
			LoopBody;
		} else {
			MethodReturn;
		};
	}

	static function reportLostThisFieldWrites(classType:ClassType, methodName:String, lostWrites:Array<LostThisFieldWrite>):Void {
		if (lostWrites.length == 0) {
			return;
		}
		lostWrites.sort((left, right) -> {
			var leftInfo = Context.getPosInfos(left.position);
			var rightInfo = Context.getPosInfos(right.position);
			return leftInfo.min - rightInfo.min;
		});
		var seenPositions = new Map<String, Bool>();
		for (write in lostWrites) {
			var info = Context.getPosInfos(write.position);
			var key = '${info.file}:${info.min}:${info.max}';
			if (seenPositions.exists(key)) {
				continue;
			}
			seenPositions.set(key, true);
			var guidance = switch (write.writeContext) {
				case LoopBody:
					'Updates to `this` inside a loop are not carried out of the loop or to the next iteration. ' +
					'Pass state explicitly in local variables and return the updated value.';
				case NestedFunction:
					'Updates to `this` inside a closure stay local to that closure and never update the enclosing object. ' +
					'Pass state explicitly and return the updated value.';
				case AliasBinding:
					'Updates through a local alias of `this` do not update `this` in Elixir. ' +
					'Pass state explicitly and return the updated value (or write to `this` directly in a fluent method that returns `this`).';
				case MethodReturn:
					'Pass state explicitly and return the updated value (or return `this` from a fluent method).';
			};
			Context.error('Reflaxe.Elixir cannot preserve this write to `this.${write.fieldName}` in `${classType.name}.${methodName}`. '
				+ 'Elixir structs are immutable, so this update would be discarded before reaching the caller. '
				+ guidance
				+ ' Full mutable object state is tracked by the managed-reference work.',
				write.position);
		}
	}

	static function emptyThisLiveState():ThisLiveState {
		return {thisLive: false, mayContinueLoop: false, liveLocals: new Map<Int, Bool>()};
	}

	static function emptyLoopContinueState():ThisLiveState {
		return {thisLive: false, mayContinueLoop: true, liveLocals: new Map<Int, Bool>()};
	}

	static function cloneLocalMap(source:Map<Int, Bool>):Map<Int, Bool> {
		var copy = new Map<Int, Bool>();
		for (key in source.keys()) {
			copy.set(key, true);
		}
		return copy;
	}

	static function cloneThisLiveState(source:ThisLiveState):ThisLiveState {
		return {
			thisLive: source.thisLive,
			mayContinueLoop: source.mayContinueLoop,
			liveLocals: cloneLocalMap(source.liveLocals)
		};
	}

	static function joinThisLiveStates(left:ThisLiveState, right:ThisLiveState):ThisLiveState {
		var locals = cloneLocalMap(left.liveLocals);
		for (key in right.liveLocals.keys()) {
			locals.set(key, true);
		}
		return {
			thisLive: left.thisLive || right.thisLive,
			mayContinueLoop: left.mayContinueLoop || right.mayContinueLoop,
			liveLocals: locals
		};
	}

	static function isVoidType(type:Type):Bool {
		return switch (TypeTools.follow(type)) {
			case TAbstract(aRef, _): var abs = aRef.get(); abs.pack.length == 0 && abs.name == "Void";
			case _:
				false;
		};
	}

	static function isPrimitiveOrVoidType(type:Type):Bool {
		return switch (TypeTools.follow(type)) {
			case TAbstract(aRef, _): var abs = aRef.get(); abs.pack.length == 0 && switch (abs.name) {
					case "Void" | "Bool" | "Int" | "Float" | "UInt" | "Single": true;
					case _: false;
				};
			case TInst(cRef, _): var cls = cRef.get(); cls.pack.length == 0 && cls.name == "String";
			case _:
				false;
		};
	}

	static function typeCanCarryClass(type:Type, owner:ClassType):Bool {
		return typeCanCarryClassRec(type, owner, new Map<String, Bool>(), {remaining: 64});
	}

	static function typeCanCarryClassRec(type:Type, owner:ClassType, active:Map<String, Bool>, budget:{remaining:Int}):Bool {
		if (budget.remaining <= 0) {
			return true;
		}
		budget.remaining--;

		return switch (type) {
			case TMono(ref):
				var inner = ref.get();
				inner == null ? true : typeCanCarryClassRec(inner, owner, active, budget);

			case TLazy(loader):
				typeCanCarryClassRec(loader(), owner, active, budget);

			case TDynamic(inner):
				inner == null ? true : typeCanCarryClassRec(inner, owner, active, budget);

			case TFun(_, _):
				true;

			case TType(tRef, params):
				var def = tRef.get();
				var key = 'T:${def.module}.${def.name}';
				if (active.exists(key)) {
					return false;
				}
				active.set(key, true);
				var resolved = TypeTools.applyTypeParameters(def.type, def.params, params);
				var found = typeCanCarryClassRec(resolved, owner, active, budget);
				active.remove(key);
				found;

			case TAbstract(aRef, params):
				var abs = aRef.get();
				if (abs.pack.length == 0) {
					switch (abs.name) {
						case "Void" | "Bool" | "Int" | "Float" | "UInt" | "Single":
							return false;
						case "Any":
							return true;
						case "Null" if (params.length == 1):
							return typeCanCarryClassRec(params[0], owner, active, budget);
						case _:
					}
				}
				if (abs.meta.has(":coreType")) {
					if ((abs.pack.length == 0 || (abs.pack.length == 1 && abs.pack[0] == "haxe"))
						&& (abs.name == "Int32" || abs.name == "Int64")) {
						return false;
					}
					if (params.length > 0) {
						for (param in params) {
							if (typeCanCarryClassRec(param, owner, active, budget)) {
								return true;
							}
						}
						return false;
					}
					return true;
				}
				var key = 'A:${abs.module}.${abs.name}';
				if (active.exists(key)) {
					return false;
				}
				active.set(key, true);
				var resolved = TypeTools.applyTypeParameters(abs.type, abs.params, params);
				var found = typeCanCarryClassRec(resolved, owner, active, budget);
				active.remove(key);
				found;

			case TAnonymous(aRef):
				for (field in aRef.get().fields) {
					if (typeCanCarryClassRec(field.type, owner, active, budget)) {
						return true;
					}
				}
				false;

			case TEnum(eRef, params):
				var en = eRef.get();
				var key = 'E:${en.module}.${en.name}';
				if (active.exists(key)) {
					return false;
				}
				active.set(key, true);
				var found = false;
				for (construct in en.constructs) {
					var ctorType = TypeTools.applyTypeParameters(construct.type, en.params, params);
					switch (ctorType) {
						case TFun(args, _):
							for (arg in args) {
								if (typeCanCarryClassRec(arg.t, owner, active, budget)) {
									found = true;
									break;
								}
							}
						case _:
					}
					if (found) {
						break;
					}
				}
				active.remove(key);
				found;

			case TInst(cRef, params):
				var cls = cRef.get();
				if (cls.pack.length == 0 && cls.name == "String") {
					return false;
				}
				if (cls.kind.match(KTypeParameter(_))) {
					return true;
				}
				if (isAssignableToClass(owner, cls)) {
					return true;
				}
				for (param in params) {
					if (typeCanCarryClassRec(param, owner, active, budget)) {
						return true;
					}
				}
				if (cls.pack.length == 0 && cls.name == "Array") {
					return false;
				}
				if (cls.isInterface) {
					if (cls.pack.length == 2 && cls.pack[0] == "haxe" && cls.pack[1] == "Constraints" && cls.name == "IMap") {
						return false;
					}
					return true;
				}
				var key = 'C:${cls.module}.${cls.name}';
				if (active.exists(key)) {
					return false;
				}
				active.set(key, true);
				var found = classFieldsCanCarry(cls, params, owner, active, budget);
				active.remove(key);
				found;
		};
	}

	static function classFieldsCanCarry(cls:ClassType, params:Array<Type>, owner:ClassType, active:Map<String, Bool>, budget:{remaining:Int}):Bool {
		for (field in cls.fields.get()) {
			switch (field.kind) {
				case FVar(_, _):
					var fieldType = TypeTools.applyTypeParameters(field.type, cls.params, params);
					if (typeCanCarryClassRec(fieldType, owner, active, budget)) {
						return true;
					}
				case _:
			}
		}
		if (cls.superClass != null) {
			var superParams = [
				for (p in cls.superClass.params)
					TypeTools.applyTypeParameters(p, cls.params, params)
			];
			return classFieldsCanCarry(cls.superClass.t.get(), superParams, owner, active, budget);
		}
		return false;
	}

	static function isAssignableToClass(source:ClassType, target:ClassType):Bool {
		if (sameClassType(source, target)) {
			return true;
		}
		for (iface in source.interfaces) {
			if (interfaceMatchesOrExtends(iface.t.get(), target)) {
				return true;
			}
		}
		if (source.superClass != null) {
			return isAssignableToClass(source.superClass.t.get(), target);
		}
		return false;
	}

	static function interfaceMatchesOrExtends(source:ClassType, target:ClassType):Bool {
		if (sameClassType(source, target)) {
			return true;
		}
		for (iface in source.interfaces) {
			if (interfaceMatchesOrExtends(iface.t.get(), target)) {
				return true;
			}
		}
		return false;
	}

	static inline function sameClassType(left:ClassType, right:ClassType):Bool {
		return left.module == right.module && left.name == right.name && left.pack.join(".") == right.pack.join(".");
	}

	static function isProjectSource(position:Position, projectRoot:String, compilerOwnedRoots:Array<String>):Bool {
		var root = ensureTrailingSlash(projectRoot);
		var file = normalizePath(Context.getPosInfos(position).file);
		if (file == null || file == "") {
			return false;
		}

		if (!Path.isAbsolute(file)) {
			file = normalizePath(Path.join([root, file]));
		}

		if (!StringTools.startsWith(file, root)) {
			return false;
		}

		for (compilerOwnedRoot in compilerOwnedRoots) {
			if (StringTools.startsWith(file, compilerOwnedRoot)) {
				return false;
			}
		}
		return true;
	}

	/** Identifies compiler and framework classpaths by owned marker files, not user directory names. */
	static function findCompilerOwnedRoots(projectRoot:String):Array<String> {
		var roots:Array<String> = [];
		for (classPath in Context.getClassPath()) {
			var absolute = normalizePath(Path.isAbsolute(classPath) ? classPath : Path.join([projectRoot, classPath]));
			if (hasCompilerOwnedMarker(absolute)) {
				roots.push(ensureTrailingSlash(absolute));
			}
		}
		return roots;
	}

	static function hasCompilerOwnedMarker(classPath:String):Bool {
		return FileSystem.exists(Path.join([classPath, "reflaxe", "elixir", "CompilerInit.hx"]))
			|| FileSystem.exists(Path.join([classPath, "elixir", "otp", "TypeSafeChildSpec.hx"]))
			|| FileSystem.exists(Path.join([classPath, "reflaxe", "ReflectCompiler.hx"]))
			|| FileSystem.exists(Path.join([classPath, "phoenix", "channels", "WireCodecs.hx"]));
	}

	static function ensureTrailingSlash(path:String):String {
		var normalized = normalizePath(path);
		return StringTools.endsWith(normalized, "/") ? normalized : normalized + "/";
	}

	static function normalizePath(path:String):String {
		return Path.normalize(path).split("\\").join("/");
	}

	static function isElixirBuild():Bool {
		var targetName = Context.definedValue("target.name");
		return targetName == "elixir" || Context.defined("elixir_output");
	}
}
#end
