/** Result enum whose success payload uses the common parameter name `value`. */
enum Outcome<T, E> {
	Ok(value:T);
	Err(error:E);
}

/** Two-constructor enum whose payload also uses `value` to exercise `if` lowering. */
enum Box {
	Wrap(value:String);
	Empty;
}

/** Three-constructor enum for single-arm nested `ControlFlowBuilder` lowering. */
enum TriBox {
	Hold(value:String);
	EmptySlot;
	ClosedSlot;
}

/** Record-bearing enum for testing field updates on redirected pattern binders. */
enum RecBox {
	WrapRec(value:{count:Int, label:String});
	EmptyRec;
}

/**
 * Regression for haxe.elixir.codex-e1do: nested switches on the same enum
 * constructor must not reuse an enclosing clause's Elixir binder name.
 *
 * When Haxe lowers `switch [a, b, c]`, the outer `Ok` payload is extracted
 * inside the innermost arm rather than before the inner switch. The outer
 * clause synthesizes `{:ok, value}`. Without collecting enclosing
 * `ClauseContext` binder names, the middle clause also chose `{:ok, value}`,
 * shadowing the outer payload and turning `same == before` into a tautology.
 *
 * `expected.stdout` is the output of this program on the Haxe interpreter.
 */
@:keep
class Main {
	static function main():Void {
		Sys.println("compare_diff=" + compareThree(Ok("new"), Ok("old"), Ok("digest-a")));
		Sys.println("compare_same=" + compareThree(Ok("same"), Ok("same"), Ok("digest-b")));
		Sys.println("compare_err_first=" + compareThree(Err("e-first"), Ok("old"), Ok("digest-c")));
		Sys.println("compare_err_second=" + compareThree(Ok("new"), Err("e-second"), Ok("digest-d")));
		Sys.println("compare_err_third=" + compareThree(Ok("new"), Ok("old"), Err("e-third")));
		Sys.println("inner_named_value=" + innerNamedValue(Ok("outer-payload"), Ok("inner-payload")));
		Sys.println("inner_named_value_err=" + innerNamedValue(Ok("outer-payload"), Err("boom")));
		Sys.println("pair_ok=" + pairOk(Ok("first-ok"), Ok("second-ok")));
		Sys.println("pair_ok_err=" + pairOk(Ok("first-ok"), Err("nope")));
		Sys.println("three_payloads=" + combineThree(Ok("alpha"), Ok("beta"), Ok("gamma")));
		Sys.println("three_payloads_err=" + combineThree(Ok("alpha"), Err("nope"), Ok("gamma")));
		Sys.println("nested_boxes=" + combineBoxes(Wrap("left"), Wrap("right")));
		Sys.println("nested_boxes_empty=" + combineBoxes(Wrap("left"), Empty));
		Sys.println("boxes_guard_eq=" + compareBoxesGuard(Wrap("same"), Wrap("same")));
		Sys.println("boxes_guard_diff=" + compareBoxesGuard(Wrap("outer-val"), Wrap("inner-val")));
		Sys.println("boxes_guard_none=" + compareBoxesGuard(Wrap("outer-val"), Empty));
		Sys.println("nested_cf_boxes=" + nestedControlFlowBoxes(Hold("first"), Hold("second")));
		Sys.println("nested_cf_boxes_fallback=" + nestedControlFlowBoxes(Hold("first"), EmptySlot));
		Sys.println("closure_outer_payload=" + closureShadowsOuterPayload(Ok("outer-c"), Ok("second-c")));
		Sys.println("closure_cf_payload=" + closureShadowsControlFlow(Ok("outer-cf"), Ok("second-cf")));
		Sys.println("unused_inner_outer_value=" + unusedInnerWithOuterValue(Hold("ignored"), "outer-param"));
		Sys.println("unused_inner_outer_empty=" + unusedInnerWithOuterValue(EmptySlot, "outer-param"));
		Sys.println("mutate_cf_eq=" + mutateBoxesGuard(Wrap("same"), Wrap("same"), true));
		Sys.println("mutate_cf_eq_noflag=" + mutateBoxesGuard(Wrap("same"), Wrap("same"), false));
		Sys.println("mutate_cf_diff=" + mutateBoxesGuard(Wrap("outer-m"), Wrap("inner-m"), true));
		Sys.println("mutate_switch_eq=" + mutateSwitchTriBox(Hold("same"), Hold("same")));
		Sys.println("mutate_switch_diff=" + mutateSwitchTriBox(Hold("outer-s"), Hold("inner-s")));
		Sys.println("mutate_rec_eq=" + mutateRecordFieldGuard(WrapRec({count: 2, label: "a"}), WrapRec({count: 2, label: "b"})));
		Sys.println("mutate_rec_diff=" + mutateRecordFieldGuard(WrapRec({count: 3, label: "x"}), WrapRec({count: 7, label: "y"})));
		Sys.println("mutate_rec_compound=" + mutateRecordCompoundGuard(WrapRec({count: 4, label: "c"}), WrapRec({count: 4, label: "d"})));
	}

	/** Tuple switch with guard comparing two outer `Ok` payloads against each other. */
	public static function compareThree(current:Outcome<String, String>, previous:Outcome<String, String>, digestResult:Outcome<String, String>):String {
		return switch [current, previous, digestResult] {
			case [Ok(same), Ok(before), Ok(_)] if (same == before): "unchanged:" + same;
			case [Ok(_), Ok(_), Ok(digest)]: "advance:" + digest;
			case [Err(error), _, _] | [_, Err(error), _] | [_, _, Err(error)]: "err:" + error;
		};
	}

