package haxe;

import haxe.crypto.Base64;
import haxe.io.Bytes;

/**
 * BEAM-backed `haxe.Resource`.
 *
 * WHAT
 * - Provides Haxe's embedded resource API (`listNames`, `getString`, `getBytes`)
 *   backed by the compile-time Haxe resource table (`--resource file@name` and
 *   `haxe.macro.Context.addResource`).
 *
 * WHY
 * - Upstream `haxe/Resource.hx` populates a mutable static `content` field from
 *   `__init__()` via `untyped __resources__()`. BEAM modules do not have mutable
 *   module-level static state initialized by `__init__`.
 *
 * HOW
 * - `CallExprBuilder` lowers `untyped __resources__()` at code-generation time
 *   from `haxe.macro.Context.getResources()` into a deterministic sorted Elixir
 *   list of `%{name: String, data: String}` Base64 entries.
 * - `listNames()` returns a fresh list of resource names.
 * - `getBytes()` decodes the matching entry into a fresh `haxe.io.Bytes` copy.
 * - `getString()` decodes the matching entry and converts it to a UTF-8 `String`.
 */
@:native("Haxe.Resource")
class Resource {
	static function entries():Array<{name:String, data:String}> {
		#if (macro || (!reflaxe_runtime && !elixir))
		return [];
		#else
		return untyped __resources__();
		#end
	}

	/**
	 * Lists all available resource names embedded via `--resource file@name`.
	 */
	public static function listNames():Array<String> {
		#if macro
		var names:Array<String> = [];
		for (name in haxe.macro.Context.getResources().keys()) {
			names.push(name);
		}
		names.sort(Reflect.compare);
		return names;
		#else
		return [for (entry in entries()) entry.name];
		#end
	}

	/**
	 * Retrieves the resource identified by `name` as a `String`, or `null` if absent.
	 */
	public static function getString(name:String):String {
		#if macro
		if (name == null) {
			return null;
		}
		var bytes = haxe.macro.Context.getResources().get(name);
		return bytes == null ? null : bytes.toString();
		#else
		var bytes = getBytes(name);
		return bytes == null ? null : bytes.toString();
		#end
	}

	/**
	 * Retrieves the resource identified by `name` as `haxe.io.Bytes`, or `null` if absent.
	 */
	public static function getBytes(name:String):Bytes {
		#if macro
		if (name == null) {
			return null;
		}
		var bytes = haxe.macro.Context.getResources().get(name);
		if (bytes == null) {
			return null;
		}
		var copy = Bytes.alloc(bytes.length);
		copy.blit(0, bytes, 0, bytes.length);
		return copy;
		#else
		if (name == null) {
			return null;
		}
		for (entry in entries()) {
			if (entry.name == name) {
				return Base64.decode(entry.data);
			}
		}
		return null;
		#end
	}
}
