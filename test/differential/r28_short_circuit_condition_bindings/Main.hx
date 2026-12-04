// Differential fixture r28_short_circuit_condition_bindings (haxe.elixir.codex-fa6s).
// Bindings on the right side of short-circuit `||` and `&&` (value assignments,
// nested comparisons/calls, ternaries, chained short-circuits, loops, blocks,
// and nil-guard `try`/`switch` shapes) must preserve short-circuit order and
// export updated outer locals without Elixir warnings.
// Reference: haxe --interp. Run: scripts/test-differential.sh --fixture r28_short_circuit_condition_bindings

typedef Pair = {
	final a:Int;
	final b:Int;
}

typedef Mut = {
	var a:Int;
	var b:Int;
}

enum Opt {
	Some(k:Int);
	None;
}

class Main {
	static function run(name:String, f:Void->Dynamic) {
		try {
			Sys.println(name + "=" + Std.string(f()));
		} catch (e:Dynamic) {
			Sys.println(name + " THREW");
		}
	}

	static function find(x:Int):Null<Pair> {
		return x > 0 ? {a: x, b: 2} : null;
	}

	static function findMut(x:Int):Null<Mut> {
		return x > 0 ? {a: x, b: 2} : null;
	}

	static function checkBool(b:Bool):Bool {
		return b;
	}

	static function valOrPostIncr(flag:Bool, x:Int):Int {
		var n = 2;
		var ok = flag || x == n++;
		return n * 100 + (ok ? 5 : 1);
	}

	static function valAndPostIncr(flag:Bool, x:Int):Int {
		var n = 2;
		var ok = flag && x == n++;
		return n * 100 + (ok ? 5 : 1);
	}

	static function valOrAssign(flag:Bool, x:Int):Int {
		var n = 2;
		var ok = flag || (n = x) > 0;
		return n * 100 + (ok ? 5 : 1);
	}

	static function valAndPlusAssign(flag:Bool, x:Int):Int {
		var n = 2;
		var ok = flag && (n += x) > 3;
		return n * 100 + (ok ? 5 : 1);
	}

	static function tailReturnOr(flag:Bool, x:Int):Bool {
		var n = 2;
		return flag || x == n++;
	}

	static function earlyReturnOr(early:Bool, flag:Bool, x:Int):Int {
		var n = 2;
		if (early)
			return (flag || x == n++) ? n * 100 + 5 : n * 100 + 1;
		return n;
	}

	static function nestedCmpOr(flag:Bool, x:Int):Int {
		var n = 2;
		var r = 0;
		if ((flag || x == n++) == true)
			r = 5;
		else
			r = 1;
		return n * 100 + r;
	}

	static function nestedCallOr(flag:Bool, x:Int):Int {
		var n = 2;
		var r = 0;
		if (checkBool(flag || x == n++))
			r = 5;
		else
			r = 1;
		return n * 100 + r;
	}

	static function nestedTernaryOr(flag:Bool, x:Int):Int {
		var n = 2;
		final r = ((flag || x == n++) == true) ? 5 : 1;
		return n * 100 + r;
	}

	static function orderedStrictBinary(flag:Bool, x:Int):Int {
		var n = 2;
		final r = n * 10 + (checkBool(flag || x == n++) ? 5 : 1);
		return n * 1000 + r;
	}

	static function chainedTwoVars(a:Bool, x:Int, y:Int):Int {
		var n = 2;
		var m = 5;
		var ok = a || (x == n++ && y == m++);
		return n * 1000 + m * 10 + (ok ? 1 : 0);
	}

	static function chainedSameVar(a:Bool, x:Int, y:Int):Int {
		var n = 2;
		var ok = a || (x == n++ && y == n++);
		return n * 100 + (ok ? 5 : 1);
	}

	static function bothSidesShortCircuit(a:Bool, b:Bool):Int {
		var x = 10;
		var y = 20;
		var ok = (a && (x = 1) > 0) || (b && (y = 2) > 0);
		return x * 1000 + y * 10 + (ok ? 1 : 0);
	}

	static function leftAssignReadByRight(seed:Int):Int {
		var n = 1;
		var m = 2;
		var ok = (n = n + seed) > 10 || n == m++;
		return n * 1000 + m * 10 + (ok ? 1 : 0);
	}

	static function blockLocalNotExported(flag:Bool):Int {
		var n = 2;
		var ok = flag || {
			var step = 10;
			n += step;
			n > 5;
		};
		return n * 100 + (ok ? 5 : 1);
	}

