// Differential fixture r23_while_test_assignment, for haxe.elixir.codex-q8f.
// Assignments and updates inside `while` and `do-while` tests (including under `&&`,
// `||`, and `!`, as well as compound updates, post-increment, break, continue, and
// early return) must survive into the body, the next iteration, and code after the loop.
// Reference: haxe --interp. Run: scripts/test-differential.sh --fixture r23_while_test_assignment
class Main {
	static function run(name:String, f:Void->Dynamic) {
		try {
			Sys.println(name + "=" + Std.string(f()));
		} catch (e:Dynamic) {
			Sys.println(name + " THREW:" + Std.string(e));
		}
	}

	static function get(m:Map<String, Int>, k:String):Int {
		var v = m.get(k);
		return v == null ? 0 : v;
	}

	// Shape 1: exact q8f example — short-circuit `&&` with assignment in while test.
	static function w1_shortCircuitAndAssign(m:Map<String, Int>, keys:Array<String>):String {
		var i = 0;
		var n = 0;
		var v = 7;
		while (i < keys.length && (v = get(m, keys[i])) != 0) {
			n += v;
			i++;
		}
		return n + ":" + v + ":" + i;
	}

	// Shape 2a: exact q8f example — direct `while ((v = m.get(keys[i])) != null)` without `&&`.
	static function w2a_directNullableMapAssign(m:Map<String, Int>, keys:Array<String>):String {
		var i = 0;
		var sum = 0;
		var v:Null<Int> = 99;
		while ((v = m.get(keys[i])) != null) {
			sum += v;
			i++;
		}
		return sum + ":" + Std.string(v) + ":" + i;
	}

	// Shape 2b: guarded nullable Map lookup in while test.
	static function w2b_guardedNullableMapAssign(m:Map<String, Int>, keys:Array<String>):String {
		var i = 0;
		var sum = 0;
		var v:Null<Int> = 99;
		while (i < keys.length && (v = m.get(keys[i])) != null) {
			sum += v;
			i++;
		}
		return sum + ":" + Std.string(v) + ":" + i;
	}

	// Shape 2c: direct while test assignment with ternary RHS.
	static function w2c_directTestAssign(xs:Array<Int>):String {
		var i = 0;
		var sum = 0;
		var v = 99;
		while ((v = (i < xs.length ? xs[i] : 0)) != 0) {
			sum += v;
			i++;
		}
		return sum + ":" + v + ":" + i;
	}

	// Shape 3a: mutations ONLY in test (body mutates nothing).
	static function w3a_onlyTestMutates(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		while ((v = xs[i++]) != 0) {
			if (v < 0)
				break;
		}
		return v + ":" + i;
	}

	// Shape 3b: short-circuit guard before post-increment in while test.
	static function w3b_shortCircuitPostInc(xs:Array<Int>):String {
		var i = 0;
		var n = 0;
		while (i < xs.length && xs[i++] != 0) {
			n++;
		}
		return n + ":" + i;
	}

	// Shape 4: short-circuit `||` assignment in while test.
	static function w4_shortCircuitOrAssign(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var out = "";
		while (i < xs.length && (xs[i] == 1 || (v = xs[i]) > 2)) {
			out += v + ",";
			i++;
		}
		return out + "|v=" + v + "|i=" + i;
	}

	// Shape 5a: negated test assignment `!((v = ...) == 0)`.
	static function w5a_negatedTestAssign(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var sum = 0;
		while (i < xs.length && !((v = xs[i]) == 0)) {
			sum += v;
			i++;
		}
		return sum + ":" + v + ":" + i;
	}

	// Shape 5b: chained `&&` with assignment in middle and read on right.
	static function w5b_chainedAndMiddleAssign(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var sum = 0;
		while (i < xs.length && (v = xs[i]) != 0 && v < 100) {
			sum += v;
			i++;
		}
		return sum + ":" + v + ":" + i;
	}

	// Shape 5c: two assignments in `&&` test (short-circuit stops before second).
	static function w5c_twoTestAssigns(xs:Array<Int>, ys:Array<Int>):String {
		var i = 0;
		var a = -1;
		var b = -1;
		var sum = 0;
		while (i < xs.length && (a = xs[i]) != 0 && (b = ys[i]) != 0) {
			sum += a + b;
			i++;
		}
		return sum + ":" + a + ":" + b + ":" + i;
	}

	// Shape 5d: compound assignment `+=` in while test.
	static function w5d_compoundTestAssign(step:Int, limit:Int):String {
		var v = 0;
		var out = "";
		while ((v += step) < limit) {
			out += v + ",";
		}
		return out + "|v=" + v;
	}

