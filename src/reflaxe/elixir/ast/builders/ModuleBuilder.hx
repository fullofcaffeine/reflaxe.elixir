package reflaxe.elixir.ast.builders;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Context;
import haxe.macro.Expr;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.macros.ModuleFieldMetadataRegistry;
import reflaxe.helpers.NameMetaHelper;

/**
 * Bootstrap strategy for module loading
 */
enum BootstrapStrategy {
	None; // No bootstrap needed
	InlineDeterministic; // Inline require statements
	External; // External bootstrap file
}

/**
 * ModuleBuilder: Builds Elixir module structures
 *
 * WHY: Module generation is complex with many concerns: naming, imports,
 * attributes, functions, and bootstrap strategies. This builder centralizes
 * that logic.
 *
 * WHAT: Handles all aspects of Elixir module generation including defmodule
 * structure, use statements, imports, and bootstrap code generation.
 *
 * HOW: Provides a builder API for constructing modules piece by piece,
 * then generates the appropriate AST structure.
 *
 * ARCHITECTURE BENEFITS:
 * - Single responsibility for module generation
 * - Consistent module structure across all types
 * - Bootstrap strategy abstraction
 *
 * NOTE: This is a CONSERVATIVE stub implementation for Phase 2 integration.
 * Returns minimal, safe module structures. Full implementation in Phase 3.
 */
class ModuleBuilder {
	private static var bootstrapStrategy:BootstrapStrategy = None;

	/**
	 * Get the current bootstrap strategy
	 */
	public static function getBootstrapStrategy():BootstrapStrategy {
		return bootstrapStrategy;
	}

	/**
	 * Set the bootstrap strategy
	 */
	public static function setBootstrapStrategy(strategy:BootstrapStrategy):Void {
		bootstrapStrategy = strategy;
	}

	/**
	 * Extract module name from a ClassType
	 *
	 * @param classType The class to extract name from
	 * @return The module name
	 */
	public static function extractModuleName(classType:ClassType):String {
		var nativeMeta = collectClassAndModuleMetadata(classType, ":native", "native");

		// Check for @:native annotation first
		if (nativeMeta.length > 0 && nativeMeta[0].params != null && nativeMeta[0].params.length > 0) {
			switch (nativeMeta[0].params[0].expr) {
				case EConst(CString(s, _)):
					// Prefer idiomatic module aliases (String) over fully-qualified internal names (Elixir.String).
					return StringTools.startsWith(s, "Elixir.") ? s.substr("Elixir.".length) : s;
				default:
			}
		}

		// Migration-only output has a stricter Ecto namespace than ordinary
		// project-module qualification. Resolve it before the general PhoenixHx
		// target so `CreateUsers` remains `App.Repo.Migrations.CreateUsers`.
		if (Context.defined("ecto_migrations_exs") && classType.meta.has(":migration")) {
			var migrationAppName = reflaxe.elixir.PhoenixMapper.getAppModuleName();
			return migrationAppName + ".Repo.Migrations." + classType.name;
		}

		var derivedPhoenixTarget = reflaxe.elixir.PhoenixTargetNames.classTargetAlias(classType);
		if (derivedPhoenixTarget != null)
			return derivedPhoenixTarget;

		var appName = reflaxe.elixir.PhoenixMapper.getAppModuleName();
		var webName = reflaxe.elixir.PhoenixMapper.getAppWebModuleName();
		if (hasClassOrModuleMetadata(classType, ":router", "router") && appName != null && appName != "") {
			return webName + ".Router";
		}
		if (hasClassOrModuleMetadata(classType, ":endpoint", "endpoint") && appName != null && appName != "") {
			return webName + ".Endpoint";
		}
		if ((hasClassOrModuleMetadata(classType, ":phoenixWebModule", "phoenixWebModule")
			|| hasClassOrModuleMetadata(classType, ":phoenixWeb", "phoenixWeb"))
			&& appName != null
			&& appName != "") {
			return webName;
		}

		// For @:application classes without @:native, append ".Application" to module name
		// This follows Phoenix/OTP convention where applications are named AppName.Application
		if (hasClassOrModuleMetadata(classType, ":application", "application") && nativeMeta.length == 0) {
			if (appName != null && appName != "")
				return appName + ".Application";
			return classType.name + ".Application";
		}

		// Default to class name
		return classType.name;
	}