	static function blockIfMutation(flag:Bool, cond:Bool):Int {
		var n = 2;
		var ok = flag || {
			if (cond)
				n = 9;
			n > 5;
		};
		return n * 100 + (ok ? 5 : 1);
	}

	static function valueNilGuardPostIncr(x:Int):Int {
		var n = 2;
		final v = find(x);
		final ok = v == null || v.a == n++;
		return n * 100 + (ok ? 5 : 1);
	}

	static function nilGuardNullPostIncr(x:Int):Int {
		var n = 2;
		var r = 0;
		final v = find(x);
		if (v == null || v.a == n++)
			r = 1;
		else
			r = v.b;
		return n * 100 + r;
	}

	static function nilGuardNullTernary(x:Int):Int {
		var n = 2;
		final v = find(x);
		final r = (v == null || v.a == n++) ? 1 : v.b;
		return n * 100 + r;
	}

	static function nilGuardNullFieldIncr(x:Int):Int {
		final v = findMut(x);
		var r = 0;
		if (v == null || v.a++ == v.b)
			r = 1;
		else
			r = v.b;
		return (v == null ? 0 : v.a * 100) + r;
	}

	// Regression: `try` inside `head == null || try { head.a == 2; } catch (e:Int) { false; }`
	// must NOT run when `head == null`. If NilGuardFieldAccessCaseNarrowTransforms
	// inverted `try` ahead of `head == null`, `head.a` would raise an uncaught KeyError
	// (because catch only matches Int) instead of short-circuiting to -1.
	static function nilGuardTryShortCircuit(x:Int):Int {
		final head = find(x);
		if (head == null || try {
			head.a == 2;
		} catch (_:Int) {
			false;
		}) {
			return -1;
		}
		return head.a;
	}

	static function nilGuardSwitchShortCircuit(x:Int, opt:Opt):Int {
		final head = find(x);
		if (head == null || switch (opt) {
				case Some(k): head.a == k;
				case None: false;
			}) {
			return -1;
			}
		return head.a;
	}

	static function forLoopShortCircuit():Int {
		var acc = 0;
		var trues = 0;
		for (i in 0...4) {
			var ok = (i == 0) || (acc += i) > 2;
			if (ok)
				trues++;
		}
		return acc * 10 + trues;
	}

	static function whileLoopNestedShortCircuit():Int {
		var i = 0;
		var n = 0;
		var sum = 0;
		while (((i < 1) || (n++ < 2)) == true && i < 5) {
			sum += i * 10 + n;
			i++;
		}
		return sum * 100 + n;
	}

	static function tryAssignInOr(flag:Bool):Int {
		var n = 2;
		var ok = flag || try {
			n = 10;
			true;
		} catch (_:Dynamic) {
			false;
		};
		return n * 100 + (ok ? 5 : 1);
	}

	static function tryPostIncrInOr(flag:Bool):Int {
		var n = 2;
		var ok = flag || try {
			n++ == 2;
		} catch (_:Dynamic) {
			false;
		};
		return n * 100 + (ok ? 5 : 1);
	}

	static function orderedBlockWithControlFlow(cond:Bool):Int {
		var n = 2;
		var m = 1;
		var r = n + {
			var dummy = m++;
			if (cond)
				n = 10;
			n + dummy;
		};
		return n * 100 + m * 10 + r;
	}

	static function underscoreUserLocalOr(flag:Bool, x:Int):Int {
		var _n = 2;
		var ok = flag || x == _n++;
		return _n * 100 + (ok ? 5 : 1);
	}

	static function parenthesizedTailReturn(flag:Bool, x:Int):Bool {
		var n = 2;
		return (flag || x == n++);
	}

