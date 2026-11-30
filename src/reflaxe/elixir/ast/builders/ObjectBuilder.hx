package reflaxe.elixir.ast.builders;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Expr;
import haxe.macro.Context;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.ElixirAST.EBinaryOp;
import reflaxe.elixir.CompilationContext;
import reflaxe.elixir.ast.analyzers.VariableAnalyzer;
import reflaxe.elixir.ast.NameUtils;

/**
 * ObjectBuilder: Handles object declaration compilation
 * 
 * WHY: Centralizes complex object pattern detection from ElixirASTBuilder
 * - Extracts ~250 lines of object-to-map transformation logic
 * - Handles tuple patterns, supervisor options, child specs
 * - Manages null coalescing in field values
 * - Detects and transforms special OTP patterns
 * 
 * WHAT: Transforms Haxe TObjectDecl to appropriate Elixir structures
 * - Anonymous objects with contiguous _0... or _1... fields → Tuples
 * - Supervisor option objects → Keyword lists
 * - Child spec objects → Maps with special handling
 * - Regular objects → Maps with snake_case keys
 * - Null coalescing patterns in field values
 * 
 * HOW: Pattern detection and targeted transformation
 * - Detect tuple patterns by field naming (_1, _2, etc.)
 * - Identify supervisor options by characteristic fields
 * - Recognize child specs by id/start fields
 * - Transform field names from camelCase to snake_case
 * - Handle null coalescing in field expressions
 * 
 * ARCHITECTURE BENEFITS:
 * - Single Responsibility: Focused on object transformations
 * - Open/Closed: Easy to add new object patterns
 * - Testability: Object patterns testable independently
 * - Maintainability: ~250 lines extracted to focused module
 * - Performance: Pattern detection optimized in one place
 * 
 * EDGE CASES:
 * - Empty objects → Empty maps
 * - Tuple-like objects → Proper tuple ordering
 * - Nested objects → Recursive transformation
 * - Variable renaming → Uses tempVarRenameMap
 * - Null coalescing → Inline if expressions
 */
@:nullSafety(Off)
class ObjectBuilder {
	/**
	 * Build object declaration with pattern detection
	 * 
	 * WHY: Objects in Haxe map to different Elixir structures based on usage
	 * WHAT: Detects patterns and generates appropriate Elixir structure
	 * HOW: Multi-phase pattern detection with priority ordering
	 * 
	 * @param fields Object field declarations
	 * @param context Compilation context
	 * @return ElixirASTDef for the object or transformed structure
	 */
	public static function build(fields:Array<{name:String, expr:TypedExpr}>, context:CompilationContext):Null<ElixirASTDef> {
		#if debug_ast_builder
		for (field in fields) {}
		#end

		// ====================================================================
		// PATTERN 1: Tuple Pattern (Anonymous structure with _1, _2, etc.)
		// ====================================================================
		if (AnonymousTupleShape.isTupleFieldNames([for (field in fields) field.name])) {
			#if debug_ast_builder
			#end
			return buildTuple(fields, context);
		}

		// ====================================================================
		// PATTERN 2: Supervisor Options (strategy, max_restarts, max_seconds)
		// ====================================================================
		if (isSupervisorOptions(fields)) {
			#if debug_ast_builder
			#end
			return buildSupervisorOptions(fields, context);
		}

		// ====================================================================
		// PATTERN 3: Child Spec (id, start, type, etc.)
		// ====================================================================
		if (isChildSpec(fields)) {
			#if debug_ast_builder
			#end
			return buildChildSpec(fields, context);
		}

		// ====================================================================
		// DEFAULT: Regular Object → Map
		// ====================================================================
		#if debug_ast_builder
		#end
		return buildRegularMap(fields, context);
	}

