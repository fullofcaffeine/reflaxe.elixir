#!/usr/bin/env bash
set -euo pipefail

# Proves the single-owner persistent receiver-effect semantic plan end to end:
# 1. Producer/consumer trace (`-D reflaxe_elixir_receiver_effect_report`) records builder
#    producers before `ReceiverEffectLowering`, zero surviving markers immediately after
#    the single owner, and zero markers across every subsequent granular pass.
# 2. Default, repeat, and validated granular builds are 100% byte-identical (request-local
#    collision-aware temp allocation with zero static counter drift).
# 3. Real BEAM execution (`elixirc` + `elixir`) verifies UpdatedReceiver,
#    UpdatedReceiverAndValue, and PureValue methods across statement, tail, assignment,
#    binary, argument, short-circuit, branch, loop/reducer, closure, throw, and
#    compiler-temp-collision positions, under both scoped and `-D reflaxe_elixir_all_passes`.
# 4. Negative checks fail closed on post-owner EReceiverEffect reintroduction,
#    ambiguous Dynamic indexed writes, and non-lvalue Array indexed writes.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/reflaxe-receiver-plan.XXXXXX")"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p \
  "$WORK_DIR/src" \
  "$WORK_DIR/out_default_a" \
  "$WORK_DIR/out_default_b" \
  "$WORK_DIR/out_validated" \
  "$WORK_DIR/out_all_passes" \
  "$WORK_DIR/beam_default" \
  "$WORK_DIR/beam_all_passes" \
  "$WORK_DIR/neg_reintro" \
  "$WORK_DIR/neg_dynamic" \
  "$WORK_DIR/neg_dynamic_unop" \
  "$WORK_DIR/neg_nonlvalue" \
  "$WORK_DIR/neg_nonlvalue_unop" \
  "$WORK_DIR/neg_nested" \
  "$WORK_DIR/neg_nested_assignop"

cat >"$WORK_DIR/src/Main.hx" <<'EOF'
class Main {
	static var traceLog:String = "";

	static function assertEq<T>(actual:T, expected:T, label:String):Void {
		if (actual != expected) {
			throw 'FAIL($label): expected=$expected actual=$actual';
		}
	}

	static function assertTrue(cond:Bool, label:String):Void {
		if (!cond) {
			throw 'FAIL($label): expected true';
		}
	}

	static function recordThree(a:Int, b:Int, c:Int):String {
		traceLog += '($a,$b,$c)';
		return '$a:$b:$c';
	}

	static function collisionInSameFunction():Int {
		// Colliding user locals in the first lowered function (slot 0) must never be shadowed by pair effects.
		var reflaxe_receiver_value_0 = 777;
		var reflaxe_call_value_0 = 888;
		var reflaxe_receiver_updated_0 = 999;
		var arr = [10, 20];
		var oldVal = arr[0]++;
		var popped = arr.pop();
		assertEq(oldVal, 10, "same-fn-array-unop-postfix");
		assertEq(arr[0], 11, "same-fn-array-unop-writeback");
		assertEq(popped, 20, "same-fn-pop");
		assertEq(reflaxe_receiver_value_0, 777, "same-fn-collision-receiver");
		assertEq(reflaxe_call_value_0, 888, "same-fn-collision-call");
		assertEq(reflaxe_receiver_updated_0, 999, "same-fn-collision-updated");
		return reflaxe_receiver_value_0 + reflaxe_call_value_0 + reflaxe_receiver_updated_0 + arr[0];
	}

	static function updateAt(arr:Array<Int>, idx:Int, val:Int):Array<Int> {
		var written = (arr[idx] = val);
		assertEq(written, val, "array-index-assign-value");
		arr[idx] += 5;
		var post = arr[idx]++;
		assertEq(post, val + 5, "array-index-postfix-inc-value");
		var pre = ++arr[idx];
		assertEq(pre, val + 7, "array-index-prefix-inc-value");
		return arr;
	}

	public static function receiverReintroTarget(x:Int):Int {
		return x + 1;
	}

	static function tailPush():Int {
		var items = [10, 20];
		return items.push(30);
	}

	static function throwPopAndIncrement():String {
		var caught:Array<Int> = [];
		try {
			var stack = [100, 200];
			throw stack.pop() * 10 + stack.pop();
		} catch (err:Int) {
			caught.push(err);
		}
		try {
			var counter = 5;
			throw counter++ * 10 + counter++;
		} catch (err:Int) {
			caught.push(err);
		}
		return caught.join(":");
	}

