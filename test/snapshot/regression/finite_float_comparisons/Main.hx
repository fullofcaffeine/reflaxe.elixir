class Main {
	// Proven-finite comparisons: must emit native Elixir ==, !=, <, <=, >, >=.
	public static function intVsLiteralEq(n:Int):Bool {
		return n == 1.5;
	}

	public static function intVsLiteralNeq(n:Int):Bool {
		return n != 1.5;
	}

	public static function intVsLiteralLt(n:Int):Bool {
		return n < 1.5;
	}

	public static function intVsLiteralLte(n:Int):Bool {
		return n <= 1.5;
	}

	public static function intVsLiteralGt(n:Int):Bool {
		return n > 1.5;
	}

	public static function intVsLiteralGte(n:Int):Bool {
		return n >= 1.5;
	}

	public static function literalNegOrder():Bool {
		return -1.5 < 0.0;
	}

	public static function branchFiniteOrder(flag:Bool):Bool {
		return (flag ? 1.0 : 2.5) < 2.0;
	}

	public static function nullableIntEq(n:Null<Int>):Bool {
		return n == 1.5;
	}

	public static function sideEffectOrder(tag:String):String {
		var order:Array<String> = [];
		var ltResult = ({
			order.push(tag + ":L");
			1.5;
		}) < ({
			order.push(tag + ":R");
			2.5;
		});
		return order.join(",") + ":" + (ltResult ? "true" : "false");
	}

	// Non-proven / sentinel-capable comparisons: must retain Reflaxe.Elixir.HaxeFloat.*.
	public static function unknownFloatEq(x:Float):Bool {
		return x == 1.5;
	}

	public static function unknownFloatLt(x:Float):Bool {
		return x < 1.5;
	}

	public static function nullableIntLt(n:Null<Int>):Bool {
		return n < 1.5;
	}

	public static function dynamicEq(v:Dynamic):Bool {
		return v == 1.5;
	}

	public static function nanSelfEq():Bool {
		return Math.NaN == Math.NaN;
	}

	public static function nanSelfNeq():Bool {
		return Math.NaN != Math.NaN;
	}

	public static function infinityGt():Bool {
		return Math.POSITIVE_INFINITY > 1.5;
	}

	public static function divisionEq(a:Int, b:Int):Bool {
		return (a / b) == 1.5;
	}

	public static function floatAddLt(a:Float, b:Float):Bool {
		return (a + b) < 1.5;
	}

	public static function parsedFloatEq(s:String):Bool {
		return Std.parseFloat(s) == 1.5;
	}

	public static function main():Void {
		// Keep all exported probes reachable under -dce full.
		var checks:Array<Bool> = [
			intVsLiteralEq(1),
			intVsLiteralNeq(2),
			intVsLiteralLt(1),
			intVsLiteralLte(1),
			intVsLiteralGt(2),
			intVsLiteralGte(2),
			literalNegOrder(),
			branchFiniteOrder(true),
			nullableIntEq(null),
			unknownFloatEq(1.5),
			unknownFloatLt(1.0),
			nullableIntLt(null),
			dynamicEq(1.5),
			nanSelfEq(),
			nanSelfNeq(),
			infinityGt(),
			divisionEq(3, 2),
			floatAddLt(0.5, 0.5),
			parsedFloatEq("1.5")
		];
		var _order = sideEffectOrder("init");
		var _count = checks.length;
	}
}