	/**
	 * Build tuple from ordered fields
	 * 
	 * WHY: Tuples need elements in correct numerical order
	 * WHAT: Sorts fields by index and builds tuple
	 * HOW: Parse indices from field names and sort
	 */
	static function buildTuple(fields:Array<{name:String, expr:TypedExpr}>, context:CompilationContext):ElixirASTDef {
		// Sort fields by index to ensure correct order
		var sortedFields = fields.copy();
		sortedFields.sort(function(a, b) {
			var aIndex = AnonymousTupleShape.fieldOrdinal(a.name);
			var bIndex = AnonymousTupleShape.fieldOrdinal(b.name);
			return aIndex - bIndex;
		});

		// Build tuple elements in order
		var tupleElements = [];
		for (field in sortedFields) {
			// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
			// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
			tupleElements.push(reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(field.expr, context));
		}

		return ETuple(tupleElements);
	}

	/**
	 * Check if fields represent supervisor options
	 * 
	 * WHY: Supervisor options need keyword list format for OTP
	 * WHAT: Detects characteristic supervisor option fields
	 * HOW: Check for strategy and restart fields
	 */
	static function isSupervisorOptions(fields:Array<{name:String, expr:TypedExpr}>):Bool {
		var hasStrategy = false;
		var hasMaxRestarts = false;
		var hasMaxSeconds = false;

		for (field in fields) {
			switch (field.name) {
				case "strategy":
					hasStrategy = true;
				case "max_restarts":
					hasMaxRestarts = true;
				case "max_seconds":
					hasMaxSeconds = true;
				case _:
			}
		}

		return hasStrategy && (hasMaxRestarts || hasMaxSeconds);
	}

	/**
	 * Build supervisor options as keyword list
	 * 
	 * WHY: OTP supervisors expect keyword list format
	 * WHAT: Transforms object fields to keyword pairs
	 * HOW: Convert field names to snake_case atoms
	 */
	static function buildSupervisorOptions(fields:Array<{name:String, expr:TypedExpr}>, context:CompilationContext):ElixirASTDef {
		var keywordPairs:Array<EKeywordPair> = [];

		for (field in fields) {
			// Convert field names to snake_case for idiomatic Elixir atoms
			var atomName = NameUtils.toSnakeCase(field.name);
			// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
			var fieldValue = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(field.expr, context);
			// Normalize strategy to bare atom when accidentally wrapped as one-element tuple
			if (atomName == "strategy") {
				switch (fieldValue.def) {
					case ETuple(items) if (items != null && items.length == 1):
						switch (items[0].def) {
							case EAtom(a):
								fieldValue = makeAST(EAtom(a));
							default:
						}
					default:
				}
			}
			keywordPairs.push({key: atomName, value: fieldValue});
		}

		return EKeywordList(keywordPairs);
	}

	/**
	 * Check if fields represent a child spec
	 * 
	 * WHY: Child specs have specific structure for OTP
	 * WHAT: Detects id and start fields
	 * HOW: Check for required child spec fields
	 */
	static function isChildSpec(fields:Array<{name:String, expr:TypedExpr}>):Bool {
		var hasId = false;
		var hasStart = false;

		for (field in fields) {
			switch (field.name) {
				case "id":
					hasId = true;
				case "start":
					hasStart = true;
				case _:
			}
		}

		return hasId && hasStart;
	}

	/**
	 * Build child spec with special handling
	 * 
	 * WHY: Child specs need specific format for OTP
	 * WHAT: Transforms object to map with special start field handling
	 * HOW: Convert module/func/args to tuple format
	 */
	static function buildChildSpec(fields:Array<{name:String, expr:TypedExpr}>, context:CompilationContext):ElixirASTDef {
		var pairs = [];

		for (field in fields) {
			// Convert camelCase field names to snake_case for Elixir atoms
			var atomName = NameUtils.toSnakeCase(field.name);
			var key = makeAST(EAtom(atomName));

			// Special handling for the start field in child specs
			var fieldValue = if (field.name == "start") {
				handleChildSpecStartField(field.expr, context);
			} else if (field.name == "type" || field.name == "restart" || field.name == "shutdown") {
				// These fields should be atoms when they're strings
				handleAtomField(field.expr, context);
			} else {
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(field.expr, context);
			};

			pairs.push({key: key, value: fieldValue});
		}

		return EMap(pairs);
	}

