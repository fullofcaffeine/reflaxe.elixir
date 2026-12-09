#!/usr/bin/env bash
set -euo pipefail

# Proves three end-to-end phase-legality contracts on real Haxe compilation:
# 1. Enabling `-D reflaxe_elixir_validate_legality` + `-D reflaxe_elixir_validate_analysis_cache`
#    + `-D reflaxe_elixir_validate_results` produces byte-identical generated Elixir.
# 2. `-D reflaxe_elixir_raw_authority_report=<file>` records deterministic builder/phase/pre-printer
#    family and raw-authority attribution for explicit user injections and migration debt.
# 3. `-D reflaxe_elixir_test_legality_mutation` fails closed with granular pass, phase, node-path,
#    producer, and remediation diagnostics.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/reflaxe-phase-legality.XXXXXX")"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$WORK_DIR/src" "$WORK_DIR/out_default" "$WORK_DIR/out_validated" "$WORK_DIR/out_mutated"

cat >"$WORK_DIR/src/Main.hx" <<'EOF'
class Main {
	public static function returnRawOnly():Int {
		return untyped __elixir__("1 + 1");
	}

	public static function returnCastRaw():Dynamic {
		return cast untyped __elixir__(":ok");
	}

	public static function legalityTarget(label:String):String {
		var items = [label];
		items.push("next");
		var rawPid:String = untyped __elixir__("inspect(self())");
		return 'count=${items.length} pid=$rawPid';
	}

	public static function main():Void {
		returnRawOnly();
		returnCastRaw();
		legalityTarget("ok");
	}
}
EOF

BASE_ARGS=(
  -cp "$WORK_DIR/src"
  -main Main
  -lib reflaxe
  -lib reflaxe.elixir
  --no-output
  -D reflaxe.dont_output_metadata_id
  -D app_name=PhaseLegalitySmoke
  -D no-traces
  -D no_output_formatting
  -dce full
)

# 1. Default build (fast pre-printer guard only)
DEFAULT_LOG="$WORK_DIR/default.log"
if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "${BASE_ARGS[@]}" -D "elixir_output=$WORK_DIR/out_default" >"$DEFAULT_LOG" 2>&1 </dev/null; then
  echo "[phase-legality] ERROR: default build failed" >&2
  tail -n 60 "$DEFAULT_LOG" >&2
  exit 1
fi

# 2. Full legality + cached-versus-fresh analysis + result invariant + inventory report
REPORT_FILE="$WORK_DIR/raw_authority_report.log"
VALIDATED_LOG="$WORK_DIR/validated.log"
if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "${BASE_ARGS[@]}" \
  -D "elixir_output=$WORK_DIR/out_validated" \
  -D reflaxe_elixir_validate_legality \
  -D reflaxe_elixir_validate_analysis_cache \
  -D reflaxe_elixir_validate_results \
  -D "reflaxe_elixir_raw_authority_report=$REPORT_FILE" >"$VALIDATED_LOG" 2>&1 </dev/null; then
  echo "[phase-legality] ERROR: validated build failed" >&2
  tail -n 60 "$VALIDATED_LOG" >&2
  exit 1
fi

# Byte parity check across the entire generated output directory.
if ! diff -ru "$WORK_DIR/out_default" "$WORK_DIR/out_validated"; then
  echo "[phase-legality] ERROR: enabling legality validation changed generated output bytes" >&2
  exit 1
fi

for token in \
  "checkpoint=builder-output" \
  "checkpoint=pre-printer" \
  "explicit-user-injection=3"; do
  if ! grep -Fq "$token" "$REPORT_FILE"; then
    echo "[phase-legality] ERROR: inventory report missing expected token: $token" >&2
    cat "$REPORT_FILE" >&2
    exit 1
  fi
done

if grep -Fq "ElixirASTTransformer.stringInterpolationPass" "$REPORT_FILE"; then
  echo "[phase-legality] ERROR: structural interpolation must not emit ERaw migration debt" >&2
  cat "$REPORT_FILE" >&2
  exit 1
fi

if grep -F "module=Main " "$REPORT_FILE" | grep -Fq "unclassified-legacy"; then
  echo "[phase-legality] ERROR: Main unexpectedly reported unclassified-legacy raw nodes" >&2
  grep -F "module=Main " "$REPORT_FILE" >&2
  exit 1
fi

# 3. Granular pass violation diagnostic check
MUTATION_LOG="$WORK_DIR/mutation.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "${BASE_ARGS[@]}" \
  -D "elixir_output=$WORK_DIR/out_mutated" \
  -D reflaxe_elixir_test_legality_mutation >"$MUTATION_LOG" 2>&1 </dev/null; then
  echo "[phase-legality] ERROR: expected simulated unauthorized raw lowering to fail compilation" >&2
  exit 1
fi

for token in \
  "family=raw-authority" \
  "pass=LocalAssignUnusedUnderscore_Scoped_Final" \
  "phase=absolute-final" \
  "path=EModule(Main)[2]/EDef(legality_target/1)[0]/ERaw" \
  "producer=LocalAssignUnusedUnderscore_Scoped_Final" \
  "Remediation:"; do
  if ! grep -Fq "$token" "$MUTATION_LOG"; then
    echo "[phase-legality] ERROR: mutation diagnostic missing expected token: $token" >&2
    tail -n 60 "$MUTATION_LOG" >&2
    exit 1
  fi
done

echo "[phase-legality] byte parity, inventory report, and granular failure diagnostics passed"
