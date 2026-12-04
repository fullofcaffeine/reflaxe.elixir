enum MaybeStr {
	None;
	Some(v:String);
}

class SelfBox {
	public var prefix:String;
	public var items:Array<String>;

	public function new(prefix:String, items:Array<String>) {
		this.prefix = prefix;
		this.items = items;
	}

	public function withSelfParam(self:String):String {
		return this.prefix + ":" + self;
	}

	public function withSelfLocal():String {
		var self = "loc";
		return this.prefix + ":" + self;
	}

	public function mutateOwnItems():String {
		this.items[0] += "!";
		this.items[1] = this.items[1] + "?";
		return this.items.join(",");
	}

	public function mutateOwnItemsChained():String {
		this.items[0] = (this.items[1] = "same");
		return this.items.join(",");
	}
}

class Main {
	static function s2(self:String):String {
		return "x" + self;
	}

	static function readSelfField(self:{a:Int, b:String}):String {
		return self.a + ":" + self.b;
	}

	static function enumLoopControl(o:MaybeStr, items:Array<String>):String {
		var out = "";
		for (item in items) {
			out += switch (o) {
				case Some(v): "some " + item + ";";
				case None: "none " + item + ";";
			};
		}
		return out;
	}

	static function whilePrintControl(n:Int):Void {
		var i = 0;
		var acc = "";
		while (i < n) {
			acc += Std.string(i);
			Sys.println("wp:" + i + ":" + acc);
			i++;
		}
	}

	static function nestedWhilePrint(rows:Int, cols:Int):Void {
		var r = 0;
		var total = 0;
		while (r < rows) {
			var c = 0;
			while (c < cols) {
				total += 1;
				if (c == 1 && r == 1) {
					c++;
					continue;
				}
				Sys.println("nw:" + r + "," + c + "=" + total);
				c++;
			}
			r++;
		}
		Sys.println("nw_done:" + r + ":" + total);
	}