	/**
	 * Handle start field in child spec
	 * 
	 * WHY: Start field needs {Module, :func, args} tuple format
	 * WHAT: Transforms object to tuple if it has module/func/args
	 * HOW: Extract fields and build tuple
	 */
	static function handleChildSpecStartField(expr:TypedExpr, context:CompilationContext):ElixirAST {
		switch (expr.expr) {
			case TObjectDecl(startFields):
				var moduleField = null;
				var funcField = null;
				var argsField = null;

				for (sf in startFields) {
					switch (sf.name) {
						case "module": moduleField = sf;
						case "func": funcField = sf;
						case "args": argsField = sf;
						case _:
					}
				}

				if (moduleField != null && funcField != null && argsField != null) {
					// Convert to tuple format {Module, :func, args}
					var moduleAst = switch (moduleField.expr.expr) {
						case TConst(TString(s)):
							// Convert string module name to atom
							makeAST(EVar(s));
						case _:
							// CRITICAL FIX: Preserve context
							reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(moduleField.expr, context);
					};

					var funcAst = switch (funcField.expr.expr) {
						case TConst(TString(s)):
							// Convert string function name to atom
							makeAST(EAtom(s));
						case _:
							// CRITICAL FIX: Preserve context
							reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(funcField.expr, context);
					};

					// CRITICAL FIX: Preserve context
					var argsAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(argsField.expr, context);

					// Create tuple {Module, :func, args}
					return makeAST(ETuple([moduleAst, funcAst, argsAst]));
				} else {
					// Not the expected format, compile normally
					// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
					// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
					return reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(expr, context);
				}

			case _:
				// Not an object, compile normally
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				return reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(expr, context);
		}
	}

	/**
	 * Handle fields that should be atoms
	 * 
	 * WHY: Certain OTP fields expect atoms not strings
	 * WHAT: Convert string constants to atoms
	 * HOW: Check for TConst(TString) and generate EAtom
	 */
	static function handleAtomField(expr:TypedExpr, context:CompilationContext):ElixirAST {
		switch (expr.expr) {
			case TConst(TString(s)):
				return makeAST(EAtom(s));
			case _:
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				return reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(expr, context);
		}
	}

	/**
	 * Build regular object as map
	 * 
	 * WHY: Most objects map to Elixir maps
	 * WHAT: Transform object fields to map pairs
	 * HOW: Convert field names to snake_case atoms, handle null coalescing
	 */
	static function buildRegularMap(fields:Array<{name:String, expr:TypedExpr}>, context:CompilationContext):ElixirASTDef {
		var pairs = [];
		var isPosInfos = hasField(fields, "fileName") && hasField(fields, "lineNumber") && hasField(fields, "className") && hasField(fields, "methodName");

		for (field in fields) {
			// Convert camelCase field names to snake_case for Elixir atoms
			var atomName = NameUtils.toSnakeCase(field.name);
			var key = makeAST(EAtom(atomName));

			// Handle field value with null coalescing detection
			var fieldValue = handleFieldValue(field, context, isPosInfos);

			pairs.push({key: key, value: fieldValue});
		}

		return EMap(pairs);
	}

	static function hasField(fields:Array<{name:String, expr:TypedExpr}>, name:String):Bool {
		for (field in fields) {
			if (field.name == name)
				return true;
		}
		return false;
	}