	// Shape 6a: do-while with assignment in test.
	static function w6a_doWhileTestAssign(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var out = "";
		do {
			out += v + ",";
			i++;
		} while (i < xs.length && (v = xs[i]) != 0);
		return out + "|v=" + v + "|i=" + i;
	}

	// Shape 6b: do-while where condition is initially false (body still runs once and test updates `v`).
	static function w6b_doWhileRunsOnce(xs:Array<Int>):String {
		var i = 0;
		var v = 42;
		var count = 0;
		do {
			count++;
		} while (i < xs.length && (v = xs[i]) > 100);
		return count + ":" + v;
	}

	// Shape 6c: do-while with pure condition (no assignment in test) and stateless body.
	static function w6c_doWhileStatelessOnce():String {
		var log:Array<String> = [];
		do {
			log.push("ran");
		} while (false);
		return log.join(",");
	}

	// Shape 6d: do-while with `continue` (must still evaluate post-test and assign `v`).
	static function w6d_doWhileContinue(xs:Array<Int>):String {
		var i = 0;
		var v = 10;
		var sum = 0;
		do {
			i++;
			if (v == 20)
				continue;
			sum += v;
		} while (i < xs.length && (v = xs[i]) != 0);
		return sum + ":" + v + ":" + i;
	}

	// Shape 6e: do-while with `break` (must not evaluate post-test after break).
	static function w6e_doWhileBreak(xs:Array<Int>):String {
		var i = 0;
		var v = 10;
		var sum = 0;
		do {
			i++;
			if (v == 20)
				break;
			sum += v;
		} while (i < xs.length && (v = xs[i]) != 0);
		return sum + ":" + v + ":" + i;
	}

	// Shape 6f: do-while with early `return` and `continue`.
	static function w6f_doWhileReturnAndContinue(xs:Array<Int>, target:Int):String {
		var i = 0;
		var v = 10;
		var sum = 0;
		do {
			i++;
			if (v == target)
				return "hit:" + v + ":" + sum + ":" + i;
			if (v == 20)
				continue;
			sum += v;
		} while (i < xs.length && (v = xs[i]) != 0);
		return "end:" + sum + ":" + v + ":" + i;
	}

	// Shape 7a: while with test assignment and early `return`.
	static function w7a_whileTestAssignReturn(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var sum = 0;
		while (i < xs.length && (v = xs[i]) != 0) {
			if (v == 20)
				return "found:" + v + ":" + sum;
			sum += v;
			i++;
		}
		return "done:" + sum + ":" + v;
	}

	// Shape 7b: while with test assignment and `continue`.
	static function w7b_whileTestAssignContinue(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var sum = 0;
		while (i < xs.length && (v = xs[i]) != 0) {
			i++;
			if (v == 20)
				continue;
			sum += v;
		}
		return sum + ":" + v + ":" + i;
	}

	// Shape 7c: while with test assignment and `break` (`v` keeps value from test after break).
	static function w7c_whileTestAssignBreak(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var sum = 0;
		while (i < xs.length && (v = xs[i]) != 0) {
			if (v == 20)
				break;
			sum += v;
			i++;
		}
		return sum + ":" + v + ":" + i;
	}

	// Shape 8: nested while loops both assigning in their tests.
	static function w8_nestedWhileTestAssigns(rows:Array<Array<Int>>):String {
		var r = 0;
		var row:Array<Int> = [];
		var total = 0;
		var lastCell = -1;
		while (r < rows.length && (row = rows[r]).length > 0) {
			var c = 0;
			var cell = -1;
			while (c < row.length && (cell = row[c]) != 0) {
				total += cell;
				c++;
			}
			lastCell = cell;
			r++;
		}
		return total + ":" + lastCell + ":" + r + ":" + row.length;
	}

	// Shape 9: closure inside while body captures the value assigned by the test on each iteration.
	static function w9_closureCapturesTestAssign(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var fns:Array<Void->Int> = [];
		while (i < xs.length && (v = xs[i]) != 0) {
			var snap = v;
			fns.push(function() return snap * 2);
			i++;
		}
		var out:Array<String> = [];
		for (f in fns)
			out.push("" + f());
		return out.join(",") + "|v=" + v;
	}

	// Shape 10a: returning do-while where every path returns (no unreachable post-condition clause).
	static function w10a_doWhileAlwaysReturn(xs:Array<Int>):String {
		var i = 0;
		var v = 77;
		do {
			i++;
			return i + ":" + v;
		} while (i < xs.length && (v = xs[i]) != 0);
		return "unreachable";
	}

