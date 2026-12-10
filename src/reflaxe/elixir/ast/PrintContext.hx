package reflaxe.elixir.ast;

#if (macro || reflaxe_runtime)
import haxe.macro.Expr.Position;

/**
 * Immutable per-print rendering context for `ElixirASTPrinter`.
 *
 * WHY
 * - Mutable static state in `ElixirASTPrinter` (`currentModuleName`, `observedAppPrefix`,
 *   `loopIdCounter`, `sourceMapMarkerEmitter`) leaks across modules and repeated runs,
 *   making printed output order-dependent.
 *
 * WHAT
 * - Carries read-only rendering inputs (`sourceMapMarkerEmitter`, `currentModuleName`,
 *   `appPrefix`) explicitly for a single render invocation without mutating global state.
 * - Entering a module creates a derived immutable `PrintContext` via `withModule(name)`.
 */
final class PrintContext {
	public static final EMPTY:PrintContext = new PrintContext(null, null, null);

	public final sourceMapMarkerEmitter:Null<(pos:Position) -> String>;
	public final currentModuleName:Null<String>;
	public final appPrefix:Null<String>;

	public function new(?sourceMapMarkerEmitter:Null<(pos:Position) -> String>, ?currentModuleName:Null<String>, ?appPrefix:Null<String>) {
		this.sourceMapMarkerEmitter = sourceMapMarkerEmitter;
		this.currentModuleName = currentModuleName;
		this.appPrefix = appPrefix;
	}

	public static inline function create(?sourceMapMarkerEmitter:Null<(pos:Position) -> String>, ?currentModuleName:Null<String>,
			?appPrefix:Null<String>):PrintContext {
		return (sourceMapMarkerEmitter == null && currentModuleName == null && appPrefix == null) ? EMPTY : new PrintContext(sourceMapMarkerEmitter,
			currentModuleName, appPrefix);
	}

	/**
	 * Returns a new immutable context scoped to `moduleName`, preserving any explicit
	 * `appPrefix` or deriving one solely from `moduleName` itself (never from prior
	 * unrelated modules).
	 */
	public function withModule(moduleName:Null<String>):PrintContext {
		var nextAppPrefix = appPrefix != null ? appPrefix : deriveAppPrefixFromModuleName(moduleName);
		return new PrintContext(sourceMapMarkerEmitter, moduleName, nextAppPrefix);
	}

	public static function deriveAppPrefixFromModuleName(moduleName:Null<String>):Null<String> {
		if (moduleName == null || moduleName.length == 0)
			return null;
		var idxRepo = moduleName.indexOf(".Repo");
		if (idxRepo > 0)
			return moduleName.substring(0, idxRepo);
		var idxWeb = moduleName.indexOf("Web");
		if (idxWeb > 0)
			return moduleName.substring(0, idxWeb);
		return null;
	}
}
#end
