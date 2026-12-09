package reflaxe.elixir.ast.builders;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Expr;
import reflaxe.elixir.CompilationContext;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makePersistentReceiverEffect;
import reflaxe.elixir.ast.ElixirASTHelpers;
import reflaxe.elixir.ast.NameUtils;
import reflaxe.elixir.helpers.PatternDetector;
import reflaxe.helpers.NameMetaHelper;

private typedef LocalFieldAssign = {
	baseVarName:String,
	baseVarId:Int,
	fieldNameSnake:String,
	isStruct:Bool,
	tupleIndex:Null<Int>
};

private typedef LocalArrayIndexAssign = {
	baseVarName:String,
	baseVarId:Int,
	indexExpr:TypedExpr,
	localField:Null<LocalFieldAssign>
};

/**
 * AssignmentBuilder
 *
 * WHAT
 * - Lowers Haxe assignment operators that need special handling for Elixir:
 *   - `OpAssign` (`=`)
 *   - `OpAssignOp` (`+=`, `-=`, etc.)
 *
 * WHY
 * - Elixir is immutable; assignments to local variables are always rebinding.
 * - "Field assignment" on a local (e.g. `spec.restart = Temporary`) must become an immutable
 *   update of the base value (`spec = Map.put(spec, :restart, ...)` or `%{spec | restart: ...}`).
 * - Regular typed anonymous objects compile as atom-keyed maps; tuple-shaped
 *   anonymous objects require `put_elem/3` instead of a map update.
 *
 * HOW
 * - Detect local-field assignment shapes:
 *   - `TField(TLocal(base), <non-this field>) = rhs`
 *   - `TField(TCast(TLocal(base)), <tuple field>) = rhs` only when the source
 *     abstract explicitly promises `@:elixirNativeTupleView`. Haxe inserts this
 *     zero-cost representation cast for inline abstract properties.
 * - Rewrite to:
 *   - Struct (`TInst`): `%{base | field: rhs}`
 *   - Map/anonymous (`TAnonymous`): `Map.put(base, :field, rhs)`
 *   - Tuple-shaped anonymous: `put_elem(base, index, rhs)`
 * - Apply the same update strategy to compound assignments by computing the new field value.
 *
 * EXAMPLES
 * Haxe:
 *   spec.restart = Temporary;
 * Elixir (after):
 *   spec = Map.put(spec, :restart, {:temporary})
 *
 * Haxe:
 *   buffer.byteLength += 1;
 * Elixir (after):
 *   buffer = %{buffer | byte_length: buffer.byte_length + 1}
 */
class AssignmentBuilder {
	public static function build(op:Binop, e1:TypedExpr, e2:TypedExpr, expr:TypedExpr, context:CompilationContext,
			?targetMeta:ElixirMetadata):Null<ElixirASTDef> {
		return switch (op) {
			case OpAssign:
				buildAssign(e1, e2, context, targetMeta);
			case OpAssignOp(innerOp):
				buildAssignOp(innerOp, e1, e2, context);
			default:
				null;
		}
	}

