// Differential fixture r21_binder_nested_switch (haxe.elixir.codex-o2ir).
// Covers match binders named g/g1/g2/_g when a case arm contains a nested switch
// or temp-introducing construct, plus numbered enum binders like RGB(g1, _, g2).
// Reference: haxe --interp. Run: scripts/test-differential.sh --fixture r21_binder_nested_switch
enum Color {
	RGB(r:Int, g:Int, b:Int);
	Gray(g:Int);
}

enum Res {
	Ok(v:Int);
	Error(g:String);
}

enum Pair {
	Pair(left:Int, right:Int);
}

class Main {
	static function run(name:String, f:Void->Dynamic) {
		try {
			Sys.println(name + "=" + Std.string(f()));
		} catch (e:Dynamic) {
			Sys.println(name + " THREW");
		}
	}

	static function mkColor(x:Int):Color
		return x > 2 ? RGB(x, x + 1, x + 2) : Gray(x);

	static function mkRes(ok:Bool, s:String):Res
		return ok ? Ok(s.length) : Error(s);

	static function side(x:Int):Int
		return x + 1;

	static function rgbNestedStringSwitch(x:Int, s:String):String {
		return switch (mkColor(x)) {
			case RGB(_, g, _):
				var t = switch (s.toUpperCase()) {
					case "A": "A" + g;
					case other: other + g;
				};
				t + "/" + g;
			case Gray(g):
				var t = switch (s.toUpperCase()) {
					case "A": "GA" + g;
					case other: "G" + other + g;
				};
				t + "/" + g;
		}
	}

	static function errorNestedSwitch(ok:Bool, s:String, tag:String):String {
		return switch (mkRes(ok, s)) {
			case Ok(v): "ok:" + v;
			case Error(g):
				var t = switch (tag.toUpperCase()) {
					case "X": "X:" + g;
					case other: other + ":" + g;
				};
				t + "|" + g;
		}
	}

	static function captureBinderNestedSwitch(x:Int, s:String):String {
		return switch (side(x)) {
			case 0: "zero";
			case g:
				var t = switch (s.toUpperCase()) {
					case "A": "A" + g;
					case other: other + g;
				};
				t + "/" + g;
		}
	}

	static function arrayPatternNestedSwitch(xs:Array<Int>, s:String):String {
		return switch (xs) {
			case [1, g]:
				var t = switch (s.toUpperCase()) {
					case "A": "A" + g;
					case other: other + g;
				};
				t + "/" + g;
			case [g, g1]:
				var t = switch (side(g)) {
					case 5: "five:" + g + ":" + g1;
					case other: other + ":" + g + ":" + g1;
				};
				t + "/" + g + "/" + g1;
			default:
				"none";
		}
	}

	static function rgbNestedEnumSwitch(x:Int, y:Int):String {
		return switch (mkColor(x)) {
			case RGB(r, g, b):
				var inner = switch (mkColor(y)) {
					case RGB(r2, g2, b2): r2 + g2 + b2;
					case Gray(v): v;
				};
				r + ":" + g + ":" + b + ":" + inner;
			case Gray(g):
				var inner = switch (mkColor(y)) {
					case RGB(_, g2, _): g2;
					case Gray(v): v;
				};
				g + ":" + inner;
		}
	}

	static function rgbNumberedBinders(c:Color):String {
		return switch (c) {
			case RGB(g1, _, g2): g1 + "/" + g2;
			case Gray(g1): "gray:" + g1;
		}
	}

	static function rgbAllThreeTempBinders(c:Color):String {
		return switch (c) {
			case RGB(g, g1, g2): g + "," + g1 + "," + g2;
			case Gray(g2): "gray:" + g2;
		}
	}

	static function rgbUnderscoredBinders(c:Color):String {
		return switch (c) {
			case RGB(_g, _, _g1): _g + ":" + _g1;
			case Gray(_g): "ug:" + _g;
		}
	}

	static function rgbNumberedBindersNestedSwitch(x:Int, s:String):String {
		return switch (mkColor(x)) {
			case RGB(g1, _, g2):
				var t = switch (s.toUpperCase()) {
					case "A": "A:" + g1 + ":" + g2;
					case other: other + ":" + g1 + ":" + g2;
				};
				t + "|" + g1 + "|" + g2;
			case Gray(g2):
				var t = switch (side(g2)) {
					case 2: "two:" + g2;
					case other: other + ":" + g2;
				};
				t + "|" + g2;
		}
	}

	static function rgbNestedTupleSwitch(x:Int, y:Int):String {
		return switch (mkColor(x)) {
			case RGB(_, g, _):
				var t = switch [side(y), side(y + 1)] {
					case [1, _]: "one:" + g;
					case [a, b]: a + "+" + b + ":" + g;
				};
				t + "/" + g;
			case Gray(g):
				var t = switch [side(y), side(y + 1)] {
					case [1, _]: "gone:" + g;
					case [a, b]: a + "+" + b + ":" + g;
				};
				t + "/" + g;
		}
	}

	static function rgbGuardedNestedSwitch(x:Int, s:String):String {
		return switch (mkColor(x)) {
			case RGB(_, g, _) if (g > 10):
				"huge:" + g;
			case RGB(_, g, _) if (g > 4):
				var t = switch (s.toUpperCase()) {
					case "A": "guardA:" + g;
					case other: "guard" + other + ":" + g;
				};
				t + "/" + g;
			case RGB(_, g, _):
				"small:" + g;
			case Gray(g):
				"gray:" + g;
		}
	}

