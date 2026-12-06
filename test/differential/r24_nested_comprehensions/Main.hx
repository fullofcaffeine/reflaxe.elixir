// Differential fixture r24_nested_comprehensions, for haxe.elixir.codex-lw0k.
// Nested comprehensions (used as element values, iterables, inside closures,
// across multiple nesting depths, or mixing arrays and maps) must keep their
// accumulator bindings isolated from enclosing reducers and outer temps, and
// unrelated list concatenations inside a reducer element must keep their target.
// Reference: haxe --interp. Run: scripts/test-differential.sh --fixture r24_nested_comprehensions
class Main {
	static function show(label:String, values:Array<Dynamic>):Void {
		Sys.println(label + "=[" + values.map(Std.string).join(",") + "]");
	}

	static function showSorted(label:String, values:Array<Dynamic>):Void {
		var parts = values.map(Std.string);
		parts.sort(Reflect.compare);
		Sys.println(label + "=[" + parts.join(",") + "]");
	}

	static function sumList(values:Array<Int>):Int {
		var total = 0;
		for (v in values)
			total += v;
		return total;
	}

	static function rangeBound(xs:Array<Int>, im:Map<Int, String>, n:Int):Array<Int> {
		return [
			for (i in 0...n)
				for (v in [for (k in im.keys()) k + i * 10])
					v + xs[i] * 100
		];
	}

	static function main():Void {
		var xs = [1, 2, 3];
		var ys = [10, 20];
		var zs = [100, 200];
		var im = [1 => "one", 2 => "two"];

		// 1. Nested multi-clause comprehension used as a value inside an outer comprehension element.
		var c1 = [for (x in xs) [for (y in ys) for (z in ys) x + y + z].length];
		show("c1_nested_len", c1);

		// 2. Nested comprehension element values themselves (not just length).
		var c2 = [for (x in xs) [for (y in ys) for (z in ys) x + y + z][3]];
		show("c2_nested_elem", c2);

		// 3. Three-level deep nested comprehensions.
		var c3 = [
			for (a in [1, 2]) [for (b in ys) [for (c in zs) for (d in [5, 6]) a + b + c + d].length].join(":")
		];
		show("c3_three_levels", c3);

		// 4. Two sibling nested comprehensions inside the same outer comprehension element.
		var c4 = [
			for (x in xs) [for (y in ys) for (z in ys) x + y + z].length + [for (y in ys) for (z in zs) x * y + z][0]
		];
		show("c4_sibling_nested", c4);

		// 5. Nested multi-clause comprehension inside a closure returned by an outer comprehension.
		var c5Fns = [for (x in xs)() -> [for (y in ys) for (z in ys) x + y + z]];
		show("c5_closure_nested_0", c5Fns[0]());
		show("c5_closure_nested_2", c5Fns[2]());

		// 6. Nested comprehension inside a closure returned by a Map.keys() comprehension.
		var c6Fns = [for (k in im.keys())() -> [for (y in ys) for (z in ys) k * 1000 + y + z]];
		var c6Totals = [for (fn in c6Fns) fn()[0]];
		showSorted("c6_keys_closure_nested", c6Totals);

		// 7. Runtime-bounded range with comprehension as iterable of an inner clause.
		showSorted("c7_runtime_range_iter", rangeBound([1, 2], im, 2));

		// 8. Nested Map comprehension inside an Array comprehension and vice versa.
		var c8MapInArr = [
			for (x in xs) {
				var inner = [for (y in ys) y => x * 100 + y];
				inner.get(10) + inner.get(20);
			}
		];
		show("c8_map_in_arr", c8MapInArr);

		var c9ArrInMap = [for (x in xs) x => [for (y in ys) for (z in ys) x + y + z].length];
		show("c9_arr_in_map", [c9ArrInMap.get(1), c9ArrInMap.get(2), c9ArrInMap.get(3)]);

		var c10MapInMap = [for (x in [1, 2]) x => [for (y in ys) y => x * 100 + y]];
		show("c10_map_in_map", [
			c10MapInMap.get(1).get(10),
			c10MapInMap.get(1).get(20),
			c10MapInMap.get(2).get(10),
			c10MapInMap.get(2).get(20)
		]);

		// 9. Unrelated list concat inside an outer comprehension element must keep its own left operand.
		var prefix = [9, 8];
		var c11ConcatInElem = [for (x in xs) prefix.concat([x]).join("-")];
		show("c11_concat_in_elem", c11ConcatInElem);

		// 10. Reducer assigning `acc = other.concat([x])` must not be rewritten into self-append.
		var c12Acc = [0];
		for (x in xs)
			c12Acc = prefix.concat([x]);
		show("c12_assign_other_concat", c12Acc);

		// 11. Non-list reducer using `other.concat([x])` or a singleton `[x]` literal must not
		// be rewritten into `Enum.concat(acc, ...)`.
		var c13Total = 0;
		for (x in xs) {
			var s = prefix.concat([x]).join("-");
			c13Total += s.length;
		}
		Sys.println("c13_int_acc_concat=" + c13Total);

		var c14Total = 0;
		for (x in xs)
			c14Total += sumList([x]);
		Sys.println("c14_int_acc_singleton=" + c14Total);

		// 12. Chained self-concat inside a reducer preserves both appends.
		var c15Chained:Array<Int> = [];
		for (x in xs)
			c15Chained = c15Chained.concat([x]).concat([x * 10]);
		show("c15_chained_concat", c15Chained);
	}
}