	/**
	 * Returns true when `e` reads a local that Haxe recorded as declared by the program
	 * (see `HaxeTempLocals.isSourceLocal`), such as a match binder `g` in
	 * `case RGB(r, g, b)`. Such a local is never a Haxe temp, whatever its name, so an
	 * assignment that copies it must not be dropped as temp plumbing.
	 */
	static function isProgramLocal(e:Null<TypedExpr>):Bool {
		if (e == null)
			return false;
		return switch (e.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null): isProgramLocal(inner);
			case TLocal(v): reflaxe.elixir.ast.naming.HaxeTempLocals.isSourceLocal(v);
			default: false;
		};
	}

	static function buildAssign(e1:TypedExpr, e2:TypedExpr, context:CompilationContext, ?targetMeta:ElixirMetadata):Null<ElixirASTDef> {
		// Abstract constructors assign to `this` to define the underlying value:
		//   this = expr;
		// In Elixir there is no mutable `this`, so the assignment expression should
		// simply evaluate to the RHS (constructor return value).
		switch (e1.expr) {
			case TConst(TThis):
				var rhsAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e2, context);
				return rhsAst != null ? reflaxe.elixir.ast.ElixirAST.unwrapASTDef(rhsAst, targetMeta) : ENil;
			default:
		}

		var timerRunAssign = buildTimerRunAssign(e1, e2, context);
		if (timerRunAssign != null)
			return reflaxe.elixir.ast.ElixirAST.unwrapASTDef(timerRunAssign, targetMeta);

		var staticVarAssign = buildStaticVarAssign(e1, e2, context);
		if (staticVarAssign != null)
			return reflaxe.elixir.ast.ElixirAST.unwrapASTDef(staticVarAssign, targetMeta);

		// Flatten nested underscore assignment: x = _ = expr → x = expr
		var rhsExpr = e2;
		switch (e2.expr) {
			case TBinop(OpAssign, innerLhs, innerRhs):
				switch (innerLhs.expr) {
					case TLocal(v) if (v.name == "_"):
						rhsExpr = innerRhs;
					default:
				}
			default:
		}

		var localArrayIndex = detectLocalArrayIndexAssign(e1, context);
		if (localArrayIndex != null)
			return buildLocalArrayIndexAssign(localArrayIndex, rhsExpr, context);
		if (diagnoseUnsupportedArrayIndexAssign(e1, context))
			return ENil;

		var localField = detectLocalFieldAssign(e1, context);
		var pattern:EPattern = (localField != null) ? EPattern.PVar(localField.baseVarName) : PatternBuilder.extractPattern(e1, context);

		var rightAST = if (localField != null) {
			buildLocalFieldAssignUpdate(localField, rhsExpr, context);
		} else {
			reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(rhsExpr, context);
		}

		// Skip redundant self-assign patterns (e.g. temp = temp) introduced by Haxe lowering.
		// A side counts as a temp by its name only when Haxe did not record it as a program
		// local: `case RGB(r, g, b): h = g;` copies the program's binder `g` and must stay.
		var shouldSkipAssign = false;
		switch (pattern) {
			case PVar(name):
				var valueName = switch (rightAST != null ? rightAST.def : null) {
					case EVar(varName): varName;
					default: null;
				};
				var lhsIsTemp = PatternDetector.isTempPatternVarName(name) && !isProgramLocal(e1);
				var rhsIsTemp = valueName != null && PatternDetector.isTempPatternVarName(valueName) && !isProgramLocal(rhsExpr);

				if (lhsIsTemp) {
					shouldSkipAssign = valueName != null && (valueName == name || rhsIsTemp);
				} else if (valueName != null) {
					if (valueName == name) {
						shouldSkipAssign = true;
					} else if (rhsIsTemp) {
						shouldSkipAssign = true;
					}
				}
			default:
		}

		if (shouldSkipAssign)
			return null;

		var matchNode = makeAST(EMatch(pattern, rightAST));
		attachVarIdMetadata(matchNode, e1, localField);
		return matchNode.def;
	}

	static function unwrapStaticTarget(targetExpr:TypedExpr):TypedExpr {
		return switch (targetExpr.expr) {
			case TParenthesis(inner) | TMeta(_, inner):
				unwrapStaticTarget(inner);
			default:
				targetExpr;
		};
	}

	/**
	 * Checks whether `targetExpr` refers to a mutable static variable or dynamic static method.
	 *
	 * On the Elixir target, mutable static fields live in process-local getter/setter pairs
	 * (`Module.field/0` and `Module.field/1`) rather than local bindings, so direct writes,
	 * compound assignments (`+=`, `-=`, ...), and increments (`++`, `--`) must all route
	 * through the generated setter.
	 */
	public static function isMutableStaticVarTarget(targetExpr:TypedExpr):Bool {
		return switch (unwrapStaticTarget(targetExpr).expr) {
			case TField(_, FStatic(_, fieldRef)):
				isMutableStaticField(fieldRef.get());
			default:
				false;
		};
	}

	/**
	 * Builds the remote setter call (`Module.field(valueAST)`) for a mutable static field.
	 *
	 * Returns `null` when `targetExpr` is not a mutable static field. Because the generated
	 * setter (`__haxe_static_put__/2`) stores and returns the written value, this call works
	 * in both statement and expression positions.
	 */
	public static function buildStaticVarSetterCall(targetExpr:TypedExpr, valueAST:ElixirAST):Null<ElixirAST> {
		return switch (unwrapStaticTarget(targetExpr).expr) {
			case TField(_, FStatic(classRef, fieldRef)) if (isMutableStaticField(fieldRef.get())):
				var moduleName = ModuleBuilder.extractModuleName(classRef.get());
				var fieldName = if (fieldRef.get().kind.match(FMethod(MethDynamic))) {
					DynamicStaticFieldPlan.create(classRef.get(), fieldRef.get()).setterName;
				} else {
					NameUtils.toSnakeCase(fieldRef.get().name);
				}
				makeAST(ERemoteCall(makeAST(EVar(moduleName)), fieldName, [valueAST]));
			default:
				null;
		}
	}

	/**
	 * Persists assignment to a mutable static variable through its generated setter.
	 *
	 * Haxe permits function-valued hooks such as `haxe.Log.trace` to be rebound.
	 * Static variables use process-local getter/setter functions on the Elixir target,
	 * so `Module.field = value` must become `Module.field(value)`.
	 */
	static function buildStaticVarAssign(targetExpr:TypedExpr, valueExpr:TypedExpr, context:CompilationContext):Null<ElixirAST> {
		if (!isMutableStaticVarTarget(targetExpr))
			return null;
		var valueAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(valueExpr, context);
		return buildStaticVarSetterCall(targetExpr, valueAST);
	}

	static function isMutableStaticField(field:ClassField):Bool {
		return switch (field.kind) {
			case FVar(_, _) | FMethod(MethDynamic): true;
			default: false;
		};
	}

	static function buildTimerRunAssign(targetExpr:TypedExpr, valueExpr:TypedExpr, context:CompilationContext):Null<ElixirAST> {
		return switch (targetExpr.expr) {
			case TField(baseExpr, fa) if (isHaxeTimerExpr(baseExpr) && fieldName(fa) == "run"):
				var timerAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(baseExpr, context);
				var callbackAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(valueExpr, context);
				makeAST(ERemoteCall(makeAST(EVar("Haxe.Timer")), "__set_run", [timerAST, callbackAST]));
			default:
				null;
		}
	}

	static function fieldName(fa:FieldAccess):String {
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

	static function buildAssignOp(innerOp:Binop, e1:TypedExpr, e2:TypedExpr, context:CompilationContext):Null<ElixirASTDef> {
		if (isMutableStaticVarTarget(e1)) {
			// Module.field <op>= rhs  ->  Module.field(Module.field() <op> rhs)
			var leftAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e1, context);
			var rightAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e2, context);
			var innerBinop = BinaryOpBuilder.buildBinopFromAST(innerOp, leftAST, rightAST, e1, e2, s -> NameUtils.toSnakeCase(s));
			var staticSetterCall = buildStaticVarSetterCall(e1, innerBinop);
			if (staticSetterCall != null)
				return staticSetterCall.def;
		}

		var localArrayIndex = detectLocalArrayIndexAssign(e1, context);
		if (localArrayIndex != null)
			return buildLocalArrayIndexAssignOp(localArrayIndex, innerOp, e1, e2, context);
		if (diagnoseUnsupportedArrayIndexAssign(e1, context))
			return ENil;

		var localField = detectLocalFieldAssign(e1, context);
		if (localField != null) {
			// base.field <op>= rhs  ->  base = update(base, field, base.field <op> rhs)
			var leftAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e1, context);
			var rightAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e2, context);

			var innerBinop = BinaryOpBuilder.buildBinopFromAST(innerOp, leftAST, rightAST, e1, e2, s -> NameUtils.toSnakeCase(s));

			var updated = buildLocalFieldAssignUpdateFromValue(localField, innerBinop);
			var matchNode = makeAST(EMatch(EPattern.PVar(localField.baseVarName), updated));
			if (matchNode.metadata == null)
				matchNode.metadata = {};
			matchNode.metadata.varId = localField.baseVarId;
			return matchNode.def;
		}

		// Default: x += y -> x = x + y
		var pattern = PatternBuilder.extractPattern(e1, context);
		var leftAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e1, context);
		var rightAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e2, context);

		var innerBinop = BinaryOpBuilder.buildBinopFromAST(innerOp, leftAST, rightAST, e1, e2, s -> NameUtils.toSnakeCase(s));

		var matchNode = makeAST(EMatch(pattern, innerBinop));
		attachVarIdMetadata(matchNode, e1, null);
		return matchNode.def;
	}

	static function detectLocalFieldAssign(e:TypedExpr, context:CompilationContext):Null<LocalFieldAssign> {
		return switch (e.expr) {
			case TField(baseExpr, fa):
				var nameMeta = NameMetaHelper.getFieldAccessNameMeta(fa);
				var rawFieldName = nameMeta.name;
				var localVariable = localVariableForFieldBase(baseExpr, rawFieldName);

				if (localVariable != null) {
					var v = localVariable;
					var baseVarName = ElixirASTHelpers.toElixirVarName(v.name);

					// Avoid rewriting instance field assignment on this/_this (handled elsewhere)
					if (baseVarName == "this" || baseVarName == "_this")
						return null;

					// Mirror ElixirASTBuilder TLocal resolution (ClauseContext Priority 0, then
					// tempVarRenameMap) so field updates on redirected pattern binders target the
					// actual Elixir variable instead of an unbound source name.
					if (context != null) {
						var clauseCtx = context.getCurrentClauseContext();
						var clauseName = clauseCtx != null ? clauseCtx.lookupVariable(v.id) : null;
						if (clauseName != null && clauseName.length > 0 && clauseName != "_") {
							baseVarName = clauseName;
						} else if (context.tempVarRenameMap != null) {
							var idKey = Std.string(v.id);
							if (context.tempVarRenameMap.exists(idKey)) {
								baseVarName = context.tempVarRenameMap.get(idKey);
							} else if (context.tempVarRenameMap.exists(v.name)) {
								baseVarName = context.tempVarRenameMap.get(v.name);
							}
						}
					}

					var targetFieldName = NameMetaHelper.getNameOrNative(nameMeta);
					var fieldNameSnake = NameMetaHelper.hasMeta(nameMeta, ":native") ? targetFieldName : NameUtils.toSnakeCase(targetFieldName);
					var tupleIndex = AnonymousTupleShape.fieldIndexForType(baseExpr.t, rawFieldName);
					var isStruct = switch (baseExpr.t) {
						case TInst(_, _): true;
						default: false;
					};

					{
						baseVarName: baseVarName,
						baseVarId: v.id,
						fieldNameSnake: fieldNameSnake,
						isStruct: isStruct,
						tupleIndex: tupleIndex
					};
				} else {
					switch (baseExpr.expr) {
						case TConst(TThis):
							var compilationCtx = context;
							if (compilationCtx == null || compilationCtx.currentReceiverParamName == null)
								return null;
							var baseVarName = compilationCtx.currentReceiverParamName;

							var nameMeta = NameMetaHelper.getFieldAccessNameMeta(fa);
							var targetFieldName = NameMetaHelper.getNameOrNative(nameMeta);
							var fieldNameSnake = NameMetaHelper.hasMeta(nameMeta, ":native") ? targetFieldName : NameUtils.toSnakeCase(targetFieldName);

							{
								baseVarName: baseVarName,
								baseVarId: -1,
								fieldNameSnake: fieldNameSnake,
								isStruct: true,
								tupleIndex: null
							};
						default:
							null;
					}
				}
			default:
				null;
		}
	}

	/**
	 * Finds the local whose field is being updated.
	 *
	 * The cast case is intentionally metadata-gated. It exists for a Haxe
	 * abstract whose runtime value is exactly its native tuple carrier; looking
	 * through arbitrary casts here could turn a meaningful conversion into an
	 * update of the wrong local value.
	 */
	static function localVariableForFieldBase(baseExpr:TypedExpr, rawFieldName:String):Null<TVar> {
		return switch (baseExpr.expr) {
			case TLocal(variable):
				variable;
			case TCast(inner, _) if (AnonymousTupleShape.isNativeTupleView(inner.t)
				&& AnonymousTupleShape.fieldIndexForType(baseExpr.t, rawFieldName) != null):
				switch (inner.expr) {
					case TLocal(variable): variable;
					default: null;
				}
			default:
				null;
		}
	}

	static function buildLocalFieldAssignUpdate(localField:LocalFieldAssign, rhsExpr:TypedExpr, context:CompilationContext):ElixirAST {
		var valueAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(rhsExpr, context);
		return buildLocalFieldAssignUpdateFromValue(localField, valueAST);
	}

	static function buildLocalFieldAssignUpdateFromValue(localField:LocalFieldAssign, valueAST:ElixirAST):ElixirAST {
		if (localField.tupleIndex != null) {
			return makeAST(ECall(null, "put_elem", [
				makeAST(EVar(localField.baseVarName)),
				makeAST(EInteger(localField.tupleIndex)),
				valueAST
			]));
		}

		if (localField.isStruct) {
			// %{base | field: value}
			return makeAST(EStructUpdate(makeAST(EVar(localField.baseVarName)), [{key: localField.fieldNameSnake, value: valueAST}]));
		}

		// Map.put(base, :field, value)
		return makeAST(ERemoteCall(makeAST(EVar("Map")), "put", [
			makeAST(EVar(localField.baseVarName)),
			makeAST(EAtom(localField.fieldNameSnake)),
			valueAST
		]));
	}

	static function isArrayType(t:Type):Bool {
		return switch (haxe.macro.TypeTools.follow(t)) {
			case TInst(classRef, _): var ct = classRef.get(); ct != null && ct.name == "Array" && (ct.pack == null || ct.pack.length == 0);
			default:
				false;
		};
	}

	static function resolveLocalBindingName(v:TVar, context:CompilationContext):String {
		var resolved = ElixirASTHelpers.toElixirVarName(v.name);
		if (context != null) {
			var clauseCtx = context.getCurrentClauseContext();
			var clauseName = clauseCtx != null ? clauseCtx.lookupVariable(v.id) : null;
			if (clauseName != null && clauseName.length > 0 && clauseName != "_") {
				resolved = clauseName;
			} else if (context.tempVarRenameMap != null) {
				var idKey = Std.string(v.id);
				if (context.tempVarRenameMap.exists(idKey)) {
					resolved = context.tempVarRenameMap.get(idKey);
				} else if (context.tempVarRenameMap.exists(v.name)) {
					resolved = context.tempVarRenameMap.get(v.name);
				}
			}
		}
		return resolved;
	}

	static function detectLocalArrayIndexAssign(e:TypedExpr, context:CompilationContext):Null<LocalArrayIndexAssign> {
		var unwrapped = unwrapStaticTarget(e);
		return switch (unwrapped.expr) {
			case TArray(baseExpr, indexExpr):
				var unwrappedBase = unwrapStaticTarget(baseExpr);
				if (!isArrayType(unwrappedBase.t))
					return null;
				switch (unwrappedBase.expr) {
					case TLocal(v):
						var baseVarName = resolveLocalBindingName(v, context);
						if (baseVarName == "this" || baseVarName == "_this")
							return null;
						{
							baseVarName: baseVarName,
							baseVarId: v.id,
							indexExpr: indexExpr,
							localField: null
						};
					default:
						var localField = detectLocalFieldAssign(unwrappedBase, context);
						if (localField == null)
							return null;
						{
							baseVarName: localField.baseVarName,
							baseVarId: localField.baseVarId,
							indexExpr: indexExpr,
							localField: localField
						};
				}
			default:
				null;
		};
	}

	/**
	 * Lowers unary `++`/`--` on an indexed target (`arr[i]++`, `++arr[i]`, `arr[i]--`,
	 * `--arr[i]`) via `EReceiverEffect`, or fails closed when the target is an
	 * unproven `Dynamic` or unsupported `Array` indexed expression.
	 *
	 * Returns `null` when `e` is not an indexed (`TArray`) expression so callers
	 * continue handling variable and field targets normally.
	 */
	public static function tryBuildArrayIndexUnop(arithmeticOp:reflaxe.elixir.ast.ElixirAST.EBinaryOp, postFix:Bool, e:TypedExpr,
			context:CompilationContext):Null<ElixirASTDef> {
		var localArrayIndex = detectLocalArrayIndexAssign(e, context);
		if (localArrayIndex != null)
			return buildLocalArrayIndexUnop(localArrayIndex, arithmeticOp, postFix, e, context);
		if (diagnoseUnsupportedArrayIndexAssign(e, context))
			return ENil;
		return null;
	}

	/**
	 * Fails closed when an indexed write (`base[idx] = rhs`, `base[idx] <op>= rhs`,
	 * or `base[idx]++`/`--`) lacks a proven persistent `Array<T>` representation
	 * or writable local binding.
	 *
	 * Without this check, falling through to `PatternBuilder.extractPattern` turns
	 * `TArray` into `PWildcard` (`_ = rhs`), and unary `++`/`--` falls through to
	 * a value-only arithmetic expression, silently discarding the write.
	 */
	static function diagnoseUnsupportedArrayIndexAssign(e:TypedExpr, context:CompilationContext):Bool {
		var unwrapped = unwrapStaticTarget(e);
		return switch (unwrapped.expr) {
			case TArray(baseExpr, _):
				var unwrappedBase = unwrapStaticTarget(baseExpr);
				var followedType = haxe.macro.TypeTools.follow(unwrappedBase.t);
				var message = switch (followedType) {
					case TDynamic(_):
						"Reflaxe.Elixir cannot lower an indexed write on a Dynamic receiver because its runtime " +
						"representation (Array, Map, or managed carrier) is unproven at compile time. " +
						"Give the receiver a concrete persistent type such as Array<T> or haxe.DynamicAccess<T> before indexing.";
					case _ if (isArrayType(followedType)):
						switch (unwrappedBase.expr) {
							case TArray(_, _) | TField(_, _):
								"Reflaxe.Elixir cannot automatically rebind a nested, static, or deep-field Array indexed write " +
								"because Elixir lists are immutable values. Copy the inner Array into a local variable, update it, " +
								"and write the updated Array back explicitly (for example: var row = grid[i]; row[j] = v; grid[i] = row;).";
							default:
								"Reflaxe.Elixir cannot persist an indexed write on a non-lvalue Array expression because " +
								"Elixir lists are immutable values with no writable binding to rebind. " +
								"Bind the Array to a local variable first, then index and update it.";
						}
					default:
						"Reflaxe.Elixir cannot lower an indexed write on this receiver without a proven " +
						"persistent Array representation and writable binding.";
				};
				if (context != null) {
					context.error(message, e.pos);
				} else {
					throw message;
				}
				true;
			default:
				false;
		};
	}

	static function buildLocalFieldRead(localField:LocalFieldAssign):ElixirAST {
		var baseVar = makeAST(EVar(localField.baseVarName));
		if (localField.tupleIndex != null) {
			return makeAST(ECall(null, "elem", [baseVar, makeAST(EInteger(localField.tupleIndex))]));
		}
		if (localField.isStruct) {
			return makeAST(EField(baseVar, localField.fieldNameSnake));
		}
		return makeAST(ERemoteCall(makeAST(EVar("Map")), "get", [baseVar, makeAST(EAtom(localField.fieldNameSnake))]));
	}

	static function buildArrayListUpdateExpr(currentListRef:ElixirAST, idxRef:ElixirAST, valRef:ElixirAST, isNonNegativeInt:Bool):ElixirAST {
		var lengthCall = makeAST(ECall(null, "length", [currentListRef]));
		var inBounds = makeAST(EBinary(Less, idxRef, lengthCall));
		var replaceAt = makeAST(ERemoteCall(makeAST(EVar("List")), "replace_at", [currentListRef, idxRef, valRef]));
		var padLen = makeAST(EBinary(Subtract, idxRef, lengthCall));
		var padding = makeAST(ERemoteCall(makeAST(EVar("List")), "duplicate", [makeAST(ENil), padLen]));
		var padded = makeAST(EBinary(Concat, currentListRef, makeAST(EBinary(Concat, padding, makeAST(EList([valRef]))))));
		if (isNonNegativeInt) {
			return makeAST(EIf(inBounds, replaceAt, padded));
		}
		return makeAST(ECond([
			{condition: makeAST(EBinary(Less, idxRef, makeAST(EInteger(0)))), body: currentListRef},
			{condition: inBounds, body: replaceAt},
			{condition: makeAST(EBoolean(true)), body: padded}
		]));
	}

	static function buildLocalArrayIndexAssign(assign:LocalArrayIndexAssign, rhsExpr:TypedExpr, context:CompilationContext, ?aliasBaseVarId:Null<Int>,
			?aliasIdxVarId:Null<Int>):ElixirASTDef {
		var indexAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(assign.indexExpr, context);
		return emitLocalArrayIndexReceiverEffect(assign, indexAst, null, rhsExpr, null, context, aliasBaseVarId, aliasIdxVarId);
	}

	static function buildLocalArrayIndexAssignOp(assign:LocalArrayIndexAssign, innerOp:Binop, lhsExpr:TypedExpr, rhsExpr:TypedExpr,
			context:CompilationContext, ?aliasBaseVarId:Null<Int>, ?aliasIdxVarId:Null<Int>):ElixirASTDef {
		var indexAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(assign.indexExpr, context);
		return emitLocalArrayIndexReceiverEffect(assign, indexAst, innerOp, rhsExpr, lhsExpr, context, aliasBaseVarId, aliasIdxVarId);
	}

	static function exprUsesVarId(expr:Null<TypedExpr>, varId:Int):Bool {
		if (expr == null)
			return false;
		var found = false;
		function scan(e:TypedExpr):Void {
			if (found || e == null)
				return;
			switch (e.expr) {
				case TLocal(v) if (v.id == varId):
					found = true;
				default:
					haxe.macro.TypedExprTools.iter(e, scan);
			}
		}
		scan(expr);
		return found;
	}

	static function emitLocalArrayIndexReceiverEffect(assign:LocalArrayIndexAssign, indexAst:ElixirAST, innerOp:Null<Binop>, rhsExpr:TypedExpr,
			lhsExpr:Null<TypedExpr>, context:CompilationContext, ?aliasBaseVarId:Null<Int>, ?aliasIdxVarId:Null<Int>):ElixirASTDef {
		var id = context != null ? context.generateNodeId() : "0";
		var isNonNegativeInt = aliasIdxVarId == null && switch (indexAst != null ? indexAst.def : null) {
			case EInteger(n) if (n >= 0): true;
			default: false;
		};

		var steps:Array<ElixirAST> = [];
		var idxName:Null<String> = null;
		var idxRef = if (isNonNegativeInt) {
			indexAst;
		} else {
			idxName = 'array_assign_idx_${id}';
			steps.push(makeAST(EMatch(PVar(idxName), indexAst)));
			makeAST(EVar(idxName));
		};

		// Capture pre-RHS list only when needed for compound-op old-element reads
		// or synthetic alias references inside RHS. For field receivers, we re-read
		// the field after RHS evaluation so nested mutations against the same
		// receiver (e.g. `obj.items[0] = (obj.items[1] = "z")`) are preserved.
		var aliasNeedsPreList = aliasBaseVarId != null && exprUsesVarId(rhsExpr, aliasBaseVarId);
		var preListName:Null<String> = null;
		var preListRef:Null<ElixirAST> = if (assign.localField == null) {
			preListName = assign.baseVarName;
			makeAST(EVar(assign.baseVarName));
		} else if (innerOp != null || aliasNeedsPreList) {
			preListName = 'array_assign_list_${id}';
			steps.push(makeAST(EMatch(PVar(preListName), buildLocalFieldRead(assign.localField))));
			makeAST(EVar(preListName));
		} else {
			null;
		};

		// For compound assignments (`arr[i] += rhs`), capture the pre-RHS element
		// before evaluating `rhsExpr` so an RHS that mutates `arr` cannot alter the
		// left operand (`arr[0] += (arr[0] = "z")`).
		var oldValName:Null<String> = null;
		if (innerOp != null) {
			var readAt = makeAST(ERemoteCall(makeAST(EVar("Enum")), "at", [preListRef, idxRef]));
			var oldValAst = isNonNegativeInt ? readAt : makeAST(EIf(makeAST(EBinary(Less, idxRef, makeAST(EInteger(0)))), makeAST(ENil), readAt));
			oldValName = 'array_assign_old_${id}';
			steps.push(makeAST(EMatch(PVar(oldValName), oldValAst)));
		}

		var savedAliases:Array<{key:String, had:Bool, value:Null<String>}> = [];
		var savedBuilderCache:Null<Map<TypedExpr, ElixirAST>> = null;
		var swappedBuilderCache = false;
		if (context != null && context.tempVarRenameMap != null) {
			function bindAlias(varId:Null<Int>, targetName:Null<String>):Void {
				if (varId == null || targetName == null)
					return;
				var key = Std.string(varId);
				var had = context.tempVarRenameMap.exists(key);
				var old = had ? context.tempVarRenameMap.get(key) : null;
				savedAliases.push({key: key, had: had, value: old});
				context.tempVarRenameMap.set(key, targetName);
			}
			bindAlias(aliasBaseVarId, preListName);
			bindAlias(aliasIdxVarId, idxName);
			if (savedAliases.length > 0) {
				savedBuilderCache = context.builderCache;
				context.builderCache = null;
				swappedBuilderCache = true;
			}
		}

		var rhsAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(rhsExpr, context);

		if (context != null && context.tempVarRenameMap != null) {
			if (swappedBuilderCache) {
				context.builderCache = savedBuilderCache;
			}
			for (saved in savedAliases) {
				if (saved.had)
					context.tempVarRenameMap.set(saved.key, saved.value);
				else
					context.tempVarRenameMap.remove(saved.key);
			}
		}

		var valName = 'array_assign_val_${id}';
		if (innerOp == null) {
			steps.push(makeAST(EMatch(PVar(valName), rhsAst)));
		} else {
			var rhsName = 'array_assign_rhs_${id}';
			steps.push(makeAST(EMatch(PVar(rhsName), rhsAst)));
			var computedValueAst = BinaryOpBuilder.buildBinopFromAST(innerOp, makeAST(EVar(oldValName)), makeAST(EVar(rhsName)), lhsExpr, rhsExpr,
				s -> NameUtils.toSnakeCase(s));
			steps.push(makeAST(EMatch(PVar(valName), computedValueAst)));
		}
		var valRef = makeAST(EVar(valName));

		var postListRef = if (assign.localField == null) {
			makeAST(EVar(assign.baseVarName));
		} else {
			var postListName = preListName != null ? 'array_assign_post_list_${id}' : 'array_assign_list_${id}';
			steps.push(makeAST(EMatch(PVar(postListName), buildLocalFieldRead(assign.localField))));
			makeAST(EVar(postListName));
		};

		var updatedList = buildArrayListUpdateExpr(postListRef, idxRef, valRef, isNonNegativeInt);
		var updatedReceiver = assign.localField != null ? buildLocalFieldAssignUpdateFromValue(assign.localField, updatedList) : updatedList;
		steps.push(makeAST(ETuple([updatedReceiver, valRef])));

		return makePersistentReceiverEffect({varId: assign.baseVarId, name: assign.baseVarName}, makeAST(EBlock(steps)), UpdatedReceiverAndValue,
			CompanionValue, Always, "AssignmentBuilder.arrayIndexAssign").def;
	}

	/** Lowers unary `++`/`--` on a supported local or local-field `Array<T>` element via persistent `EReceiverEffect`. **/
	static function buildLocalArrayIndexUnop(assign:LocalArrayIndexAssign, arithmeticOp:reflaxe.elixir.ast.ElixirAST.EBinaryOp, postFix:Bool,
			targetExpr:TypedExpr, context:CompilationContext):ElixirASTDef {
		var id = context != null ? context.generateNodeId() : "node";
		var indexAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(assign.indexExpr, context);
		var isNonNegativeInt = switch (indexAst.def) {
			case EInteger(v) if (v >= 0): true;
			default: false;
		};

		var steps:Array<ElixirAST> = [];
		var idxRef = if (isNonNegativeInt) {
			indexAst;
		} else {
			var idxName = 'array_unop_idx_${id}';
			steps.push(makeAST(EMatch(PVar(idxName), indexAst)));
			makeAST(EVar(idxName));
		};

		var listRef = if (assign.localField == null) {
			makeAST(EVar(assign.baseVarName));
		} else {
			var listName = 'array_unop_list_${id}';
			steps.push(makeAST(EMatch(PVar(listName), buildLocalFieldRead(assign.localField))));
			makeAST(EVar(listName));
		};

		var readAt = makeAST(ERemoteCall(makeAST(EVar("Enum")), "at", [listRef, idxRef]));
		var oldValAst = isNonNegativeInt ? readAt : makeAST(EIf(makeAST(EBinary(Less, idxRef, makeAST(EInteger(0)))), makeAST(ENil), readAt));
		var oldValName = 'array_unop_old_${id}';
		steps.push(makeAST(EMatch(PVar(oldValName), oldValAst)));
		var oldValRef = makeAST(EVar(oldValName));

		var nextValAst = NumericOpBuilder.buildIncrementValue(arithmeticOp, oldValRef, makeAST(EInteger(1)), targetExpr);
		var nextValName = 'array_unop_next_${id}';
		steps.push(makeAST(EMatch(PVar(nextValName), nextValAst)));
		var nextValRef = makeAST(EVar(nextValName));

		var updatedList = buildArrayListUpdateExpr(listRef, idxRef, nextValRef, isNonNegativeInt);
		var updatedReceiver = assign.localField != null ? buildLocalFieldAssignUpdateFromValue(assign.localField, updatedList) : updatedList;
		var companionRef = postFix ? oldValRef : nextValRef;
		steps.push(makeAST(ETuple([updatedReceiver, companionRef])));

		return makePersistentReceiverEffect({varId: assign.baseVarId, name: assign.baseVarName}, makeAST(EBlock(steps)), UpdatedReceiverAndValue,
			CompanionValue, Always, "AssignmentBuilder.arrayIndexUnop").def;
	}

	/**
	 * Recognizes Haxe's desugared compound array-index assignment blocks:
	 *   `var base = target; base[idx] (=|<op>=) rhs;`
	 *   `var base = target; var index = idxExpr; base[index] (=|<op>=) rhs;`
	 *
	 * On Elixir, lists are immutable values, so mutating the synthetic `base` alias
	 * would drop the update against `target` (`this.items`, `obj.items`, or a scalar-replaced
	 * local). Reconstruct the direct `target[idx]` update when the synthetic temps
	 * are dead outside the single assignment and never mutated in `rhs`.
	 */
	public static function tryBuildDesugaredArrayAssign(el:Array<TypedExpr>, startIndex:Int,
			context:CompilationContext):Null<{consumed:Int, def:ElixirASTDef}> {
		if (el == null || startIndex < 0 || startIndex + 1 >= el.length)
			return null;

		function usesVarId(expr:Null<TypedExpr>, varId:Int):Bool {
			if (expr == null)
				return false;
			var found = false;
			function scan(e:TypedExpr):Void {
				if (found || e == null)
					return;
				switch (e.expr) {
					case TLocal(v) if (v.id == varId):
						found = true;
					default:
						haxe.macro.TypedExprTools.iter(e, scan);
				}
			}
			scan(expr);
			return found;
		}

		function remainingUseVarId(fromIndex:Int, varId:Int):Bool {
			for (i in fromIndex...el.length) {
				if (usesVarId(el[i], varId))
					return true;
			}
			return false;
		}

		function isSyntheticSubSpan(declPos:haxe.macro.Expr.Position, assignPos:haxe.macro.Expr.Position):Bool {
			if (declPos == null || assignPos == null)
				return false;
			var d = haxe.macro.Context.getPosInfos(declPos);
			var a = haxe.macro.Context.getPosInfos(assignPos);
			return d.file == a.file && d.min >= a.min && d.max <= a.max;
		}

		function buildForOp(op:Binop, syntheticLhs:TypedExpr, rhs:TypedExpr, aliasBaseId:Int, aliasIdxId:Null<Int>):Null<ElixirASTDef> {
			var assign = detectLocalArrayIndexAssign(syntheticLhs, context);
			if (assign == null) {
				if (diagnoseUnsupportedArrayIndexAssign(syntheticLhs, context))
					return ENil;
				return null;
			}
			return switch (op) {
				case OpAssign:
					buildLocalArrayIndexAssign(assign, rhs, context, aliasBaseId, aliasIdxId);
				case OpAssignOp(innerOp):
					buildLocalArrayIndexAssignOp(assign, innerOp, syntheticLhs, rhs, context, aliasBaseId, aliasIdxId);
				default:
					null;
			};
		}

		return switch (unwrapStaticTarget(el[startIndex]).expr) {
			case TVar(baseVar, baseInit) if (baseInit != null):
				// 2-statement form: var base = target; base[idx] (=|<op>=) rhs;
				switch (unwrapStaticTarget(el[startIndex + 1]).expr) {
					case TBinop(op = (OpAssign | OpAssignOp(_)), lhs, rhs) if (isSyntheticSubSpan(el[startIndex].pos, el[startIndex + 1].pos)):
						switch (unwrapStaticTarget(lhs).expr) {
							case TArray(arrBase, idxExpr):
								switch (unwrapStaticTarget(arrBase).expr) {
									case TLocal(b)
										if (b.id == baseVar.id
											&& !usesVarId(idxExpr, baseVar.id)
											&& !reflaxe.elixir.helpers.MutabilityDetector.isVariableMutated(baseVar.id, rhs)
											&& !remainingUseVarId(startIndex + 2, baseVar.id)):
										var syntheticLhs:TypedExpr = {expr: TArray(baseInit, idxExpr), pos: lhs.pos, t: lhs.t};
										var built = buildForOp(op, syntheticLhs, rhs, baseVar.id, null);
										if (built != null) return {consumed: 2, def: built};
									default:
								}
							default:
						}
					// 3-statement form: var base = target; var index = idxInit; base[index] (=|<op>=) rhs;
					case TVar(idxVar, idxInit)
						if (idxInit != null
							&& startIndex + 2 < el.length
							&& !usesVarId(idxInit, baseVar.id)
							&& isSyntheticSubSpan(el[startIndex].pos, el[startIndex + 2].pos)
							&& isSyntheticSubSpan(el[startIndex + 1].pos, el[startIndex + 2].pos)):
						switch (unwrapStaticTarget(el[startIndex + 2]).expr) {
							case TBinop(op = (OpAssign | OpAssignOp(_)), lhs, rhs):
								switch (unwrapStaticTarget(lhs).expr) {
									case TArray(arrBase, arrIdx):
										switch ([unwrapStaticTarget(arrBase).expr, unwrapStaticTarget(arrIdx).expr]) {
											case [TLocal(b), TLocal(iv)]
												if (b.id == baseVar.id
													&& iv.id == idxVar.id
													&& !reflaxe.elixir.helpers.MutabilityDetector.isVariableMutated(baseVar.id, rhs)
													&& !reflaxe.elixir.helpers.MutabilityDetector.isVariableMutated(idxVar.id, rhs)
													&& !remainingUseVarId(startIndex + 3, baseVar.id)
													&& !remainingUseVarId(startIndex + 3, idxVar.id)):
												var syntheticLhs:TypedExpr = {expr: TArray(baseInit, idxInit), pos: lhs.pos, t: lhs.t};
												var built = buildForOp(op, syntheticLhs, rhs, baseVar.id, idxVar.id);
												if (built != null) return {consumed: 3, def: built};
											default:
										}
									default:
								}
							default:
						}
					default:
				}
				null;
			default:
				null;
		};
	}

	static function attachVarIdMetadata(matchNode:ElixirAST, lhs:TypedExpr, localField:Null<LocalFieldAssign>):Void {
		if (matchNode == null)
			return;
		if (matchNode.metadata == null)
			matchNode.metadata = {};

		switch (lhs.expr) {
			case TLocal(v):
				matchNode.metadata.varId = v.id;
			case TField(baseExpr, _):
				if (localField != null) {
					matchNode.metadata.varId = localField.baseVarId;
				} else {
					switch (baseExpr.expr) {
						case TLocal(v2):
							matchNode.metadata.varId = v2.id;
						default:
					}
				}
			default:
		}
	}
}
#end