	public static function main():Void {
		// 1. User bindings matching compiler temp prefixes must never collide.
		var reflaxe_receiver_value_0 = 777;
		var reflaxe_call_value_0 = 888;

		// 2. UpdatedReceiver (StringBuf.add, Array.push, DynamicAccess bracket/set) + PureValue
		var buf = new StringBuf();
		buf.add("A");
		buf.add("B");
		assertEq(buf.toString(), "AB", "stringbuf-updated-and-pure");

		var dyn = new haxe.DynamicAccess<Int>();
		var bracketOk = (dyn["k1"] = 11) == 11;
		assertTrue(bracketOk, "dynamic-access-bracket-value");
		assertEq(dyn.set("k2", 22), 22, "dynamic-access-set-value");
		assertTrue(dyn.remove("k1"), "dynamic-access-remove-true");
		assertTrue(!dyn.remove("k1"), "dynamic-access-remove-false");
		assertEq(dyn.get("k2"), 22, "dynamic-access-retained");

		// 3. Statement, tail, assignment, binary, and left-to-right argument order
		var arr = [1, 2];
		arr.push(3);
		assertEq(arr.length, 3, "statement-push");
		assertEq(tailPush(), 3, "tail-push");

		var n = 1;
		var argRes = recordThree(n++, arr.pop(), ++n);
		assertEq(argRes, "1:3:3", "arg-order-result");
		assertEq(traceLog, "(1,3,3)", "arg-order-trace");
		assertEq(n, 3, "arg-order-n");
		assertEq(arr.length, 2, "arg-order-arr-len");

		var binSum = (arr.push(4)) + (arr.pop());
		assertEq(binSum, 7, "binary-left-to-right-push-then-pop");
		assertEq(arr.length, 2, "binary-arr-len");

		var shifted = arr.shift();
		assertEq(shifted, 1, "array-shift");
		assertTrue(arr.remove(2), "array-remove-present");
		assertTrue(!arr.remove(99), "array-remove-absent");
		assertEq(arr.length, 0, "array-empty-after-remove");

		// 4. Array index assignment and unary ++/-- (receiver effect with writeback + companion value)
		assertEq(collisionInSameFunction(), 777 + 888 + 999 + 11, "same-fn-collision-total");
		var indexed = updateAt([10, 20, 30], 1, 25);
		assertEq(indexed[1], 32, "array-index-assign-and-unop-writeback");

		// 5. Short-circuit boolean evaluation preserves updates only when RHS runs
		var sc = 0;
		var andTrue = true && (sc++ == 0);
		var andFalse = false && (sc++ == 99);
		var orFalse = false || (sc++ == 1);
		var orTrue = true || (sc++ == 99);
		assertTrue(andTrue && !andFalse && orFalse && orTrue, "short-circuit-results");
		assertEq(sc, 2, "short-circuit-rhs-count");

		// 6. Branch (if + switch), loop/reducer, List/IntIterator, and closure positions
		var branchArr = [1];
		if (sc == 2) {
			branchArr.push(2);
		} else {
			branchArr.push(99);
		}
		switch (branchArr.length) {
			case 2:
				branchArr.push(3);
			default:
				branchArr.push(99);
		}
		assertEq(branchArr.join(","), "1,2,3", "branch-if-switch");

		var list = new haxe.ds.List<Int>();
		list.add(4);
		list.add(6);
		var listSum = 0;
		while (!list.isEmpty()) {
			listSum += list.pop();
		}
		assertEq(listSum, 10, "list-pop-loop");

		var iter = new IntIterator(1, 4);
		var iterSum = 0;
		while (iter.hasNext()) {
			iterSum += iter.next();
		}
		assertEq(iterSum, 6, "int-iterator-next");

		var closureFn = () -> {
			var inner = [7, 8];
			return inner.pop() + inner.length;
		};
		assertEq(closureFn(), 9, "closure-pop");

		// 7. Throw position preserves left-to-right receiver effects and thrown values, and catch exports receiver updates
		assertEq(throwPopAndIncrement(), "2100:56", "throw-position");

		// 8. Collision-protected user variables remain untouched
		assertEq(reflaxe_receiver_value_0, 777, "user-temp-collision-receiver");
		assertEq(reflaxe_call_value_0, 888, "user-temp-collision-call");
		assertEq(receiverReintroTarget(41), 42, "reintro-target-kept");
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
  -D app_name=ReceiverPlanSmoke
  -D no-traces
  -D no_output_formatting
  -dce full
)

# 1. Two independent default builds (request-local determinism)
for slot in a b; do
  LOG="$WORK_DIR/default_${slot}.log"
  if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
    haxe "${BASE_ARGS[@]}" -D "elixir_output=$WORK_DIR/out_default_${slot}" >"$LOG" 2>&1 </dev/null; then
    echo "[receiver-effect-plan] ERROR: default build ${slot} failed" >&2
    tail -n 60 "$LOG" >&2
    exit 1
  fi
done

if ! diff -ru "$WORK_DIR/out_default_a" "$WORK_DIR/out_default_b"; then
  echo "[receiver-effect-plan] ERROR: repeated default builds diverged (nondeterministic temp/output state)" >&2
  exit 1
fi

# 2. Granular validated build with producer/consumer receiver-effect trace
TRACE_FILE="$WORK_DIR/receiver_effect_trace.log"
VALIDATED_LOG="$WORK_DIR/validated.log"
if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "${BASE_ARGS[@]}" \
  -D "elixir_output=$WORK_DIR/out_validated" \
  -D hxx_granular_pass_registry \
  -D reflaxe_elixir_validate_legality \
  -D reflaxe_elixir_validate_analysis_cache \
  -D reflaxe_elixir_validate_results \
  -D "reflaxe_elixir_receiver_effect_report=$TRACE_FILE" >"$VALIDATED_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: validated granular build failed" >&2
  tail -n 60 "$VALIDATED_LOG" >&2
  exit 1
fi

if ! diff -ru "$WORK_DIR/out_default_a" "$WORK_DIR/out_validated"; then
  echo "[receiver-effect-plan] ERROR: validated granular build changed generated output bytes" >&2
  exit 1
fi

for token in \
  "module=Main checkpoint=builder-output phase=builder pass=ElixirASTBuilder" \
  "CallExprBuilder.arrayPushLocal=" \
  "CallExprBuilder.arrayPopLocal=" \
  "CallExprBuilder.arrayShiftLocal=" \
  "CallExprBuilder.arrayRemoveLocal=" \
  "CallExprBuilder.instanceMethodReceiverAndValue=" \
  "AssignmentBuilder.arrayIndexAssign=" \
  "AssignmentBuilder.arrayIndexUnop=" \
  "ElixirASTBuilder.sameScopeRebindValue=" \
  "ElixirASTBuilder.sameScopeRebindUpdatedBinding=" \
  "module=Main checkpoint=after-owner phase=bootstrap pass=ReceiverEffectLowering count=0" \
  "[ReceiverEffectSummary] module=Main " \
  "after_owner_count=0 " \
  "max_post_owner_count=0"; do
  if ! grep -Fq "$token" "$TRACE_FILE"; then
    echo "[receiver-effect-plan] ERROR: receiver trace missing expected token: $token" >&2
    cat "$TRACE_FILE" >&2
    exit 1
  fi
done

# 3. All-pass build (`-D reflaxe_elixir_all_passes`)
ALL_PASSES_LOG="$WORK_DIR/all_passes.log"
if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "${BASE_ARGS[@]}" \
  -D "elixir_output=$WORK_DIR/out_all_passes" \
  -D reflaxe_elixir_all_passes >"$ALL_PASSES_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: all-passes build failed" >&2
  tail -n 60 "$ALL_PASSES_LOG" >&2
  exit 1
fi

# 4. Compile & execute generated Elixir on BEAM (both default and all-passes)
run_beam_suite() {
  local label="$1"
  local src_dir="$2"
  local beam_dir="$3"
  local ex_files=()
  while IFS= read -r -d '' f; do
    ex_files+=("$f")
  done < <(find "$src_dir" -name '*.ex' -print0 | sort -z)

  if [[ ${#ex_files[@]} -eq 0 ]]; then
    echo "[receiver-effect-plan] ERROR: no .ex files generated for $label" >&2
    exit 1
  fi

  local compile_log="$WORK_DIR/elixirc_${label}.log"
  if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$WORK_DIR" -- \
    elixirc --ignore-module-conflict -o "$beam_dir" "${ex_files[@]}" >"$compile_log" 2>&1 </dev/null; then
    echo "[receiver-effect-plan] ERROR: elixirc failed for $label" >&2
    cat "$compile_log" >&2
    exit 1
  fi

  local run_log="$WORK_DIR/elixir_${label}.log"
  if ! "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$WORK_DIR" -- \
    elixir -pa "$beam_dir" -e 'Main.main()' >"$run_log" 2>&1 </dev/null; then
    echo "[receiver-effect-plan] ERROR: BEAM runtime assertions failed for $label" >&2
    cat "$run_log" >&2
    exit 1
  fi
}

run_beam_suite "default" "$WORK_DIR/out_default_a" "$WORK_DIR/beam_default"
run_beam_suite "all_passes" "$WORK_DIR/out_all_passes" "$WORK_DIR/beam_all_passes"

# 5. Negative check: post-owner EReceiverEffect reintroduction must fail closed
REINTRO_LOG="$WORK_DIR/reintro.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe "${BASE_ARGS[@]}" \
  -D "elixir_output=$WORK_DIR/neg_reintro" \
  -D reflaxe_elixir_test_receiver_reintroduction >"$REINTRO_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: simulated post-owner EReceiverEffect reintroduction unexpectedly succeeded" >&2
  exit 1
fi

for token in \
  "family=persistent-receiver-effect" \
  "pass=LocalAssignUnusedUnderscore_Scoped_Final" \
  "phase=absolute-final" \
  "receiver_reintro_target/1" \
  "producer=LocalAssignUnusedUnderscore_Scoped_Final" \
  "Remediation:"; do
  if ! grep -Fq "$token" "$REINTRO_LOG"; then
    echo "[receiver-effect-plan] ERROR: reintroduction diagnostic missing token: $token" >&2
    tail -n 60 "$REINTRO_LOG" >&2
    exit 1
  fi
done

# 6. Negative check: ambiguous Dynamic indexed write must fail closed
mkdir -p "$WORK_DIR/src_neg_dynamic"
cat >"$WORK_DIR/src_neg_dynamic/NegDynamic.hx" <<'EOF'
class NegDynamic {
	public static function main():Void {
		var d:Dynamic = [1, 2];
		d[0] = 9;
	}
}
EOF

DYN_LOG="$WORK_DIR/neg_dynamic.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -cp "$WORK_DIR/src_neg_dynamic" -main NegDynamic -lib reflaxe -lib reflaxe.elixir --no-output \
  -D "elixir_output=$WORK_DIR/neg_dynamic" -D app_name=NegDynamic >"$DYN_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: Dynamic indexed write unexpectedly succeeded" >&2
  exit 1
fi

if ! grep -Fq "cannot lower an indexed write on a Dynamic receiver" "$DYN_LOG"; then
  echo "[receiver-effect-plan] ERROR: Dynamic indexed write produced unexpected diagnostic" >&2
  tail -n 60 "$DYN_LOG" >&2
  exit 1
fi

# 7. Negative check: non-lvalue Array indexed write must fail closed
mkdir -p "$WORK_DIR/src_neg_nonlvalue"
cat >"$WORK_DIR/src_neg_nonlvalue/NegNonLvalue.hx" <<'EOF'
class NegNonLvalue {
	static function makeArr():Array<Int> {
		return [1, 2];
	}

	public static function main():Void {
		makeArr()[0] = 9;
	}
}
EOF

NONLVALUE_LOG="$WORK_DIR/neg_nonlvalue.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -cp "$WORK_DIR/src_neg_nonlvalue" -main NegNonLvalue -lib reflaxe -lib reflaxe.elixir --no-output \
  -D "elixir_output=$WORK_DIR/neg_nonlvalue" -D app_name=NegNonLvalue >"$NONLVALUE_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: non-lvalue Array indexed write unexpectedly succeeded" >&2
  exit 1
fi

if ! grep -Fq "cannot persist an indexed write on a non-lvalue Array expression" "$NONLVALUE_LOG"; then
  echo "[receiver-effect-plan] ERROR: non-lvalue Array indexed write produced unexpected diagnostic" >&2
  tail -n 60 "$NONLVALUE_LOG" >&2
  exit 1
fi

# 8. Negative check: Dynamic unary indexed write (d[0]++) must fail closed
mkdir -p "$WORK_DIR/src_neg_dynamic_unop"
cat >"$WORK_DIR/src_neg_dynamic_unop/NegDynamicUnop.hx" <<'EOF'
class NegDynamicUnop {
	public static function main():Void {
		var d:Dynamic = [1, 2];
		d[0]++;
	}
}
EOF

DYN_UNOP_LOG="$WORK_DIR/neg_dynamic_unop.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -cp "$WORK_DIR/src_neg_dynamic_unop" -main NegDynamicUnop -lib reflaxe -lib reflaxe.elixir --no-output \
  -D "elixir_output=$WORK_DIR/neg_dynamic_unop" -D app_name=NegDynamicUnop >"$DYN_UNOP_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: Dynamic unary indexed write unexpectedly succeeded" >&2
  exit 1
fi

if ! grep -Fq "cannot lower an indexed write on a Dynamic receiver" "$DYN_UNOP_LOG"; then
  echo "[receiver-effect-plan] ERROR: Dynamic unary indexed write produced unexpected diagnostic" >&2
  tail -n 60 "$DYN_UNOP_LOG" >&2
  exit 1
fi

# 9. Negative check: non-lvalue Array unary indexed write (makeArr()[0]++) must fail closed
mkdir -p "$WORK_DIR/src_neg_nonlvalue_unop"
cat >"$WORK_DIR/src_neg_nonlvalue_unop/NegNonLvalueUnop.hx" <<'EOF'
class NegNonLvalueUnop {
	static function makeArr():Array<Int> {
		return [1, 2];
	}

	public static function main():Void {
		makeArr()[0]++;
	}
}
EOF

NONLVALUE_UNOP_LOG="$WORK_DIR/neg_nonlvalue_unop.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -cp "$WORK_DIR/src_neg_nonlvalue_unop" -main NegNonLvalueUnop -lib reflaxe -lib reflaxe.elixir --no-output \
  -D "elixir_output=$WORK_DIR/neg_nonlvalue_unop" -D app_name=NegNonLvalueUnop >"$NONLVALUE_UNOP_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: non-lvalue Array unary indexed write unexpectedly succeeded" >&2
  exit 1
fi

if ! grep -Fq "cannot persist an indexed write on a non-lvalue Array expression" "$NONLVALUE_UNOP_LOG"; then
  echo "[receiver-effect-plan] ERROR: non-lvalue Array unary indexed write produced unexpected diagnostic" >&2
  tail -n 60 "$NONLVALUE_UNOP_LOG" >&2
  exit 1
fi

# 10. Negative check: nested Array indexed write (grid[0][0] = 9) must fail closed with explicit write-back advice
mkdir -p "$WORK_DIR/src_neg_nested"
cat >"$WORK_DIR/src_neg_nested/NegNested.hx" <<'EOF'
class NegNested {
	static function setCell(grid:Array<Array<Int>>):Array<Array<Int>> {
		grid[0][0] = 9;
		return grid;
	}

	public static function main():Void {
		var res = setCell([[1, 2]]);
		trace(res.length);
	}
}
EOF

NESTED_LOG="$WORK_DIR/neg_nested.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -cp "$WORK_DIR/src_neg_nested" -main NegNested -lib reflaxe -lib reflaxe.elixir --no-output \
  -D "elixir_output=$WORK_DIR/neg_nested" -D app_name=NegNested >"$NESTED_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: nested Array indexed write unexpectedly succeeded" >&2
  exit 1
fi

if ! grep -Fq "write the updated Array back explicitly" "$NESTED_LOG"; then
  echo "[receiver-effect-plan] ERROR: nested Array indexed write produced unexpected diagnostic" >&2
  tail -n 60 "$NESTED_LOG" >&2
  exit 1
fi

# 11. Negative check: nested Array compound indexed write (grid[0][0] += 9) must fail closed even after Haxe desugaring
mkdir -p "$WORK_DIR/src_neg_nested_assignop"
cat >"$WORK_DIR/src_neg_nested_assignop/NegNestedAssignOp.hx" <<'EOF'
class NegNestedAssignOp {
	static function addCell(grid:Array<Array<Int>>):Array<Array<Int>> {
		grid[0][0] += 9;
		return grid;
	}

	public static function main():Void {
		var res = addCell([[1, 2]]);
		trace(res.length);
	}
}
EOF

NESTED_ASSIGNOP_LOG="$WORK_DIR/neg_nested_assignop.log"
if "$ROOT_DIR/scripts/with-timeout.sh" --secs 120 --cwd "$ROOT_DIR" -- \
  haxe -cp "$WORK_DIR/src_neg_nested_assignop" -main NegNestedAssignOp -lib reflaxe -lib reflaxe.elixir --no-output \
  -D "elixir_output=$WORK_DIR/neg_nested_assignop" -D app_name=NegNestedAssignOp >"$NESTED_ASSIGNOP_LOG" 2>&1 </dev/null; then
  echo "[receiver-effect-plan] ERROR: nested Array compound indexed write unexpectedly succeeded" >&2
  exit 1
fi

if ! grep -Fq "write the updated Array back explicitly" "$NESTED_ASSIGNOP_LOG"; then
  echo "[receiver-effect-plan] ERROR: nested Array compound indexed write produced unexpected diagnostic" >&2
  tail -n 60 "$NESTED_ASSIGNOP_LOG" >&2
  exit 1
fi

echo "[receiver-effect-plan] trace, determinism, BEAM runtime, reintroduction, and Dynamic/non-lvalue/nested/unop diagnostics passed"
