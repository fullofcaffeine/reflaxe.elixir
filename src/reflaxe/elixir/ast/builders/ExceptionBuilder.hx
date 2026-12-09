package reflaxe.elixir.ast.builders;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Expr;
import haxe.macro.Context;
import haxe.macro.TypedExprTools;
import reflaxe.elixir.ast.PassContext.PassTempAllocator;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.RawAuthority;
import reflaxe.elixir.ast.ElixirAST.RawResultRole;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeRawAST;
import reflaxe.elixir.ast.ElixirAST.ERescueClause;
import reflaxe.elixir.ast.ElixirAST.ECaseClause;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.builders.ModuleBuilder;
import reflaxe.elixir.CompilationContext;
import reflaxe.elixir.CompilationContext.LoopControlStateSpec;
import reflaxe.elixir.ast.analyzers.VariableAnalyzer;

/**
 * ExceptionBuilder: Handles try/catch/throw exception patterns
 * 
 * WHY: Centralizes exception handling transformation from Haxe to Elixir
 * - Simplifies ElixirASTBuilder by extracting ~70 lines of exception code
 * - Provides consistent exception pattern transformation
 * - Handles try/catch blocks with proper rescue clauses
 * - Manages throw/break/continue control flow exceptions
 * 
 * WHAT: Transforms Haxe exception handling to idiomatic Elixir patterns
 * - TTry/TCatch → try/rescue blocks with pattern matching
 * - TThrow → Elixir throw with proper atom formatting
 * - TBreak/TContinue → Special control flow exceptions
 * - Exception variable naming and pattern extraction
 * 
 * HOW: AST transformation with Elixir exception semantics
 * - Converts catch clauses to rescue clauses with patterns
 * - Handles exception variable binding in rescue blocks
 * - Transforms control flow breaks to throwable atoms
 * - Preserves exception handling semantics across languages
 * 
 * ARCHITECTURE BENEFITS:
 * - Single Responsibility: Focused solely on exception handling
 * - Open/Closed Principle: Can extend exception patterns without modifying core
 * - Testability: Exception handling can be tested independently
 * - Maintainability: Clear boundaries for exception-related code
 * 
 * EDGE CASES:
 * - Empty catch blocks (generate nil body)
 * - Multiple catch clauses (multiple rescue patterns)
 * - Nested try blocks (proper scoping)
 * - Control flow exceptions (break/continue in loops)
 * - Rethrow patterns (re-raising exceptions)
 */
@:nullSafety(Off)
class ExceptionBuilder {
	static inline var HAXE_THROW_MODULE = "Reflaxe.Elixir.HaxeThrow";
	static inline var HAXE_THROW_VALUE_FIELD = "value";

	/**
	 * Build try/catch exception handling block
	 * 
	 * WHY: Exception handling is fundamental for error recovery
	 * WHAT: Converts TTry with catch clauses to Elixir try/rescue
	 * HOW: Transforms body and catch clauses to rescue patterns
	 * 
	 * @param e The expression to try
	 * @param catches Array of catch clauses
	 * @param context Compilation context
	 * @return ElixirASTDef for try/rescue block
	 */
	public static function buildTry(e:TypedExpr, catches:Array<{v:TVar, expr:TypedExpr}>, context:CompilationContext):Null<ElixirASTDef> {
		#if debug_ast_builder
		#end

		// Build the try body
		var body = if (context.compiler != null) {
			// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
			// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
			reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e, context);
		} else {
			return null;
		};

		if (body == null) {
			#if debug_ast_builder
			#end
			return null;
		}

