package reflaxe.elixir.ast.builders;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Expr;
import haxe.macro.Context;
import haxe.macro.Type.TypedExpr;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.ElixirMetadata;
import reflaxe.elixir.ast.ElixirAST.RawAuthority;
import reflaxe.elixir.ast.ElixirAST.makePersistentReceiverEffect;
import reflaxe.elixir.ast.ReceiverReturnConventions;
import reflaxe.elixir.ast.ReceiverReturnConventions.ReceiverReturnConvention;
import reflaxe.elixir.CompilationContext;
import reflaxe.elixir.helpers.PatternDetector;
import reflaxe.elixir.ast.builders.VariableBuilder;
import reflaxe.elixir.ast.TypeUtils;
import reflaxe.elixir.ast.naming.ElixirNaming;
import reflaxe.elixir.ast.heex.HeexTsxAstLowerer;
import reflaxe.elixir.macros.HxxMode;
import reflaxe.elixir.macros.HxxModeResolver;

using reflaxe.helpers.ClassFieldHelper;

/**
 * CallExprBuilder: Handles function/method call expression building
 * 
 * WHY: Separates call expression logic from ElixirASTBuilder
 * - Reduces main builder complexity (1100+ lines for TCall alone!)
 * - Centralizes call handling (methods, constructors, special functions)
 * - Handles Phoenix-specific patterns (Presence, PubSub, etc.)
 * 
 * WHAT: Builds ElixirAST nodes for various call types
 * - TCall: Function and method calls
 * - Enum constructor calls with idiomatic handling
 * - Special Haxe operations (Std.is, Type.typeof, etc.)
 * - Phoenix framework integrations
 * 
 * HOW: Analyzes call patterns and generates appropriate AST
 * - Detects enum constructors and generates tuples
 * - Handles special method transformations
 * - Manages function references and lambda calls
 * 
 * ARCHITECTURE BENEFITS:
 * - Single Responsibility: Only call expression logic
 * - Pattern Detection: Sophisticated call type recognition
 * - Framework Integration: Phoenix-specific optimizations
 * - Future-Ready: Easy to add new call patterns
 */
@:nullSafety(Off)
class CallExprBuilder {
	/**
	 * Test whether the current Haxe class and a call target emit the same
	 * Elixir module.
	 *
	 * Haxe class identity is not sufficient because a typed wrapper and an
	 * extern can intentionally map to the same native module. Short names are
	 * also not sufficient because unrelated classes can emit different modules.
	 * For example, `sys.io.File` emits `Sys.IO.File` and calls the native `File`
	 * extern, while a `Phoenix.Presence` wrapper can call that same emitted
	 * module locally.
	 */
	static function isSameElixirModule(currentClass:Null<ClassType>, targetModuleName:String):Bool {
		return currentClass != null && ModuleBuilder.extractModuleName(currentClass) == targetModuleName;
	}

