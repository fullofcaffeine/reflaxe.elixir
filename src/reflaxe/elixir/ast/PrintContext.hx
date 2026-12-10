package reflaxe.elixir.ast;

#if (macro || reflaxe_runtime)
import haxe.macro.Expr.Position;

/**
 * Immutable per-print rendering context for `ElixirASTPrinter`.
 *
 * WHY
 * - Mutable static state in `ElixirASTPrinter` (`currentModuleName`, `observedAppPrefix`,
 *   `loopIdCounter`, `sourceMapMarkerEmitter`) leaked across modules and repeated runs,
 *   making printed output order-dependent.
 *
 * WHAT
 * - Carries read-only formatting inputs (`sourceMapMarkerEmitter`, `currentModuleName`)
 *   explicitly for a single render invocation without mutating global state.
 * - Entering a module creates a derived immutable `PrintContext` via `withModule(name)`.
 */
final class PrintContext {
	public static final EMPTY:PrintContext = new PrintContext(null, null);

	public final sourceMapMarkerEmitter:Null<(pos:Position) -> String>;
	public final currentModuleName:Null<String>;

	public function new(?sourceMapMarkerEmitter:Null<(pos:Position) -> String>, ?currentModuleName:Null<String>) {
		this.sourceMapMarkerEmitter = sourceMapMarkerEmitter;
		this.currentModuleName = currentModuleName;
	}

	public static inline function create(?sourceMapMarkerEmitter:Null<(pos:Position) -> String>, ?currentModuleName:Null<String>):PrintContext {
		return (sourceMapMarkerEmitter == null && currentModuleName == null) ? EMPTY : new PrintContext(sourceMapMarkerEmitter, currentModuleName);
	}

	/**
	 * Returns a new immutable context scoped to `moduleName`.
	 */
	public function withModule(moduleName:Null<String>):PrintContext {
		return new PrintContext(sourceMapMarkerEmitter, moduleName);
	}
}
#end
