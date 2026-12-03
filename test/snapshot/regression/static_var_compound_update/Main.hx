class Counter {
	public static var total:Int = 10;
	public static var camelCounter:Int = 0;

	public static function addTotal(delta:Int):Void {
		total += delta;
	}
}

class Main {
	static var sink:Int = 0;
	static var log:String = "";
	static var bits:Int = 1;
	static var count:Int = 0;
	static var frac:Float = 1.5;

	static function addVoid(delta:Int):Void {
		sink += delta;
	}

	static function callVoidGuarded(x:Null<Int>):Int {
		sink = 0;
		if (x != null && x > 0) {
			addVoid(x * 10);
		} else {
			addVoid(1);
		}
		return sink;
	}

	static function callVoidPlain(x:Null<Int>):Int {
		sink = 0;
		if (x != null && x > 0) {
			addVoid(x * 10);
		}
		return sink;
	}

	static function callVoidSplit(x:Null<Int>):Int {
		sink = 0;
		var ok = x != null && x > 0;
		if (ok) {
			addVoid(x * 10);
		} else {
			addVoid(1);
		}
		return sink;
	}

	static function bumpSink():Int {
		sink = 100;
		return 5;
	}

	static function compoundOps():String {
		sink = 10;
		var r1 = (sink += 7);
		sink -= 3;
		sink *= 2;
		sink %= 9;
		frac = 9.0;
		frac /= 2.0;
		log = "a";
		log += "-b";
		log += "-c";
		bits = 1;
		bits |= 4;
		bits <<= 1;
		bits &= 10;
		bits ^= 2;
		bits >>= 1;
		bits >>>= 1;
		return r1 + ":" + sink + ":" + frac + ":" + log + ":" + bits;
	}

	static function rhsSideEffectOrder():String {
		sink = 1;
		var res = (sink += bumpSink());
		return res + ":" + sink;
	}

	static function incDecOps():String {
		count = 0;
		var shortCircuit = (count++ == 0 && ++count == 2);
		var reflaxeStaticPrev = 99;
		var afterShort = count++;
		var a = count++;
		var b = ++count;
		var pair = count++ * 10 + count++;
		var c = count--;
		var d = --count;
		frac = 1.5;
		var f1 = frac++;
		var f2 = ++frac;
		var f3 = frac--;
		var f4 = --frac;
		return shortCircuit + ":" + reflaxeStaticPrev + ":" + afterShort + ":" + a + ":" + b + ":" + pair + ":" + c + ":" + d + ":" + count + ":" + f1 + ":"
			+ f2 + ":" + f3 + ":" + f4 + ":" + frac;
	}

	static function controlFlowAndClosure():String {
		sink = 0;
		for (i in 1...5) {
			sink += i;
		}
		var j = 0;
		while (j < 3) {
			sink += 10;
			j++;
		}
		switch (sink) {
			case 40:
				sink += 2;
			default:
				sink += 999;
		}
		var bump = function():Void {
			sink += 8;
		};
		bump();
		return Std.string(sink);
	}

	static function crossClassStatic():String {
		Counter.total = 10;
		Counter.addTotal(5);
		Counter.total += 2;
		var prev = Counter.total++;
		var next = ++Counter.total;
		Counter.camelCounter = 4;
		Counter.camelCounter += 3;
		var camelPrev = Counter.camelCounter++;
		return prev + ":" + next + ":" + Counter.total + ":" + camelPrev + ":" + Counter.camelCounter;
	}

	public static function lines():Array<String> {
		return [
			"guarded_null=" + callVoidGuarded(null),
			"guarded_zero=" + callVoidGuarded(0),
			"guarded_one=" + callVoidGuarded(1),
			"guarded_three=" + callVoidGuarded(3),
			"plain_null=" + callVoidPlain(null),
			"plain_two=" + callVoidPlain(2),
			"split_null=" + callVoidSplit(null),
			"split_four=" + callVoidSplit(4),
			"compound=" + compoundOps(),
			"rhs_order=" + rhsSideEffectOrder(),
			"incdec=" + incDecOps(),
			"control_closure=" + controlFlowAndClosure(),
			"cross_class=" + crossClassStatic()
		];
	}

	static function main():Void {
		for (line in lines()) {
			Sys.println(line);
		}
	}
}
