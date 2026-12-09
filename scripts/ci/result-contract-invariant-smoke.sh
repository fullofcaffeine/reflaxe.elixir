#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
FIXTURE_DIR="$ROOT_DIR/test/snapshot/negative/result_contract_invariant"
LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/reflaxe-result-invariant.XXXXXX")"
RUNTIME_DIR="$(mktemp -d "${TMPDIR:-/tmp}/reflaxe-result-runtime.XXXXXX")"

cleanup() {
  rm -f "$LOG_FILE"
  rm -rf "$FIXTURE_DIR/out" "$RUNTIME_DIR"
}
trap cleanup EXIT

# 1. Focused unit contracts for FunctionResultInvariant lattice, raw authority, and printer independence.
"$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -lib reflaxe -cp std -cp src -cp . --macro "tools.TestFunctionResultInvariant.run()" --no-output

# 2. Negative mutation fixture: verify first-degrading granular pass and function attribution.
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$FIXTURE_DIR" -- \
  haxe compile.hxml >"$LOG_FILE" 2>&1; then
  echo "[result-invariant] expected the mutation fixture to fail compilation" >&2
  exit 1
fi

EXPECTED_PHASE='phase "LocalAssignUnusedUnderscore_Scoped_Final"'
EXPECTED_FUNCTION='Main.invariant_target/0'

if ! grep -Fq "$EXPECTED_PHASE" "$LOG_FILE"; then
  echo "[result-invariant] diagnostic did not name the responsible phase" >&2
  tail -n 80 "$LOG_FILE" >&2
  exit 1
fi

if ! grep -Fq "$EXPECTED_FUNCTION" "$LOG_FILE"; then
  echo "[result-invariant] diagnostic did not name the affected function" >&2
  tail -n 80 "$LOG_FILE" >&2
  exit 1
fi

echo "[result-invariant] mutation caught with phase and function diagnostics"

# 3. Ordinary-Haxe BEAM runtime proof under -D reflaxe_elixir_validate_results:
#    authored 0/1/0.0 returns across blocks, branches, closures, zero-iteration loops, and abrupt joins.
cat >"$RUNTIME_DIR/Main.hx" <<'EOF'
@:keep
class Main {
	static var sideEffects:Int = 0;

	static function touch():Void {
		sideEffects = sideEffects + 1;
	}

	public static function blockZero():Int {
		touch();
		return 0;
	}

	public static function blockOne():Int {
		touch();
		return 1;
	}

	public static function blockZeroFloat():Float {
		touch();
		return 0.0;
	}

	public static function branchNumeric(flag:Bool):Int {
		if (flag) {
			touch();
			return 0;
		} else {
			touch();
			return 1;
		}
	}

	public static function closureNumeric(items:Array<Int>):Array<Int> {
		return items.map(function(x) {
			touch();
			return x == 0 ? 0 : 1;
		});
	}

	public static function closureBareZero(items:Array<Int>):Array<Int> {
		return items.map(function(_) {
			touch();
			return 0;
		});
	}

	public static function closureBareOne(items:Array<Int>):Array<Int> {
		return items.map(function(_) {
			touch();
			return 1;
		});
	}

	public static function closureBareZeroFloat(items:Array<Int>):Array<Float> {
		return items.map(function(_) {
			touch();
			return 0.0;
		});
	}

	public static function zeroIterationLoop(items:Array<Int>):Int {
		var total = 0;
		for (item in items) {
			total += item;
		}
		return total;
	}

	public static function abruptOrZero(failNow:Bool):Int {
		if (failNow) {
			throw "abrupt_branch";
		}
		touch();
		return 0;
	}

	public static function tryCatchZero(failNow:Bool):Int {
		try {
			return abruptOrZero(failNow);
		} catch (e:Dynamic) {
			touch();
			return 1;
		}
	}

	public static function main():Void {
		blockZero();
		blockOne();
		blockZeroFloat();
		branchNumeric(true);
		closureNumeric([0, 1]);
		closureBareZero([1, 2]);
		closureBareOne([1, 2]);
		closureBareZeroFloat([1, 2]);
		zeroIterationLoop([]);
		tryCatchZero(false);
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
-dce full
EOF

"$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "$RUNTIME_DIR/compile.hxml"

elixir -e '
  files = Path.wildcard(Path.join(System.argv() |> hd(), "out/**/*.ex"))
  {:ok, _modules, _warnings} = Kernel.ParallelCompiler.compile(files)
  0 = Main.block_zero()
  1 = Main.block_one()
  z = Main.block_zero_float()
  true = is_number(z) and z == 0.0
  0 = Main.branch_numeric(true)
  1 = Main.branch_numeric(false)
  [0, 1, 0] = Main.closure_numeric([0, 7, 0])
  [0, 0] = Main.closure_bare_zero([10, 20])
  [1, 1] = Main.closure_bare_one([10, 20])
  [z0, z1] = Main.closure_bare_zero_float([10, 20])
  true = is_number(z0) and z0 == 0.0 and is_number(z1) and z1 == 0.0
  0 = Main.zero_iteration_loop([])
  6 = Main.zero_iteration_loop([1, 2, 3])
  0 = Main.abrupt_or_zero(false)
  0 = Main.try_catch_zero(false)
  1 = Main.try_catch_zero(true)
  IO.puts("[result-invariant] BEAM runtime parity passed")
' "$RUNTIME_DIR"