	/**
	 * Builds the module target for a typed static call and preserves an exact native ABI.
	 *
	 * WHAT
	 * - Creates the `EVar` module target used by `ERemoteCall` and records the resolved
	 *   native module, extern status, and method name when the class declares `@:native`.
	 *
	 * WHY
	 * - A late Web-module qualification pass cannot distinguish a bare application module
	 *   from an external module by printed name alone. The typed declaration can, but the
	 *   original `TypedExpr` is not guaranteed to survive every intervening AST rewrite.
	 *
	 * HOW
	 * - Resolve the target through the same module-name path used for emission, then attach
	 *   semantic metadata directly to that target. Generic late passes preserve and consume
	 *   the marker instead of guessing from names. For example, `@:native("LiveReact")`
	 *   remains `LiveReact.react/1` inside `AppWeb.*`, never `App.LiveReact.react/1`.
	 */
	public static function buildStaticCallTarget(classType:ClassType, field:ClassField, moduleName:String, methodName:String):ElixirAST {
		var metadata:ElixirMetadata = {};
		if (resolveExactNativeStaticModule(classType, field) != null) {
			metadata.nativeModule = moduleName;
			metadata.isStaticExternMethod = classType.isExtern;
			metadata.methodName = methodName;
		}
		return {
			def: EVar(moduleName),
			metadata: metadata,
			pos: classType.pos
		};
	}

	/**
	 * Resolve the exact target module declared for a typed static call.
	 *
	 * A full field mapping such as `@:native("Task.Supervisor.start_link")` owns
	 * its module prefix. Otherwise a class/module-level `@:native` declaration
	 * owns the module returned by `extractModuleName`. A field-only function rename
	 * does not make an otherwise application-local module external.
	 */
	public static function resolveExactNativeStaticModule(classType:ClassType, field:ClassField):Null<String> {
		var fieldNative = extractNativeName(field.meta.extract(":native"));
		if (fieldNative == null)
			fieldNative = extractNativeName(field.meta.extract("native"));
		if (fieldNative != null) {
			var lastDot = fieldNative.lastIndexOf(".");
			if (lastDot > 0)
				return fieldNative.substr(0, lastDot);
		}

		var classNative = extractNativeName(collectClassAndModuleMetadata(classType, ":native", "native"));
		return classNative != null ? extractModuleName(classType) : null;
	}

	/**
	 * Recover an exact native static-call module from typed source before wrapper
	 * lowering (notably `return`) can discard nested AST metadata.
	 */
	public static function resolveExactNativeStaticCall(expr:TypedExpr):Null<String> {
		if (expr == null)
			return null;
		return switch (expr.expr) {
			case TReturn(inner) if (inner != null): resolveExactNativeStaticCall(inner);
			case TParenthesis(inner) | TMeta(_, inner): resolveExactNativeStaticCall(inner);
			case TBlock(expressions) if (expressions != null && expressions.length == 1): resolveExactNativeStaticCall(expressions[0]);
			case TCall({expr: TField(_, FStatic(classRef, fieldRef))}, _):
				resolveExactNativeStaticModule(classRef.get(), fieldRef.get());
			default: null;
		};
	}

	static function extractNativeName(entries:Array<MetadataEntry>):Null<String> {
		if (entries == null)
			return null;
		for (entry in entries) {
			if (entry.params == null || entry.params.length == 0)
				continue;
			switch (entry.params[0].expr) {
				case EConst(CString(name, _)):
					return StringTools.startsWith(name, "Elixir.") ? name.substr("Elixir.".length) : name;
				default:
			}
		}
		return null;
	}

	static function collectClassAndModuleMetadata(classType:ClassType, primaryName:String, alternateName:String):Array<MetadataEntry> {
		var entries:Array<MetadataEntry> = [];

		var classPrimary = classType.meta.extract(primaryName);
		if (classPrimary != null && classPrimary.length > 0)
			entries = entries.concat(classPrimary);

		var classAlternate = classType.meta.extract(alternateName);
		if (classAlternate != null && classAlternate.length > 0)
			entries = entries.concat(classAlternate);

		switch (classType.kind) {
			case KModuleFields(_):
				for (staticField in classType.statics.get()) {
					var staticPrimary = staticField.meta.extract(primaryName);
					if (staticPrimary != null && staticPrimary.length > 0)
						entries = entries.concat(staticPrimary);

					var staticAlternate = staticField.meta.extract(alternateName);
					if (staticAlternate != null && staticAlternate.length > 0)
						entries = entries.concat(staticAlternate);
				}
			default:
		}

		var moduleFieldMetadata = ModuleFieldMetadataRegistry.extractMetadata(classType, primaryName, alternateName);
		if (moduleFieldMetadata != null && moduleFieldMetadata.length > 0)
			entries = entries.concat(moduleFieldMetadata);

		return entries;
	}

	static inline function hasClassOrModuleMetadata(classType:ClassType, primaryName:String, alternateName:String):Bool {
		return collectClassAndModuleMetadata(classType, primaryName, alternateName).length > 0;
	}