	static function rgbOrPatternNestedSwitch(x:Int, s:String):String {
		return switch (mkColor(x)) {
			case RGB(_, g, _) | Gray(g):
				var t = switch (s.toUpperCase()) {
					case "A": "orA:" + g;
					case other: "or" + other + ":" + g;
				};
				t + "/" + g;
		}
	}

	static function rgbInlineExprNestedSwitch(x:Int, s:String):String {
		return switch (mkColor(x)) {
			case RGB(_, g, _):
				"r=" + (switch (s.toUpperCase()) {
					case "A": "a";
					case other: other;
				}) + "/" + g;
			case Gray(g):
				if (switch (s.toUpperCase()) {
						case "A": true;
						default: false;
					}) "GA/" + g else "GB/" + g;
		}
	}

	static function rgbNestedTryAndClosure(x:Int, s:String):String {
		return switch (mkColor(x)) {
			case RGB(_, g, _):
				var extra = 0;
				try {
					if (s == "throw")
						throw "err";
					extra = g + 10;
				} catch (_:Dynamic) {
					extra = g + 20;
				}
				var f = () -> switch (s.toUpperCase()) {
					case "A": "fnA:" + g;
					case other: "fn" + other + ":" + g;
				};
				f() + "|" + extra + "|" + g;
			case Gray(g):
				var nums = [for (i in 0...g) i];
				nums.join(",") + "|" + g;
		}
	}

	static function rgbExistingLocalGCollision(x:Int, s:String):String {
		var local_g = 100;
		return switch (mkColor(x)) {
			case RGB(_, g, _):
				var t = switch (s.toUpperCase()) {
					case "A": "A";
					case other: other;
				};
				t + ":" + g + ":" + local_g;
			case Gray(g):
				g + ":" + local_g;
		}
	}

	static function siblingArmNestedSwitch(c:Color, s:String):String {
		return switch (c) {
			case RGB(_, g, _): "rgb:" + g;
			case Gray(v):
				var t = switch (s.toUpperCase()) {
					case "A": "A" + v;
					case other: other + v;
				};
				t + "/" + v;
		}
	}

	static function plainBinders(c:Color, p:Pair, xs:Array<Int>, x:Int):String {
		var a = switch (c) {
			case RGB(g, _, _): "slot0:" + g;
			case Gray(g): "g:" + g;
		};
		var b = switch (p) {
			case Pair(g, left): g + ":" + left;
		};
		var d = switch (xs) {
			case [1, g]: g + 10;
			default: 0;
		};
		var e = switch (side(x)) {
			case 0: 0;
			case g: g + 10;
		};
		return a + "|" + b + "|" + d + "|" + e;
	}

	static function main() {
		run("rgbNestedStr1", () -> rgbNestedStringSwitch(5, "b"));
		run("rgbNestedStr2", () -> rgbNestedStringSwitch(5, "a"));
		run("grayNestedStr", () -> rgbNestedStringSwitch(2, "b"));
		run("errorNested", () -> errorNestedSwitch(false, "boom", "b"));
		run("captureNested", () -> captureBinderNestedSwitch(5, "b"));
		run("arrayNested1", () -> arrayPatternNestedSwitch([1, 6], "b"));
		run("arrayNested2", () -> arrayPatternNestedSwitch([4, 9], "b"));
		run("rgbNestedEnum1", () -> rgbNestedEnumSwitch(5, 3));
		run("rgbNestedEnum2", () -> rgbNestedEnumSwitch(2, 3));
		run("rgbNumbered1", () -> rgbNumberedBinders(RGB(10, 20, 30)));
		run("rgbNumbered2", () -> rgbNumberedBinders(Gray(7)));
		run("rgbAllThree1", () -> rgbAllThreeTempBinders(RGB(10, 20, 30)));
		run("rgbAllThree2", () -> rgbAllThreeTempBinders(Gray(7)));
		run("rgbUnderscored1", () -> rgbUnderscoredBinders(RGB(10, 20, 30)));
		run("rgbUnderscored2", () -> rgbUnderscoredBinders(Gray(7)));
		run("rgbNumberedNested1", () -> rgbNumberedBindersNestedSwitch(5, "b"));
		run("rgbNumberedNested2", () -> rgbNumberedBindersNestedSwitch(1, "b"));
		run("rgbTuple1", () -> rgbNestedTupleSwitch(5, 2));
		run("rgbTuple2", () -> rgbNestedTupleSwitch(2, 2));
		run("rgbGuard1", () -> rgbGuardedNestedSwitch(5, "b"));
		run("rgbGuard2", () -> rgbGuardedNestedSwitch(3, "b"));
		run("rgbGuard3", () -> rgbGuardedNestedSwitch(12, "b"));
		run("rgbOr1", () -> rgbOrPatternNestedSwitch(5, "b"));
		run("rgbOr2", () -> rgbOrPatternNestedSwitch(2, "a"));
		run("rgbInline1", () -> rgbInlineExprNestedSwitch(5, "b"));
		run("rgbInline2", () -> rgbInlineExprNestedSwitch(2, "a"));
		run("rgbTryClosure1", () -> rgbNestedTryAndClosure(5, "b"));
		run("rgbTryClosure2", () -> rgbNestedTryAndClosure(5, "throw"));
		run("rgbTryClosure3", () -> rgbNestedTryAndClosure(2, "b"));
		run("rgbLocalGCol", () -> rgbExistingLocalGCollision(5, "b"));
		run("siblingArm1", () -> siblingArmNestedSwitch(RGB(1, 8, 9), "b"));
		run("siblingArm2", () -> siblingArmNestedSwitch(Gray(4), "b"));
		run("plainBinders", () -> plainBinders(RGB(3, 4, 5), Pair(11, 22), [1, 7], 6));
	}
}