		var handlerNames = handlerBindingNames(e, catches, context);
		// An explicit target marker admits only synchronous exits. Ordinary Haxe
		// catches remain rescue clauses and never swallow native throw/exit values.
		var nativeExitCatches = [for (c in catches) if (isNativeExitCatchType(c.v.t)) c];
		if (nativeExitCatches.length > 0) {
			if (catches.length != 1) {
				context.error("A native Elixir exit catch must be the only catch clause. Nest a separate try to handle exceptions.",
					nativeExitCatches[0].expr.pos);
				return null;
			}
			var nativeCatch = nativeExitCatches[0];
			var handler = buildHandler(nativeCatch.v, nativeCatch.expr, handlerNames.get(nativeCatch.v.id), context);
			return ETry(body, [], [
				{kind: Exit, pattern: handler.name == "_" ? PWildcard : PVar(handler.name), body: handler.body}
			], null, null);
		}
		var nativeExceptionCatches = [for (c in catches) if (isNativeExceptionCatchType(c.v.t)) c];
		if (nativeExceptionCatches.length > 0) {
			if (catches.length != 1) {
				context.error("A native Elixir exception catch must be the only catch clause because it rescues the complete target exception domain.",
					nativeExceptionCatches[0].expr.pos);
				return null;
			}

			var nativeCatch = nativeExceptionCatches[0];
			var handler = buildHandler(nativeCatch.v, nativeCatch.expr, handlerNames.get(nativeCatch.v.id), context);
			var nativeCatchName = handler.name;
			var nativeCatchBody = handler.body;

			return ETry(body, [
				{
					pattern: nativeCatchName == "_" ? PWildcard : PVar(nativeCatchName),
					body: nativeCatchBody
				}
			], [], null, null);
		}

		// Haxe `try/catch` must not intercept loop-control `throw(:break|:continue)` which we use internally.
		// Those are Elixir `throw/1` payloads and are intentionally handled by `catch` clauses in LoopBuilder.
		// Therefore, we compile Haxe exceptions as Elixir exceptions (raise/rescue), not `throw`.

		var exceptionVarName = "haxe_exception";
		var exceptionVar = makeAST(EVar(exceptionVarName));

		// Normalize the rescued exception into a "thrown value":
		// - If it's our wrapper exception, unwrap the original value.
		// - Otherwise, treat the exception struct itself as the thrown value.
		var unwrapValueVarName = "haxe_unwrapped_value";
		var unwrapCase = makeAST(ECase(exceptionVar, [
			{
				pattern: PStruct(HAXE_THROW_MODULE, [{key: HAXE_THROW_VALUE_FIELD, value: PVar(unwrapValueVarName)}]),
				body: makeAST(EVar(unwrapValueVarName))
			},
			{
				pattern: PWildcard,
				body: exceptionVar
			}
		]));

		// Dispatch uses `{thrown_value, exception}` so we can bind either the original thrown
		// value and preserve the native exception for unmatched rethrows. Base Haxe
		// catches normalize the value through the standard exception implementation.
		var dispatchScrutinee = makeAST(ETuple([unwrapCase, exceptionVar]));

		var hasCatchAll = false;
		var hasHaxeExceptionCatch = false;
		var caseClauses:Array<ECaseClause> = [];

		for (c in catches) {
			var handler = buildHandler(c.v, c.expr, handlerNames.get(c.v.id), context);
			var catchVarName = handler.name;
			var isHaxeExceptionCatch = isHaxeExceptionCatchType(c.v.t);
			if (isCatchAll(c.v))
				hasCatchAll = true;
			if (isHaxeExceptionCatch)
				hasHaxeExceptionCatch = true;

			var catchBody = handler.body;

			var pattern:EPattern;
			var guard:Null<ElixirAST> = null;

			if (isHaxeExceptionCatch) {
				// Normalize the original thrown value through the Haxe exception owner.
				pattern = PTuple([catchVarName == "_" ? PWildcard : PVar(catchVarName), PWildcard]);
				if (catchVarName != "_") {
					catchBody = makeAST(EBlock([
						makeAST(EMatch(PVar(catchVarName),
							makeAST(ERemoteCall(makeAST(EVar(HAXE_THROW_MODULE)), "normalize_caught", [makeAST(EVar(catchVarName))])))),
						catchBody
					]));
				}
			} else {
				// Bind the original thrown value as the catch variable.
				var thrownBinderName = catchVarName == "_" ? "haxe_catch_value" : catchVarName;
				pattern = PTuple([PVar(thrownBinderName), PWildcard]);
				if (!isCatchAll(c.v)) {
					guard = buildCatchTypeGuard(makeAST(EVar(thrownBinderName)), c.v.t);
					if (guard == null)
						guard = makeAST(EBoolean(false));
				}
			}

			caseClauses.push({
				pattern: pattern,
				guard: guard,
				body: catchBody
			});
			// Haxe selects the first matching handler. A base exception or Dynamic
			// handler consumes every remaining value; later clauses are unreachable.
			if (hasCatchAll || hasHaxeExceptionCatch)
				break;
		}

