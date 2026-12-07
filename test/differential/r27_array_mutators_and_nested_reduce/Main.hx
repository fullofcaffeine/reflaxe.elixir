class FieldBox {
	public var items:Array<Int>;

	public function new(items:Array<Int>) {
		this.items = items;
	}

	public function pushAndReturnLen(v:Int):Int {
		return this.items.push(v);
	}

	public function mutateAndSummary():String {
		var len = this.items.push(30);
		this.items.unshift(5);
		var last = this.items.pop();
		var first = this.items.shift();
		return len + ":" + last + ":" + first + ":" + this.items.join(",");
	}

	public function pushPop():String {
		var len = this.items.push(this.items.pop());
		return len + ":" + this.items.join(",");
	}

	public function pushShift():String {
		var len = this.items.push(this.items.shift());
		return len + ":" + this.items.join(",");
	}

	public function pushPush():String {
		var len = this.items.push(this.items.push(99));
		return len + ":" + this.items.join(",");
	}

	public function unshiftPop():String {
		this.items.unshift(this.items.pop());
		return this.items.join(",");
	}

	public function pushIfPop(c:Bool):String {
		var len = this.items.push(if (c) this.items.pop() else 99);
		return len + ":" + this.items.join(",");
	}

	public function unshiftIfShift(c:Bool):String {
		this.items.unshift(if (c) this.items.shift() else 99);
		return this.items.join(",");
	}
}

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

	static function returnPush():Int {
		var a = [1, 2, 3];
		return a.push(99);
	}

	static function returnPop():Int {
		var a = [1, 2, 3];
		return a.pop();
	}

	static function returnShift():Int {
		var a = [1, 2, 3];
		return a.shift();
	}

	static function earlyReturnMutators(c:Bool):Int {
		var a = [10, 20];
		if (c)
			return a.pop();
		return a.push(99);
	}

	static function earlyRetValueBlock(c:Bool):Int {
		var a = [1, 2, 3];
		if (c)
			return {
				var bonus = 10;
				a.push(bonus);
			};
		return a.length;
	}

	static function earlyRetIfExpr(c:Bool, d:Bool):Int {
		var a = [10, 20, 30];
		if (c)
			return if (d) a.pop() else a.shift();
		return a.length;
	}

	static function earlyRetSwitch(c:Bool, k:Int):Int {
		var a = [10, 20, 30];
		if (c)
			return switch (k) {
				case 0: a.pop();
				default: a.push(99);
			};
		return a.length;
	}

	static function arrayPrefixOuterBlock():String {
		var array_buf = [1];
		var r = consumeString({
			var tmp = 2;
			array_buf.push(tmp);
			Std.string(tmp + 1);
		});
		return r + ":" + array_buf.join(",");
	}

	static function freshAndSelfUnshift():String {
		var fresh = [1, 2];
		fresh.unshift(0);

		var looped:Array<Int> = [];
		for (i in 0...3)
			looped.unshift(i);

		var aPop = [1, 2, 3];
		aPop.unshift(aPop.pop());

		var aShift = [1, 2, 3];
		aShift.unshift(aShift.shift());

		var aPush = [1, 2];
		aPush.unshift(aPush.push(99));

		var aBlock = [1, 2];
		aBlock.push({
			aBlock.unshift(0);
			99;
		});

		return fresh.join(",")
			+ "|"
			+ looped.join(",")
			+ "|"
			+ aPop.join(",")
			+ "|"
			+ aShift.join(",")
			+ "|"
			+ aPush.join(",")
			+ "|"
			+ aBlock.join(",");
	}

	static function consumeString(s:String):String {
		return "[" + s + "]";
	}

	static function nestedLocalAndCallerBlock():String {
		var outerCount = 0;
		var out = consumeString({
			var localArr = [1];
			localArr.push({
				var tmp = 40;
				outerCount = outerCount + 1;
				tmp + 2;
			});
			localArr.join(",");
		});
		return outerCount + ":" + out;
	}

	static function makeArr():Array<Int> {
		return [1, 2];
	}

	static var staticLog:Array<Int> = [];

	static function staticArrayMutators():String {
		staticLog.push(10);
		staticLog.push(20);
		staticLog.unshift(5);
		if (true)
			staticLog.push(30);
		var len = staticLog.push(40);
		var nestedLen = staticLog.push(staticLog.push(99));
		staticLog.push({
			staticLog.unshift(1);
			50;
		});
		staticLog.unshift(staticLog.push(77));
		var other = [99];
		other.concat(staticLog);
		return len + ":" + nestedLen + ":" + staticLog.join(",");
	}

	static function discardedNonLocalMutators():String {
		makeArr().push(9);
		makeArr().unshift(0);
		return "ok";
	}

	static function main():Void {
		Sys.println("lp5:" + lp5([1, 2, 3]));
		for (c in [true, false]) {
			Sys.println("mt2:" + c + ":" + mt2(c));
			Sys.println("mt3:" + c + ":" + mt3(c));
			Sys.println("mt10:" + c + ":" + mt10(c));
			Sys.println("earlyRet:" + c + ":" + earlyReturnMutators(c));
			Sys.println("earlyRetBlk:" + c + ":" + earlyRetValueBlock(c));
			Sys.println("earlyRetIfT:" + c + ":" + earlyRetIfExpr(c, true));
			Sys.println("earlyRetIfF:" + c + ":" + earlyRetIfExpr(c, false));
			Sys.println("earlyRetSw0:" + c + ":" + earlyRetSwitch(c, 0));
			Sys.println("earlyRetSw1:" + c + ":" + earlyRetSwitch(c, 1));
		}
		Sys.println("retPush:" + returnPush());
		Sys.println("retPop:" + returnPop());
		Sys.println("retShift:" + returnShift());
		Sys.println("unshift:" + freshAndSelfUnshift());
		Sys.println("nestedBlock:" + nestedLocalAndCallerBlock());
		Sys.println("arrayBuf:" + arrayPrefixOuterBlock());
		Sys.println("nonLocal:" + discardedNonLocalMutators());
		Sys.println("staticArr:" + staticArrayMutators());
		var box = new FieldBox([10, 20]);
		Sys.println("boxLen:" + box.pushAndReturnLen(25));
		var box2 = new FieldBox([10, 20]);
		Sys.println("boxMut:" + box2.mutateAndSummary());
		Sys.println("boxPP:" + new FieldBox([1, 2, 3]).pushPop());
		Sys.println("boxPS:" + new FieldBox([1, 2, 3]).pushShift());
		Sys.println("boxPsh:" + new FieldBox([1, 2]).pushPush());
		Sys.println("boxUP:" + new FieldBox([1, 2, 3]).unshiftPop());
		Sys.println("boxIfPopT:" + new FieldBox([1, 2, 3]).pushIfPop(true));
		Sys.println("boxIfPopF:" + new FieldBox([1, 2, 3]).pushIfPop(false));
		Sys.println("boxIfShiftT:" + new FieldBox([1, 2, 3]).unshiftIfShift(true));
		Sys.println("boxIfShiftF:" + new FieldBox([1, 2, 3]).unshiftIfShift(false));
		Sys.println("extra:" + popShiftEmptyAndLoops());
	}
}