	static function main() {
		// 1. Parameter/local/binder named `self` must not be rewritten to `struct`
		Sys.println("self_static:" + s2("a"));
		Sys.println("self_field:" + readSelfField({a: 7, b: "ok"}));
		var box = new SelfBox("pre", ["p", "q"]);
		Sys.println("self_method_param:" + box.withSelfParam("arg"));
		Sys.println("self_method_local:" + box.withSelfLocal());
		var selfClosure = function(self:String):String return "fn:" + self;
		Sys.println("self_closure:" + selfClosure("ok"));
		var opt = Some("bound");
		var sw = switch (opt) {
			case Some(self): "sw:" + self;
			case None: "none";
		};
		Sys.println("self_switch:" + sw);
		var self = 0;
		var selfSum = 0;
		while (self < 4) {
			selfSum += self;
			self++;
		}
		Sys.println("self_while:" + self + ":" + selfSum);

		// 2. Array index `=` and compound `<op>=`
		var arr = ["0"];
		arr.push("1");
		arr[0] += "z";
		Sys.println("arr_add:" + arr.join(";"));
		arr[1] = arr[1] + "y";
		Sys.println("arr_set:" + arr.join(";"));

		var r1 = (arr[0] = "v");
		var r2 = (arr[0] += "!");
		Sys.println("arr_val:" + r1 + "|" + r2 + "|" + arr.join(";"));

		arr[0] = arr[1] = "same";
		Sys.println("arr_chain:" + arr.join(";"));

		var flag = true;
		if (flag) {
			arr[0] += "_if";
		}
		Sys.println("arr_if:" + arr.join(";"));

		var sp:Array<String> = [];
		sp[2] = "hi";
		Sys.println("arr_sparse:" + sp.length + ":" + (sp[0] == null) + ":" + (sp[1] == null) + ":" + sp[2]);

		var nums = [1, 2, 3];
		var idx = 0;
		nums[idx++] += 100;
		Sys.println("arr_side_idx:" + idx + "|" + nums.join(","));

		var k = 1;
		nums[k] += (k++);
		Sys.println("arr_rhs_mut_idx:" + k + "|" + nums.join(","));

		for (i in 0...nums.length) {
			nums[i] += 10;
		}
		Sys.println("arr_for:" + nums.join(","));

		var j = 0;
		while (j < nums.length) {
			nums[j] *= 2;
			j++;
		}
		Sys.println("arr_while:" + nums.join(","));

		Sys.println("arr_this_field:" + box.mutateOwnItems());
		var box2 = new SelfBox("b2", ["a", "b"]);
		Sys.println("arr_this_chained:" + box2.mutateOwnItemsChained());
		var anon = {items: ["m", "n"]};
		anon.items[0] += "1";
		anon.items[1] = "n2";
		Sys.println("arr_anon_field:" + anon.items.join(","));
		var anon2 = {items: ["a", "b"]};
		anon2.items[0] = (anon2.items[1] = "z");
		Sys.println("arr_anon_chained:" + anon2.items.join(","));
		var anon3 = {items: ["a", "b"]};
		anon3.items[0] += (anon3.items[1] = "z");
		Sys.println("arr_anon_compound_mut:" + anon3.items.join(","));
		var selfMut = ["a", "b"];
		selfMut[0] += (selfMut[0] = "z");
		Sys.println("arr_self_compound_mut:" + selfMut.join(","));

		// Sparse array writes inside hoisted for + if / switch loops (AccAliasLateRewriteTransforms)
		var sparseIf:Array<Null<Int>> = [];
		for (i in 0...2) {
			if (i == 1)
				sparseIf[3] = 99;
			Sys.println("sp_if:" + i);
		}
		Sys.println("sp_if_res:" + sparseIf.length + ":" + (sparseIf[0] == null) + ":" + (sparseIf[1] == null) + ":" + (sparseIf[2] == null) + ":"
			+ sparseIf[3]);

		var sparseSw:Array<Null<Int>> = [10];
		for (i in 0...2) {
			switch (i) {
				case 0:
					sparseSw[0] = 11;
				case _:
					sparseSw[3] = 99;
			}
			Sys.println("sp_sw:" + i);
		}
		Sys.println("sp_sw_res:" + sparseSw.length + ":" + sparseSw[0] + ":" + (sparseSw[1] == null) + ":" + sparseSw[3]);

		// 3. Closure and local-function default arguments
		var fn = function(a:String = "d", b:String = "h"):String return a + b + "x";
		Sys.println("clo_def:" + fn() + "|" + fn("z") + "|" + fn("p", "q"));

		var f2 = function(b:Bool = true, n:Int = 7, s:String = "def"):String {
			return Std.string(b) + ":" + n + ":" + s;
		};
		Sys.println("clo_falsy:" + f2() + "|" + f2(false, 0, "") + "|" + f2(false, 0) + "|" + f2(false));

		var f3 = function(unused:String = "u", kept:String = "k"):String return kept;
		Sys.println("clo_unused:" + f3() + "|" + f3("x", "y"));

		function loc(a:String = "L", b:Int = 9):String {
			return a + b;
		}
		var locRef = loc;
		Sys.println("clo_local:" + loc() + "|" + locRef() + "|" + locRef("M"));

		var f4 = function(a:String = "a#{b}"):String return a;
		Sys.println("clo_interp:" + f4());

		// 4. Unused enum binder inside for-loop += switch
		Sys.println("enum_some:" + enumLoopControl(Some("s"), ["a", "b"]));
		Sys.println("enum_none:" + enumLoopControl(None, ["a"]));

		// 5. While loop reading live mutated vars inside Sys.println
		whilePrintControl(4);
		nestedWhilePrint(2, 3);

		// 6. While loop with user local named `acc_<otherVar>` must not collide with reducer binder
		var wi = 0;
		var acc_wi = 10;
		while (wi < 3) {
			Sys.println("acc_pref:" + wi + ":" + acc_wi);
			acc_wi += wi;
			wi++;
		}
		Sys.println("acc_pref_done:" + wi + ":" + acc_wi);
	}
}
