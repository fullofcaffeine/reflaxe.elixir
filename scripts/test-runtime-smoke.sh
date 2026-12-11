#!/usr/bin/env bash
# test-runtime-smoke.sh — compile + execute a small deterministic runtime subset
#
# Purpose:
# - Snapshot tests validate generated Elixir output shapes.
# - This script additionally executes a few key fixtures to catch runtime regressions
#   (exception dispatch, Process ports, etc.) without running the full suite.
#
# Bounded execution:
# - Each compile + run step is wrapped in scripts/util/with-timeout.sh.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
WITH_TIMEOUT="$ROOT_DIR/scripts/util/with-timeout.sh"

HAXE_BIN="${HAXE_BIN:-haxe}"
COMPILE_TIMEOUT_SECS="${COMPILE_TIMEOUT_SECS:-120}"
ELIXIR_COMPILE_TIMEOUT_SECS="${ELIXIR_COMPILE_TIMEOUT_SECS:-60}"
RUNTIME_TIMEOUT_SECS="${RUNTIME_TIMEOUT_SECS:-20}"

TEST_DIRS=(
  "test/snapshot/core/try_catch"
  "test/snapshot/core/native_exit_catch"
  "test/snapshot/stdlib/sys_io_process/basic"
  "test/snapshot/stdlib/haxe_io_bytes_streams"
  "test/runtime/loop_control_accumulators"
  "test/snapshot/regression/numeric_control_flow_concat"
  "test/snapshot/regression/null_string_concat"
  "test/snapshot/regression/nullable_substr_slice_length"
  "test/snapshot/regression/string_literal_hash_brace"
  "test/snapshot/regression/emitted_module_identity"
  "test/snapshot/regression/reducer_loop_return_semantics"
  "test/snapshot/regression/assigned_switch_return"
  "test/snapshot/core/nested_early_return"
  "test/runtime/switch_case_body"
  "test/runtime/process_extern"
  "test/runtime/array_pattern_bindings"
  "test/runtime/nested_enum_bindings"
  "test/snapshot/phoenix/controller_value_preservation"
  "test/runtime/dynamic_length"
  "test/runtime/inline_optional_default"
  "test/runtime/inline_abstract_nested_result"
  "test/snapshot/core/advanced_patterns"
  "test/snapshot/core/enhanced_pattern_matching"
  "test/snapshot/core/enhanced_patterns"
  "test/runtime/nested_dynamic_comprehensions"
  "test/runtime/fast_boot/string_tools_rebinding"
  "test/snapshot/regression/non_void_tail_values"
  "test/snapshot/regression/function_result_invariants"
  "test/snapshot/regression/abstract_identity_values"
  "test/snapshot/regression/negated_block_operands"
  "test/snapshot/regression/authorized_private_calls"
  "test/snapshot/regression/captured_callback_invocation"
  "test/snapshot/regression/builtin_array_constructor"
  "test/snapshot/regression/result_switch_lambda_binders"
  "test/snapshot/regression/tuple_elem_access"
  "test/snapshot/regression/temporary_single_evaluation"
  "test/snapshot/regression/reserved_keyword_params"
  "test/snapshot/regression/SwitchOnFieldAccess"
  "test/snapshot/regression/enum_pattern_names"
  "test/snapshot/regression/underscore_prefix_consistency"
  "test/snapshot/regression/enum_snake_case_patterns"
  "test/snapshot/regression/enum_variable_rebinding"
  "test/snapshot/regression/nullable_enum_cond"
  "test/snapshot/regression/base_exception_catch"
  "test/snapshot/regression/nullable_record_guard"
  "test/snapshot/regression/nested_nil_check_rebinding"
  "test/snapshot/regression/early_return_chain_linear_time"
  "test/snapshot/regression/method_call_receiver_in_cond_condition"
  "test/snapshot/regression/tuple_value_with_hoisted_receiver"
  "test/snapshot/regression/tuple_argument_order"
  "test/snapshot/regression/string_codepoint_units"
  "test/snapshot/regression/string_code_at_dce_full"
  "test/snapshot/regression/string_scan_scaling"
  "test/snapshot/regression/ereg_codepoint_positions"
  "test/snapshot/regression/ereg_utf_mode"
  "test/snapshot/regression/bytes_readonly_no_process_dict_leak"
  "test/snapshot/regression/finite_float_comparisons"
  "test/snapshot/regression/string_buf_linear_append"
  "test/snapshot/regression/array_push_linear_loop"
  "test/snapshot/regression/switch_after_early_return_switch"
  "test/snapshot/regression/catch_all_name_in_throw"
  "test/snapshot/regression/nested_enum_pattern_outer_value"
  "test/snapshot/regression/result_payload_outer_name"
  "test/snapshot/regression/nested_enum_guard_payload"
  "test/snapshot/regression/enum_switch_arm_assignment"
  "test/snapshot/regression/value_position_branch_assignment"
  "test/snapshot/regression/erlang_module_call_in_result_arm"
  "test/snapshot/regression/nested_same_result_enum_switch"
  "test/snapshot/regression/nested_enum_binder_shadowing"
  "test/snapshot/regression/pipe_fusion_updated_var_read"
  "test/snapshot/regression/result_arm_catch_binder"
  "test/snapshot/regression/nested_comprehension_accumulator"
  "test/snapshot/regression/reduce_while_comprehension_accumulator"
  "test/snapshot/regression/else_if_condition_assignment"
  "test/snapshot/regression/case_pattern_nil_fact_shadow"
  "test/snapshot/regression/case_clause_outer_local_no_pin"
  "test/snapshot/regression/unused_enum_binder_outer_read"
  "test/snapshot/regression/condition_assignment_nil_fact"
  "test/snapshot/regression/short_circuit_condition_assignment"
  "test/snapshot/regression/module_level_final_with_app_name"
  "test/snapshot/regression/declared_then_assigned_in_branches"
  "test/snapshot/regression/inline_abstract_same_named_input"
  "test/snapshot/regression/static_var_compound_update"
  "test/snapshot/regression/lifted_switch_arm_trailing_assign"
  "test/snapshot/regression/enum_extraction_usage"
  "test/snapshot/regression/OrphanedEnumParameters"
  "test/snapshot/regression/troubleshooting_patterns"
  "test/snapshot/regression/loop_pre_early_return_statement"
  "test/snapshot/stdlib/uint_32bit_semantics"
)

