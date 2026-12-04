// Differential fixture r29_tuple_inline_assignments (haxe.elixir.codex-c0o.13).
// Assignments inside enum-constructor / tuple arguments (e.g. `Cont(items = items.concat([i]))`,
// `Pair(x, x = 2)`, `Pair(x = 1, x = 2)`) must preserve both the outer variable rebinding
// and left-to-right argument evaluation order.
// Reference: haxe --interp. Run: scripts/test-differential.sh --fixture r29_tuple_inline_assignments

enum Box {
	Cont(xs:Array<Int>);
	Pair(first:Int, second:Int);
	ArrPair(first:Array<Int>, second:Array<Int>);
	Empty;
}

class Main {
	static function describe(b:Box):String {
		return switch (b) {
			case Cont(xs): "C:" + xs.join(",");
			case Pair(a, b): "P:" + a + ":" + b;
			case ArrPair(a, b): "A:" + a.join(",") + "|" + b.join(",");
			case Empty: "empty";
		};
	}

	static function enumContTernary(n:Int):String {
		var items:Array<Int> = [];
		var last = Empty;
		for (i in 0...n) {
			var r = (i % 2 == 0) ? Cont(items = items.concat([i])) : last;
			last = r;
		}
		return items.join(",") + "|" + describe(last);
	}

	static function enumContSwitch(n:Int):String {
		var items:Array<Int> = [];
		var seen:Array<String> = [];
		for (i in 0...n) {
			var r = switch (i % 2) {
				case 0: Cont(items = items.concat([i]));
				default: Empty;
			};
			seen.push(describe(r));
		}
		return items.join(",") + "|" + seen.join("/");
	}

	static function enumContParen(n:Int):String {
		var items:Array<Int> = [];
		var r = Cont((items = items.concat([n])));
		return items.join(",") + "|" + describe(r);
	}

	static function pairOrderReadThenAssign():String {
		var x = 10;
		var p = Pair(x, x = 20);
		return describe(p) + ":" + x;
	}

	static function pairOrderAssignThenAssign():String {
		var x = 10;
		var p = Pair(x = 1, x = 2);
		return describe(p) + ":" + x;
	}

	static function pairOrderIndependentAssign():String {
		var x = 1;
		var y = 2;
		var p = Pair(x = 10, y = 20);
		return describe(p) + ":" + x + ":" + y;
	}

	static function id(v:Int):Int {
		return v;
	}

	static function arrPairSequentialConcat():String {
		var items:Array<Int> = [0];
		var p = ArrPair(items = items.concat([1]), items = items.concat([2]));
		return describe(p) + "|" + items.join(",");
	}

	static function pairBinaryInlineAssign():String {
		var x = 10;
		var p1 = Pair((x = 1) + 2, x);
		var y = 10;
		var p2 = Pair(y, (y = 1) + 2);
		var z = 10;
		var p3 = Pair((z = 1) + 2, (z = z + 1) + 3);
		return describe(p1) + ":" + x + "/" + describe(p2) + ":" + y + "/" + describe(p3) + ":" + z;
	}

	static function pairCallAndListInlineAssign():String {
		var x = 5;
		var p1 = Pair(id(x = 9), x);
		var y = 5;
		var p2 = Pair(y, id(y = 9));
		var a = 1;
		var p3 = ArrPair([a = 2], [a]);
		var b = 1;
		var p4 = ArrPair([b], [b = 2]);
		var c = 1;
		var p5 = Cont([c = 7]);
		return describe(p1) + ":" + x + "/" + describe(p2) + ":" + y + "/" + describe(p3) + ":" + a + "/" + describe(p4) + ":" + b + "/" + describe(p5)
			+ ":" + c;
	}

	static function pairSwitchAndIfInlineAssign(n:Int, c:Bool):String {
		var x = 10;
		var p1 = Pair(x, switch (n) {
			case 0: x = 1;
			case 1: x = 2;
			default: x = 3;
		});
		var y = 10;
		var p2 = Pair(y, if (c) (y = 1) + 2 else 0);
		return describe(p1) + ":" + x + "/" + describe(p2) + ":" + y;
	}

	static function liveTupleElemLocalCollision():String {
		var tuple_elem_1 = 42;
		var x = 10;
		var p1 = Pair(x, x = 20);
		var y = 3;
		var p2 = Pair(y + 1, y = 7);
		return tuple_elem_1 + "|" + describe(p1) + ":" + x + "|" + describe(p2) + ":" + y;
	}

	static function main() {
		Sys.println("contTernary:" + enumContTernary(4));
		Sys.println("contTernaryOdd:" + enumContTernary(3));
		Sys.println("contSwitch:" + enumContSwitch(4));
		Sys.println("contParen:" + enumContParen(7));
		Sys.println("readAssign:" + pairOrderReadThenAssign());
		Sys.println("assignAssign:" + pairOrderAssignThenAssign());
		Sys.println("indepAssign:" + pairOrderIndependentAssign());
		Sys.println("arrPair:" + arrPairSequentialConcat());
		Sys.println("binAssign:" + pairBinaryInlineAssign());
		Sys.println("callListAssign:" + pairCallAndListInlineAssign());
		Sys.println("switchIf0T:" + pairSwitchAndIfInlineAssign(0, true));
		Sys.println("switchIf1F:" + pairSwitchAndIfInlineAssign(1, false));
		Sys.println("switchIf9T:" + pairSwitchAndIfInlineAssign(9, true));
		Sys.println("liveTupleElem:" + liveTupleElemLocalCollision());
	}
}
