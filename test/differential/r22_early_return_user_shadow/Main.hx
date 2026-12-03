// Differential fixture r22_early_return_user_shadow, for haxe.elixir.codex-5dy4.
// A user-named match binder (`case Ok(value):`), switch-arm `var value`, or `if`-branch
// `var value` shadows an outer variable or parameter when EarlyReturnIfElse (or loop
// lowering) moves statements after the switch/if into the branch.
// Reference: haxe --interp. Run: scripts/test-differential.sh --fixture r22_early_return_user_shadow

enum Res {
	Ok(v:Int);
	Err(msg:String);
}

enum Pair {
	Two(a:Int, b:Int);
	None;
}

enum OrEnum {
	A(v:Int);
	B(v:Int);
	C;
}

enum Wrap {
	Wrap(v:Int);
	Empty;
}

class Main {
	static function run(name:String, f:Void->Dynamic) {
		try {
			Sys.println(name + "=" + Std.string(f()));
		} catch (e:Dynamic) {
			Sys.println(name + " THREW:" + Std.string(e));
		}
	}

	// Shape 1a: match binder `case Ok(value):` with argument named `value`, early return in sibling arm.
	static function s1a_caseArgShadow(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(value):
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1b: match binder `case Ok(value):` with outer local `value`, early return in sibling arm.
	static function s1b_caseLocalShadow(r:Res):String {
		var value = 100;
		var out = "";
		switch (r) {
			case Ok(value):
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1c: value-position switch with match binder and early return in sibling arm.
	static function s1c_valueSwitchShadow(r:Res, value:Int):String {
		var res = switch (r) {
			case Ok(value): "ok:" + value;
			case Err(msg): return "err:" + msg;
		};
		return res + "|outer=" + value;
	}

	// Shape 1d: continuation reads and mutates outer `value` after shadowed match binder.
	static function s1d_caseShadowMutateAfter(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(value):
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		var before = value;
		value = value + 10;
		return out + "|before=" + before + "|after=" + value;
	}

	// Shape 1e: match binder inside a loop with early return and outer accumulator mutation.
	static function s1e_loopCaseShadowMutate(rs:Array<Res>):String {
		var value = 100;
		var sum = 0;
		for (r in rs) {
			switch (r) {
				case Ok(value):
					sum += value;
				case Err(msg):
					return "err:" + msg + "|value=" + value;
			}
			sum += value;
			value += 1;
		}
		return sum + "|value=" + value;
	}

	// Shape 1f: nested switches where outer binds `value` and inner returns early.
	static function s1f_nestedSwitchShadow(r1:Res, r2:Res, value:Int):String {
		var out = "";
		switch (r1) {
			case Ok(value):
				out += "r1:" + value;
				switch (r2) {
					case Ok(x):
						if (x < 0)
							return "neg";
						out += ",r2:" + x;
					case Err(msg):
						return "r2err:" + msg;
				}
			case Err(msg):
				return "r1err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1g: match binder mutated inside arm, outer `value` read after switch.
	static function s1g_caseBinderMutated(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(value):
				value = value * 2;
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1h: conditional early return inside the same arm that binds `value`.
	static function s1h_sameArmEarlyReturn(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(value):
				if (value < 0)
					return "neg:" + value;
				out += "ok:" + value;
			case Err(msg):
				out += "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1i: multi-binder pattern shadowing two outer arguments.
	static function s1i_multiBinder(p:Pair, a:Int, b:Int):String {
		var out = "";
		switch (p) {
			case Two(a, b):
				out = a + "," + b;
			case None:
				return "none:" + a + "," + b;
		}
		return out + "|outer=" + a + "," + b;
	}

	// Shape 1j: closure in continuation captures outer `value`.
	static function s1j_closureInContinuation(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(value):
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		var fn = function() return value * 3;
		return out + "|fn=" + fn();
	}

	// Shape 1k: guarded arms binding `value`, early return in Err arm.
	static function s1k_guardedCaseShadow(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(value) if (value > 0):
				out = "pos:" + value;
			case Ok(value):
				out = "nonpos:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1l: guarded fallback in the same constructor arm reads outer `value`.
	static function s1l_guardedFallbackReadsOuter(r:Res, value:Int):String {
		switch (r) {
			case Ok(value) if (value > 0):
				return "pos:" + value;
			case Ok(_):
				return "fallback:" + value;
			case Err(msg):
				return "err:" + msg;
		}
	}

	// Shape 1m: outer `value` read before and after switch.
	static function s1m_outerReadBeforeAndAfter(r:Res, value:Int):String {
		var out = "start:" + value;
		switch (r) {
			case Ok(value):
				out += ",ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1n: switch inside `if` branch with early return in `else`.
	static function s1n_switchInsideIfThenContinuation(cond:Bool, r:Res, value:Int):String {
		var out = "";
		if (cond) {
			switch (r) {
				case Ok(value):
					out = "ok:" + value;
				case Err(msg):
					return "err:" + msg;
			}
		} else {
			return "no";
		}
		return out + "|outer=" + value;
	}

	// Shape 1o: OR-pattern binding `value` with early return in sibling arm.
	static function s1o_orPatternShadow(e:OrEnum, value:Int):String {
		var out = "";
		switch (e) {
			case A(value) | B(value):
				out = "ab:" + value;
			case C:
				return "c:" + value;
		}
		return out + "|outer=" + value;
	}

	// Shape 1p: array pattern match binding `value` with early return in default.
	static function s1p_arrayPatternShadow(xs:Array<Int>, value:Int):String {
		var out = "";
		switch (xs) {
			case [value, second]:
				out = value + "," + second;
			default:
				return "other";
		}
		return out + "|outer=" + value;
	}

	// Shape 1q: object pattern match binding `value` with early return in default.
	static function s1q_objectPatternShadow(o:{value:Int, tag:String}, value:Int):String {
		var out = "";
		switch (o) {
			case {value: value, tag: "ok"}:
				out = "ok:" + value;
			default:
				return "other";
		}
		return out + "|outer=" + value;
	}

	// Shape 1r: loop-local `var value` shadowed by switch with `continue` in sibling arm.
	static function s1r_loopLocalContinueShadow(rs:Array<Res>):String {
		var sum = 0;
		for (r in rs) {
			var value = 100;
			switch (r) {
				case Ok(value):
					sum += value;
				case Err(_):
					continue;
			}
			sum += value;
		}
		return "" + sum;
	}

	// Shape 1s: loop-local `var value` shadowed by switch with `break` in sibling arm.
	static function s1s_loopLocalBreakShadow(rs:Array<Res>):String {
		var sum = 0;
		for (r in rs) {
			var value = 100;
			switch (r) {
				case Ok(value):
					sum += value;
				case Err(_):
					break;
			}
			sum += value;
		}
		return "" + sum;
	}

	// Shape 1t: loop accumulator `value` shadowed by switch binder without early return.
	static function s1t_loopSwitchNoEarlyReturn(rs:Array<Res>):String {
		var value = 100;
		var sum = 0;
		for (r in rs) {
			switch (r) {
				case Ok(value):
					sum += value;
				case Err(_):
			}
			sum += value;
			value += 1;
		}
		return sum + "|value=" + value;
	}

	// Shape 1u: nested same-name `Ok(value)` inside `Ok(value)` with early returns.
	static function s1u_nestedSameNameBinders(r1:Res, r2:Res, value:Int):String {
		var part = "";
		switch (r1) {
			case Ok(value):
				var inner = switch (r2) {
					case Ok(value): "r2:" + value;
					case Err(msg): return "r2err:" + msg;
				};
				part = "r1:" + value + "," + inner;
			case Err(msg):
				return "r1err:" + msg;
		}
		return part + "|outer=" + value;
	}

	// Shape 1v: closure containing `return` inside a non-early-return switch.
	static function s1v_closureReturnInsideSwitch(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(value):
				var f = function() {
					return value + 1;
				};
				out = "ok:" + f();
			case Err(msg):
				out = "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 1w: bindNormalResult distributes continuation into a non-returning inner switch inside value-position `if` (local + arg).
	static function s1w_bindNormalIfSwitchLocal(cond:Bool, w:Wrap):String {
		var value = 100;
		var res = if (cond) {
			switch (w) {
				case Wrap(value): "wrap:" + value;
				case Empty: "empty";
			}
		} else {
			return "early";
		};
		return res + "|outer=" + value;
	}

	static function s1w_bindNormalIfSwitchArg(cond:Bool, w:Wrap, value:Int):String {
		var res = if (cond) {
			switch (w) {
				case Wrap(value): "wrap:" + value;
				case Empty: "empty";
			}
		} else {
			return "early";
		};
		return res + "|outer=" + value;
	}

	// Shape 1x: bindNormalResult distributes continuation through value-position `switch` into non-returning inner `switch`.
	static function s1x_bindNormalNestedSwitch(r1:Res, w:Wrap):String {
		var value = 100;
		var res = switch (r1) {
			case Ok(_):
				switch (w) {
					case Wrap(value): "wrap:" + value;
					case Empty: "empty";
				}
			case Err(m):
				return "err:" + m;
		};
		return res + "|outer=" + value;
	}

	// Shape 1y: bindNormalResult block RHS with preceding early return followed by non-returning switch.
	static function s1y_bindNormalBlockSwitch(stop:Bool, w:Wrap):String {
		var value = 100;
		var res = {
			if (stop)
				return "stopped";
			switch (w) {
				case Wrap(value): "wrap:" + value;
				case Empty: "empty";
			}
		};
		return res + "|outer=" + value;
	}

	// Shape 1z: bindNormalResult via OpAssign + else-if chain + inside a for loop.
	static function s1z_bindNormalAssignAndLoop(ws:Array<Wrap>, mode:Int):String {
		var sum = 0;
		for (w in ws) {
			var value = 100;
			var res = 0;
			res = if (mode == 0) {
				return "zero";
			} else if (mode == 1) {
				switch (w) {
					case Wrap(value): value;
					case Empty: 0;
				}
			} else {
				return "other";
			};
			sum += res + value;
		}
		return "" + sum;
	}

	// Shape 2a: `var value` inside a switch arm with early return in sibling arm (arg `value`).
	static function s2a_varInArmArgShadow(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(x):
				var value = x * 10;
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 2b: `var value` inside a switch arm with early return in sibling arm (local `value`).
	static function s2b_varInArmLocalShadow(r:Res):String {
		var value = 100;
		var out = "";
		switch (r) {
			case Ok(x):
				var value = x * 10;
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 2c: `var value = value + 5` inside switch arm reads outer `value` in initializer.
	static function s2c_varInArmInitReadsOuter(r:Res, value:Int):String {
		var out = "";
		switch (r) {
			case Ok(x):
				var value = value + x;
				out = "ok:" + value;
			case Err(msg):
				return "err:" + msg;
		}
		return out + "|outer=" + value;
	}

	// Shape 3a: `var value` inside an `if` branch with early return in `else` (arg `value`).
	static function s3a_varInIfArgShadow(cond:Bool, value:Int):String {
		var out = "";
		if (cond) {
			var value = 999;
			out = "in:" + value;
		} else {
			return "early:" + value;
		}
		return out + "|outer=" + value;
	}

	// Shape 3b: `var value` inside an `if` branch with early return in `else` (local `value`).
	static function s3b_varInIfLocalShadow(cond:Bool):String {
		var value = 100;
		var out = "";
		if (cond) {
			var value = 999;
			out = "in:" + value;
		} else {
			return "early:" + value;
		}
		return out + "|outer=" + value;
	}

	// Shape 3c: `var value` inside an `if` branch with conditional early return inside same branch.
	static function s3c_varInIfSameBranchReturn(cond:Bool, stop:Bool, value:Int):String {
		var out = "";
		if (cond) {
			var value = 999;
			if (stop)
				return "stop:" + value;
			out = "in:" + value;
		}
		return out + "|outer=" + value;
	}

	// Shape 3d: outer `value` read before nested `{ var value = 999; }` in `if` with early return.
	static function s3d_readOuterBeforeShadowInIf(cond:Bool, value:Int):String {
		var out = "";
		if (cond) {
			out = "pre:" + value;
			{
				var value = 999;
				out += ",in:" + value;
			}
		} else {
			return "early";
		}
		return out + "|outer=" + value;
	}

	// Shape 3e: `var value = value + 5` inside `if` branch with early return in `else`.
	static function s3e_varInIfInitReadsOuter(cond:Bool, value:Int):String {
		var out = "";
		if (cond) {
			var value = value + 5;
			out = "in:" + value;
		} else {
			return "early";
		}
		return out + "|outer=" + value;
	}

	// Shape 4: loop and catch binder controls with early return.
	static function s4a_forLoopShadowEarlyReturn(xs:Array<Int>, value:Int):String {
		var sum = 0;
		for (value in xs) {
			if (value < 0)
				return "neg:" + value;
			sum += value;
		}
		return sum + "|outer=" + value;
	}

	static function s4b_keyValLoopEarlyReturn(m:Map<String, Int>, k:String, v:Int):String {
		var sum = 0;
		for (k => v in m) {
			if (v < 0)
				return "neg:" + k;
			sum += v;
		}
		return sum + "|outer=" + k + ":" + v;
	}

	static function s4c_catchShadowEarlyReturn(value:Int):String {
		var out = "";
		try {
			throw "boom";
		} catch (value:String) {
			if (value == "skip")
				return "skipped";
			out = "caught:" + value;
		}
		return out + "|outer=" + value;
	}

	static function main() {
		run("s1a", () -> s1a_caseArgShadow(Ok(7), 100));
		run("s1b", () -> s1b_caseLocalShadow(Ok(7)));
		run("s1c", () -> s1c_valueSwitchShadow(Ok(7), 100));
		run("s1d", () -> s1d_caseShadowMutateAfter(Ok(7), 100));
		run("s1e", () -> s1e_loopCaseShadowMutate([Ok(7), Ok(3)]));
		run("s1f", () -> s1f_nestedSwitchShadow(Ok(7), Ok(5), 100));
		run("s1g", () -> s1g_caseBinderMutated(Ok(7), 100));
		run("s1h", () -> s1h_sameArmEarlyReturn(Ok(7), 100));
		run("s1i", () -> s1i_multiBinder(Two(7, 8), 100, 200));
		run("s1j", () -> s1j_closureInContinuation(Ok(7), 100));
		run("s1k_pos", () -> s1k_guardedCaseShadow(Ok(7), 100));
		run("s1k_zero", () -> s1k_guardedCaseShadow(Ok(0), 100));
		run("s1l_pos", () -> s1l_guardedFallbackReadsOuter(Ok(7), 100));
		run("s1l_zero", () -> s1l_guardedFallbackReadsOuter(Ok(0), 100));
		run("s1m", () -> s1m_outerReadBeforeAndAfter(Ok(7), 100));
		run("s1n", () -> s1n_switchInsideIfThenContinuation(true, Ok(7), 100));
		run("s1o_a", () -> s1o_orPatternShadow(A(7), 100));
		run("s1o_b", () -> s1o_orPatternShadow(B(9), 100));
		run("s1p", () -> s1p_arrayPatternShadow([7, 8], 100));
		run("s1q", () -> s1q_objectPatternShadow({value: 7, tag: "ok"}, 100));
		run("s1r", () -> s1r_loopLocalContinueShadow([Ok(7), Err("x"), Ok(3)]));
		run("s1s", () -> s1s_loopLocalBreakShadow([Ok(7), Err("x"), Ok(3)]));
		run("s1t", () -> s1t_loopSwitchNoEarlyReturn([Ok(7), Ok(3)]));
		run("s1u", () -> s1u_nestedSameNameBinders(Ok(7), Ok(5), 100));
		run("s1v", () -> s1v_closureReturnInsideSwitch(Ok(7), 100));
		run("s1w_local", () -> s1w_bindNormalIfSwitchLocal(true, Wrap(7)));
		run("s1w_arg", () -> s1w_bindNormalIfSwitchArg(true, Wrap(7), 100));
		run("s1x", () -> s1x_bindNormalNestedSwitch(Ok(1), Wrap(7)));
		run("s1y", () -> s1y_bindNormalBlockSwitch(false, Wrap(7)));
		run("s1z", () -> s1z_bindNormalAssignAndLoop([Wrap(7), Wrap(3)], 1));
		run("s2a", () -> s2a_varInArmArgShadow(Ok(7), 100));
		run("s2b", () -> s2b_varInArmLocalShadow(Ok(7)));
		run("s2c", () -> s2c_varInArmInitReadsOuter(Ok(7), 100));
		run("s3a", () -> s3a_varInIfArgShadow(true, 100));
		run("s3b", () -> s3b_varInIfLocalShadow(true));
		run("s3c", () -> s3c_varInIfSameBranchReturn(true, false, 100));
		run("s3d", () -> s3d_readOuterBeforeShadowInIf(true, 100));
		run("s3e", () -> s3e_varInIfInitReadsOuter(true, 100));
		run("s4a", () -> s4a_forLoopShadowEarlyReturn([2, 3], 100));
		run("s4b", () -> s4b_keyValLoopEarlyReturn(["a" => 2, "b" => 3], "outer_k", 100));
		run("s4c", () -> s4c_catchShadowEarlyReturn(100));
	}
}
