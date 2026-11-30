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
		Sys.println("nested_boxes_if=" + combineBoxesIf(Wrap("first"), Wrap("second")));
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

	/** Nested `if` enum-index checks on a two-constructor enum (`ControlFlowBuilder` path). */
	public static function combineBoxesIf(left:Box, right:Box):String {
		if (left.match(Wrap(_))) {
			var outerText = switch (left) {
				case Wrap(value): value;
				case Empty: "";
			};
			if (right.match(Wrap(_))) {
				return switch (right) {
					case Wrap(value): outerText + "|" + value;
					case Empty: outerText;
				};
			}
		}
		return "none";
	}
}