	static function main() {
		run("valOrF", () -> valOrPostIncr(false, 2));
		run("valOrT", () -> valOrPostIncr(true, 2));
		run("valAndT", () -> valAndPostIncr(true, 2));
		run("valAndF", () -> valAndPostIncr(false, 2));
		run("valOrAssignF", () -> valOrAssign(false, 5));
		run("valOrAssignT", () -> valOrAssign(true, 5));
		run("valAndPlusT", () -> valAndPlusAssign(true, 5));
		run("valAndPlusF", () -> valAndPlusAssign(false, 5));
		run("tailReturnF", () -> tailReturnOr(false, 2));
		run("tailReturnT", () -> tailReturnOr(true, 9));
		run("earlyReturnEF", () -> earlyReturnOr(true, false, 2));
		run("earlyReturnET", () -> earlyReturnOr(true, true, 2));
		run("earlyReturnN", () -> earlyReturnOr(false, false, 2));
		run("nestedCmpF", () -> nestedCmpOr(false, 2));
		run("nestedCmpT", () -> nestedCmpOr(true, 2));
		run("nestedCallF", () -> nestedCallOr(false, 2));
		run("nestedCallT", () -> nestedCallOr(true, 2));
		run("nestedTernaryF", () -> nestedTernaryOr(false, 2));
		run("nestedTernaryT", () -> nestedTernaryOr(true, 2));
		run("orderedStrictF", () -> orderedStrictBinary(false, 2));
		run("orderedStrictT", () -> orderedStrictBinary(true, 2));
		run("chainedTwoT", () -> chainedTwoVars(true, 2, 5));
		run("chainedTwoMiss", () -> chainedTwoVars(false, 9, 5));
		run("chainedTwoHit", () -> chainedTwoVars(false, 2, 5));
		run("chainedSameT", () -> chainedSameVar(true, 2, 3));
		run("chainedSameMiss", () -> chainedSameVar(false, 9, 3));
		run("chainedSameHit", () -> chainedSameVar(false, 2, 3));
		run("bothTF", () -> bothSidesShortCircuit(true, false));
		run("bothFT", () -> bothSidesShortCircuit(false, true));
		run("bothFF", () -> bothSidesShortCircuit(false, false));
		run("leftAssignHigh", () -> leftAssignReadByRight(15));
		run("leftAssignEq", () -> leftAssignReadByRight(2));
		run("leftAssignMiss", () -> leftAssignReadByRight(3));
		run("blockLocalF", () -> blockLocalNotExported(false));
		run("blockLocalT", () -> blockLocalNotExported(true));
		run("blockIfFT", () -> blockIfMutation(false, true));
		run("blockIfFF", () -> blockIfMutation(false, false));
		run("blockIfTF", () -> blockIfMutation(true, true));
		run("valNilGuard0", () -> valueNilGuardPostIncr(0));
		run("valNilGuard2", () -> valueNilGuardPostIncr(2));
		run("valNilGuard3", () -> valueNilGuardPostIncr(3));
		run("nilNullPost0", () -> nilGuardNullPostIncr(0));
		run("nilNullPost2", () -> nilGuardNullPostIncr(2));
		run("nilNullPost3", () -> nilGuardNullPostIncr(3));
		run("nilNullTern0", () -> nilGuardNullTernary(0));
		run("nilNullTern2", () -> nilGuardNullTernary(2));
		run("nilNullTern3", () -> nilGuardNullTernary(3));
		run("nilNullField0", () -> nilGuardNullFieldIncr(0));
		run("nilNullField2", () -> nilGuardNullFieldIncr(2));
		run("nilTry0", () -> nilGuardTryShortCircuit(0));
		run("nilTry2", () -> nilGuardTryShortCircuit(2));
		run("nilTry3", () -> nilGuardTryShortCircuit(3));
		run("nilSwitch0", () -> nilGuardSwitchShortCircuit(0, Some(2)));
		run("nilSwitch2", () -> nilGuardSwitchShortCircuit(2, Some(2)));
		run("nilSwitch3", () -> nilGuardSwitchShortCircuit(3, Some(2)));
		run("nilSwitchNone", () -> nilGuardSwitchShortCircuit(3, None));
		run("forLoopSC", () -> forLoopShortCircuit());
		run("whileLoopSC", () -> whileLoopNestedShortCircuit());
		run("tryAssignOrF", () -> tryAssignInOr(false));
		run("tryAssignOrT", () -> tryAssignInOr(true));
		run("tryPostIncrOrF", () -> tryPostIncrInOr(false));
		run("tryPostIncrOrT", () -> tryPostIncrInOr(true));
		run("orderedBlockT", () -> orderedBlockWithControlFlow(true));
		run("orderedBlockF", () -> orderedBlockWithControlFlow(false));
		run("underscoreOrF", () -> underscoreUserLocalOr(false, 2));
		run("underscoreOrT", () -> underscoreUserLocalOr(true, 2));
		run("parenTailRetF", () -> parenthesizedTailReturn(false, 2));
		run("parenTailRetT", () -> parenthesizedTailReturn(true, 2));
	}
}
