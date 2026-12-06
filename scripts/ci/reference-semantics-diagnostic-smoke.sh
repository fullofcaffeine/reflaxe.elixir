#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
FIXTURE_DIR="$ROOT_DIR/test/snapshot/negative/shared_array_alias_length_after_push"
LOST_WRITE_FIXTURE_DIR="$ROOT_DIR/test/snapshot/negative/lost_this_field_write"
LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/reflaxe-reference-diagnostic.XXXXXX")"

cleanup() {
  rm -f "$LOG_FILE"
  rm -rf "$FIXTURE_DIR/out" "$LOST_WRITE_FIXTURE_DIR/out"
}
trap cleanup EXIT

EXPECTED_LINE="$(cat "$FIXTURE_DIR/expected_stderr.txt")"
EXPECTED_MESSAGE="$(cat "$FIXTURE_DIR/expected_message.txt")"
LOST_WRITE_EXPECTED_LINE="$(cat "$LOST_WRITE_FIXTURE_DIR/expected_stderr.txt")"
LOST_WRITE_EXPECTED_MESSAGE="$(cat "$LOST_WRITE_FIXTURE_DIR/expected_message.txt")"

run_case() {
  local label="$1"
  shift
  : >"$LOG_FILE"

  if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$FIXTURE_DIR" -- \
    haxe "$@" compile.hxml >"$LOG_FILE" 2>&1; then
    echo "[reference-diagnostic] expected the stale Array alias fixture to fail in $label" >&2
    exit 1
  fi

	local message_count
	message_count="$(grep -Fc "$EXPECTED_MESSAGE" "$LOG_FILE" || true)"
	if [[ "$message_count" -ne 1 ]]; then
		echo "[reference-diagnostic] expected one shared Array alias diagnostic in $label, found $message_count" >&2
		tail -n 80 "$LOG_FILE" >&2
		exit 1
	fi

	if [[ "$label" == "the default compiler profile" ]] && ! grep -Fqx "$EXPECTED_LINE" "$LOG_FILE"; then
		echo "[reference-diagnostic] compiler did not report the exact expected source diagnostic in $label" >&2
		tail -n 80 "$LOG_FILE" >&2
		exit 1
  fi
}

run_case "the default compiler profile"
run_case "strict mode" -D reflaxe_elixir_strict
run_case "the full-prepasses profile" -D full_prepasses
run_case "a constructor" -D constructor_case
run_case "class initialization" -D init_case
run_case "a consumed push result" -D used_push_result_case
run_case "an assigned push result" -D assigned_push_result_case
run_case "an independently scanned local function" -D nested_function_case
run_case "push through the alias" -D reverse_case
run_case "owned source below an exclusion-looking path" -D source_scope_case

run_lost_write_case() {
  local label="$1"
  shift
  : >"$LOG_FILE"

  if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$LOST_WRITE_FIXTURE_DIR" -- \
    haxe "$@" compile.hxml >"$LOG_FILE" 2>&1; then
    echo "[reference-diagnostic] expected the lost this-field write fixture to fail in $label" >&2
    exit 1
  fi

  local message_count
  message_count="$(grep -Fc "$LOST_WRITE_EXPECTED_MESSAGE" "$LOG_FILE" || true)"
  if [[ "$message_count" -ne 1 ]]; then
    echo "[reference-diagnostic] expected one lost this-field write diagnostic in $label, found $message_count" >&2
    tail -n 80 "$LOG_FILE" >&2
    exit 1
  fi

  if [[ "$label" == "the default compiler profile" ]] && ! grep -Fqx "$LOST_WRITE_EXPECTED_LINE" "$LOG_FILE"; then
    echo "[reference-diagnostic] compiler did not report the exact expected lost-write diagnostic in $label" >&2
    tail -n 80 "$LOG_FILE" >&2
    exit 1
  fi
}

run_lost_write_case "the default compiler profile"
run_lost_write_case "strict mode" -D reflaxe_elixir_strict
run_lost_write_case "the full-prepasses profile" -D full_prepasses
run_lost_write_case "fast boot mode" -D fast_boot
run_lost_write_case "a Void method" -D void_method_case
run_lost_write_case "a loop in a method returning this" -D loop_returns_this_case
run_lost_write_case "a closure in a method returning this" -D closure_returns_this_case
run_lost_write_case "an early-return null branch" -D early_null_branch_case
run_lost_write_case "a value-if branch returning null" -D value_if_lost_branch_case
run_lost_write_case "a stale local alias of this" -D stale_local_alias_case
run_lost_write_case "a same-class field read" -D same_class_field_read_case
run_lost_write_case "a non-carrying method chain" -D non_carrying_chain_case
run_lost_write_case "a returned closure capturing hoisted _gthis" -D hoisted_gthis_closure_case
run_lost_write_case "a loop assigning this to an outer local" -D loop_out_alias_case
run_lost_write_case "a while condition mutating this before a conditional return" -D while_cond_write_case
run_lost_write_case "a write through a user local alias of this" -D user_alias_write_case
run_lost_write_case "a closure write through a reassigned user alias of this" -D closure_user_alias_case
run_lost_write_case "a composite call mutating this after capturing this" -D pair_arg_order_case

: >"$LOG_FILE"
if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$LOST_WRITE_FIXTURE_DIR" -- \
  haxe -D super_fluent_override_valid_case compile.hxml >"$LOG_FILE" 2>&1; then
  echo "[reference-diagnostic] expected fluent super.inc() override to compile cleanly" >&2
  tail -n 80 "$LOG_FILE" >&2
  exit 1
fi

echo "[reference-diagnostic] exact shared Array alias and lost this-field write diagnostics observed in all compiler profiles and source shapes"
