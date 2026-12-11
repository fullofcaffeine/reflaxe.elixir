package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import haxe.macro.Context;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.StdModuleWhitelist;

/**
	* ProjectLocalModuleQualificationTransforms
	*
	* WHAT
	* - Qualify call-site references to project-local, single-segment CamelCase
	*   modules to <App>.<Name> across the codebase.
	*
	* WHY
	* - Some generated modules are emitted at the project root (e.g., UserChangeset),
	*   while call-sites are expected to reference them with an app-qualified module
	*   name in tests (e.g., MyApp.UserChangeset). This keeps output consistent and
	*   idiomatic without adding aliases.
	*
	* HOW
	* - Collect all module names defined in the current AST (EModule/EDefmodule) that
	*   are single-segment CamelCase and not whitelisted std/framework roots.
	* - Exclude modules already prefixed by <App> (e.g., <App>Web) to avoid double-qualification.
	* - Exclude the module that the AST itself defines. It is emitted under its own name,
	*   so a call to itself must keep that name. Example: a module-level `final` read
	*   inside `defmodule Tags_Fields_` stays `Tags_Fields_.keep_private_tags()`.
	*   Regression fixture: `regression/module_level_final_with_app_name`.
	* - Transform ERemoteCall/ECall targets using the collected names to <App>.<Name>.
	* - Shape-based: no app-specific heuristics beyond the configured app prefix.

	*
	* EXAMPLES
	* - Covered by snapshot tests under `test/snapshot/**`.
 */
class ProjectLocalModuleQualificationTransforms {
	/**
	 * Return the application-qualified module name.
	 * Presence is a Phoenix special-case that lives under <App>Web.Presence.
	 */
	static inline function qualifyAppLocalModule(moduleName:String, appPrefix:String):String {
		return (moduleName == "Presence") ? (appPrefix + "Web.Presence") : (appPrefix + "." + moduleName);
	}

	static inline function isSingleSegmentModule(name:String):Bool {
		return name != null && name.indexOf(".") == -1 && name.length > 0;
	}

	static inline function isUpperCamel(name:String):Bool {
		var c = name.charAt(0);
		return c.toUpperCase() == c && c.toLowerCase() != c;
	}