		if (!hasCatchAll && !hasHaxeExceptionCatch) {
			// Preserve original exception and stacktrace when no Haxe catch matches.
			// This keeps semantics consistent with Haxe: unmatched exceptions propagate.
			caseClauses.push({
				pattern: PWildcard,
				body: makeAST(ECall(null, "reraise", [exceptionVar, makeAST(EVar("__STACKTRACE__"))]))
			});
		}

		var rescueBody = makeAST(EBlock([
			makeRawAST("Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)",
				MigrationDebt("ExceptionBuilder.stacktraceCapture", "haxe.elixir.codex-75i.4"), null, null, null, RawResultRole.Statement),
			makeAST(ECase(dispatchScrutinee, caseClauses))
		]));

		var rescueClauses:Array<ERescueClause> = [
			{
				pattern: PVar(exceptionVarName),
				body: rescueBody
			}
		];

		return ETry(body, rescueClauses, [], null, null);
	}

	/**
	 * Keep handler-local bindings distinct before branch joins export outer state.
	 * A sibling handler can update an outer `value` while this handler binds its
	 * own `value`. Reserve the surrounding typed names and map only this TVar ID;
	 * a name-based substitution would also rename the outer binding. Scan the
	 * typed source once per try; sibling handlers can share a name because their
	 * scopes are separate. Reuse the deterministic allocator for occupied names.
	 */
	static function handlerBindingNames(protectedBody:TypedExpr, catches:Array<{v:TVar, expr:TypedExpr}>, context:CompilationContext):Map<Int, String> {
		var reserved = new Map<String, Bool>();
		var handlerIds = new Map<Int, Bool>();
		for (handler in catches)
			handlerIds.set(handler.v.id, true);
		function reserve(variable:TVar):Void {
			if (!handlerIds.exists(variable.id))
				reserved.set(VariableBuilder.resolveVariableName(variable, context), true);
		}
		function visit(node:TypedExpr):Void {
			switch (node.expr) {
				case TLocal(variable) | TVar(variable, _):
					reserve(variable);
				case TFunction(fn):
					for (arg in fn.args)
						reserve(arg.v);
				case TTry(_, handlers):
					for (handler in handlers)
						reserve(handler.v);
				default:
			}
			TypedExprTools.iter(node, visit);
		}
		var owner = context.currentFunction == null ? null : context.currentFunction.expr();
		if (owner != null)
			visit(owner);
		visit(protectedBody);
		for (handler in catches)
			visit(handler.expr);
		var names = new Map<Int, String>();
		var reservedNames = [for (name in reserved.keys()) name];
		for (handler in catches) {
			var original = VariableBuilder.resolveVariableName(handler.v, context);
			var allocator = new PassTempAllocator(reservedNames);
			names.set(handler.v.id, original == "_" ? "_" : allocator.allocate(original));
		}
		return names;
	}

	/** Build with an ID-only mapping, restoring it even if macro compilation fails. */
	static function buildHandler(variable:TVar, expression:TypedExpr, name:String, context:CompilationContext,
			?lower:TypedExpr->ElixirAST):{name:String, body:ElixirAST} {
		var key = Std.string(variable.id);
		var previous = context.tempVarRenameMap.get(key);
		context.tempVarRenameMap.set(key, name);
		function restore():Void {
			if (previous == null)
				context.tempVarRenameMap.remove(key);
			else
				context.tempVarRenameMap.set(key, previous);
		}
		try {
			var body = lower == null ? reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(expression, context) : lower(expression);
			restore();
			return {name: name, body: body == null ? makeAST(ENil) : body};
		} catch (error:haxe.Exception) {
			restore();
			throw error;
		}
	}

	/**
	 * Recognize the exit marker through typedefs before thrown-value dispatch.
	 * A local alias must preserve `catch :exit`, not silently become a rescue
	 * guard for an extern class that has no runtime module.
	 */
	static function isNativeExitCatchType(t:Null<Type>):Bool {
		if (t == null)
			return false;
		return switch (haxe.macro.TypeTools.follow(t)) {
			case TInst(ref, _): var type = ref.get(); type.meta.has(":elixirNativeExit") || type.meta.has("elixirNativeExit");
			default: false;
		}
	}

	static function isNativeExceptionCatchType(t:Null<Type>):Bool {
		if (t == null)
			return false;
		return switch (t) {
			case TLazy(resolve): isNativeExceptionCatchType(resolve());
			case TAbstract(ref, _): var type = ref.get(); type.meta.has(":elixirNativeException") || type.meta.has("elixirNativeException");
			case TInst(ref, _): var type = ref.get(); type.meta.has(":elixirNativeException") || type.meta.has("elixirNativeException");
			default: false;
		}
	}

	/**
	 * Build throw expression
	 * 
	 * WHY: Exceptions need to be raised in Elixir
	 * WHAT: Converts TThrow to Elixir throw
	 * HOW: Wraps expression in EThrow
	 * 
	 * @param e The expression to throw
	 * @param context Compilation context
	 * @return ElixirASTDef for throw expression
	 */
	public static function buildThrow(e:TypedExpr, context:CompilationContext):Null<ElixirASTDef> {
		#if debug_ast_builder
		#end

		var throwExpr = if (context.compiler != null) {
			// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
			// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
			reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e, context);
		} else {
			return null;
		};

		if (throwExpr == null) {
			#if debug_ast_builder
			#end
			return null;
		}

		// Compile Haxe `throw` as Elixir `raise` so it is caught by `rescue` and does not
		// interfere with internal loop-control `throw(:break|:continue)` which uses `catch`.
		//
		// We wrap non-exception values in a stable exception module so Haxe can `throw` any term
		// (strings, ints, maps, etc.) while still using Elixir's exception mechanism.
		// Ensure the thrown expression is evaluated exactly once: we only pass it as `value: ...`.
		// The wrapper exception can derive a message on demand (or default to an empty message).
		var attrs = makeAST(EKeywordList([{key: HAXE_THROW_VALUE_FIELD, value: throwExpr}]));
		return ERaise(makeAST(EVar(HAXE_THROW_MODULE)), attrs);
	}

	static function buildCatchTypeGuard(valueExpr:ElixirAST, t:Null<Type>):Null<ElixirAST> {
		if (t == null)
			return null;
		return switch (t) {
			case TDynamic(_):
				null;
			case TLazy(f):
				buildCatchTypeGuard(valueExpr, f());
			case TMono(_):
				null;
			case TAbstract(absRef, _):
				var abs = absRef.get();
				var pack = abs.pack;
				var name = abs.name;
				// Common core abstracts.
				if (pack.length == 0) {
					switch (name) {
						case "Int": makeAST(ECall(null, "is_integer", [valueExpr]));
						case "Float": buildHaxeFloatCatchGuard(valueExpr);
						case "Bool": makeAST(ECall(null, "is_boolean", [valueExpr]));
						default: null;
					}
				} else {
					null;
				}
			case TInst(clsRef, _):
				var cls = clsRef.get();
				if (cls.name == "String") {
					makeAST(ECall(null, "is_binary", [valueExpr]));
				} else if (cls.name == "Array") {
					makeAST(ECall(null, "is_list", [valueExpr]));
				} else if (cls.name == "Map") {
					makeAST(ECall(null, "is_map", [valueExpr]));
				} else {
					// User-defined classes compile to reflaxe objects (maps tagged with :__reflaxe_class__).
					// Some runtime exceptions are real Elixir structs (e.g. defexception), so we accept both.
					var moduleName = ModuleBuilder.extractModuleName(cls);
					buildReflaxeOrStructGuard(valueExpr, moduleName);
				}
			case TEnum(enumRef, _):
				// Enums compile to tagged tuples like {:some, v} / {:none}.
				// We approximate `catch(e:MyEnum)` as `is_tuple(e) and elem(e, 0) in [:tag1, ...]`.
				var enm = enumRef.get();
				var tags:Array<ElixirAST> = [];
				for (c in enm.constructs) {
					tags.push(makeAST(EAtom(c.name)));
				}
				// Avoid generating nonsense for empty enums.
				if (tags.length == 0) {
					null;
				} else {
					var isTuple = makeAST(ECall(null, "is_tuple", [valueExpr]));
					var tag0 = makeAST(ECall(null, "elem", [valueExpr, makeAST(EInteger(0))]));
					var inTags = makeAST(EBinary(In, tag0, makeAST(EList(tags))));
					makeAST(EBinary(And, isTuple, inTags));
				}
			default:
				null;
		}
	}

	/**
	 * Recognize the base exception by its source module after native renaming.
	 * Haxe can report `Reflaxe.Exception` as its class path during generation;
	 * the original module remains `haxe.Exception`. Checking the package would
	 * turn `catch (e:haxe.Exception)` into a narrow record-type test and let
	 * thrown strings escape. Follow typedef aliases before checking identity;
	 * subclasses still use ordinary typed guards.
	 */
	static function isHaxeExceptionCatchType(t:Null<Type>):Bool {
		if (t == null)
			return false;
		return switch (haxe.macro.TypeTools.follow(t)) {
			case TInst(clsRef, _): var cls = clsRef.get(); cls.module == "haxe.Exception" && cls.name == "Exception";
			default:
				false;
		};
	}

	/**
	 * Build a guard that matches either:
	 * - a real Elixir struct of the given module (is_struct/2), OR
	 * - a reflaxe class map tagged with `:__reflaxe_class__ => Module`.
	 *
	 * WHY
	 * - Reflaxe.Elixir represents most Haxe class instances as tagged maps, not Elixir structs.
	 * - Haxe `try/catch(e:MyClass)` must still work reliably under `--warnings-as-errors` and
	 *   runtime execution; `is_struct/2` alone is insufficient for tagged maps like `%{:__reflaxe_class__ => Eof}`.
	 *
	 * NOTE
	 * - We only use guard-safe operations: is_map/1, is_map_key/2, map access, and is_struct/2.
	 */
	static function buildReflaxeOrStructGuard(valueExpr:ElixirAST, moduleName:String):ElixirAST {
		var moduleAst = makeAST(EVar(moduleName));
		var structGuard = makeAST(ECall(null, "is_struct", [valueExpr, moduleAst]));

		var isMapGuard = makeAST(ECall(null, "is_map", [valueExpr]));
		var keyAtom = makeAST(EAtom("__reflaxe_class__"));
		// Elixir guard: is_map_key(map, key)
		var hasKeyGuard = makeAST(ECall(null, "is_map_key", [valueExpr, keyAtom]));
		// Guard-safe map access: use :erlang.map_get/2 (Access.get/2 is not allowed in guards).
		var classAccess = makeAST(ERemoteCall(makeAST(EAtom("erlang")), "map_get", [keyAtom, valueExpr]));
		var classEqGuard = makeAST(EBinary(Equal, classAccess, moduleAst));
		var taggedMapGuard = makeAST(EBinary(And, isMapGuard, makeAST(EBinary(And, hasKeyGuard, classEqGuard))));

		return makeAST(EBinary(Or, structGuard, taggedMapGuard));
	}

	static function buildHaxeFloatCatchGuard(valueExpr:ElixirAST):ElixirAST {
		// Rescue/catch clauses become Elixir guards, and guards cannot call arbitrary
		// remote helper functions. Build the HaxeFloat check from guard-safe operations
		// instead of calling Reflaxe.Elixir.HaxeFloat.is_haxe_float/1 here.
		var isNativeFloat = makeAST(ECall(null, "is_float", [valueExpr]));
		var isTuple = makeAST(ECall(null, "is_tuple", [valueExpr]));
		var tupleSize = makeAST(ECall(null, "tuple_size", [valueExpr]));
		var hasTwoElements = makeAST(EBinary(Equal, tupleSize, makeAST(EInteger(2))));
		var tupleTag = makeAST(ECall(null, "elem", [valueExpr, makeAST(EInteger(0))]));
		var hasHaxeFloatTag = makeAST(EBinary(Equal, tupleTag, makeAST(EVar("Reflaxe.Elixir.HaxeFloat"))));
		var tupleKind = makeAST(ECall(null, "elem", [valueExpr, makeAST(EInteger(1))]));
		var isNan = makeAST(EBinary(Equal, tupleKind, makeAST(EAtom("nan"))));
		var isPositiveInfinity = makeAST(EBinary(Equal, tupleKind, makeAST(EAtom("positive_infinity"))));
		var isNegativeInfinity = makeAST(EBinary(Equal, tupleKind, makeAST(EAtom("negative_infinity"))));
		var isKnownSpecialKind = makeAST(EBinary(Or, isNan, makeAST(EBinary(Or, isPositiveInfinity, isNegativeInfinity))));
		var isSpecialFloat = makeAST(EBinary(And, isTuple, makeAST(EBinary(And, hasTwoElements, makeAST(EBinary(And, hasHaxeFloatTag, isKnownSpecialKind))))));
		return makeAST(EBinary(Or, isNativeFloat, isSpecialFloat));
	}

	// NOTE: buildTry tracks presence inline.

	/**
	 * Build the current reducer state captured by a loop-control throw.
	 *
	 * WHAT
	 * - Materializes the exact variable or tuple shape registered by the innermost loop builder.
	 *
	 * WHY
	 * - `break` and `continue` can occur after state rebinding inside a reducer iteration, so the
	 *   catch clause cannot safely fall back to the reducer's entry value.
	 *
	 * HOW
	 * - Reads the top function-scoped LoopControlStateSpec and builds the corresponding Elixir AST.
	 *
	 * EXAMPLES
	 * - `LoopStateVar("output_acc")` becomes `output_acc`.
	 * - `LoopStateTuple(["acc_i", "acc_total"])` becomes `{acc_i, acc_total}`.
	 */
	static function buildCurrentLoopControlState(context:CompilationContext):ElixirAST {
		var top = context.loopControlStateStack[context.loopControlStateStack.length - 1];
		return switch (top) {
			case LoopStateVar(name):
				makeAST(EVar(name));
			case LoopStateTuple(names):
				makeAST(ETuple([for (name in names) makeAST(EVar(name))]));
		};
	}

	/**
	 * Build break control flow exception
	 * 
	 * WHY: Loops need break capability in Elixir
	 * WHAT: Generates a throw payload for loop control
	 * HOW:
	 * - When inside a reduce_while-lowered loop, we throw a tagged tuple carrying the
	 *   loop's current state so the reducer can convert it to {:halt, state}.
	 * - Outside of a known loop context, we fall back to throw(:break) (legacy).
	 * 
	 * @return ElixirASTDef for break exception
	 */
	public static function buildBreak(context:CompilationContext):ElixirASTDef {
		#if debug_ast_builder
		#end

		if (context == null || context.loopControlStateStack == null || context.loopControlStateStack.length == 0) {
			// Legacy fallback: throw :break atom (may be caught by reducer wrappers).
			return EThrow(makeAST(EAtom("break")));
		}

		var stateExpr = buildCurrentLoopControlState(context);

		return EThrow(makeAST(ETuple([makeAST(EAtom("break")), stateExpr])));
	}

	/**
	 * Build continue control flow exception
	 * 
	 * WHY: Loops need continue capability in Elixir
	 * WHAT: Generates a throw payload for loop control
	 * HOW:
	 * - When inside a reduce_while-lowered loop, we throw a tagged tuple carrying the
	 *   loop's current state so the reducer can convert it to {:cont, state}.
	 * - Outside of a known loop context, we fall back to throw(:continue) (legacy).
	 * 
	 * @return ElixirASTDef for continue exception
	 */
	public static function buildContinue(context:CompilationContext):ElixirASTDef {
		#if debug_ast_builder
		#end

		if (context == null || context.loopControlStateStack == null || context.loopControlStateStack.length == 0) {
			// Legacy fallback: throw :continue atom (may be caught by reducer wrappers).
			return EThrow(makeAST(EAtom("continue")));
		}

		var stateExpr = buildCurrentLoopControlState(context);

		return EThrow(makeAST(ETuple([makeAST(EAtom("continue")), stateExpr])));
	}

	/**
	 * Check if a catch clause catches all exceptions
	 * 
	 * WHY: Some catch clauses are catch-all handlers
	 * WHAT: Detects wildcard or Dynamic type catches
	 * HOW: Checks variable type for catch-all patterns
	 * 
	 * @param v The catch variable
	 * @return true if this catches all exceptions
	 */
	public static function isCatchAll(v:TVar):Bool {
		// Check if the catch variable type is Dynamic or unspecified
		return switch (v.t) {
			case TDynamic(_): true;
			case null: true; // Untyped catch
			default: false;
		};
	}

	/**
	 * Get exception type name for pattern matching
	 * 
	 * WHY: Different exception types need different patterns
	 * WHAT: Extracts the exception type for rescue matching
	 * HOW: Analyzes type to generate appropriate pattern
	 * 
	 * @param t The exception type
	 * @return Exception type name or null for catch-all
	 */
	public static function getExceptionTypeName(t:Type):Null<String> {
		return switch (t) {
			case TInst(c, _):
				var cls = c.get();
				cls.name;
			case TAbstract(a, _):
				var abs = a.get();
				abs.name;
			default:
				null; // Catch-all
		};
	}
}
#end