echo "[runtime-smoke] compile-timeout=${COMPILE_TIMEOUT_SECS}s elixir-compile-timeout=${ELIXIR_COMPILE_TIMEOUT_SECS}s runtime-timeout=${RUNTIME_TIMEOUT_SECS}s"

run_one() (
  local test_dir="$1"
  local abs_test_dir="$ROOT_DIR/$test_dir"

  if [[ ! -f "$abs_test_dir/compile.hxml" ]]; then
    echo "[runtime-smoke] ❌ missing compile.hxml: $test_dir" >&2
    return 1
  fi

  echo "[runtime-smoke] → compile: $test_dir"
  # Keep trace arguments: Haxe's no-traces option removes their evaluation,
  # including original fixture calls that runtime acceptance must exercise.
  if (cd "$abs_test_dir" && "$WITH_TIMEOUT" "$COMPILE_TIMEOUT_SECS" \
    "$HAXE_BIN" -D elixir_output=out -D reflaxe.dont_output_metadata_id compile.hxml); then
    :
  else
    local compile_status=$?
    echo "[runtime-smoke] compile failed: $test_dir (exit=$compile_status, limit=${COMPILE_TIMEOUT_SECS}s)" >&2
    return "$compile_status"
  fi

  local outdir="$abs_test_dir/out"
  if [[ ! -d "$outdir" ]]; then
    echo "[runtime-smoke] ❌ missing out/: $test_dir" >&2
    return 1
  fi

  local entry=""
  if [[ -f "$outdir/main.ex" ]]; then
    entry="main.ex"
  elif [[ -f "$outdir/Main.ex" ]]; then
    entry="Main.ex"
  else
    echo "[runtime-smoke] ❌ no main entry (.ex) found in: $test_dir/out" >&2
    return 1
  fi

  local beam_dir
  beam_dir="$(mktemp -d "${TMPDIR:-/tmp}/reflaxe-runtime-smoke.XXXXXX")"
  trap 'rm -rf -- "$beam_dir"' EXIT
  local generated_files=()
  while IFS= read -r generated_file; do
    generated_files+=("$generated_file")
  done < <(cd "$outdir" && find . -type f -name '*.ex' -print | LC_ALL=C sort)
  # A fixture may need a native macro supplied by its host. Keep that small
  # bootstrap separate from generated code and compile both with the same gate.
  if [[ -d "$abs_test_dir/native" ]]; then
    while IFS= read -r native_file; do
      generated_files+=("$native_file")
    done < <(find "$abs_test_dir/native" -type f -name '*.ex' -print | LC_ALL=C sort)
  fi

  # As in the OTP smoke owner, compile the complete dependency set together.
  # Sequential -r loading reports false missing-module warnings and charges
  # compilation against the runtime budget. Reuse the explicit diagnostic-list
  # gate: native warning flags alone can print a warning and still return zero.
  echo "[runtime-smoke] → strict Elixir compile: $test_dir"
  (cd "$outdir" && "$WITH_TIMEOUT" "$ELIXIR_COMPILE_TIMEOUT_SECS" \
    elixir "$ROOT_DIR/scripts/ci/validate-generated-elixir-warnings.exs" "$beam_dir" "${generated_files[@]}")

  echo "[runtime-smoke] → run: $test_dir ($entry)"
  # Native observers can assert target exception/exit domains independently
  # of the compiler path being tested. Most fixtures use Haxe Main.main instead.
  if [[ -f "$abs_test_dir/runtime.exs" ]]; then
    (cd "$outdir" && "$WITH_TIMEOUT" "$RUNTIME_TIMEOUT_SECS" \
      elixir -pa "$beam_dir" "$abs_test_dir/runtime.exs")
    return
  fi
  (cd "$outdir" && "$WITH_TIMEOUT" "$RUNTIME_TIMEOUT_SECS" \
    elixir -pa "$beam_dir" -e '
      Code.ensure_loaded!(Main)
      unless function_exported?(Main, :main, 0), do: raise("Missing Main.main/0")
      Main.main()
    ' >"$beam_dir/stdout")
  # Some contracts observe effects rather than a returned value. Keep their
  # independently authored output expectations beside the Haxe fixture.
  if [[ -f "$abs_test_dir/expected.stdout" ]]; then
    diff -u "$abs_test_dir/expected.stdout" "$beam_dir/stdout"
  fi
)

# Keep one fixture inventory. Make owns bounded scheduling; each child uses
# the same compile, strict-target, runtime, and timeout path as a serial run.
jobs=1
fixture=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --jobs) jobs="${2:?--jobs requires a positive integer}"; shift 2 ;;
    --fixture) fixture="${2:?--fixture requires a registered fixture}"; shift 2 ;;
    *) echo "Usage: $0 [--jobs N] [--fixture PATH]" >&2; exit 2 ;;
  esac