	/**
	 * Handle field value with null coalescing detection
	 * 
	 * WHY: Haxe's ?? operator becomes a TBlock with specific pattern
	 * WHAT: Detect and transform null coalescing to inline if
	 * HOW: Pattern match on TBlock structure
	 */
	static function handleFieldValue(field:{name:String, expr:TypedExpr}, context:CompilationContext, isPosInfos:Bool):ElixirAST {
		if (BlockBuilder.isNativeMapConstructorExpression(field.expr)) {
			return makeAST(EMap([]));
		}

		if (isPosInfos && field.name == "fileName") {
			switch (field.expr.expr) {
				case TConst(TString(path)):
					var normalizedPath = normalizePackagedTargetStdPosition(path);
					if (normalizedPath != path)
						return makeAST(EString(normalizedPath));
				default:
			}
		}

		switch (field.expr.expr) {
			// Detect null coalescing pattern
			case TBlock([
				{expr: TVar(tmpVar, init)},
				{expr: TBinop(OpNullCoal, {expr: TLocal(v)}, defaultExpr)}
			]) if (v.id == tmpVar.id && init != null):
				// Transform null coalescing pattern to idiomatic Elixir
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				var initAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(init, context);
				var defaultAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(defaultExpr, context);
				var tmpVarName = VariableAnalyzer.toElixirVarName(tmpVar.name.charAt(0) == "_" ? tmpVar.name.substr(1) : tmpVar.name);

				var ifExpr = makeAST(EIf(makeAST(EBinary(EBinaryOp.NotEqual, makeAST(EMatch(PVar(tmpVarName), initAst)), makeAST(ENil))),
					makeAST(EVar(tmpVarName)), defaultAst));

				// Mark for inline rendering to maintain compact syntax
				if (ifExpr.metadata == null)
					ifExpr.metadata = {};
				ifExpr.metadata.keepInlineInAssignment = true;
				return ifExpr;

			case TLocal(v):
				// Check ClauseContext first (matching ElixirASTBuilder TLocal Priority 0),
				// then tempVarRenameMap for renamed variables.
				var idKey = Std.string(v.id);
				var clauseCtx = context.getCurrentClauseContext();
				var clauseName = clauseCtx != null ? clauseCtx.lookupVariable(v.id) : null;
				if (clauseName != null && clauseName.length > 0 && clauseName != "_") {
					return makeAST(EVar(clauseName));
				}

				#if debug_ast_builder
				if (context.tempVarRenameMap != null) {}
				#end

				// Check tempVarRenameMap for renamed variables
				if (context.tempVarRenameMap.exists(idKey)) {
					var mappedName = context.tempVarRenameMap.get(idKey);
					#if debug_ast_builder
					#end
					#if debug_variable_renaming
					#end
					return makeAST(EVar(mappedName));
				} else {
					#if debug_ast_builder
					#end
					// No mapping, compile normally
					// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
					// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
					return reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(field.expr, context);
				}

			case _:
				// Standard field value compilation
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				return reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(field.expr, context);
		}
	}

	/**
	 * Convert a packaged target-stdlib position to its source-layout name.
	 *
	 * Reflaxe packages `std/elixir/_std/Foo.hx` as `src/Foo.cross.hx`.
	 * Haxe can put that installed absolute path in an implicit `PosInfos` value.
	 * Restore the authored path so generated output is portable and matches a
	 * source-checkout build. Paths outside this compiler package stay unchanged.
	 */
	static function normalizePackagedTargetStdPosition(path:String):String {
		if (path == null || !StringTools.endsWith(path, ".cross.hx"))
			return path;

		var packageMarker = "/reflaxe,elixir/";
		var normalizedPath = path.split("\\").join("/");
		if (normalizedPath.lastIndexOf(packageMarker) == -1) {
			var logicalPath = path.substr(0, path.length - ".cross.hx".length) + ".hx";
			var resolvedPath = try {
				Context.resolvePath(logicalPath);
			} catch (_:Dynamic) {
				return path;
			}
			normalizedPath = resolvedPath.split("\\").join("/");
		}

		var packageOffset = normalizedPath.lastIndexOf(packageMarker);
		if (packageOffset == -1)
			return path;

		var sourceMarker = "/src/";
		var sourceOffset = normalizedPath.indexOf(sourceMarker, packageOffset + packageMarker.length);
		if (sourceOffset == -1)
			return path;

		var relativePath = normalizedPath.substr(sourceOffset + sourceMarker.length);
		return "elixir/_std/" + relativePath.substr(0, relativePath.length - ".cross.hx".length) + ".hx";
	}
}
#end