	/**
	 * Build a class module AST with support for exception classes
	 *
	 * @param classType The class type to compile
	 * @param fields Module fields (functions, properties, etc.)
	 * @param metadata Optional metadata containing inheritance info
	 * @return Module AST with appropriate structure (regular module or exception)
	 * 
	 * @example Building a regular class:
	 * ```haxe
	 * var moduleAST = ModuleBuilder.buildClassModule(classType, fields, null);
	 * ```
	 * 
	 * @example Building an exception class:
	 * ```haxe
	 * var metadata = { isException: true, parentModule: "Exception" };
	 * var moduleAST = ModuleBuilder.buildClassModule(classType, fields, metadata);
	 * ```
	 */
	public static function buildClassModule(classType:ClassType, fields:Array<ElixirAST>, ?metadata:ElixirMetadata):ElixirAST {
		#if debug_compilation_hang
		var moduleStartTime = haxe.Timer.stamp() * 1000;
		#end

		var moduleName = extractModuleName(classType);
		// Register only the identity emitted below. An app-prefixed spelling is
		// not another module: recording it makes later qualification redirect
		// valid root calls (for example Shared_Fields_.value()) to absent modules.
		// Application-owned classes already receive their prefix in extractModuleName.
		reflaxe.elixir.ElixirCompiler.registerClassModule(classType, moduleName);
		var attributes:Array<EAttribute> = [];

		// Use provided metadata or create empty object
		var moduleMetadata = metadata != null ? metadata : {};

		// Check if this is an exception class
		if (moduleMetadata.isException == true) {
			#if debug_inheritance
			#end

			// The normalizer must distinguish Haxe exception subclasses from native
			// exceptions. Emit the existing typed classification, not a field-shape
			// heuristic or a general reflection registry. This name is runtime-owned.
			for (field in fields) {
				switch (field.def) {
					case EDef("__reflaxe_haxe_exception__", _, _, _) | EDefp("__reflaxe_haxe_exception__", _, _, _):
						Context.error("__reflaxe_haxe_exception__ is reserved for exception runtime identity", classType.pos);
					default:
				}
			}
			fields.unshift(makeAST(EDef("__reflaxe_haxe_exception__", [], null, makeAST(EBoolean(true)))));
			// Emit structural `defexception [...]` at module construction time instead of
			// injecting it inside ElixirASTPrinter.
			fields.unshift(buildDefexceptionNode(moduleMetadata, true));
		}

		// `@:elixirStruct` is an explicit native-value ABI declaration. Unlike an
		// ordinary Haxe class, its target representation is a real `%Module{}` that
		// handwritten Elixir may pattern-match and validate with `is_struct/2`.
		// Extern uses remain declarations only; this builder runs for generated
		// class modules.
		if (moduleMetadata.isElixirStruct == true && moduleMetadata.isException != true) {
			var structFields:Array<String> = [];
			for (field in classType.fields.get()) {
				switch (field.kind) {
					case FVar(_, _):
						var targetName = NameMetaHelper.getNameOrNative(field);
						structFields.push(NameMetaHelper.hasMeta(field, ":native") ? targetName : reflaxe.elixir.ast.NameUtils.toSnakeCase(targetName));
					default:
				}
			}
			structFields.sort(function(left, right) return left < right ? -1 : (left > right ? 1 : 0));
			fields.unshift(makeAST(ECall(null, "defstruct", [makeAST(EList([for (field in structFields) makeAST(EAtom(field))]))])));
		}

		var result = {
			def: EModule(moduleName, attributes, fields),
			metadata: moduleMetadata,
			pos: classType.pos
		};

		#if debug_compilation_hang
		var elapsed = (haxe.Timer.stamp() * 1000) - moduleStartTime;
		#end

		return result;
	}

	/**
	 * Build a structural `defexception [...]` AST declaration for an exception module.
	 *
	 * Preserves stable ordering: `:message` first, then core exception fields when
	 * `includeCoreFields` is true (`:previous`, `:native`, `:stack`), then any
	 * additional `metadata.instanceFields`.
	 */
	public static function buildDefexceptionNode(metadata:Null<ElixirMetadata>, includeCoreFields:Bool = true):ElixirAST {
		var exceptionFields:Array<String> = includeCoreFields ? ["message", "previous", "native", "stack"] : ["message"];
		if (metadata != null && metadata.instanceFields != null) {
			for (f in metadata.instanceFields) {
				if (f == null || f.length == 0)
					continue;
				if (exceptionFields.indexOf(f) != -1)
					continue;
				exceptionFields.push(f);
			}
		}
		return makeAST(ECall(null, "defexception", [makeAST(EList([for (f in exceptionFields) makeAST(EAtom(f))]))]));
	}

	/**
	 * Helper function to create AST nodes
	 * 
	 * @param def The AST definition
	 * @return ElixirAST node with empty metadata
	 */
	static inline function makeAST(def:ElixirASTDef):ElixirAST {
		return {
			def: def,
			metadata: {},
			pos: null
		};
	}
}
#end