done
if [[ ! "$jobs" =~ ^[1-9][0-9]*$ ]]; then
  echo "[runtime-smoke] --jobs requires a positive integer" >&2
  exit 2
fi
if [[ -n "$fixture" ]]; then
  for test_dir in "${TEST_DIRS[@]}"; do
    if [[ "$test_dir" == "$fixture" ]]; then
      run_one "$test_dir"
      exit 0
    fi
  done
  echo "[runtime-smoke] Unknown fixture: $fixture" >&2
  exit 2
fi
if [[ "$jobs" == 1 ]]; then
  for test_dir in "${TEST_DIRS[@]}"; do
    run_one "$test_dir"
  done
else
  export RUNTIME_SMOKE_RUNNER="$SCRIPT_DIR/test-runtime-smoke.sh"
  export RUNTIME_SMOKE_ROOT="$ROOT_DIR"
  # A parent make -i/-n must not ignore failed fixtures or skip execution.
  # This runner owns its worker count and failure behavior.
  unset MAKEFLAGS GNUMAKEFLAGS MFLAGS
  # Replace this shell so external interrupts reach the existing process-tree
  # owner. It also bounds the whole parallel run, including its OTP checks.
  exec "$ROOT_DIR/scripts/with-timeout.sh" --secs "${RUNTIME_SMOKE_TIMEOUT_SECS:-1800}" -- \
    make --no-print-directory -f "$SCRIPT_DIR/runtime-smoke.mk" -j "$jobs" "FIXTURES=${TEST_DIRS[*]}"
fi

bash "$ROOT_DIR/scripts/ci/runtime-smoke-otp-core.sh"

echo "[runtime-smoke] All runtime smoke tests passed ✅"