	/**
	 * True when the receiver expression of a method call is itself an assignment,
	 * for example `(r = new EReg("a", ""))` in `(r = new EReg("a", "")).match(s)`.
	 *
	 * WHY: The receiver is stored in a temporary before the call, which gives
	 * `tmp = r = EReg.new(...)`. Assignment cleanup then removes `r =`, and a
	 * `cond` test runs in its own function scope, so the user's variable keeps its
	 * old value and later reads fail at run time. The caller reports an error.
	 * HOW: Looks through parentheses, metadata and casts at the typed expression.
	 * Assignments deeper inside the receiver, such as in a call argument, are not
	 * covered. Negative fixture: `negative/receiver_assignment_unsupported`.
	 */
	static function receiverAssignsVariable(receiver:TypedExpr):Bool {
		return switch (receiver.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _): receiverAssignsVariable(inner);
			case TBinop(OpAssign, _, _) | TBinop(OpAssignOp(_), _, _): true;
			default: false;
		}
	}

	static function unwrapMeta(expr:TypedExpr):TypedExpr {
		return switch (expr.expr) {
			case TMeta(_, inner): unwrapMeta(inner);
			case TParenthesis(inner): unwrapMeta(inner);
			default: expr;
		}
	}

	static function isInjectionName(name:String, configuredName:Null<String>):Bool {
		if (name == null)
			return false;
		if (configuredName == null) {
			return name == "__elixir__" || name == "elixir__";
		}
		if (name == configuredName)
			return true;
		// Some Haxe/typed-AST shapes lose leading underscores; accept the canonical variant too.
		if (configuredName == "__elixir__" && name == "elixir__")
			return true;
		if (configuredName == "elixir__" && name == "__elixir__")
			return true;
		return false;
	}

	/**
	 * Normalizes a resource name returned by `Context.getResources()` into a
	 * standard Haxe `String` whose `.length` matches Unicode codepoint length.
	 *
	 * Haxe 4.3.7's eval interpreter returns map keys from `Context.getResources()`
	 * with byte length rather than codepoint length, which causes `.charAt` scans
	 * to throw `Invalid_argument("index out of bounds")` on non-ASCII names.
	 */
	public static function normalizeResourceName(rawName:String):String {
		if (rawName == null)
			return "";
		return haxe.io.Bytes.ofString(rawName).toString();
	}

	static function buildResourcesTable(context:CompilationContext):ElixirASTDef {
		#if macro
		if (context != null) {
			var currentClass = context.getCurrentClass();
			if (currentClass != null) {
				reflaxe.elixir.ElixirCompiler.noteResourceConsumer(currentClass);
			}
		}
		var resources = Context.getResources();
		var rows:Array<{name:String, encoded:String}> = [];
		for (rawName in resources.keys()) {
			var bytes = resources.get(rawName);
			var normalizedName = normalizeResourceName(rawName);
			var encoded = bytes == null ? "" : haxe.crypto.Base64.encode(bytes);
			rows.push({name: normalizedName, encoded: encoded});
		}
		rows.sort((a, b) -> Reflect.compare(a.name, b.name));
		var entries:Array<ElixirAST> = [];
		for (row in rows) {
			entries.push(makeAST(EMap([
				{key: makeAST(EAtom("name")), value: makeAST(EStringLiteral(row.name))},
				{key: makeAST(EAtom("data")), value: makeAST(EStringLiteral(row.encoded))}
			])));
		}
		return EList(entries);
		#else
		return EList([]);
		#end
	}

	static function isLiveEventProtocolMarker(e:TypedExpr, markerName:String):Bool {
		return switch (unwrapMeta(e).expr) {
			case TField(_, FStatic(classRef, fieldRef)): var cls = classRef.get(); fieldRef.get()
					.name == markerName && cls.name == "LiveEventProtocol" && cls.pack.join(".") == "phoenix.live_view";
			default:
				false;
		}
	}

	static function isLiveEventKeywordMapMarker(e:TypedExpr):Bool {
		return isLiveEventProtocolMarker(e, "keywordMap");
	}

	static function isLiveEventReadableConditionMarker(e:TypedExpr):Bool {
		return isLiveEventProtocolMarker(e, "readableCondition");
	}

	static function fieldAccessName(fa:FieldAccess):String {
		return switch (fa) {
			case FInstance(_, _, cf) | FStatic(_, cf) | FAnon(cf) | FClosure(_, cf):
				cf.get().name;
			case FDynamic(s):
				s;
			case FEnum(_, ef):
				ef.name;
		}
	}

	static function isHaxeTimerExpr(e:TypedExpr):Bool {
		var followed = haxe.macro.TypeTools.follow(e.t);
		var typeName = haxe.macro.TypeTools.toString(followed);
		if (typeName == "haxe.Timer" || typeName == "Haxe.Timer")
			return true;
		return switch (followed) {
			case TInst(classRef, _):
				var classType = classRef.get();
				classType != null
				&& classType.name == "Timer"
				&& classType.pack != null
				&& (classType.pack.join(".") == "haxe" || classType.pack.join(".") == "Haxe");
			default:
				false;
		}
	}

	static inline function stringRemote(fnName:String, callArgs:Array<ElixirAST>):ElixirASTDef {
		return ERemoteCall(makeAST(EVar("String")), fnName, callArgs);
	}

	static inline function stringToolsRemote(fnName:String, callArgs:Array<ElixirAST>):ElixirASTDef {
		return ERemoteCall(makeAST(EVar("StringTools")), fnName, callArgs);
	}

	static function buildStringHaxeCharAt(receiver:ElixirAST, index:ElixirAST):ElixirASTDef {
		return stringToolsRemote("haxe_char_at", [receiver, index]);
	}

	static function buildStringHaxeCharCodeAt(receiver:ElixirAST, index:ElixirAST):ElixirASTDef {
		return stringToolsRemote("haxe_char_code_at", [receiver, index]);
	}

	static function buildStringHaxeSplit(receiver:ElixirAST, delimiter:ElixirAST):ElixirASTDef {
		return stringToolsRemote("haxe_split", [receiver, delimiter]);
	}

	static function buildStringHaxeSubstr(receiver:ElixirAST, pos:ElixirAST, len:ElixirAST, lenMayBeNil:Bool):ElixirASTDef {
		return stringToolsRemote(lenMayBeNil ? "haxe_substr" : "haxe_substr_non_nil_len", [receiver, pos, len]);
	}

	static function buildStringHaxeSubstring(receiver:ElixirAST, startIndex:ElixirAST, endIndex:ElixirAST):ElixirASTDef {
		return stringToolsRemote("haxe_substring", [receiver, startIndex, endIndex]);
	}

	static function buildStringHaxeIndexOf(receiver:ElixirAST, value:ElixirAST, startIndex:ElixirAST):ElixirASTDef {
		return stringToolsRemote("haxe_index_of", [receiver, value, startIndex]);
	}

	static function buildStringHaxeLastIndexOf(receiver:ElixirAST, value:ElixirAST, startIndex:ElixirAST):ElixirASTDef {
		return stringToolsRemote("haxe_last_index_of", [receiver, value, startIndex]);
	}

	/**
	 * Lower `Array.indexOf` from its typed receiver/arguments instead of expanding
	 * target text from the target stdlib.
	 *
	 * Keeping this operation semantic until AST construction owns both correctness
	 * and output quality: callback operands are evaluated once in Haxe order when
	 * needed, while the common local-value path prints as a direct `case` over
	 * `Enum.find_index/2`.
	 */
	static function buildArrayIndexOf(receiver:ElixirAST, needle:ElixirAST, startIndex:ElixirAST, hasExplicitStart:Bool,
			context:CompilationContext):ElixirASTDef {
		inline function isStableValue(value:ElixirAST):Bool {
			return switch (value.def) {
				case EVar(_) | EInteger(_) | EFloat(_) | EString(_) | EStringLiteral(_) | EAtom(_) | EBoolean(_) | ENil: true;
				default: false;
			};
		}

		var prefix:Array<ElixirAST> = [];
		var receiverValue = receiver;
		var needleValue = needle;
		var startValue = startIndex;

		function bindOnce(value:ElixirAST, label:String):ElixirAST {
			if (isStableValue(value))
				return value;
			var name = 'array_index_${label}_${context.generateNodeId()}';
			prefix.push(makeAST(EMatch(PVar(name), value)));
			return makeAST(EVar(name));
		}

		// Preserve Haxe receiver/argument evaluation order before the predicate runs.
		receiverValue = bindOnce(receiverValue, "receiver");
		needleValue = bindOnce(needleValue, "needle");
		if (hasExplicitStart)
			startValue = bindOnce(startValue, "start");

		var item = makeAST(EVar("item"));
		var predicate = makeAST(EFn([
			{
				args: [PVar("item")],
				guard: null,
				body: makeAST(EBinary(Equal, item, needleValue))
			}
		]));
		var enumerable = hasExplicitStart ? makeAST(ERemoteCall(makeAST(EVar("Enum")), "drop", [receiverValue, startValue])) : receiverValue;
		var findIndex = makeAST(ERemoteCall(makeAST(EVar("Enum")), "find_index", [enumerable, predicate]));
		var foundIndex = makeAST(EVar("index"));
		var foundBody = hasExplicitStart ? makeAST(EBinary(Add, foundIndex, startValue)) : foundIndex;
		var result = makeAST(ECase(findIndex, [
			{pattern: PLiteral(makeAST(ENil)), body: makeAST(EInteger(-1))},
			{pattern: PVar("index"), body: foundBody}
		]));

		if (prefix.length == 0)
			return result.def;
		prefix.push(result);
		return EBlock(prefix);
	}

	/**
	 * A structural method can be a record closure or a generated class method.
	 * Evaluate the receiver once before arguments. A present field is authoritative;
	 * only absence dispatches through the existing class carrier convention.
	 * Function-valued variables remain distinct from structural methods.
	 */
	static function buildStructuralMethodCall(receiver:ElixirAST, methodName:String, args:Array<ElixirAST>, context:CompilationContext):ElixirASTDef {
		var id = context.generateNodeId();
		var receiverName = 'reflaxe_structural_receiver_$id';
		var callbackName = 'reflaxe_structural_callback_$id';
		var receiverRef = makeAST(EVar(receiverName));
		var lookup = makeAST(ERemoteCall(makeAST(EVar("Map")), "fetch", [receiverRef, makeAST(EAtom(methodName))]));
		var dispatch = makeAST(ECase(lookup, [
			{
				pattern: PTuple([PLiteral(makeAST(EAtom("ok"))), PVar(callbackName)]),
				body: makeAST(ECall(makeAST(EVar(callbackName)), "", args))
			},
			{
				pattern: PLiteral(makeAST(EAtom("error"))),
				body: buildRuntimeInstanceCall(receiverRef, methodName, args)
			}
		]));
		return ECase(receiver, [{pattern: PVar(receiverName), body: dispatch}]);
	}

	/** Dispatch through a stable receiver; callers own evaluation and writeback. */
	static function buildRuntimeInstanceCall(receiver:ElixirAST, methodName:String, args:Array<ElixirAST>):ElixirAST {
		var runtimeModule = makeAST(EBinary(OrElse, makeAST(ERemoteCall(makeAST(EVar("Map")), "get", [receiver, makeAST(EAtom("__reflaxe_class__"))])),
			makeAST(ERemoteCall(makeAST(EVar("Map")), "get", [receiver, makeAST(EAtom("__struct__"))]))));
		return makeAST(ECall(null, "apply", [
			runtimeModule,
			makeAST(EAtom(methodName)),
			makeAST(EList([receiver].concat(args)))
		]));
	}

	static function providedArgMayBeNil(args:Array<TypedExpr>, index:Int):Bool {
		return args == null || index >= args.length || TypeUtils.mayBeNil(args[index].t);
	}

	/**
	 * Unwrap an inner `ElixirAST` down to its `ElixirASTDef` while preserving
	 * explicit raw-authority and managed-operation metadata on `targetMeta`.
	 *
	 * Prevents non-injection call wrappers (such as `.copy()` or `.toString()`)
	 * from dropping producer metadata or misattributing inner `ERaw` nodes.
	 */
	public static function unwrapDef(node:ElixirAST, targetMeta:Null<ElixirMetadata>):ElixirASTDef {
		return reflaxe.elixir.ast.ElixirAST.unwrapASTDef(node, targetMeta);
	}

	/**
	 * Build a call expression
	 * 
	 * WHY: TCall represents all function/method calls in Haxe
	 * WHAT: Generates appropriate ElixirAST for the call type
	 * HOW: Pattern matches on call target to determine handling
	 * 
	 * @param e The call target expression
	 * @param args The call arguments
	 * @param context Build context with compilation state
	 * @return ElixirASTDef for the call
	 */
	public static function buildCall(e:TypedExpr, args:Array<TypedExpr>, context:CompilationContext, ?targetMeta:ElixirMetadata):ElixirASTDef {
		var buildExpression = context.getExpressionBuilder();

		#if debug_ast_builder
		if (e != null) {}
		#end

		// Normalize common Array operations early (target-idiomatic)
		if (e != null) {
			switch (e.expr) {
				case _ if (args != null && args.length == 1 && isLiveEventKeywordMapMarker(e)):
					return unwrapDef(buildExpression(args[0]), targetMeta);
				case _ if (args != null && args.length == 1 && isLiveEventReadableConditionMarker(e)):
					return unwrapDef(buildExpression(args[0]), targetMeta);
				case TField(target, FInstance(_, _, cf)) if (cf.get().name == "concat" && args != null && args.length >= 1):
					// Array.concat(other) → list ++ other (list concatenation)
					var left = buildExpression(target);
					var right = buildExpression(args[0]);
					return EBinary(EBinaryOp.Concat, left, right);
				case TField(target2, FInstance(_, _, cf2)) if (cf2.get().name == "contains" && args != null && args.length == 1):
					// Array.contains(x) → Enum.member?(list, x)
					var listExpr = buildExpression(target2);
					var needleExpr = buildExpression(args[0]);
					return ERemoteCall(makeAST(EVar("Enum")), "member?", [listExpr, needleExpr]);
				default:
			}
		}

		// Lower Haxe's built-in __resources__() intrinsic from the compile-time
		// resource table (`--resource file@name` and `Context.addResource`).
		if (e != null && args.length == 0) {
			var resourceTarget = unwrapMeta(e);
			var isResourcesCall = switch (resourceTarget.expr) {
				case TIdent("__resources__"): true;
				case _: false;
			};
			if (isResourcesCall) {
				return buildResourcesTable(context);
			}
		}

		// CRITICAL: Check for __elixir__() injection FIRST, before any other processing
		// This ensures code injection works regardless of other transformations
		if (e != null && args.length > 0) {
			var targetExpr = unwrapMeta(e);
			var configuredName = context.compiler.options.targetCodeInjectionName;
			var isInjectionCall = switch (targetExpr.expr) {
				case TIdent(id): isInjectionName(id, configuredName);
				case TField(_, fa):
					switch (fa) {
						case FInstance(_, _, cf) | FStatic(_, cf) | FAnon(cf) | FClosure(_, cf):
							isInjectionName(cf.get().name, configuredName);
						case FEnum(_, ef):
							isInjectionName(ef.name, configuredName);
						case FDynamic(s):
							isInjectionName(s, configuredName);
					}
				case TLocal(v): isInjectionName(v.name, configuredName);
				case _: false;
			};

			if (isInjectionCall) {
				// Extract the injection string from first argument
				var firstArg = unwrapMeta(args[0]);
				final injectionString:String = switch (firstArg.expr) {
					case TConst(TString(s)): s;
					case _: "";
				};

				if (injectionString != "") {
					#if debug_ast_builder
					#end

					// SPECIAL-CASE: Ecto.Query.where injection → build full AST (no ERaw)
					if (injectionString.indexOf("Ecto.Query.where") != -1 && injectionString.indexOf("[t]") != -1 && args.length >= 3) {
						// Match simple predicates of the form: [t], t.<field> <op> ^(...)
						var rx = ~/\[t\]\s*,\s*t\.([a-zA-Z0-9_]+)\s*(==|!=|<=|>=|<|>)\s*\^\(/;
						if (rx.match(injectionString)) {
							var fieldName = rx.matched(1);
							var opStr = rx.matched(2);
							var queryAst = buildExpression(args[1]);
							var rhsAst = buildExpression(args[2]);
							var binding = makeAST(EList([makeAST(EVar("t"))]));

							// Build condition: t.<field> <op> ^(rhs)
							var left = makeAST(EField(makeAST(EVar("t")), fieldName));
							// Preserve original formatting ^(rhs) by wrapping in parentheses
							var right = makeAST(EPin(makeAST(EParen(rhsAst))));
							var op:EBinaryOp = switch (opStr) {
								case "==": EBinaryOp.Equal;
								case "!=": EBinaryOp.NotEqual;
								case "<=": EBinaryOp.LessEqual;
								case ">=": EBinaryOp.GreaterEqual;
								case "<": EBinaryOp.Less;
								case ">": EBinaryOp.Greater;
								default: EBinaryOp.Equal; // Fallback shouldn't happen given regex
							};
							var condition = makeAST(EBinary(op, left, right));
							var whereCall = makeAST(ERemoteCall(makeAST(EVar("Ecto.Query")), "where", [queryAst, binding, condition]));
							return whereCall.def;
						}
					}

					// SPECIAL-CASE: Ecto.Query.order_by injection → build full AST (no ERaw)
					if (injectionString.indexOf("Ecto.Query.order_by") != -1 && injectionString.indexOf("[t]") != -1 && args.length >= 3) {
						// Handle common pattern: Ecto.Query.order_by({0}, [t], [asc: t.field]) or [desc: t.field]
						var rxOrder = ~/order_by\(\{0\},\s*\[t\],\s*\[(asc|desc):\s*t\.([a-zA-Z0-9_]+)\]\)/;
						var queryAst = buildExpression(args[1]);
						var binding = makeAST(EList([makeAST(EVar("t"))]));

						if (rxOrder.match(injectionString)) {
							var dir = rxOrder.matched(1);
							var fieldName2 = rxOrder.matched(2);
							var kv:reflaxe.elixir.ast.ElixirAST.EKeywordPair = {
								key: dir,
								value: makeAST(EField(makeAST(EVar("t")), fieldName2))
							};
							var kw = makeAST(EKeywordList([kv]));
							return ERemoteCall(makeAST(EVar("Ecto.Query")), "order_by", [queryAst, binding, kw]);
						} else {
							// Fallback: if injection didn't include direction, assume direct field arg passed as {1}
							// Build [asc: t.<field>] if args[2] is a string atom or field name
							var fieldAst = buildExpression(args[2]);
							// Try to detect plain field name string to build t.field
							var fieldNameMaybe:Null<String> = switch (args[2].expr) {
								case TConst(TString(s)): s;
								default: null;
							};
							var valueNode = fieldNameMaybe != null ? makeAST(EField(makeAST(EVar("t")), fieldNameMaybe)) : fieldAst; // best effort
							var kvAsc:reflaxe.elixir.ast.ElixirAST.EKeywordPair = {key: "asc", value: valueNode};
							var kwAsc = makeAST(EKeywordList([kvAsc]));
							return ERemoteCall(makeAST(EVar("Ecto.Query")), "order_by", [queryAst, binding, kwAsc]);
						}
					}

					// SPECIAL-CASE: Ecto.Query.preload injection → build AST
					if (injectionString.indexOf("Ecto.Query.preload") != -1 && args.length >= 3) {
						var queryAst = buildExpression(args[1]);
						var preloadAst = buildExpression(args[2]);
						// Preload does not require [t] binding; it accepts query and assoc list
						return ERemoteCall(makeAST(EVar("Ecto.Query")), "preload", [queryAst, preloadAst]);
					}

					// SPECIAL-CASE: Ecto.Query.from injection → build pure AST (no ERaw)
					// Pattern used by TypedQuery.from: '(require Ecto.Query; Ecto.Query.from(t in {0}, []))'
					if (injectionString.indexOf("Ecto.Query.from") != -1 && injectionString.indexOf(" in ") != -1 && args.length >= 2) {
						// Args: [ codeString, schemaClass ]
						// Build first argument as binary 't in <Schema>' with proper AST nodes
						// Resolve schema module name robustly (prefer @:native on class)
						var schemaModuleAst:reflaxe.elixir.ast.ElixirAST = null;
						switch (args[1].expr) {
							case TTypeExpr(TClassDecl(classRef)):
								var cls = classRef.get();
								var moduleName = ModuleBuilder.extractModuleName(cls);
								schemaModuleAst = makeAST(EVar(moduleName));
							case TConst(TString(moduleName)):
								// EctoQueryMacros.from derives the Phoenix target alias at macro
								// time and passes it through this injection boundary as a string.
								// Treat that value as an Elixir module alias, not as a runtime string.
								schemaModuleAst = makeAST(EVar(moduleName));
							default:
								// Fallback: build expression normally (covers already-built module refs)
								schemaModuleAst = buildExpression(args[1]);
						}
						var inExpr = makeAST(EBinary(In, makeAST(EVar("t")), schemaModuleAst));
						var emptyOpts = makeAST(EList([]));
						var fromCall = makeAST(ERemoteCall(makeAST(EVar("Ecto.Query")), "from", [inExpr, emptyOpts]));
						return fromCall.def;
					}

					// SPECIAL-CASE: Ecto.Changeset.validate_required injection → build ERemoteCall (no ERaw)
					// IMPORTANT: Only trigger for the simple, single-call template.
					// Do not match multi-step pipelines (which should remain ERaw).
					var trimmedInjection = StringTools.trim(injectionString);
					if (args.length >= 3
						&& trimmedInjection.indexOf("|>") == -1
						&& StringTools.startsWith(trimmedInjection, "Ecto.Changeset.validate_required(")) {
						var thisAst = buildExpression(args[1]);
						var fieldsAst = buildExpression(args[2]);
						// Build Enum.map(fields, &String.to_atom/1)
						var capture = makeAST(ECapture(makeAST(EField(makeAST(EVar("String")), "to_atom")), 1));
						var mappedFields = makeAST(ERemoteCall(makeAST(EVar("Enum")), "map", [fieldsAst, capture]));
						return ERemoteCall(makeAST(EVar("Ecto.Changeset")), "validate_required", [thisAst, mappedFields]);
					}

					// SPECIAL-CASE: Ecto.Changeset.validate_length injection → build ERemoteCall
					// IMPORTANT: Only trigger for the simple, single-call template.
					if (args.length >= 3
						&& trimmedInjection.indexOf("|>") == -1
						&& StringTools.startsWith(trimmedInjection, "Ecto.Changeset.validate_length(")) {
						var thisAst = buildExpression(args[1]);
						var fieldAst = buildExpression(args[2]);
						var atomField = makeAST(ERemoteCall(makeAST(EVar("String")), "to_atom", [fieldAst]));

						// Detect which options are present and their order
						var keys:Array<String> = [];
						if (injectionString.indexOf("min:") != -1)
							keys.push("min");
						if (injectionString.indexOf("max:") != -1)
							keys.push("max");
						if (injectionString.indexOf("is:") != -1)
							keys.push("is");

						var optIndex = 3;
						var pairs:Array<reflaxe.elixir.ast.ElixirAST.EKeywordPair> = [];
						for (k in keys) {
							if (optIndex < args.length) {
								var valAst = buildExpression(args[optIndex]);
								pairs.push({key: k, value: valAst});
								optIndex++;
							}
						}
						var optionsAst = makeAST(EKeywordList(pairs));
						return ERemoteCall(makeAST(EVar("Ecto.Changeset")), "validate_length", [thisAst, atomField, optionsAst]);
					}

					// SPECIAL-CASE: Phoenix.Presence injections → build ERemoteCall to expose EVar usage
					// Target module determination: inside presence modules, route to <App>Web.Presence
					// otherwise keep Phoenix.Presence for external contexts.
					// Resolve target presence module based on compilation context
					var presenceTargetModule = "Phoenix.Presence";
					if (context != null && (context.currentModuleHasPresence == true)) {
						var appPrefix:Null<String> = null;
						if (context.currentModule != null) {
							var webIndex = context.currentModule.indexOf("Web");
							if (webIndex > 0)
								appPrefix = context.currentModule.substring(0, webIndex);
						}
						if (appPrefix == null) {
							try
								appPrefix = reflaxe.elixir.PhoenixMapper.getAppModuleName()
							catch (e) {}
						}
						if (appPrefix != null)
							presenceTargetModule = appPrefix + "Web.Presence";
					}
					if (injectionString.indexOf("Phoenix.Presence.track") != -1 && args.length >= 5) {
						var socketAst = buildExpression(args[1]);
						var topicAst = buildExpression(args[2]);
						var keyAst = buildExpression(args[3]);
						var metaAst = buildExpression(args[4]);
						return ERemoteCall(makeAST(EVar(presenceTargetModule)), "track", [socketAst, topicAst, keyAst, metaAst]);
					}
					if (injectionString.indexOf("Phoenix.Presence.update") != -1 && args.length >= 5) {
						var socketAst = buildExpression(args[1]);
						var topicAst = buildExpression(args[2]);
						var keyAst = buildExpression(args[3]);
						var metaAst = buildExpression(args[4]);
						return ERemoteCall(makeAST(EVar(presenceTargetModule)), "update", [socketAst, topicAst, keyAst, metaAst]);
					}
					if (injectionString.indexOf("Phoenix.Presence.untrack") != -1 && args.length >= 4) {
						var socketAst = buildExpression(args[1]);
						var topicAst = buildExpression(args[2]);
						var keyAst = buildExpression(args[3]);
						return ERemoteCall(makeAST(EVar(presenceTargetModule)), "untrack", [socketAst, topicAst, keyAst]);
					}
					if (injectionString.indexOf("Phoenix.Presence.list") != -1 && args.length >= 2) {
						var topicAst = buildExpression(args[1]);
						return ERemoteCall(makeAST(EVar(presenceTargetModule)), "list", [topicAst]);
					}

					// Process parameter substitution with proper string interpolation handling
					var finalCode = "";
					var insideString = false;
					var i = 0;

					// Process character by character to detect quote state
					while (i < injectionString.length) {
						var char = injectionString.charAt(i);

						// Track string state
						if (char == '"' && (i == 0 || injectionString.charAt(i - 1) != '\\')) {
							insideString = !insideString;
							finalCode += char;
							i++;
							continue;
						}

						// Check for {N} placeholder
						if (char == '{' && i + 1 < injectionString.length) {
							var j = i + 1;
							var numStr = "";

							// Collect digits
							while (j < injectionString.length && injectionString.charAt(j) >= '0' && injectionString.charAt(j) <= '9') {
								numStr += injectionString.charAt(j);
								j++;
							}

							// Check if we found a valid placeholder like {0}, {1}, etc.
							if (numStr != "" && j < injectionString.length && injectionString.charAt(j) == '}') {
								final num = Std.parseInt(numStr);
								if (num != null && num + 1 < args.length) {
									// Compile the argument
									var argAst = buildExpression(args[num + 1]);
									var argStr = reflaxe.elixir.ast.ElixirASTPrinter.printAST(argAst);
									var argSubstitution = reflaxe.elixir.ast.ElixirASTPrinter.printASTForInjectionSubstitution(argAst);

									if (insideString) {
										// Inside string: wrap in #{...} for interpolation
										finalCode += '#{$argStr}';
									} else {
										// Outside string: direct substitution
										finalCode += argSubstitution;
									}

									// Skip past the placeholder
									i = j + 1;
									continue;
								}
							}
						}

						// Regular character - just append
						finalCode += char;
						i++;
					}

					#if debug_ast_builder
					#end

					// Return raw Elixir code directly with explicit user-injection authority.
					if (targetMeta != null) {
						targetMeta.rawAuthority = {
							authority: ExplicitUserInjection("CallExprBuilder.targetCodeInjection")
						};
					}
					return ERaw(finalCode);
				}
			}
		}

		// Handle HXX.hxx(template) and phoenix.hxx.HeexTemplate.root(template) → ESigil("H", content)
		// This enables deterministic ~H generation even when template entrypoints are stubs returning strings.
		if (e != null) {
			switch (e.expr) {
				case TField(target, fa):
					switch (fa) {
						case FStatic(classRef, cf):
							var cls = classRef.get();
							var methodName = cf.get().name;
							var isTemplateProducer = reflaxe.elixir.ast.TemplateEntryPoints.isTemplateProducerStaticCall(cls, methodName);
							if (isTemplateProducer && args.length >= 1) {
								var mode:HxxMode = (context != null
									&& (context.getCurrentClass() != null || context.getCurrentFunction() != null)) ? HxxModeResolver.resolveFromTypes(context.getCurrentClass(),
										context.getCurrentFunction()) : HxxModeResolver.resolveFromMacroContext();

								if (mode == HxxMode.Tsx && reflaxe.elixir.ast.TemplateEntryPoints.isHxxStaticCall(cls, methodName)) {
									var pos = context != null ? context.getCurrentPosition() : null;
									context.error("HXX (tsx): string templates via `HXX.hxx(\"...\")` / `hxx(\"...\")` are not allowed.\n"
										+ "Use inline markup (`return <div>...</div>`) or `phoenix.hxx.HeexTemplate.root(...)` instead.",
										pos);
									throw "HXX string templates disallowed in tsx mode";
								}

								function allowHeexRequestedByMeta():Bool {
									// Prefer macro-local context when available. This is the most reliable signal
									// across builder call sites (even if the compilation context isn't field-scoped).
									var localClassRef = Context.getLocalClass();
									if (localClassRef != null) {
										var localClass = localClassRef.get();
										if (localClass != null
											&& localClass.meta != null
											&& (localClass.meta.has(":allow_heex") || localClass.meta.has("allow_heex")))
											return true;

										// Method-level metadata: Context.getLocalMethod() is the name; look it up on the class.
										var localMethodName = Context.getLocalMethod();
										if (localMethodName != null && localClass != null) {
											var candidates = localClass.fields.get().concat(localClass.statics.get());
											for (f in candidates) {
												if (f != null
													&& f.name == localMethodName
													&& f.meta != null
													&& (f.meta.has(":allow_heex") || f.meta.has("allow_heex")))
													return true;
											}
										}
									}

									var fn = context != null ? context.getCurrentFunction() : null;
									if (fn != null && fn.meta != null && (fn.meta.has(":allow_heex") || fn.meta.has("allow_heex")))
										return true;
									var currentClass = context != null ? context.getCurrentClass() : null;
									if (currentClass != null
										&& currentClass.meta != null
										&& (currentClass.meta.has(":allow_heex") || currentClass.meta.has("allow_heex")))
										return true;
									return false;
								}
								var allowHeexMeta = allowHeexRequestedByMeta();
								if (mode == HxxMode.Tsx && allowHeexMeta) {
									var pos = context != null ? context.getCurrentPosition() : null;
									context.error("HXX: @:allow_heex is not permitted when @:hxx_mode(\"tsx\") is active.\n"
										+ "Remove @:allow_heex and keep templates fully typed (no raw `<% ... %>` blocks).",
										pos);
									throw "HXX allow_heex disallowed in tsx mode";
								}

								if (methodName == "root_ast") {
									var content = HeexTsxAstLowerer.lowerRoot(args[0], buildExpression, context);
									return ESigil("H", content, "");
								}

								var allowRawHeex = HxxModeResolver.allowRawHeexMarkers(mode, allowHeexMeta, Context.defined("hxx_allow_raw_heex"));

								// Build inner argument AST. It is template source, so `#{...}` in its
								// string pieces stays a template marker (see asTemplateSource).
								var innerAst = reflaxe.elixir.ast.TemplateHelpers.asTemplateSource(buildExpression(args[0]));

								if (mode == HxxMode.Tsx
									&& reflaxe.elixir.ast.TemplateHelpers.hxxSourceContainsUntypedTemplateMarkers(innerAst)) {
									var pos = context != null ? context.getCurrentPosition() : null;
									context.error("HXX (tsx): untyped template markers are not allowed inside templates.\n"
										+ "Avoid `#{...}` and `<if { ... }>` / `<for { ... }>` in TSX mode.\n"
										+ "Use inline markup `${ ... }` splices and typed helpers like `HeexTemplate.for_each/2`.",
										pos);
									throw "HXX untyped markers disallowed in tsx mode";
								}

								// Reject raw EEx/HEEx (<% ... %>) in templates by default.
								// Raw HEEx is an explicit escape hatch: require @:allow_heex or -D hxx_allow_raw_heex.
								if (reflaxe.elixir.ast.TemplateHelpers.hxxSourceContainsRawHeexMarkers(innerAst) && !allowRawHeex) {
									var pos = context != null ? context.getCurrentPosition() : null;
									context.error("HXX: raw `<% ... %>` blocks are disallowed inside HXX templates by default.\n"
										+ "Use HXX control tags (`<if>`, `<for>`, etc.) + typed interpolation (`#{...}`),\n"
										+ "or add `@:allow_heex` to the enclosing function/class, switch the scope to `@:hxx_mode(\"metal\")`,\n"
										+ "or compile with `-D hxx_allow_raw_heex` (migration only).",
										pos);
									throw "HXX raw HEEx disallowed";
								}
								if (mode == HxxMode.Metal
									&& reflaxe.elixir.ast.TemplateHelpers.hxxSourceContainsRawHeexMarkers(innerAst)) {
									var pos = context != null ? context.getCurrentPosition() : null;
									context.warning("HXX: raw `<% ... %>` blocks are enabled (`@:hxx_mode(\"metal\")` template mode). This bypasses template linting/typing.\n"
										+
										"Prefer the default TSX inline-markup path unless this local template truly needs raw HEEx. This is not an application-wide metal profile.",
										pos);
								}

								// Fast-path: if literal string already contains EEx/HEEx markers, emit ~H as-is
								switch (innerAst.def) {
									case EString(s):
										if (s.indexOf("<%=") != -1 || s.indexOf("<% ") != -1 || s.indexOf("<%\n") != -1) {
											// Preserve existing EEx but still lower HXX <for> blocks
											var pre = reflaxe.elixir.ast.TemplateHelpers.rewriteForBlocks(s);
											return ESigil("H", pre, "");
										}
									default:
								}
								// General path: collect template content and normalize HXX control tags
								var content = reflaxe.elixir.ast.TemplateHelpers.collectTemplateContent(innerAst);
								content = reflaxe.elixir.ast.transformers.HeexControlTagTransforms.rewrite(content);
								return ESigil("H", content, "");
							}
						default:
					}
				default:
			}
		}

		// Check if this is an enum constructor call first
		if (e != null && PatternDetector.isEnumConstructor(e)) {
			return buildEnumConstructor(e, args, context);
		}

		// For now, delegate back to the main builder for non-enum calls
		// This will be extracted incrementally
		if (e == null) {
			// Direct function call without target
			return ECall(null, "unknown_function", [for (arg in args) buildExpression(arg)]);
		}

		// Build the target and arguments
		var target = buildExpression(e);

		// Build arguments with awareness of the callee's expected types.
		//
		// WHY:
		// - Some Elixir "compile-time marker" abstracts (notably `elixir.types.Atom`) need to
		//   affect printing even though they are represented as `String` at the Haxe level.
		// - Haxe does not always propagate abstract-expected types to literal constants in
		//   the argument expression tree, so relying solely on `arg.t` can emit `"count"`
		//   where `:count` is required (Phoenix assigns keys).
		//
		// HOW:
		// - When the callee type is TFun, peek the expected arg types and, for Atom-typed
		//   arguments, rewrite literal strings to atoms at the AST level.
		var expectedFunArgs:Null<Array<{name:String, opt:Bool, t:Type}>> = null;
		var expectedArgTypes:Null<Array<Type>> = null;
		switch (haxe.macro.TypeTools.follow(e.t)) {
			case TFun(fnArgs, _):
				expectedFunArgs = fnArgs;
				expectedArgTypes = [for (a in fnArgs) a.t];
			default:
		}

		var defaultArgExprs:Null<Array<Null<TypedExpr>>> = switch (e.expr) {
			case TField(_, FStatic(classRef, fieldRef)):
				var classType = classRef.get();
				var field = fieldRef.get();
				var data = field.isMethodKind() ? field.findFuncData(classType, true) : null;
				data != null ? [for (arg in data.args) arg.expr] : null;
			case TField(_, FInstance(classRef, _, fieldRef)):
				var classType = classRef.get();
				var field = fieldRef.get();
				var data = field.isMethodKind() ? field.findFuncData(classType, false) : null;
				data != null ? [for (arg in data.args) arg.expr] : null;
			default:
				null;
		};

		inline function isAtomType(t:Null<Type>):Bool {
			return TypeUtils.isElixirAtomType(t);
		}

		var argASTs:Array<ElixirAST> = [];
		for (i in 0...args.length) {
			var expected = (expectedArgTypes != null && i < expectedArgTypes.length) ? expectedArgTypes[i] : null;
			var builtArg = buildExpression(args[i]);
			if (isAtomType(expected)) {
				switch (builtArg.def) {
					case EString(s) | EStringLiteral(s):
						builtArg = makeASTWithMeta(EAtom(s), builtArg.metadata, builtArg.pos);
					default:
				}
			}
			argASTs.push(builtArg);
		}

		// Haxe calls preserve their source defaults at the call site. This is required
		// even for non-extern classes because a source class may be backed by a target
		// runtime override whose callable does not expose generated Elixir defaults.
		// Preserve typed defaults when available and use `nil` otherwise.
		//
		// Example (Haxe):
		//   getString(pos, len) // where getString(pos, len, ?encoding)
		// Elixir (desired):
		//   get_string(struct, pos, len, nil)
		if (expectedFunArgs != null && args.length < expectedFunArgs.length) {
			for (i in args.length...expectedFunArgs.length) {
				if (expectedFunArgs[i].opt) {
					var defaultExpr = defaultArgExprs != null && i < defaultArgExprs.length ? defaultArgExprs[i] : null;
					argASTs.push(defaultExpr != null ? buildExpression(defaultExpr) : makeAST(ENil));
				}
			}
		}
		// Determine the call type
		switch (e.expr) {
			case TField(obj, fa):
				if (isHaxeTimerExpr(obj) && fieldAccessName(fa) == "run" && argASTs != null && argASTs.length == 0) {
					var receiverAst = buildExpression(obj);
					return ERemoteCall(makeAST(EVar("Haxe.Timer")), "__invoke_run", [receiverAst]);
				}

				// Method or field call
				switch (fa) {
					case FInstance(classRef, _, cf):
						// Instance method call
						var classType = classRef != null ? classRef.get() : null;
						var className = classType.name;
						var classPack = classType.pack != null ? classType.pack.join(".") : "";
						var moduleName = ModuleBuilder.extractModuleName(classType);
						var methodName = cf.get().name;

						// ------------------------------------------------------------
						// String instance methods (extern declarations in std/elixir/_std/String.hx)
						//
						// WHY:
						// - Elixir has no `obj.method()` dispatch. Emitting ECall for String
						//   methods prints invalid Elixir (`str.toLowerCase()`), or worse,
						//   triggers Enum.* remaps in the printer (e.g., `split`/`join`).
						//
						// HOW:
						// - Use typed info from the receiver to detect String and lower
						//   to `String.*` / `Enum.*` calls with Haxe-compatible behavior.
						// ------------------------------------------------------------
						var isStringReceiver = switch (haxe.macro.TypeTools.follow(obj.t)) {
							case TInst(_.get() => {name: "String"}, _): true;
							case TAbstract(_.get() => {name: "String"}, _): true;
							default: false;
						};
						if (isStringReceiver) {
							var receiverAst = buildExpression(obj);
							var lowered:Null<ElixirASTDef> = null;

							switch (methodName) {
								case "toString":
									lowered = unwrapDef(receiverAst, targetMeta);

								case "toLowerCase":
									lowered = stringRemote("downcase", [receiverAst]);

								case "toUpperCase":
									lowered = stringRemote("upcase", [receiverAst]);

								case "split" if (argASTs != null && argASTs.length == 1):
									lowered = buildStringHaxeSplit(receiverAst, argASTs[0]);

								case "substr" if (argASTs != null && (argASTs.length == 1 || argASTs.length == 2)):
									var lenOpt = (argASTs.length == 2) ? argASTs[1] : makeAST(ENil);
									lowered = buildStringHaxeSubstr(receiverAst, argASTs[0], lenOpt, providedArgMayBeNil(args, 1));

								case "substring" if (argASTs != null && (argASTs.length == 1 || argASTs.length == 2)):
									var endOpt = (argASTs.length == 2) ? argASTs[1] : makeAST(ENil);
									lowered = buildStringHaxeSubstring(receiverAst, argASTs[0], endOpt);

								case "charAt" if (argASTs != null && argASTs.length == 1):
									lowered = buildStringHaxeCharAt(receiverAst, argASTs[0]);

								case "charCodeAt" if (argASTs != null && argASTs.length == 1):
									lowered = buildStringHaxeCharCodeAt(receiverAst, argASTs[0]);

								case "fastCodeAt" if (argASTs != null && argASTs.length == 1):
									lowered = stringToolsRemote("fast_code_at", [receiverAst, argASTs[0]]);

								case "unsafeCodeAt" if (argASTs != null && argASTs.length == 1):
									lowered = stringToolsRemote("unsafe_code_at", [receiverAst, argASTs[0]]);

								case "indexOf" if (argASTs != null && (argASTs.length == 1 || argASTs.length == 2)):
									var startOpt = if (argASTs.length == 2) {
										switch (argASTs[1].def) {
											case ENil: makeAST(EInteger(0));
											default: argASTs[1];
										}
									} else {
										makeAST(EInteger(0));
									}
									lowered = buildStringHaxeIndexOf(receiverAst, argASTs[0], startOpt);

								case "lastIndexOf" if (argASTs != null && (argASTs.length == 1 || argASTs.length == 2)):
									var startOpt = (argASTs.length == 2) ? argASTs[1] : makeAST(ENil);
									lowered = buildStringHaxeLastIndexOf(receiverAst, argASTs[0], startOpt);

								default:
							}

							if (lowered != null) {
								return lowered;
							}
						}

						// Elixir values don't support method syntax; for certain extern-backed
						// structs (e.g., NaiveDateTime), rewrite method-style calls to proper
						// module calls.
						//
						// Example: d.to_iso8601() -> NaiveDateTime.to_iso8601(d)
						if (methodName == "to_iso8601" && (args == null || args.length == 0)) {
							var receiverAst = buildExpression(obj);
							var moduleName:Null<String> = null;
							var followed = haxe.macro.TypeTools.follow(obj.t);
							switch (followed) {
								case TInst(classRef, _):
									var ct = classRef.get();
									if (ct != null && ct.isExtern) {
										moduleName = ModuleBuilder.extractModuleName(ct);
									}
								default:
							}
							if (moduleName != null && moduleName.length > 0) {
								return ERemoteCall(makeAST(EVar(moduleName)), methodName, [receiverAst]);
							}
						}

						// Array instance methods: arrays are represented as plain Elixir lists, not as a
						// runtime `Array` module. Lower common ops directly to `Enum.*`/`++` so the
						// generated code stays self-contained and idiomatic.
						if (className == "Array" && (classType.pack == null || classType.pack.length == 0)) {
							var receiverAst = buildExpression(obj);
							var receiverLocal:Null<TVar> = switch (obj.expr) {
								case TLocal(vLocal): vLocal;
								default: null;
							};
							var receiverVarName:Null<String> = receiverLocal != null ? VariableBuilder.resolveVariableName(receiverLocal, context) : null;
							var receiverThisFieldName:Null<String> = if (context.isInClassMethodContext && receiverLocal == null) {
								switch (obj.expr) {
									case TField({expr: TConst(TThis)}, FInstance(_, _, cf)):
										var candidate = reflaxe.elixir.ast.NameUtils.toSnakeCase(cf.get().name);
										switch (receiverAst != null ? receiverAst.def : null) {
											case EField({def: EVar("struct")}, fieldName): fieldName;
											default: candidate;
										};
									default:
										null;
								}
							} else {
								null;
							};

							inline function listOf(single:ElixirAST):ElixirAST {
								return makeAST(EList([single]));
							}

							function argMayMutateLocalReceiver(local:Null<TVar>, argTypedExpr:Null<TypedExpr>):Bool {
								if (local == null || argTypedExpr == null)
									return false;
								return reflaxe.elixir.helpers.MutabilityDetector.isVariableMutated(local.id, argTypedExpr);
							}

							function argMayMutateStruct(argAst:Null<ElixirAST>):Bool {
								if (argAst == null || argAst.def == null)
									return false;
								var mutates = false;
								function scan(node:ElixirAST):Void {
									if (mutates || node == null || node.def == null)
										return;
									switch (node.def) {
										case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _):
											return;
										case EReceiverEffect(effect)
											if (effect.writeback != Never && effect.receiver != null && effect.receiver.name == "struct"):
											mutates = true;
											return;
										case EMatch(PVar("struct"), _) | EBinary(Match, {def: EVar("struct")}, _) | EStructUpdate({def: EVar("struct")}, _):
											mutates = true;
											return;
										default:
									}
									reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(node, scan);
								}
								scan(argAst);
								return mutates;
							}

							function argMayMutateStatic(argAst:Null<ElixirAST>):Bool {
								if (argAst == null || argAst.def == null)
									return false;
								var mutates = false;
								function scan(node:ElixirAST):Void {
									if (mutates || node == null || node.def == null)
										return;
									switch (node.def) {
										case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _):
											return;
										case ECall(_, _, _) | ERemoteCall(_, _, _) | EReceiverEffect(_) | ERaw(_) | EThrow(_) | ERaise(_) | ESend(_, _):
											mutates = true;
											return;
										default:
									}
									reflaxe.elixir.ast.ElixirASTTransformer.iterateAST(node, scan);
								}
								scan(argAst);
								return mutates;
							}

							switch (methodName) {
								case "copy":
									return unwrapDef(receiverAst, targetMeta);

								case "slice" if (argASTs != null && argASTs.length == 2):
									return ArrayBuilder.buildSlice(receiverAst, argASTs[0], argASTs[1], providedArgMayBeNil(args, 1), context);

								case "map" if (argASTs != null && argASTs.length == 1):
									return ERemoteCall(makeAST(EVar("Enum")), "map", [receiverAst, argASTs[0]]);

								case "filter" if (argASTs != null && argASTs.length == 1):
									return ERemoteCall(makeAST(EVar("Enum")), "filter", [receiverAst, argASTs[0]]);

								case "join" if (argASTs != null && argASTs.length == 1):
									return ERemoteCall(makeAST(EVar("Enum")), "join", [receiverAst, argASTs[0]]);

								case "indexOf" if (argASTs != null && argASTs.length == 2):
									return buildArrayIndexOf(receiverAst, argASTs[0], argASTs[1], args != null && args.length > 1, context);

								case "push" if (argASTs != null && argASTs.length == 1):
									// Haxe Array.push mutates the array in-place and returns the new length.
									// Emit an EReceiverEffect so statement position lowers cleanly to plain
									// list rebinding while value position evaluates to `length(updated)`.
									if (receiverThisFieldName != null) {
										var structVar = makeAST(EVar("struct"));
										var structPushOp = if (argMayMutateStruct(argASTs[0])) {
											var pushItemName = 'array_push_item_${context != null ? context.generateNodeId() : "item"}';
											var newValue = makeAST(EBinary(Concat, makeAST(EField(structVar, receiverThisFieldName)),
												listOf(makeAST(EVar(pushItemName)))));
											makeAST(EBlock([
												makeAST(EMatch(PVar(pushItemName), argASTs[0])),
												makeAST(EStructUpdate(structVar, [{key: receiverThisFieldName, value: newValue}]))
											]));
										} else {
											var newValue = makeAST(EBinary(Concat, makeAST(EField(structVar, receiverThisFieldName)), listOf(argASTs[0])));
											makeAST(EStructUpdate(structVar, [{key: receiverThisFieldName, value: newValue}]));
										};
										return makePersistentReceiverEffect({varId: -1, name: "struct"}, structPushOp, UpdatedReceiver,
											ReceiverFieldLength(receiverThisFieldName), Always, "CallExprBuilder.arrayPushThisField").def;
									}

									if (receiverVarName != null) {
										var pushOperation = if (argMayMutateLocalReceiver(receiverLocal, args != null && args.length > 0 ? args[0] : null)) {
											// Evaluate effectful arguments before reading the receiver so
											// nested mutations such as `arr.push(arr.push(3))` append to
											// the post-argument list rather than a frozen pre-argument copy.
											var pushItemName = 'array_push_item_${context != null ? context.generateNodeId() : "item"}';
											makeAST(EBlock([
												makeAST(EMatch(PVar(pushItemName), argASTs[0])),
												makeAST(EBinary(Concat, receiverAst, listOf(makeAST(EVar(pushItemName)))))
											]));
										} else {
											makeAST(EBinary(Concat, receiverAst, listOf(argASTs[0])));
										};
										return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName},
											pushOperation, UpdatedReceiver, ReceiverLength, Always, "CallExprBuilder.arrayPushLocal").def;
									}
									if (AssignmentBuilder.isMutableStaticVarTarget(obj)) {
										var staticPushOp = if (argMayMutateStatic(argASTs[0])) {
											var pushItemName = 'array_push_item_${context != null ? context.generateNodeId() : "item"}';
											var setterCall = AssignmentBuilder.buildStaticVarSetterCall(obj,
												makeAST(EBinary(Concat, receiverAst, listOf(makeAST(EVar(pushItemName))))));
											setterCall == null ? null : makeAST(EBlock([makeAST(EMatch(PVar(pushItemName), argASTs[0])), setterCall]));
										} else {
											AssignmentBuilder.buildStaticVarSetterCall(obj, makeAST(EBinary(Concat, receiverAst, listOf(argASTs[0]))));
										};
										if (staticPushOp != null) {
											return makePersistentReceiverEffect({varId: -1, name: ""}, staticPushOp, UpdatedReceiver, ReceiverLength, Never,
												"CallExprBuilder.arrayPushStatic").def;
										}
									}
									var nonLocalAppended = makeAST(EBinary(Concat, receiverAst, listOf(argASTs[0])));
									return makePersistentReceiverEffect({varId: -1, name: ""}, nonLocalAppended, UpdatedReceiver, ReceiverLength, Never,
										"CallExprBuilder.arrayPushNonLocal").def;

								case "pop" if (argASTs == null || argASTs.length == 0):
									// Haxe Array.pop removes and returns the last element (or null when empty).
									if (receiverThisFieldName != null) {
										var structVar = makeAST(EVar("struct"));
										var popId = context != null ? context.generateNodeId() : "pop";
										var poppedName = 'array_pop_value_${popId}';
										var restName = 'array_pop_rest_${popId}';
										var popCall = makeAST(ERemoteCall(makeAST(EVar("List")), "pop_at",
											[makeAST(EField(structVar, receiverThisFieldName)), makeAST(EInteger(-1))]));
										return makePersistentReceiverEffect({varId: -1, name: "struct"}, makeAST(EBlock([
											makeAST(EMatch(PTuple([PVar(poppedName), PVar(restName)]), popCall)),
											makeAST(ETuple([
												makeAST(EStructUpdate(structVar, [
													{
														key: receiverThisFieldName,
														value: makeAST(EVar(restName))
													}
												])),
												makeAST(EVar(poppedName))
											]))
										])), UpdatedReceiverAndValue, CompanionValue, Always,
											"CallExprBuilder.arrayPopThisField").def;
									}
									if (receiverVarName != null) {
										var popId = context != null ? context.generateNodeId() : "pop";
										var poppedName = 'array_pop_value_${popId}';
										var restName = 'array_pop_rest_${popId}';
										var popCall = makeAST(ERemoteCall(makeAST(EVar("List")), "pop_at", [receiverAst, makeAST(EInteger(-1))]));
										return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName},
											makeAST(EBlock([
												makeAST(EMatch(PTuple([PVar(poppedName), PVar(restName)]), popCall)),
												makeAST(ETuple([makeAST(EVar(restName)), makeAST(EVar(poppedName))]))
											])), UpdatedReceiverAndValue, CompanionValue, Always,
											"CallExprBuilder.arrayPopLocal").def;
									}
									return ERemoteCall(makeAST(EVar("List")), "last", [receiverAst]);

								case "shift" if (argASTs == null || argASTs.length == 0):
									// Haxe Array.shift removes and returns the first element (or null when empty).
									// Use `List.pop_at(list, 0)` instead of `case [h | t] / []` so Elixir's
									// static type checker never warns on statically known non-empty/empty lists.
									if (receiverThisFieldName != null) {
										var structVar = makeAST(EVar("struct"));
										var shiftId = context != null ? context.generateNodeId() : "shift";
										var headName = 'array_shift_head_${shiftId}';
										var tailName = 'array_shift_tail_${shiftId}';
										var shiftCall = makeAST(ERemoteCall(makeAST(EVar("List")), "pop_at",
											[makeAST(EField(structVar, receiverThisFieldName)), makeAST(EInteger(0))]));
										return makePersistentReceiverEffect({varId: -1, name: "struct"}, makeAST(EBlock([
											makeAST(EMatch(PTuple([PVar(headName), PVar(tailName)]), shiftCall)),
											makeAST(ETuple([
												makeAST(EStructUpdate(structVar, [
													{
														key: receiverThisFieldName,
														value: makeAST(EVar(tailName))
													}
												])),
												makeAST(EVar(headName))
											]))
										])), UpdatedReceiverAndValue, CompanionValue, Always,
											"CallExprBuilder.arrayShiftThisField").def;
									}
									if (receiverVarName != null) {
										var shiftId = context != null ? context.generateNodeId() : "shift";
										var headName = 'array_shift_head_${shiftId}';
										var tailName = 'array_shift_tail_${shiftId}';
										var shiftCall = makeAST(ERemoteCall(makeAST(EVar("List")), "pop_at", [receiverAst, makeAST(EInteger(0))]));
										return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName},
											makeAST(EBlock([
												makeAST(EMatch(PTuple([PVar(headName), PVar(tailName)]), shiftCall)),
												makeAST(ETuple([makeAST(EVar(tailName)), makeAST(EVar(headName))]))
											])), UpdatedReceiverAndValue, CompanionValue, Always,
											"CallExprBuilder.arrayShiftLocal").def;
									}
									return ERemoteCall(makeAST(EVar("List")), "first", [receiverAst]);

								case "unshift" if (argASTs != null && argASTs.length == 1):
									// Haxe Array.unshift prepends one element and returns Void.
									// Emit `[item] ++ list` (not early ECons) so all variable usage,
									// pruning, and hoisting passes see both operands; BEAM compiles
									// single-element `++` identically to cons.
									if (receiverThisFieldName != null) {
										var structVar = makeAST(EVar("struct"));
										var structUnshiftOp = if (argMayMutateStruct(argASTs[0])) {
											var unshiftItemName = 'array_unshift_item_${context != null ? context.generateNodeId() : "item"}';
											var newValue = makeAST(EBinary(Concat, listOf(makeAST(EVar(unshiftItemName))),
												makeAST(EField(structVar, receiverThisFieldName))));
											makeAST(EBlock([
												makeAST(EMatch(PVar(unshiftItemName), argASTs[0])),
												makeAST(EStructUpdate(structVar, [{key: receiverThisFieldName, value: newValue}]))
											]));
										} else {
											var newValue = makeAST(EBinary(Concat, listOf(argASTs[0]), makeAST(EField(structVar, receiverThisFieldName))));
											makeAST(EStructUpdate(structVar, [{key: receiverThisFieldName, value: newValue}]));
										};
										return makePersistentReceiverEffect({varId: -1, name: "struct"}, structUnshiftOp, UpdatedReceiver, NoValue, Always,
											"CallExprBuilder.arrayUnshiftThisField").def;
									}
									if (receiverVarName != null) {
										var unshiftOperation = if (argMayMutateLocalReceiver(receiverLocal, args != null && args.length > 0 ? args[0] : null)) {
											var unshiftItemName = 'array_unshift_item_${context != null ? context.generateNodeId() : "item"}';
											makeAST(EBlock([
												makeAST(EMatch(PVar(unshiftItemName), argASTs[0])),
												makeAST(EBinary(Concat, listOf(makeAST(EVar(unshiftItemName))), receiverAst))
											]));
										} else {
											makeAST(EBinary(Concat, listOf(argASTs[0]), receiverAst));
										};
										return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName},
											unshiftOperation, UpdatedReceiver, NoValue, Always, "CallExprBuilder.arrayUnshiftLocal").def;
									}
									if (AssignmentBuilder.isMutableStaticVarTarget(obj)) {
										var staticUnshiftOp = if (argMayMutateStatic(argASTs[0])) {
											var unshiftItemName = 'array_unshift_item_${context != null ? context.generateNodeId() : "item"}';
											var setterCall = AssignmentBuilder.buildStaticVarSetterCall(obj,
												makeAST(EBinary(Concat, listOf(makeAST(EVar(unshiftItemName))), receiverAst)));
											setterCall == null ? null : makeAST(EBlock([makeAST(EMatch(PVar(unshiftItemName), argASTs[0])), setterCall]));
										} else {
											AssignmentBuilder.buildStaticVarSetterCall(obj, makeAST(EBinary(Concat, listOf(argASTs[0]), receiverAst)));
										};
										if (staticUnshiftOp != null) {
											return makePersistentReceiverEffect({varId: -1, name: ""}, staticUnshiftOp, UpdatedReceiver, NoValue, Never,
												"CallExprBuilder.arrayUnshiftStatic").def;
										}
									}
									return makePersistentReceiverEffect({varId: -1, name: ""}, makeAST(EBinary(Concat, listOf(argASTs[0]), receiverAst)),
										UpdatedReceiver, NoValue, Never, "CallExprBuilder.arrayUnshiftNonLocal").def;

								case "remove" if (argASTs != null && argASTs.length == 1 && receiverVarName != null):
									// Haxe Array.remove mutates the receiver and returns whether an item was removed.
									// Model the persistent receiver effect explicitly so the early legalization pass
									// can place the list rebind in the owning lexical scope.
									var itemName = 'array_remove_item_${context != null ? context.generateNodeId() : "value"}';
									var itemRef = makeAST(EVar(itemName));
									var updatedList = makeAST(ERemoteCall(makeAST(EVar("List")), "delete", [receiverAst, itemRef]));
									var removedValue = makeAST(ERemoteCall(makeAST(EVar("Enum")), "member?", [receiverAst, itemRef]));
									return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName},
										makeAST(EBlock([
											makeAST(EMatch(PVar(itemName), argASTs[0])),
											makeAST(ETuple([updatedList, removedValue]))
										])), UpdatedReceiverAndValue, CompanionValue, Always,
										"CallExprBuilder.arrayRemoveLocal").def;

								case "sort" if (argASTs != null && argASTs.length == 1):
									// Haxe comparator returns Int (-1/0/1); Enum.sort/2 expects boolean comparator.
									var cmp = argASTs[0];
									var aVar = makeAST(EVar("a"));
									var bVar = makeAST(EVar("b"));
									var cmpCall = makeAST(ECall(cmp, "", [aVar, bVar]));
									var cmpLessThanZero = makeAST(EBinary(Less, cmpCall, makeAST(EInteger(0))));
									var wrapper = makeAST(EFn([
										{
											args: [PVar("a"), PVar("b")],
											guard: null,
											body: cmpLessThanZero
										}
									]));
									var sortedCall = makeAST(ERemoteCall(makeAST(EVar("Enum")), "sort", [receiverAst, wrapper]));
									// Special-case: instance-field arrays in class method context should update the struct field.
									if (receiverThisFieldName != null) {
										var structVar = makeAST(EVar("struct"));
										var fieldAst = makeAST(EField(structVar, receiverThisFieldName));
										var sortedFieldCall = makeAST(ERemoteCall(makeAST(EVar("Enum")), "sort", [fieldAst, wrapper]));
										var updatedStruct = makeAST(EStructUpdate(structVar, [{key: receiverThisFieldName, value: sortedFieldCall}]));
										return EMatch(PVar("struct"), updatedStruct);
									}

									if (receiverVarName != null)
										return EMatch(PVar(receiverVarName), sortedCall);
									return sortedCall.def;

								default:
							}
						}

						// haxe.ds.*Map instances are represented as native Elixir maps (`%{}`) for the Elixir target.
						// These extern APIs must *not* go through virtual dispatch (`apply(Map.get(obj, ...), ...)`),
						// because native maps do not carry `:__struct__`/`:__reflaxe_class__`.
						//
						// Lower core map operations directly to `Map.*` and (where required) rebind the receiver var.
						var isNativeMapReceiver = false;
						var followedReceiverType = haxe.macro.TypeTools.follow(obj.t);
						switch (followedReceiverType) {
							case TInst(classRef, _):
								var ct = classRef.get();
								if (ct != null && ct.pack != null && ct.pack.join(".") == "haxe.ds" && ct.name == "ObjectMap") {
									context.error(objectMapUnsupportedMessage(), e.pos);
									return ENil;
								}
								if (ct != null && ct.module == "haxe.Constraints" && ct.name == "IMap") {
									isNativeMapReceiver = true;
								}
								if (ct != null && ct.pack != null && ct.pack.join(".") == "haxe.ds") {
									switch (ct.name) {
										case "StringMap" | "IntMap" | "EnumValueMap":
											isNativeMapReceiver = true;
										default:
									}
								}
							case TAbstract(absRef, _):
								var at = absRef.get();
								if (at != null && at.pack != null && at.pack.join(".") == "haxe.ds" && at.name == "Map") {
									isNativeMapReceiver = true;
								}
							default:
						}

						if (isNativeMapReceiver) {
							var receiverAst = buildExpression(obj);
							var receiverLocal:Null<TVar> = switch (obj.expr) {
								case TLocal(vLocal): vLocal;
								default: null;
							};
							var receiverVarName:Null<String> = receiverLocal != null ? VariableBuilder.resolveVariableName(receiverLocal, context) : null;

							inline function receiverRef():ElixirAST {
								return receiverVarName != null ? makeAST(EVar(receiverVarName)) : receiverAst;
							}

							switch (methodName) {
								case "get" if (argASTs != null && argASTs.length == 1):
									return ERemoteCall(makeAST(EVar("Map")), "get", [receiverAst, argASTs[0]]);

								case "keys" if (argASTs != null && argASTs.length == 0):
									// Haxe `Map.keys()` returns an iterator-like value.
									//
									// On the Elixir target we represent Haxe maps as native Elixir maps (`%{}`),
									// which do not carry `:__struct__`/`:__reflaxe_class__`. Therefore we must not
									// call this through virtual dispatch.
									//
									// We lower to `Map.keys/1` (list of keys).
									//
									// IMPORTANT: Haxe desugars `for (k in map.keys())` into an iterator-style loop
									// that calls `hasNext/next`. On Elixir, `Map.keys/1` returns a list, so the
									// AST pipeline includes a late rewrite pass that turns this iterator-driven
									// loop lowering into `Enum.reduce_while(Map.keys(map), ...)`.
									return ERemoteCall(makeAST(EVar("Map")), "keys", [receiverAst]);

								case "iterator" if (argASTs != null && argASTs.length == 0):
									// Structural value iterators call closure fields directly, so build the
									// canonical closure-backed value at the IMap runtime boundary.
									return ERemoteCall(makeAST(EVar("Reflaxe.Elixir.IMap")), "value_iterator", [receiverAst]);

								case "keyValueIterator" if (argASTs != null && argASTs.length == 0):
									// Structural key/value iterators call closure fields directly, so build the
									// canonical closure-backed value at the IMap runtime boundary.
									return ERemoteCall(makeAST(EVar("Reflaxe.Elixir.IMap")), "key_value_iterator", [receiverAst]);

								case "exists" if (argASTs != null && argASTs.length == 1):
									return ERemoteCall(makeAST(EVar("Map")), "has_key?", [receiverAst, argASTs[0]]);

								case "set" if (argASTs != null && argASTs.length == 2 && receiverVarName != null):
									var putCall = makeAST(ERemoteCall(makeAST(EVar("Map")), "put", [receiverRef(), argASTs[0], argASTs[1]]));
									return EMatch(PVar(receiverVarName), putCall);

								case "copy":
									// Persistent map value semantics: rebinding on writes naturally keeps snapshots stable.
									return unwrapDef(receiverAst, targetMeta);

								case "clear" if (receiverVarName != null):
									var empty = makeAST(EMap([]));
									return EBlock([makeAST(EMatch(PVar(receiverVarName), empty)), makeAST(ENil)]);

								case "toString" if (argASTs != null && argASTs.length == 0):
									return ECall(null, "inspect", [receiverAst]);

								case "remove" if (argASTs != null && argASTs.length == 1 && receiverVarName != null):
									// Haxe semantics: return whether the key existed, and remove it from the map.
									// Stabilize the key once, then return {updated_map, existed?}.
									var keyName = 'map_remove_key_${context != null ? context.generateNodeId() : "value"}';
									var keyRef = makeAST(EVar(keyName));
									var updatedMap = makeAST(ERemoteCall(makeAST(EVar("Map")), "delete", [receiverRef(), keyRef]));
									var existed = makeAST(ERemoteCall(makeAST(EVar("Map")), "has_key?", [receiverRef(), keyRef]));
									return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName},
										makeAST(EBlock([
											makeAST(EMatch(PVar(keyName), argASTs[0])),
											makeAST(ETuple([updatedMap, existed]))
										])), UpdatedReceiverAndValue, CompanionValue, Always,
										"CallExprBuilder.mapRemoveLocal").def;

								default:
							}
						}

						// Respect `@:native` on instance fields when present.
						// See FStatic handling for the rationale.
						var nativeFieldName = extractNativeModuleName(cf.get().meta);
						var resolvedMethodName:Null<String> = null;
						if (nativeFieldName != null) {
							var lastDot = nativeFieldName.lastIndexOf(".");
							if (lastDot != -1) {
								moduleName = nativeFieldName.substr(0, lastDot);
								resolvedMethodName = nativeFieldName.substr(lastDot + 1);
							} else {
								resolvedMethodName = nativeFieldName;
							}
						}

						var elixirMethodName = resolvedMethodName != null ? resolvedMethodName : ElixirNaming.toVarName(methodName);

						// --------------------------------------------------------------------
						// Instance method calls
						//
						// WHY
						// - Haxe instance methods are virtual by default; calls must dispatch to overrides.
						// - Reflaxe.Elixir represents instances as maps/structs. Subclasses may not re-emit
						//   parent methods, so ElixirCompiler generates delegation wrappers for inherited
						//   public methods (inheritance → delegation).
						//
						// HOW
						// - For public instance methods, dispatch via `apply/3` on the receiver's runtime
						//   module:
						//     apply(Map.get(obj, :__reflaxe_class__) || Map.get(obj, :__struct__), :method, [obj | args])
						// - For private instance methods (`defp`), keep static dispatch (local call when in
						//   the same module) because private functions are not exported and cannot be invoked
						//   via `apply/3`.
						// --------------------------------------------------------------------
						var isSuperReceiver = switch (obj.expr) {
							case TConst(TSuper): true;
							default: false;
						};
						// Explicit parent calls select the declaring method, but keep the current
						// object. Reuse typed `this` lowering so closures and receiver naming keep
						// their existing context; `super` is not a separate runtime binding.
						var receiverAst = buildExpression(isSuperReceiver ? {expr: TConst(TThis), t: obj.t, pos: obj.pos} : obj);
						var classType = classRef.get();
						var isElixirModuleReference = classType != null
							&& classType.isExtern
							&& (classType.meta.has(":elixirModuleRef") || classType.meta.has("elixirModuleRef"));

						// A value marked `@:elixirModuleRef` is a BEAM module reference, not a Haxe
						// object. Calling one of its declared methods therefore emits a dynamic
						// remote call (`module_expr.function(args)`) and must not prepend the
						// receiver or inspect object/class tags. Mix.shell/0 is the canonical
						// example: the configured shell module owns info/1 and yes?/1.
						if (isElixirModuleReference) {
							if (receiverAst == null) {
								context.error("@:elixirModuleRef receiver failed to compile as an Elixir module expression", obj.pos);
								return ENil;
							}
							return ERemoteCall(receiverAst, elixirMethodName, argASTs);
						}

						var callArgs = [receiverAst].concat(argASTs);

						var isPublicMethod = cf.get().isPublic;
						if (isPublicMethod && !isSuperReceiver) {
							var receiverRef = receiverAst;
							var prefix:Array<ElixirAST> = [];
							switch (receiverAst.def) {
								case EVar(_):
									// Receiver is already a stable binding; do not re-bind.
								default:
									// `(r = new EReg(...)).match(s)` assigns a variable inside the
									// receiver. Later cleanup drops that assignment, and a condition
									// can run in its own scope, so `r` would silently stay unset.
									// Refuse it here instead of emitting wrong Elixir.
									if (receiverAssignsVariable(obj)) {
										context.error("Reflaxe.Elixir cannot keep an assignment inside the receiver of a method call, "
											+ "such as `(r = new EReg(...)).match(s)`. Assign the variable in its own statement first, "
											+ "then call the method on it.",
											obj.pos);
										return ENil;
									}
									// Sibling expressions can share the surrounding block after lowering.
									// Preserve each evaluated receiver with the existing node allocator.
									var tempReceiverName = 'reflaxe_dispatch_receiver_${context.generateNodeId()}';
									prefix.push(makeAST(EMatch(PVar(tempReceiverName), receiverAst)));
									receiverRef = makeAST(EVar(tempReceiverName));
							}

							var applyCall = buildRuntimeInstanceCall(receiverRef, elixirMethodName, argASTs);

							var dispatchResult = applyCall;

							// Compose receiver-return handling before attaching its evaluation prefix.
							// Returning here would drop calls such as makeBuffer() in makeBuffer().add(x).
							var receiverConvention = ReceiverReturnConventions.forMethod(classPack, className, methodName);
							var unwrappedObj = obj;
							while (unwrappedObj != null) {
								switch (unwrappedObj.expr) {
									case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
										unwrappedObj = inner;
									default:
										break;
								}
							}
							var isStaticFieldReceiver = AssignmentBuilder.isMutableStaticVarTarget(obj);
							var isSyntheticReceiver = prefix.length > 0;
							var receiverThisParamName:Null<String> = context != null ? context.currentReceiverParamName : null;
							var receiverThisFieldName:Null<String> = if (context.isInClassMethodContext && !isStaticFieldReceiver
								&& receiverThisParamName != null) {
								switch (unwrappedObj.expr) {
									case TField(baseExpr, FInstance(_, _, _)):
										var unwrappedBase = baseExpr;
										while (unwrappedBase != null) {
											switch (unwrappedBase.expr) {
												case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
													unwrappedBase = inner;
												default:
													break;
											}
										}
										switch (unwrappedBase != null ? unwrappedBase.expr : null) {
											case TConst(TThis):
												switch (receiverAst != null ? receiverAst.def : null) {
													case EField({def: EVar(paramName)}, fieldName) if (paramName == receiverThisParamName): fieldName;
													default: null;
												};
											default:
												null;
										};
									default:
										null;
								}
							} else {
								null;
							};
							switch (receiverConvention) {
								case UpdatedReceiver:
									if (isStaticFieldReceiver) {
										var setterCall = AssignmentBuilder.buildStaticVarSetterCall(obj, applyCall);
										if (setterCall != null) {
											var staticSteps = prefix.copy();
											staticSteps.push(setterCall);
											prefix = [];
											var staticOp = staticSteps.length == 1 ? staticSteps[0] : makeAST(EBlock(staticSteps));
											dispatchResult = makePersistentReceiverEffect({varId: -1, name: ""}, staticOp, UpdatedReceiver, ReceiverValue,
												Never, "CallExprBuilder.instanceMethodReceiverStatic");
										}
									} else if (!isSyntheticReceiver) {
										switch (receiverRef.def) {
											case EVar(receiverVarName):
												dispatchResult = makeAST(EMatch(PVar(receiverVarName), applyCall));
											default:
										}
									}
								case UpdatedReceiverAndValue:
									if (isStaticFieldReceiver) {
										var staticId = context.generateNodeId();
										var updatedTemp = 'reflaxe_static_updated_${staticId}';
										var valueTemp = 'reflaxe_static_value_${staticId}';
										var setterCall = AssignmentBuilder.buildStaticVarSetterCall(obj, makeAST(EVar(updatedTemp)));
										if (setterCall != null) {
											var staticSteps = prefix.copy();
											staticSteps.push(makeAST(EMatch(PTuple([PVar(updatedTemp), PVar(valueTemp)]), applyCall)));
											staticSteps.push(setterCall);
											staticSteps.push(makeAST(EVar(valueTemp)));
											prefix = [];
											dispatchResult = makePersistentReceiverEffect({varId: -1, name: ""}, makeAST(EBlock(staticSteps)),
												UpdatedReceiver, ReceiverValue, Never, "CallExprBuilder.instanceMethodReceiverAndValueStatic");
										}
									} else if (receiverThisFieldName != null && receiverThisParamName != null) {
										var fieldId = context.generateNodeId();
										var updatedTemp = 'reflaxe_field_updated_${fieldId}';
										var valueTemp = 'reflaxe_field_value_${fieldId}';
										var fieldSteps = prefix.copy();
										fieldSteps.push(makeAST(EMatch(PTuple([PVar(updatedTemp), PVar(valueTemp)]), applyCall)));
										fieldSteps.push(makeAST(ETuple([
											makeAST(EStructUpdate(makeAST(EVar(receiverThisParamName)),
												[{key: receiverThisFieldName, value: makeAST(EVar(updatedTemp))}])),
											makeAST(EVar(valueTemp))
										])));
										prefix = [];
										dispatchResult = makePersistentReceiverEffect({varId: -1, name: receiverThisParamName}, makeAST(EBlock(fieldSteps)),
											UpdatedReceiverAndValue, CompanionValue, Always, "CallExprBuilder.instanceMethodReceiverAndValueThisField");
									} else if (isSyntheticReceiver) {
										dispatchResult = makePersistentReceiverEffect({varId: -1, name: ""}, applyCall, UpdatedReceiverAndValue,
											CompanionValue, Never, "CallExprBuilder.instanceMethodReceiverAndValueNonLocal");
									} else {
										switch (receiverRef.def) {
											case EVar(receiverVarName):
												var localVarId = switch (unwrappedObj.expr) {
													case TLocal(v): v.id;
													default: -1;
												};
												dispatchResult = makePersistentReceiverEffect({varId: localVarId, name: receiverVarName}, applyCall,
													UpdatedReceiverAndValue, CompanionValue, Always, "CallExprBuilder.instanceMethodReceiverAndValue");
											default:
										}
									}
								case PureValue:
							}

							if (prefix.length > 0) {
								prefix.push(dispatchResult);
								return EBlock(prefix);
							}

							return unwrapDef(dispatchResult, targetMeta);
						}

						// Private instance methods: static dispatch within the declaring module.
						var currentClass = context.getCurrentClass();
						var isSameModule = isSameElixirModule(currentClass, moduleName);
						if (isSameModule) {
							return ECall(null, elixirMethodName, callArgs);
						}
						return ERemoteCall(makeAST(EVar(moduleName)), elixirMethodName, callArgs);

					case FStatic(classRef, cf):
						// Static method call
						var classType = classRef.get();
						var className = classType.name;
						var classPack = classType.pack != null ? classType.pack.join(".") : "";
						var moduleName = ModuleBuilder.extractModuleName(classType);
						var methodName = cf.get().name;

						// A function-valued static variable is read through its generated
						// zero-arity getter, then invoked as an anonymous function. Calling
						// `Module.field(args)` directly would incorrectly select the setter.
						if (cf.get().kind.match(FVar(_, _)) || cf.get().kind.match(FMethod(MethDynamic))) {
							var getterName = if (cf.get().kind.match(FMethod(MethDynamic))) {
								DynamicStaticFieldPlan.create(classType, cf.get()).getterName;
							} else {
								NameUtils.toSnakeCase(methodName);
							}
							var getter = makeAST(ERemoteCall(makeAST(EVar(moduleName)), getterName, []));
							return ECall(getter, "", argASTs);
						}

						if (isHaxeEntryPoint(classType)) {
							context.error(haxeEntryPointUnsupportedMessage(), e.pos);
							return ENil;
						}
						if (isHaxeMainLoop(classType)) {
							context.error(haxeMainLoopUnsupportedMessage(), e.pos);
							return ENil;
						}

						if (classPack == "haxe.ds" && className == "ArraySort" && methodName == "sort" && args != null && args.length == 2) {
							var arrayLocal:Null<TVar> = switch (args[0].expr) {
								case TLocal(v): v;
								default: null;
							};
							var arrayAst = buildExpression(args[0]);
							var cmpAst = buildExpression(args[1]);
							var left = makeAST(EVar("left"));
							var right = makeAST(EVar("right"));
							var cmpCall = makeAST(ECall(cmpAst, "", [left, right]));
							var stableBeforeOrEqual = makeAST(EBinary(LessEqual, cmpCall, makeAST(EInteger(0))));
							var wrapper = makeAST(EFn([
								{
									args: [PVar("left"), PVar("right")],
									guard: null,
									body: stableBeforeOrEqual
								}
							]));
							var sortedCall = makeAST(ERemoteCall(makeAST(EVar("Enum")), "sort", [arrayAst, wrapper]));
							if (arrayLocal != null) {
								var arrayName = VariableBuilder.resolveVariableName(arrayLocal, context);
								return EBlock([makeAST(EMatch(PVar(arrayName), sortedCall)), makeAST(ENil)]);
							}
							context.error(arraySortUnsupportedMessage(), e.pos);
							return ENil;
						}

						if (classPack == "haxe.ds"
							&& className == "ListSort"
							&& (methodName == "sort" || methodName == "sortSingleLinked")) {
							context.error(listSortUnsupportedMessage(), e.pos);
							return ENil;
						}

						// Respect `@:native` on the field when present.
						//
						// WHY:
						// - Externs often map Haxe-friendly names to exact Elixir functions,
						//   including punctuation (`has_key?`, `fetch!`) and full module paths
						//   (`Task.Supervisor.start_link`). These must not be snake_cased or
						//   qualified by app-local module rules.
						//
						// HOW:
						// - If field `@:native` contains a dot, treat it as `<Module>.<function>`
						//   and use that module/function directly.
						// - Otherwise treat it as the function name only.
						var nativeFieldName = extractNativeModuleName(cf.get().meta);
						var resolvedMethodName:Null<String> = null;
						if (nativeFieldName != null) {
							var lastDot = nativeFieldName.lastIndexOf(".");
							if (lastDot != -1) {
								moduleName = nativeFieldName.substr(0, lastDot);
								resolvedMethodName = nativeFieldName.substr(lastDot + 1);
							} else {
								resolvedMethodName = nativeFieldName;
							}
						}

						// Check for special Haxe standard library calls
						var specialCall = handleSpecialCall(className, methodName, args, context);
						if (specialCall != null) {
							return specialCall;
						}

						// Ecto TypedQuery: expand TypedQuery.from(Schema) to raw Ecto.Query.from DSL
						// WHY: Ensure "from" part of a TypedQuery chain is emitted as proper Ecto code,
						// so downstream where/order_by transforms receive a valid query AST.
						// Detect ecto.TypedQuery.from
						if (className == "TypedQuery" && classPack == "ecto" && methodName == "from") {
							// Expect signature from<T>(schemaClass: Class<T>)
							if (args.length >= 1) {
								// Build a structured AST: Ecto.Query.from(t in Schema, [])
								// IMPORTANT: Do not emit ERaw here; downstream Ecto/where transforms
								// need visibility into the query structure.
								var schemaModuleAst:reflaxe.elixir.ast.ElixirAST = null;
								switch (args[0].expr) {
									case TTypeExpr(TClassDecl(classDecl)):
										var cls = classDecl.get();
										var moduleName = ModuleBuilder.extractModuleName(cls);
										schemaModuleAst = makeAST(EVar(moduleName));
									default:
										schemaModuleAst = buildExpression(args[0]);
								}
								var inExpr = makeAST(EBinary(In, makeAST(EVar("t")), schemaModuleAst));
								var emptyOpts = makeAST(EList([]));
								return ERemoteCall(makeAST(EVar("Ecto.Query")), "from", [inExpr, emptyOpts]);
							}
						}

						// Check for Phoenix-specific patterns
						var phoenixCall = handlePhoenixCall(className, methodName, argASTs, context);
						if (phoenixCall != null) {
							return phoenixCall;
						}

						// Generated functions and captured references share function-name escaping:
						// Haxe `Methods.or(a, b)` calls `Methods.or_fn(a, b)`, not the
						// variable spelling `or_`. Native names remain exact; externs retain
						// their existing target-API spelling instead of generated-function rules.
						var elixirMethodName = resolvedMethodName != null ? resolvedMethodName : classType.isExtern ? ElixirNaming.toVarName(methodName) : NameUtils.toSafeElixirFunctionName(methodName);

						// IDIOMATIC FIX: Within the same module, use unqualified function calls
						// Elixir allows calling module functions directly when within that module
						// Main.test_end() → test_end() for better idiomatic code
						var currentClass = context.getCurrentClass();
						var isSameModule = isSameElixirModule(currentClass, moduleName);

						if (isSameModule) {
							// Same module - use direct function call
							return ECall(null, elixirMethodName, argASTs);
						} else {
							// Different module - use qualified call
							return ERemoteCall(ModuleBuilder.buildStaticCallTarget(classType, cf.get(), moduleName, elixirMethodName), elixirMethodName,
								argASTs);
						}

					case FAnon(cf) if (cf.get().kind.match(FMethod(_))):
						return buildStructuralMethodCall(buildExpression(obj), ElixirNaming.toVarName(cf.get().name), argASTs, context);

					case FEnum(_, ef):
						// This should have been caught by PatternDetector.isEnumConstructor
						// But handle it as backup
						return buildEnumConstructor(e, args, context);

					default:
						// Other field access - generic call
						return ECall(target, "", argASTs);
				}

			case TLocal(v):
				// Local variable call (lambda/function reference)
				// CRITICAL FIX: Must resolve variable name to check tempVarRenameMap
				// This ensures lambda function parameters use their snake_case names
				// (e.g., topicConverter -> topic_converter)
				var resolvedName = VariableBuilder.resolveVariableName(v, context);
				return ECall(makeAST(EVar(resolvedName)), "", argASTs);

			default:
				// Generic call
				return ECall(target, "", argASTs);
		}
	}

	/**
	 * Build enum constructor call as idiomatic tuple
	 * 
	 * WHY: Enum constructors in Elixir are represented as tagged tuples
	 * WHAT: Converts Haxe enum constructor to {:tag, args...} pattern
	 * HOW: Extracts tag name, converts to snake_case, builds tuple
	 * 
	 * @param e The enum constructor expression
	 * @param args Constructor arguments
	 * @param context Build context
	 * @return ElixirASTDef for the enum tuple
	 */
	static function buildEnumConstructor(e:TypedExpr, args:Array<TypedExpr>, context:CompilationContext):ElixirASTDef {
		var buildExpression = context.getExpressionBuilder();

		// Extract the tag name from the enum constructor
		var tag = switch (e.expr) {
			case TField(_, FEnum(_, ef)): ef.name;
			case TField(_, FStatic(_, cf)): {
					var methodName = cf.get().name;
					methodName.charAt(0).toUpperCase() + methodName.substr(1);
				}
			default: "ModuleRef";
		};

		// Check if this enum should be idiomatic (snake_case tags)
		if (hasIdiomaticMetadata(e)) {
			tag = reflaxe.elixir.ast.NameUtils.toSnakeCase(tag);

			#if debug_ast_builder
			#end
		}

		// Build arguments, checking for inline expansions
		var needsExtraction = false;
		var extractedAssignments:Array<ElixirAST> = [];
		var processedArgs:Array<ElixirAST> = [];

		for (i in 0...args.length) {
			var builtArg = buildExpression(args[i]);

			// Check if the built argument is an inline expansion block
			// This happens when optional parameters like substr(pos, ?len) are inlined
			var isInlineExpansion = switch (builtArg.def) {
				case EBlock(exprs) if (exprs.length == 2):
					// Check for the pattern: [len = nil, if (len == nil) ...]
					switch (exprs[0].def) {
						case EMatch(PVar(_), {def: ENil}): true;
						case EBinary(Match, _, {def: ENil}): true;
						case EMatch(PVar(_), {def: EAtom(a)}) if (a == "nil"): true;
						case EBinary(Match, _, {def: EAtom(a)}) if (a == "nil"): true;
						default: false;
					}
				default: false;
			};

			if (isInlineExpansion) {
				// Extract to a temporary variable before the tuple
				var tempVar = 'enum_arg_$i';
				var assignment = makeAST(EMatch(PVar(tempVar), builtArg));
				extractedAssignments.push(assignment);
				processedArgs.push(makeAST(EVar(tempVar)));
				needsExtraction = true;
			} else {
				processedArgs.push(builtArg);
			}
		}

		// Create the tuple AST definition
		var tupleDef = ETuple([makeAST(EAtom(tag))].concat(processedArgs));

		// If we extracted assignments, wrap in a block
		if (needsExtraction) {
			var blockExprs = extractedAssignments.copy();
			blockExprs.push(makeAST(tupleDef));
			tupleDef = EBlock(blockExprs);
		}

		return tupleDef;
	}

	static function effectiveReceiverVarName(receiverLocal:Null<TVar>, receiverAst:ElixirAST, context:CompilationContext):Null<String> {
		var receiverVarName:Null<String> = receiverLocal != null ? VariableBuilder.resolveVariableName(receiverLocal, context) : null;
		if (receiverVarName != null && receiverVarName != "_" && receiverVarName.charAt(0) != "_") {
			return receiverVarName;
		}

		// Inlined abstract methods can expose `this` as a discarded binder while the
		// built receiver expression has already been substituted to the caller local.
		// Use that visible local so persistent map updates rebind in the caller scope.
		function visibleLocal(ast:ElixirAST):Null<String> {
			return switch (ast != null ? ast.def : null) {
				case EVar(actualName) if (actualName != null && actualName != "_" && actualName.charAt(0) != "_"):
					actualName;
				case EParen(inner):
					visibleLocal(inner);
				case EBlock(statements) | EDo(statements) if (statements != null && statements.length > 0):
					visibleLocal(statements[statements.length - 1]);
				default:
					null;
			}
		}

		var actualReceiverName = visibleLocal(receiverAst);
		return if (actualReceiverName != null) {
			actualReceiverName;
		} else {
			receiverVarName;
		}
	}

	static function enumModuleFromTypeExpr(expr:TypedExpr):Null<String> {
		return switch (unwrapMeta(expr).expr) {
			case TTypeExpr(TEnumDecl(enumRef)):
				reflaxe.elixir.ElixirCompiler.enumModuleName(enumRef.get());
			default:
				null;
		}
	}

	static function enumModuleFromValueExpr(expr:TypedExpr):Null<String> {
		return switch (haxe.macro.TypeTools.follow(expr.t)) {
			case TEnum(enumRef, _):
				reflaxe.elixir.ElixirCompiler.enumModuleName(enumRef.get());
			default:
				null;
		}
	}

	static function haxeEnumNameFromTypeExpr(expr:TypedExpr):Null<String> {
		return switch (unwrapMeta(expr).expr) {
			case TTypeExpr(TEnumDecl(enumRef)):
				var enumType = enumRef.get();
				var parts = enumType.pack == null ? [] : enumType.pack.copy();
				parts.push(enumType.name);
				parts.join(".");
			default:
				null;
		}
	}

	/**
	 * Handle special Haxe standard library calls
	 * 
	 * WHY: Haxe's Std and Type classes need special mapping to Elixir
	 * WHAT: Transforms Std.is, Std.string, Type.typeof, etc. to idiomatic Elixir
	 * HOW: Maps specific function patterns to Elixir equivalents
	 * 
	 * @param className The class name (e.g., "Std", "Type")
	 * @param methodName The method name (e.g., "is", "string")
	 * @param args The call arguments
	 * @param context Build context
	 * @return ElixirASTDef for the special call, or null if not special
	 */
	static function handleSpecialCall(className:String, methodName:String, args:Array<TypedExpr>, context:CompilationContext):Null<ElixirASTDef> {
		var buildExpression = context.getExpressionBuilder();

		#if debug_ast_builder
		#end

		switch (className) {
			case "Std":
				switch (methodName) {
					case "is":
						// Std.is(value, Type) → target runtime predicate.
						if (args.length == 2) {
							var value = buildExpression(args[0]);
							var typeExpr = args[1];

							// Determine the Elixir type check function
							var typeCheck = switch (typeExpr.expr) {
								case TTypeExpr(moduleType):
									switch (moduleType) {
										case TClassDecl(classRef):
											var typeName = classRef.get().name;
											switch (typeName) {
												case "String": "is_binary";
												case "Int": "is_integer";
												case "Bool": "is_boolean";
												case "Array": "is_list";
												case "Map": "is_map";
												default: null;
											}
										default:
											// Haxe versions differ in how core abstracts appear in TTypeExpr.
											// Keep this fallback only for Float so ordinary user types do not
											// accidentally route through the HaxeFloat runtime helper.
											Std.string(moduleType).indexOf("Float") >= 0 ? "haxe_float" : null;
									}
								default: null;
							};

							if (typeCheck != null) {
								if (typeCheck == "haxe_float") {
									// Haxe Float checks include native numbers and the tagged special values
									// used for NaN/Infinity. A plain is_float/1 would miss both integers that
									// are accepted at Float boundaries and the HaxeFloat sentinel tuples.
									return ERemoteCall(makeAST(EVar("Reflaxe.Elixir.HaxeFloat")), "is_haxe_float", [value]);
								}

								// Emit a plain Kernel predicate call (e.g. is_integer(value)).
								return ECall(null, typeCheck, [value]);
							}
						}

					case "string":
						// Std.string(value) → Reflaxe.Elixir.HaxeFloat.to_string(value)
						// WHY: Haxe special floats are tagged tuples on the BEAM, so Kernel.to_string/1
						//      and inspect/1 would expose the implementation detail instead of "NaN".
						// WHAT: Converts ordinary values normally and formats NaN/Infinity as Haxe expects.
						if (args.length == 1) {
							var value = buildExpression(args[0]);
							var enumModule = enumModuleFromValueExpr(args[0]);
							if (enumModule != null) {
								return ERemoteCall(makeAST(EVar("Reflaxe.Elixir.HaxeFloat")), "enum_to_string", [makeAST(EVar(enumModule)), value]);
							}
							return ERemoteCall(makeAST(EVar("Reflaxe.Elixir.HaxeFloat")), "to_string", [value]);
						}

					case "parseInt":
						// Preserve Haxe whitespace, sign, hexadecimal, prefix, and null rules.
						if (args.length == 1) {
							var str = buildExpression(args[0]);
							return ERemoteCall(makeAST(EVar("Reflaxe.Elixir.HaxeInt")), "parse", [str]);
						}

					case "parseFloat":
						// Std.parseFloat(str) → Reflaxe.Elixir.HaxeFloat.parse(str)
						// WHY: Haxe returns NaN for invalid Float input; Elixir Float.parse/1 returns :error.
						if (args.length == 1) {
							var str = buildExpression(args[0]);
							return ERemoteCall(makeAST(EVar("Reflaxe.Elixir.HaxeFloat")), "parse", [str]);
						}

					case "int":
						// Std.int(float) → trunc(float)
						if (args.length == 1) {
							var value = buildExpression(args[0]);
							// `trunc/1` is a Kernel function; emit a direct call.
							return ECall(null, "trunc", [value]);
						}

					case "random":
						// Std.random(max) → if max <= 0, do: 0, else: :rand.uniform(max) - 1
						// NOTE: :rand.uniform(max) returns 1..max; Std.random(max) must return 0..max-1.
						if (args.length == 1) {
							var maxExpr = buildExpression(args[0]);
							// Evaluate the argument once (Haxe semantics) by binding it per-case clause.
							// Use a leading-underscore name to minimize outer-scope collisions.
							var maxVar = "_std_random_max";
							var maxVarExpr = makeAST(EVar(maxVar));
							var guard = makeAST(EBinary(LessEqual, maxVarExpr, makeAST(EInteger(0))));
							var uniform = makeAST(ERemoteCall(makeAST(EAtom("rand")), "uniform", [maxVarExpr]));
							var value = makeAST(EBinary(Subtract, uniform, makeAST(EInteger(1))));
							return ECase(maxExpr, [
								{pattern: PVar(maxVar), guard: guard, body: makeAST(EInteger(0))},
								{pattern: PVar(maxVar), body: value}
							]);
						}
				}

			case "Type":
				switch (methodName) {
					case "typeof":
						// Type.typeof(value) → typeof implementation
						if (args.length == 1) {
							var value = buildExpression(args[0]);
							return ERemoteCall(makeAST(EVar("Type")), "typeof", [value]);
						}

					case "getClassName":
						// Type.getClassName(c) → Module.split(c) |> List.last()
						if (args.length == 1) {
							var cls = buildExpression(args[0]);
							var split = ERemoteCall(makeAST(EVar("Module")), "split", [cls]);
							return ERemoteCall(makeAST(EVar("List")), "last", [makeAST(split)]);
						}

					case "getEnumName":
						if (args.length == 1) {
							var haxeName = haxeEnumNameFromTypeExpr(args[0]);
							if (haxeName != null)
								return EString(haxeName);
						}

					case "enumIndex":
						if (args.length == 1) {
							var enumModule = enumModuleFromValueExpr(args[0]);
							if (enumModule != null)
								return ERemoteCall(makeAST(EVar(enumModule)), "__haxe_enum_index__", [buildExpression(args[0])]);
						}

					case "enumConstructor":
						if (args.length == 1) {
							var enumModule = enumModuleFromValueExpr(args[0]);
							if (enumModule != null)
								return ERemoteCall(makeAST(EVar(enumModule)), "__haxe_enum_constructor__", [buildExpression(args[0])]);
						}

					case "enumEq":
						if (args.length == 2) {
							var enumModule = enumModuleFromValueExpr(args[0]);
							var rightEnumModule = enumModuleFromValueExpr(args[1]);
							if (enumModule != null && rightEnumModule != null && enumModule != rightEnumModule)
								return EBoolean(false);
							if (enumModule == null)
								enumModule = rightEnumModule;
							if (enumModule != null)
								return ERemoteCall(makeAST(EVar(enumModule)), "__haxe_enum_eq__", [buildExpression(args[0]), buildExpression(args[1])]);
						}

					case "createEnum":
						if (args.length == 2 || args.length == 3) {
							var enumModule = enumModuleFromTypeExpr(args[0]);
							if (enumModule != null) {
								var params = args.length == 3 ? buildExpression(args[2]) : makeAST(EList([]));
								return ERemoteCall(makeAST(EVar(enumModule)), "__haxe_enum_create_by_name__", [buildExpression(args[1]), params]);
							}
						}

					case "createEnumIndex":
						if (args.length == 2 || args.length == 3) {
							var enumModule = enumModuleFromTypeExpr(args[0]);
							if (enumModule != null) {
								var params = args.length == 3 ? buildExpression(args[2]) : makeAST(EList([]));
								return ERemoteCall(makeAST(EVar(enumModule)), "__haxe_enum_create_by_index__", [buildExpression(args[1]), params]);
							}
						}

					case "getEnumConstructs":
						if (args.length == 1) {
							var enumModule = enumModuleFromTypeExpr(args[0]);
							if (enumModule != null)
								return ERemoteCall(makeAST(EVar(enumModule)), "__haxe_enum_constructs__", []);
						}

					case "allEnums":
						if (args.length == 1) {
							var enumModule = enumModuleFromTypeExpr(args[0]);
							if (enumModule != null)
								return ERemoteCall(makeAST(EVar(enumModule)), "__haxe_enum_all__", []);
						}
				}

			case "Reflect":
				switch (methodName) {
					case "field":
						if (args.length == 2) {
							// Reflect.field(obj, field)
							//
							// Elixir maps can be keyed by atoms or strings. Haxe Dynamic objects
							// and JSON payloads commonly use string keys, while Haxe object literals
							// compile to atom-keyed maps. Try the provided key first, then fall back
							// to an existing atom (safe: does not create atoms).
							var objExpr = buildExpression(args[0]);
							var fieldExpr = buildExpression(args[1]);

							var objVarName = "_reflect_obj";
							var fieldVarName = "_reflect_field";
							var valueVarName = "_reflect_value";
							var atomVarName = "_reflect_atom";

							var tuple = makeAST(ETuple([objExpr, fieldExpr]));
							var objVar = makeAST(EVar(objVarName));
							var fieldVar = makeAST(EVar(fieldVarName));

							inline function tryExistingAtom(field:ElixirAST):ElixirAST {
								return makeAST(ETry(makeAST(ERemoteCall(makeAST(EVar("String")), "to_existing_atom", [field])),
									[{pattern: EPattern.PWildcard, body: makeAST(ENil)}], [], null, null));
							}

							// Use Map.fetch/2 so we do not treat `nil` values as "missing" keys.
							var directFetch = makeAST(ERemoteCall(makeAST(EVar("Map")), "fetch", [objVar, fieldVar]));

							var tryAtom = tryExistingAtom(fieldVar);

							var atomCase = makeAST(ECase(tryAtom, [
								{
									pattern: EPattern.PLiteral(makeAST(ENil)),
									body: makeAST(ENil)
								},
								{
									pattern: EPattern.PVar(atomVarName),
									body: makeAST(ERemoteCall(makeAST(EVar("Map")), "get", [objVar, makeAST(EVar(atomVarName))]))
								}
							]));

							var innerCase = makeAST(ECase(directFetch, [
								{
									pattern: EPattern.PTuple([EPattern.PLiteral(makeAST(EAtom("ok"))), EPattern.PVar(valueVarName)]),
									body: makeAST(EVar(valueVarName))
								},
								{
									// Map.fetch/2 returns :error, but use a wildcard to stay resilient to any
									// upstream shape rewrites and keep the intent clear.
									pattern: EPattern.PWildcard,
									body: atomCase
								}
							]));

							var outerCase = makeAST(ECase(tuple, [
								{
									pattern: EPattern.PTuple([EPattern.PVar(objVarName), EPattern.PVar(fieldVarName)]),
									body: innerCase
								}
							]));

							return outerCase.def;
						}

					case "setField":
						if (args.length == 3) {
							// Reflect.setField(obj, field, value)
							//
							// Prefer an existing atom key when possible (safe), otherwise keep the
							// provided key (typically a string).
							var objExpr = buildExpression(args[0]);
							var fieldExpr = buildExpression(args[1]);
							var valueExpr = buildExpression(args[2]);

							function extractReceiverLocal(e:TypedExpr):Null<TVar> {
								if (e == null || e.expr == null)
									return null;
								return switch (e.expr) {
									case TLocal(v): v;
									case TMeta(_, inner) | TParenthesis(inner) | TCast(inner, _):
										extractReceiverLocal(inner);
									default:
										null;
								};
							}
							var receiverLocal:Null<TVar> = extractReceiverLocal(args[0]);
							var receiverVarName:Null<String> = receiverLocal != null ? VariableBuilder.resolveVariableName(receiverLocal,
								context) : effectiveReceiverVarName(receiverLocal, objExpr, context);
							var positionFile = Context.getPosInfos(args[0].pos).file;
							var isDynamicAccessReceiver = positionFile != null
								&& StringTools.replace(positionFile, "\\", "/").indexOf("std/elixir/_std/haxe/DynamicAccess.hx") >= 0;
							if (isDynamicAccessReceiver) {
								var visibleReceiverName = effectiveReceiverVarName(null, objExpr, context);
								if (visibleReceiverName != null)
									receiverVarName = visibleReceiverName;
							}
							var usesIgnoredReceiverBinder = receiverVarName != null && receiverVarName.length > 1 && receiverVarName.charAt(0) == "_";
							if (usesIgnoredReceiverBinder)
								receiverVarName = receiverVarName.substr(1);
							var usesAbstractReceiverFallback = (receiverLocal == null && receiverVarName != null)
								|| isDynamicAccessReceiver
								|| usesIgnoredReceiverBinder;

							var objVarName = "_reflect_obj";
							var fieldVarName = "_reflect_field";
							var valueVarName = "_reflect_value";
							var atomVarName = "_reflect_atom";
							var assignedValueVarName = 'reflect_assigned_value_${context != null ? context.generateNodeId() : "node"}';

							var tupleValueExpr = usesAbstractReceiverFallback ? makeAST(EVar(assignedValueVarName)) : valueExpr;
							var tuple = makeAST(ETuple([objExpr, fieldExpr, tupleValueExpr]));
							var objVar = makeAST(EVar(objVarName));
							var fieldVar = makeAST(EVar(fieldVarName));
							var valueVar = makeAST(EVar(valueVarName));

							inline function tryExistingAtom(field:ElixirAST):ElixirAST {
								return makeAST(ETry(makeAST(ERemoteCall(makeAST(EVar("String")), "to_existing_atom", [field])),
									[{pattern: EPattern.PWildcard, body: makeAST(ENil)}], [], null, null));
							}

							// If the provided key already exists (e.g. JSON maps with string keys),
							// update it directly. Otherwise, fall back to an existing atom key when safe.
							var directHas = makeAST(ERemoteCall(makeAST(EVar("Map")), "has_key?", [objVar, fieldVar]));
							var tryAtom = tryExistingAtom(fieldVar);

							var putByKey = makeAST(ERemoteCall(makeAST(EVar("Map")), "put", [objVar, fieldVar, valueVar]));
							var putByAtom = makeAST(ERemoteCall(makeAST(EVar("Map")), "put", [objVar, makeAST(EVar(atomVarName)), valueVar]));

							var atomCase = makeAST(ECase(tryAtom, [
								{pattern: EPattern.PLiteral(makeAST(ENil)), body: putByKey},
								{pattern: EPattern.PVar(atomVarName), body: putByAtom}
							]));

							var putCase = makeAST(ECase(directHas, [
								{pattern: EPattern.PLiteral(makeAST(EBoolean(true))), body: putByKey},
								{pattern: EPattern.PLiteral(makeAST(EBoolean(false))), body: atomCase}
							]));

							var outerCase = makeAST(ECase(tuple, [
								{
									pattern: EPattern.PTuple([EPattern.PVar(objVarName), EPattern.PVar(fieldVarName), EPattern.PVar(valueVarName)]),
									body: putCase
								}
							]));

							// Direct Reflect.setField is a functional API on Elixir and returns the updated map.
							// In discarded position, inline abstract setters need the original receiver rebound
							// in the caller scope. Keep that effect explicit until the early legalization pass.
							if (receiverVarName != null) {
								if (usesAbstractReceiverFallback) {
									return makePersistentReceiverEffect({varId: -1, name: receiverVarName}, makeAST(EBlock([
										makeAST(EMatch(PVar(assignedValueVarName), valueExpr)),
										makeAST(ETuple([outerCase, makeAST(EVar(assignedValueVarName))]))
									])), UpdatedReceiverAndValue, CompanionValue, Always,
										"CallExprBuilder.reflectSetFieldAbstract").def;
								}
								return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName}, outerCase,
									UpdatedReceiver, ReceiverValue, WhenDiscarded, "CallExprBuilder.reflectSetField").def;
							}
							return outerCase.def;
						}

					case "hasField":
						if (args.length == 2) {
							// Reflect.hasField(obj, field)
							//
							// Check both the provided key and an existing atom key (safe).
							var objExpr = buildExpression(args[0]);
							var fieldExpr = buildExpression(args[1]);

							var objVarName = "_reflect_obj";
							var fieldVarName = "_reflect_field";
							var atomVarName = "_reflect_atom";

							var tuple = makeAST(ETuple([objExpr, fieldExpr]));
							var objVar = makeAST(EVar(objVarName));
							var fieldVar = makeAST(EVar(fieldVarName));

							var directHas = makeAST(ERemoteCall(makeAST(EVar("Map")), "has_key?", [objVar, fieldVar]));

							inline function tryExistingAtom(field:ElixirAST):ElixirAST {
								return makeAST(ETry(makeAST(ERemoteCall(makeAST(EVar("String")), "to_existing_atom", [field])),
									[{pattern: EPattern.PWildcard, body: makeAST(ENil)}], [], null, null));
							}
							var tryAtom = tryExistingAtom(fieldVar);

							var atomHasCase = makeAST(ECase(tryAtom, [
								{pattern: EPattern.PLiteral(makeAST(ENil)), body: makeAST(EBoolean(false))},
								{
									pattern: EPattern.PVar(atomVarName),
									body: makeAST(ERemoteCall(makeAST(EVar("Map")), "has_key?", [objVar, makeAST(EVar(atomVarName))]))
								}
							]));

							var hasCase = makeAST(ECase(directHas, [
								{pattern: EPattern.PLiteral(makeAST(EBoolean(true))), body: makeAST(EBoolean(true))},
								{pattern: EPattern.PLiteral(makeAST(EBoolean(false))), body: atomHasCase}
							]));

							var outerCase = makeAST(ECase(tuple, [
								{
									pattern: EPattern.PTuple([EPattern.PVar(objVarName), EPattern.PVar(fieldVarName)]),
									body: hasCase
								}
							]));

							return outerCase.def;
						}

					case "deleteField":
						if (args.length == 2) {
							// Reflect.deleteField(obj, field)
							//
							// Delete using the provided key when present (e.g. JSON maps with string keys),
							// otherwise fall back to an existing atom key when safe.
							var objExpr = buildExpression(args[0]);
							var fieldExpr = buildExpression(args[1]);

							function extractReceiverLocal(e:TypedExpr):Null<TVar> {
								if (e == null || e.expr == null)
									return null;
								return switch (e.expr) {
									case TLocal(v): v;
									case TMeta(_, inner) | TParenthesis(inner) | TCast(inner, _):
										extractReceiverLocal(inner);
									default:
										null;
								};
							}
							var receiverLocal:Null<TVar> = extractReceiverLocal(args[0]);
							var receiverVarName:Null<String> = receiverLocal != null ? VariableBuilder.resolveVariableName(receiverLocal,
								context) : effectiveReceiverVarName(receiverLocal, objExpr, context);
							var positionFile = Context.getPosInfos(args[0].pos).file;
							var isDynamicAccessReceiver = positionFile != null
								&& StringTools.replace(positionFile, "\\", "/").indexOf("std/elixir/_std/haxe/DynamicAccess.hx") >= 0;
							if (isDynamicAccessReceiver) {
								var visibleReceiverName = effectiveReceiverVarName(null, objExpr, context);
								if (visibleReceiverName != null)
									receiverVarName = visibleReceiverName;
							}
							var usesIgnoredReceiverBinder = receiverVarName != null && receiverVarName.length > 1 && receiverVarName.charAt(0) == "_";
							if (usesIgnoredReceiverBinder)
								receiverVarName = receiverVarName.substr(1);
							var usesAbstractReceiverFallback = (receiverLocal == null && receiverVarName != null)
								|| isDynamicAccessReceiver
								|| usesIgnoredReceiverBinder;

							var objVarName = "_reflect_obj";
							var fieldVarName = "_reflect_field";
							var atomVarName = "_reflect_atom";

							var tuple = makeAST(ETuple([objExpr, fieldExpr]));
							var objVar = makeAST(EVar(objVarName));
							var fieldVar = makeAST(EVar(fieldVarName));

							inline function tryExistingAtom(field:ElixirAST):ElixirAST {
								return makeAST(ETry(makeAST(ERemoteCall(makeAST(EVar("String")), "to_existing_atom", [field])),
									[{pattern: EPattern.PWildcard, body: makeAST(ENil)}], [], null, null));
							}

							var directHas = makeAST(ERemoteCall(makeAST(EVar("Map")), "has_key?", [objVar, fieldVar]));
							var tryAtom = tryExistingAtom(fieldVar);

							var deleteByKey = makeAST(ERemoteCall(makeAST(EVar("Map")), "delete", [objVar, fieldVar]));
							var deleteByAtom = makeAST(ERemoteCall(makeAST(EVar("Map")), "delete", [objVar, makeAST(EVar(atomVarName))]));

							var okAndDeleted = makeAST(ETuple([deleteByKey, makeAST(EBoolean(true))]));

							var atomHas = makeAST(ERemoteCall(makeAST(EVar("Map")), "has_key?", [objVar, makeAST(EVar(atomVarName))]));
							var atomTuple = makeAST(ECase(atomHas, [
								{pattern: EPattern.PLiteral(makeAST(EBoolean(true))), body: makeAST(ETuple([deleteByAtom, makeAST(EBoolean(true))]))},
								{pattern: EPattern.PLiteral(makeAST(EBoolean(false))), body: makeAST(ETuple([objVar, makeAST(EBoolean(false))]))}
							]));

							var atomDeleteCase = makeAST(ECase(tryAtom, [
								{pattern: EPattern.PLiteral(makeAST(ENil)), body: makeAST(ETuple([objVar, makeAST(EBoolean(false))]))},
								{pattern: EPattern.PVar(atomVarName), body: atomTuple}
							]));

							var deleteCase = makeAST(ECase(directHas, [
								{pattern: EPattern.PLiteral(makeAST(EBoolean(true))), body: okAndDeleted},
								{pattern: EPattern.PLiteral(makeAST(EBoolean(false))), body: atomDeleteCase}
							]));

							var outerCase = makeAST(ECase(tuple, [
								{
									pattern: EPattern.PTuple([EPattern.PVar(objVarName), EPattern.PVar(fieldVarName)]),
									body: deleteCase
								}
							]));

							if (receiverVarName != null) {
								return makePersistentReceiverEffect({varId: receiverLocal != null ? receiverLocal.id : -1, name: receiverVarName}, outerCase,
									UpdatedReceiverAndValue, usesAbstractReceiverFallback ? NoValue : ReceiverValue,
									usesAbstractReceiverFallback ? Always : WhenDiscarded, "CallExprBuilder.reflectDeleteField").def;
							}

							return ECase(outerCase, [
								{pattern: EPattern.PTuple([EPattern.PVar("_updated"), EPattern.PWildcard]), body: makeAST(EVar("_updated"))}
							]);
						}
				}
		}

		// Not a special call
		return null;
	}

	/**
	 * Handle Phoenix-specific call patterns
	 * 
	 * WHY: Phoenix framework calls often need special handling for self() injection
	 * WHAT: Transforms PubSub, Presence, and other Phoenix patterns
	 * HOW: Adds self() as first argument where needed, handles special patterns
	 * 
	 * @param className The class name (e.g., "TodoPubSub", "TodoPresence")
	 * @param methodName The method name (e.g., "subscribe", "track")
	 * @param args The call arguments
	 * @param context Build context
	 * @return ElixirASTDef for the Phoenix call, or null if not Phoenix-specific
	 */
	static function handlePhoenixCall(className:String, methodName:String, argASTs:Array<ElixirAST>, context:CompilationContext):Null<ElixirASTDef> {
		#if debug_ast_builder
		#end

		// Check for PubSub patterns
		if (StringTools.endsWith(className, "PubSub")) {
			switch (methodName) {
				case "subscribe", "unsubscribe":
					// Phoenix.PubSub.subscribe/2 and unsubscribe/1 DO NOT take self()
					var moduleRef = makeAST(EVar(className));
					return ERemoteCall(moduleRef, methodName, argASTs);

				case "broadcast", "broadcast_from":
					// broadcast_from/3 takes a process (often self()) as first arg
					// but we only add self() when the source explicitly provides it.
					var moduleRef = makeAST(EVar(className));
					return ERemoteCall(moduleRef, methodName, argASTs);
			}
		}

		// Check for Presence patterns
		if (StringTools.endsWith(className, "Presence")) {
			switch (methodName) {
				case "track", "update", "untrack":
					// Presence operations need self() as first argument
					var moduleRef = makeAST(EVar(className));
					var callArgs = (argASTs != null) ? argASTs.copy() : [];
					var selfCall = makeAST(ECall(null, "self", []));
					callArgs.unshift(selfCall);

					return ERemoteCall(moduleRef, methodName, callArgs);

				case "list":
					// list() doesn't need self()
					var moduleRef = makeAST(EVar(className));
					return ERemoteCall(moduleRef, methodName, argASTs);
			}
		}

		// Check for LiveView patterns
		if (className == "LiveView" || className == "Phoenix.LiveView") {
			switch (methodName) {
				case "assign", "assign_new", "clear_flash", "put_flash":
					// These are typically called with socket as first arg
					var moduleRef = makeAST(EVar("Phoenix.LiveView"));
					return ERemoteCall(moduleRef, methodName, argASTs);

				case "push_event", "push_patch", "push_redirect":
					// Event pushing functions
					var moduleRef = makeAST(EVar("Phoenix.LiveView"));
					return ERemoteCall(moduleRef, methodName, argASTs);
			}
		}

		// Not a Phoenix-specific call
		return null;
	}

	static function resolveStaticCallModuleName(classType:ClassType):String {
		var nativeModuleName = extractNativeModuleName(classType.meta);
		if (nativeModuleName != null) {
			// Extern module calls currently use the "encoded path" convention where
			// method @:native includes the full module path (e.g. "Task.Supervisor.start_link"),
			// and the module reference keeps only the last segment ("Supervisor") so the
			// printer emits `Supervisor.task.supervisor.start_link(...)`.
			if (classType.isExtern && nativeModuleName.indexOf(".") != -1) {
				var parts = nativeModuleName.split(".");
				return parts[parts.length - 1];
			}
			return nativeModuleName;
		}

		// Default behavior: keep the Haxe type name as the module name and rely on
		// later qualification passes (and explicit @:native) for any app/framework
		// namespacing decisions.
		return classType.name;
	}

	static function extractNativeModuleName(meta:MetaAccess):Null<String> {
		if (meta.has(":native")) {
			var nativeMeta = meta.extract(":native");
			if (nativeMeta.length > 0 && nativeMeta[0].params != null && nativeMeta[0].params.length > 0) {
				return switch (nativeMeta[0].params[0].expr) {
					case EConst(CString(s, _)):
						// Prefer idiomatic Elixir module aliases (String) over fully-qualified
						// internal names (Elixir.String) in generated source.
						StringTools.startsWith(s, "Elixir.") ? s.substr("Elixir.".length) : s;
					default: null;
				};
			}
		}
		return null;
	}

	/**
	 * Check if an expression has idiomatic metadata
	 * 
	 * @param expr The expression to check
	 * @return True if should generate idiomatic Elixir
	 */
	static function hasIdiomaticMetadata(expr:TypedExpr):Bool {
		// Check for @:elixirIdiomatic or other metadata that indicates
		// this should generate idiomatic Elixir code
		switch (expr.expr) {
			case TField(_, FEnum(enumRef, _)):
				var enumType = enumRef.get();
				return enumType.meta.has("elixirIdiomatic");
			default:
				return false;
		}
	}

	/**
	 * Helper to create AST nodes
	 */
	static inline function makeAST(def:ElixirASTDef, ?pos:haxe.macro.Expr.Position):ElixirAST {
		return {def: def, metadata: {}, pos: pos};
	}

	static function objectMapUnsupportedMessage():String {
		return "haxe.ds.ObjectMap is not supported on the Elixir target yet: Haxe ObjectMap requires object-identity keys, "
			+ "while BEAM map keys are structural terms. Use StringMap/IntMap/Map for structural keys, or keep ObjectMap behind a target-specific abstraction.";
	}

	static function listSortUnsupportedMessage():String {
		return "haxe.ds.ListSort is not supported on the Elixir target yet: it mutates arbitrary linked-node `next`/`prev` fields in place, "
			+ "while ordinary BEAM structs and maps are immutable values. Use ArraySort.sort on Array values or sort an Array with Array.sort instead.";
	}

	static function arraySortUnsupportedMessage():String {
		return "haxe.ds.ArraySort.sort on the Elixir target currently requires a local Array binding so the compiler can preserve Void mutating semantics "
			+ "with same-scope immutable rebinding. Assign the array expression to a local variable before sorting it.";
	}

	static function isHaxeEntryPoint(classType:ClassType):Bool {
		return classType != null && classType.name == "EntryPoint" && classType.pack != null && classType.pack.join(".") == "haxe";
	}

	static function isHaxeMainLoop(classType:ClassType):Bool {
		return classType != null && classType.name == "MainLoop" && classType.pack != null && classType.pack.join(".") == "haxe";
	}

	static function haxeEntryPointUnsupportedMessage():String {
		return
			"haxe.EntryPoint and haxe.MainLoop are not supported on the Elixir target: they are Haxe's process main-loop bridges and assume target-owned sleep/thread scheduling. "
			+ "Use elixir.otp.Application, elixir.otp.Supervisor, and elixir.otp.TypeSafeChildSpec for OTP lifecycle/supervision, "
			+ "phoenix.* modules and annotations for Phoenix callbacks, or sys.thread.EventLoop/haxe.Timer for callback scheduling instead.";
	}

	static function haxeMainLoopUnsupportedMessage():String {
		return "haxe.MainLoop is not supported on the Elixir target: it is Haxe's process main-loop/event queue bridge and depends on target-owned scheduling. "
			+ "Use elixir.otp.Application, elixir.otp.Supervisor, and elixir.otp.TypeSafeChildSpec for OTP lifecycle/supervision, "
			+ "phoenix.* modules and annotations for Phoenix callbacks, or sys.thread.EventLoop/haxe.Timer for callback scheduling instead.";
	}
}
#end