	/** Inner Haxe binder explicitly named `value` must not shadow outer synthesized `value`. */
	public static function innerNamedValue(first:Outcome<String, String>, second:Outcome<String, String>):String {
		return switch [first, second] {
			case [Ok(outer), Ok(value)]: outer + "/" + value;
			case [Err(error), _] | [_, Err(error)]: "err:" + error;
		};
	}

	/** Pair tuple switch (`haxe.elixir.codex-4v2h` l_pair / az6): both Ok payloads must remain distinct. */
	public static function pairOk(first:Outcome<String, String>, second:Outcome<String, String>):String {
		return switch [first, second] {
			case [Ok(x), Ok(y)]: x + ":" + y;
			case [Err(error), _] | [_, Err(error)]: "err:" + error;
		};
	}

	/** Three-deep nested match reading all three `Ok` payloads. */
	public static function combineThree(first:Outcome<String, String>, second:Outcome<String, String>, third:Outcome<String, String>):String {
		return switch [first, second, third] {
			case [Ok(left), Ok(middle), Ok(right)]: left + ":" + middle + ":" + right;
			case _: "other";
		};
	}

	/** Nested switch on a two-constructor enum using the same payload name `value`. */
	public static function combineBoxes(left:Box, right:Box):String {
		return switch [left, right] {
			case [Wrap(first), Wrap(second)]: first + "+" + second;
			case [Wrap(first), Empty]: first + "+empty";
			case [Empty, _]: "empty";
		};
	}

	/** Guarded pair switch lowered via `ControlFlowBuilder` where fallback declares inner `value`. */
	public static function compareBoxesGuard(left:Box, right:Box):String {
		return switch [left, right] {
			case [Wrap(value), Wrap(inner)] if (value == inner): "eq:" + value;
			case [Wrap(same), Wrap(value)]: same + "/" + value;
			case _: "none";
		};
	}

	/** Nested single-arm `ControlFlowBuilder` switches with colliding `value` binders. */
	public static function nestedControlFlowBoxes(left:TriBox, right:TriBox):String {
		return switch (left) {
			case Hold(outer):
				switch (right) {
					case Hold(value): outer + "|" + value;
					case _: outer + "|other";
				}
			case _: "none";
		};
	}

	/** Closure parameter `value` reading an outer `SwitchBuilder` `Ok` payload must not shadow it. */
	public static function closureShadowsOuterPayload(first:Outcome<String, String>, second:Outcome<String, String>):String {
		return switch [first, second] {
			case [Ok(outer), Ok(secondVal)]:
				final combine = (value:String) -> outer + ":" + value + ":" + secondVal;
				combine("closure");
			case [Err(error), _] | [_, Err(error)]: "err:" + error;
		};
	}

	/** Closure capturing payloads extracted through `ControlFlowBuilder` must keep binders live. */
	public static function closureShadowsControlFlow(first:Outcome<String, String>, second:Outcome<String, String>):String {
		return switch [first, second] {
			case [Ok(outer), Ok(secondVal)]:
				final combine = (value:String) -> outer + ":" + value + ":" + secondVal;
				combine("closure");
			case _: "other";
		};
	}

	/** Unused `ControlFlowBuilder` payload must stay wildcard and preserve outer `value` param. */
	public static function unusedInnerWithOuterValue(box:TriBox, value:String):String {
		return switch (box) {
			case Hold(_): "hold:" + value;
			case _: "other:" + value;
		};
	}

	/** Reassigning and compound-assigning a redirected `ControlFlowBuilder` binder must rebind it. */
	public static function mutateBoxesGuard(left:Box, right:Box, addQuery:Bool):String {
		return switch [left, right] {
			case [Wrap(value), Wrap(inner)] if (value == inner):
				value = value + "!";
				value += "#";
				if (addQuery) {
					value = value + "?";
				}
				"eq:" + value;
			case [Wrap(same), Wrap(value)]:
				value = value + "~";
				same + "/" + value;
			case _: "none";
		};
	}

	/** Reassigning a redirected `SwitchBuilder` binder on an exhaustive switch must rebind it. */
	public static function mutateSwitchTriBox(left:TriBox, right:TriBox):String {
		return switch [left, right] {
			case [Hold(value), Hold(inner)] if (value == inner):
				value = value + "!";
				value += "@";
				"eq:" + value;
			case [Hold(same), Hold(value)]:
				same + "/" + value;
			case [EmptySlot, _] | [_, EmptySlot]: "empty";
			case [ClosedSlot, _] | [_, ClosedSlot]: "closed";
		};
	}

	/** Mutating fields on a redirected pattern binder must update the redirected Elixir variable. */
	public static function mutateRecordFieldGuard(left:RecBox, right:RecBox):String {
		return switch [left, right] {
			case [WrapRec(value), WrapRec(inner)] if (value.count == inner.count):
				value.count = value.count + 10;
				value.label = value.label + "!";
				"eq:" + value.label + ":" + value.count;
			case [WrapRec(same), WrapRec(value)]:
				same.label + ":" + same.count + "/" + value.label + ":" + value.count;
			case _: "none";
		};
	}

	/** Compound field update (`+=`) on a redirected pattern binder must update the redirected variable. */
	public static function mutateRecordCompoundGuard(left:RecBox, right:RecBox):String {
		return switch [left, right] {
			case [WrapRec(value), WrapRec(inner)] if (value.count == inner.count):
				value.count += 5;
				"eq:" + value.label + ":" + value.count;
			case [WrapRec(same), WrapRec(value)]:
				same.label + "/" + value.label;
			case _: "none";
		};
	}
}