	public static function transformPass(ast:ElixirAST):ElixirAST {
		var ownName:Null<String> = switch (ast.def) {
			case EModule(name, _, _) | EDefmodule(name, _): name;
			default: null;
		};

		var app:Null<String> = null;
		// Only qualify when the app namespace is explicitly configured or derivable
		// from an enclosing `<App>Web.*` module name.
		#if macro
		if (Context.defined("app_name")) {
			try
				app = reflaxe.elixir.PhoenixMapper.getAppModuleName()
			catch (e) {}
			if (app == null || app.length == 0) {
				try
					app = Context.definedValue("app_name")
				catch (e) {}
			}
		}
		#end
		if ((app == null || app.length == 0) && ownName != null) {
			var webIdx = ownName.indexOf("Web");
			if (webIdx > 0)
				app = ownName.substring(0, webIdx);
		}
		if (app == null || app.length == 0)
			return ast;

		var webPrefix:Null<String> = null;
		var nonWebAppPrefix:Null<String> = null;
		if (ownName != null) {
			var webIdx = ownName.indexOf("Web");
			if (webIdx > 0) {
				webPrefix = ownName.substring(0, webIdx);
			} else {
				var dotIdx = ownName.indexOf(".");
				if (dotIdx > 0 && ownName.substring(0, dotIdx) == app) {
					nonWebAppPrefix = app;
				}
			}
		}
		var knownModuleAppPrefix:Null<String> = webPrefix != null ? webPrefix : nonWebAppPrefix;

		// Collect single-segment, project-local modules that are *not* already app-prefixed.
		// Example: `UserChangeset` → qualify to `MyApp.UserChangeset`, but keep `MyAppWeb` intact.
		var localRoots = new Map<String, Bool>();
		function collect(n:ElixirAST):Void {
			if (n == null || n.def == null)
				return;
			switch (n.def) {
				case EModule(name, _, body):
					if (isSingleSegmentModule(name)
						&& isUpperCamel(name)
						&& !StdModuleWhitelist.isWhitelistedRoot(name)
						&& !StringTools.startsWith(name, app)) {
						localRoots.set(name, true);
					}
					for (b in body)
						collect(b);
				case EDefmodule(name, doBlock):
					if (isSingleSegmentModule(name)
						&& isUpperCamel(name)
						&& !StdModuleWhitelist.isWhitelistedRoot(name)
						&& !StringTools.startsWith(name, app)) {
						localRoots.set(name, true);
					}
					collect(doBlock);
				default:
					switch (n.def) {
						case EBlock(es): for (e in es)
								collect(e);
						case ECase(e, cs):
							collect(e);
							for (c in cs) {
								if (c.guard != null)
									collect(c.guard);
								collect(c.body);
							}
						case EIf(c, t, e):
							collect(c);
							collect(t);
							if (e != null) collect(e);
						case EFn(cs): for (cl in cs)
								collect(cl.body);
						case ECall(t, _, as):
							if (t != null)
								collect(t);
							if (as != null) for (a in as)
								collect(a);
						case ERemoteCall(m, _, as):
							collect(m);
							if (as != null) for (a in as)
								collect(a);
						default:
					}
			}
		}
		collect(ast);

		// The module that this AST defines keeps the name it is defined with. A call
		// from inside `defmodule Tags_Fields_` to `Tags_Fields_.keep_private_tags()`
		// must not become `<App>.Tags_Fields_...`: no module has that name.
		if (ownName != null) {
			localRoots.remove(ownName);
		}

		inline function clearStaleNativeModule(meta:Null<ElixirMetadata>, oldName:String):Null<ElixirMetadata> {
			if (meta == null || meta.nativeModule != oldName)
				return meta;
			var copy = Reflect.copy(meta);
			copy.nativeModule = null;
			return copy;
		}

		inline function shouldQualifyKnownModule(moduleName:String):Null<String> {
			if (localRoots.exists(moduleName))
				return qualifyAppLocalModule(moduleName, app);
			if (knownModuleAppPrefix == null)
				return null;
			if (!isSingleSegmentModule(moduleName) || !isUpperCamel(moduleName))
				return null;
			if (moduleName == knownModuleAppPrefix || moduleName == knownModuleAppPrefix + "Web" || moduleName == ownName)
				return null;
			if (StdModuleWhitelist.isWhitelistedQualified(moduleName))
				return null;
			var candidate = qualifyAppLocalModule(moduleName, knownModuleAppPrefix);
			if (reflaxe.elixir.ElixirCompiler.isModuleKnown(candidate))
				return candidate;
			return null;
		}

		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			return switch (n.def) {
				// Rewrite Module.func(args) → <App>.<Module>.func(args)
				case ERemoteCall(modNode, functionName, argumentList):
					switch (modNode.def) {
						case EVar(moduleName):
							var qualifiedModule = shouldQualifyKnownModule(moduleName);
							qualifiedModule != null ? makeASTWithMeta(ERemoteCall(makeASTWithMeta(EVar(qualifiedModule),
								clearStaleNativeModule(modNode.metadata, moduleName), modNode.pos), functionName,
								argumentList),
								clearStaleNativeModule(n.metadata, moduleName), n.pos) : n;
						default:
							n;
					}

				// Rewrite call form: Module.func(args) → <App>.<Module>.func(args)
				case ECall(modNode, functionName, argumentList) if (modNode != null):
					switch (modNode.def) {
						case EVar(moduleName):
							var qualifiedModule = shouldQualifyKnownModule(moduleName);
							qualifiedModule != null ? makeASTWithMeta(ERemoteCall(makeASTWithMeta(EVar(qualifiedModule),
								clearStaleNativeModule(modNode.metadata, moduleName), modNode.pos), functionName,
								argumentList),
								clearStaleNativeModule(n.metadata, moduleName), n.pos) : n;
						default:
							n;
					}

				default:
					n;
			}
		});
	}
}
#end