	// Shape 10b: returning do-while where if/else branches both return.
	static function w10b_doWhileIfElseBothReturn(xs:Array<Int>, flag:Bool):String {
		var i = 0;
		var v = 77;
		do {
			i++;
			if (flag)
				return "t:" + v;
			else
				return "f:" + i;
		} while (i < xs.length && (v = xs[i]) != 0);
		return "unreachable";
	}

	// Shape 11: block-valued while condition with local `var` before short-circuit `&&` assignment.
	static function w11_blockVarWithAndInside(xs:Array<Int>):String {
		var i = 0;
		var v = 99;
		var sum = 0;
		while ({
			var idx = i;
			idx < xs.length && (v = xs[idx]) != 0;
		}) {
			sum += v;
			i++;
		}
		return sum + ":" + v + ":" + i;
	}

	// Shape 12: non-tail receiver mutation (`m.set`) inside block-valued while condition under `&&`.
	static function w12_mapSetInCondBlock(keys:Array<String>):String {
		var m:Map<String, Int> = new Map();
		var i = 0;
		while (i < keys.length && {
			m.set(keys[i], i + 1);
			true;
		}) {
			i++;
		}
		return Std.string(m.get("a")) + ":" + Std.string(m.get("b")) + ":" + i;
	}

	static function main() {
		var m = ["a" => 10, "b" => 34, "c" => 0, "d" => 5];
		run("w1", () -> w1_shortCircuitAndAssign(m, ["a", "b", "c", "d"]));
		run("w1_end", () -> w1_shortCircuitAndAssign(m, ["a", "b"]));
		run("w2a", () -> w2a_directNullableMapAssign(["a" => 10, "b" => 20], ["a", "b", "c"]));
		run("w2b", () -> w2b_guardedNullableMapAssign(["a" => 10, "b" => 20], ["a", "b", "c"]));
		run("w2c", () -> w2c_directTestAssign([10, 20, 0, 5]));
		run("w3a", () -> w3a_onlyTestMutates([10, 20, 0, 5]));
		run("w3b", () -> w3b_shortCircuitPostInc([10, 20, 0, 5]));
		run("w3b_all", () -> w3b_shortCircuitPostInc([10, 20]));
		run("w4", () -> w4_shortCircuitOrAssign([1, 5, 1, 2, 9]));
		run("w5a", () -> w5a_negatedTestAssign([10, 20, 0, 5]));
		run("w5b", () -> w5b_chainedAndMiddleAssign([10, 20, 150, 5]));
		run("w5c_a", () -> w5c_twoTestAssigns([1, 0, 3], [10, 20, 30]));
		run("w5c_b", () -> w5c_twoTestAssigns([1, 2, 3], [10, 0, 30]));
		run("w5d", () -> w5d_compoundTestAssign(3, 10));
		run("w6a", () -> w6a_doWhileTestAssign([10, 20, 30, 0, 5]));
		run("w6b", () -> w6b_doWhileRunsOnce([50]));
		run("w6c", () -> w6c_doWhileStatelessOnce());
		run("w6d", () -> w6d_doWhileContinue([10, 20, 30, 0, 5]));
		run("w6e", () -> w6e_doWhileBreak([10, 20, 30, 0, 5]));
		run("w6f_hit", () -> w6f_doWhileReturnAndContinue([10, 20, 30, 0, 5], 30));
		run("w6f_miss", () -> w6f_doWhileReturnAndContinue([10, 20, 30, 0, 5], 99));
		run("w7a_hit", () -> w7a_whileTestAssignReturn([10, 20, 30]));
		run("w7a_miss", () -> w7a_whileTestAssignReturn([10, 30, 0, 5]));
		run("w7b", () -> w7b_whileTestAssignContinue([10, 20, 30, 0, 5]));
		run("w7c", () -> w7c_whileTestAssignBreak([10, 20, 30, 0, 5]));
		run("w8", () -> w8_nestedWhileTestAssigns([[1, 2, 0, 9], [3, 4], []]));
		run("w9", () -> w9_closureCapturesTestAssign([5, 7, 0, 9]));
		run("w10a", () -> w10a_doWhileAlwaysReturn([10, 20, 0]));
		run("w10b_t", () -> w10b_doWhileIfElseBothReturn([10, 20, 0], true));
		run("w10b_f", () -> w10b_doWhileIfElseBothReturn([10, 20, 0], false));
		run("w11", () -> w11_blockVarWithAndInside([10, 20, 0, 5]));
		run("w12", () -> w12_mapSetInCondBlock(["a", "b"]));
	}
}
