#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNTIME_DIR="$(mktemp -d "${TMPDIR:-/tmp}/reflaxe-structural-interp.XXXXXX")"

cleanup() {
  rm -rf "$RUNTIME_DIR"
}
trap cleanup EXIT

# 1. Focused structural-interpolation unit contracts.
"$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -lib reflaxe -cp std -cp src -cp . --macro "tools.TestStructuralInterpolation.run()" --no-output

# 2. Ordinary-Haxe BEAM runtime proof: left-to-right evaluation, literal #{ escaping,
#    special characters, private helper called only inside interpolation, nil checks,
#    and exception propagation.
cat >"$RUNTIME_DIR/Main.hx" <<'EOF'
@:keep
class Main {
	static var counter:Int = 0;

	static function next():Int {
		counter = counter + 1;
		return counter;
	}

	static function formatTag(v:String):String {
		return "[" + v + "]";
	}

	public static function resetCounter():Void {
		counter = 0;
	}

	public static function evalOrder():String {
		return '${next()}-${next()}-${next()}';
	}

	public static function literalMarker(name:String):String {
		return "a#" + "{" + name + "} #{untouched} " + name;
	}

	public static function escapes(name:String):String {
		return 'q="\\$name"\n\t$name';
	}

	public static function privateHelperOnlyInInterp(v:String):String {
		return 'wrapped=${formatTag(v)}';
	}

	public static function nilCheckInInterp(name:Null<String>):String {
		return 'user=${name == null ? "none" : name}';
	}

	public static function throwsInInterp(shouldThrow:Bool):String {
		return 'before-${shouldThrow ? { throw "interp_boom"; ""; } : "ok"}-after';
	}

	public static function unicodeInterp(name:String):String {
		return 'café $name 🚀';
	}

	public static function main():Void {
		resetCounter();
		evalOrder();
		literalMarker("x");
		escapes("x");
		privateHelperOnlyInInterp("x");
		nilCheckInInterp(null);
		throwsInInterp(false);
		unicodeInterp("ada");
	}
}
EOF

cat >"$RUNTIME_DIR/compile.hxml" <<EOF
-cp $RUNTIME_DIR
-main Main
-lib reflaxe
-lib reflaxe.elixir
--no-output
-D elixir_output=$RUNTIME_DIR/out
-D reflaxe.dont_output_metadata_id
-D reflaxe_elixir_validate_results
-D reflaxe_elixir_validate_legality
-dce full
EOF

"$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "$RUNTIME_DIR/compile.hxml"

elixir -e '
  files = Path.wildcard(Path.join(System.argv() |> hd(), "out/**/*.ex"))
  {:ok, _modules, _warnings} = Kernel.ParallelCompiler.compile(files)
  Main.reset_counter()
  "1-2-3" = Main.eval_order()
  "a\#{bob} \#{untouched} bob" = Main.literal_marker("bob")
  "q=\"\\bob\"\n\tbob" = Main.escapes("bob")
  "wrapped=[hi]" = Main.private_helper_only_in_interp("hi")
  "user=none" = Main.nil_check_in_interp(nil)
  "user=ada" = Main.nil_check_in_interp("ada")
  "before-ok-after" = Main.throws_in_interp(false)
  raised =
    try do
      Main.throws_in_interp(true)
      false
    rescue
      _ -> true
    end
  true = raised
  "café ada 🚀" = Main.unicode_interp("ada")
  IO.puts("[structural-interpolation] BEAM runtime parity passed")
' "$RUNTIME_DIR"
