enum Res {
	Ok(value:Int);
	Error(reason:String);
}

@:keep
class Main {
	static function run(label:String, f:() -> String):Void {
		Sys.println(label + ": " + f());
	}

	// Probe pe1: increment before an early-return check in an indexed array for loop.
	public static function pe1(xs:Array<Int>):String {
		var n = 0;
		for (x in xs) {
			n++;
			if (x > 5)
				return "no:" + n;
		}
		return "n" + n;
	}

	// Probe pe2: local binding + increment before an early-return check in a for loop.
	public static function pe2(xs:Array<Int>):String {
		var n = 0;
		for (x in xs) {
			final ok = x < 5;
			n++;
			if (!ok)
				return "no:" + n;
		}
		return "n" + n;
	}

	// Probe lp12: value-position switch mutating another accumulator + increment before early return.
	public static function lp12(names:Array<String>):String {
		var seen = false;
		var n = 0;
		for (name in names) {
			final ok = switch name {
				case "order":
					seen = true;
					name.length > 0;
				case _:
					name.length > 0;
			};
			n++;
			if (!ok)
				return "no:" + n;
		}
		var tail = seen ? "seen" : "unseen";
		return tail + n;
	}

	// Probe lc6: loop-local variable shadowed by a switch binder + accumulator append read by the early-return check.
	public static function lc6(rs:Array<Res>):String {
		var log = "";
		for (r in rs) {
			var value = 100;
			final ok = switch r {
				case Ok(value):
					value > 0;
				case Error(_):
					value = value + 1;
					false;
			};
			log += value + ",";
			if (!ok && log.length > 16)
				return "stop:" + log;
		}
		return log;
	}

	// While loop with statements updating state before an early-return check.
	public static function whilePreReturn(xs:Array<Int>):String {
		var i = 0;
		var n = 0;
		while (i < xs.length) {
			final x = xs[i];
			i++;
			n += 1;
			if (x > 5)
				return "stop:" + n;
		}
		return "n" + n;
	}

	// Non-indexed while loop (Stream.iterate lowering) with updates before an early-return check.
	public static function trueWhilePreReturn(start:Int, limit:Int):String {
		var v = start;
		var n = 0;
		while (v < limit) {
			n++;
			v = v * 2 + 1;
			if (v > 10)
				return "stop:" + n + "/" + v;
		}
		return "done:" + n + "/" + v;
	}

	// Numeric range loop with statement before an early-return check.
	public static function rangePreReturn(limit:Int):String {
		var total = 0;
		for (i in 0...limit) {
			total += i + 1;
			if (total > 5)
				return "stop:" + total;
		}
		return "t" + total;
	}

	// Multiple sequential accumulator updates before an early-return check.
	public static function multiUpdatePreReturn(xs:Array<Int>):String {
		var total = 0;
		for (x in xs) {
			total += x;
			total *= 2;
			if (total > 10)
				return "stop:" + total;
		}
		return "t" + total;
	}

	public static function main():Void {
		run("pe1a", () -> pe1([1, 2, 3]));
		run("pe1b", () -> pe1([1, 7, 3]));
		run("pe2a", () -> pe2([1, 2, 3]));
		run("pe2b", () -> pe2([1, 5, 3]));
		run("lp12a", () -> lp12(["a", "order", "b"]));
		run("lp12b", () -> lp12(["a", "x", "b"]));
		run("lp12c", () -> lp12(["order", "", "b"]));
		run("lc6a", () -> lc6([Ok(3), Error("bad"), Ok(9)]));
		run("lc6b", () -> lc6([Error("a"), Error("b"), Error("c"), Error("d"), Error("e"), Ok(1)]));
		run("whileA", () -> whilePreReturn([1, 2, 3]));
		run("whileB", () -> whilePreReturn([1, 8, 3]));
		run("trueWhileA", () -> trueWhilePreReturn(1, 6));
		run("trueWhileB", () -> trueWhilePreReturn(1, 20));
		run("rangeA", () -> rangePreReturn(2));
		run("rangeB", () -> rangePreReturn(5));
		run("multiA", () -> multiUpdatePreReturn([1, 1]));
		run("multiB", () -> multiUpdatePreReturn([2, 3, 4]));
	}
}
