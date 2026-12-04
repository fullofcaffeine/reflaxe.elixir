class Main {
	static function lp5(xs:Array<Int>):String {
		var total = 0;
		var marks = "";
		for (x in xs) {
			var row = 0;
			for (y in xs) {
				var m = if (x == y) {
					row += 10;
					total++;
					"=";
				} else if (x < y) {
					row++;
					"<";
				} else ">";
				marks += m;
			}
			total += row;
		}
		return total + "/" + marks;
	}

	static function mt2(c:Bool):String {
		var arr = [1, 2, 3];
		if (c) {
			var last = arr.pop();
			arr.push(last * 10);
		}
		return arr.join(",");
	}

	static function mt3(c:Bool):String {
		var arr = [1, 2, 3];
		var r = if (c) {
			var n = arr.push(4);
			n;
		} else 0;
		return r + "/" + arr.join(",");
	}

	static function mt10(c:Bool):String {
		var arr = [1, 2, 3];
		var r = if (c) {
			arr.push(4);
			arr.length;
		} else {
			arr.shift();
			-1;
		};
		return r + "/" + arr.join(",");
	}

	static function popShiftEmptyAndLoops():String {
		var empty:Array<Int> = [];
		var p0 = empty.pop();
		var s0 = empty.shift();

		var q = [10, 20, 30, 40];
		var first = q.shift();
		var last = q.pop();
		q.unshift(5);
		var newLen = q.push(99);

		var popped:Array<Int> = [];
		var work = [1, 2, 3];
		while (work.length > 0) {
			var v = work.pop();
			popped.push(v);
		}

		var shifted:Array<Int> = [];
		var work2 = [4, 5, 6];
		for (_ in 0...2) {
			var v = work2.shift();
			shifted.push(v);
		}

		var nested = [1, 2];
		var nestedLen = nested.push(nested.push(3));

		var pushExpr = [10];
		var exprSum = pushExpr.push(20) + pushExpr.push(30);

		var listElemArr = [1];
		var listElemLens = [listElemArr.push(2), listElemArr.push(3)];

		var grid = [[for (j in 0...3) j], [for (j in 0...3) 3 + j], [for (j in 0...3) 6 + j]];
		var gridStr = grid.map(r -> r.join(",")).join(";");

		var blockArr = [10];
		var blockVal = {
			var extra = 20;
			blockArr.push(extra);
			extra + 1;
		};

		var tmpPop = [7, 8].pop();
		var tmpShift = [7, 8].shift();
		var tmpPush = [7, 8].push(9);

		return (p0 == null) + "|" + (s0 == null) + "|" + first + ":" + last + ":" + newLen + ":" + q.join(",") + "|" + popped.join(",") + "|"
			+ shifted.join(",") + ":" + work2.join(",") + "|" + nestedLen + ":" + nested.join(",") + "|" + exprSum + ":" + pushExpr.join(",") + "|"
			+ listElemLens.join(",") + ":" + listElemArr.join(",") + "|" + gridStr + "|" + blockVal + ":" + blockArr.join(",") + "|" + tmpPop + ":"
			+ tmpShift + ":" + tmpPush;
	}

	static function main():Void {
		Sys.println("lp5:" + lp5([1, 2, 3]));
		for (c in [true, false]) {
			Sys.println("mt2:" + c + ":" + mt2(c));
			Sys.println("mt3:" + c + ":" + mt3(c));
			Sys.println("mt10:" + c + ":" + mt10(c));
		}
		Sys.println("extra:" + popShiftEmptyAndLoops());
	}
}
