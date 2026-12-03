enum SRes {
	SOk(value:String);
	SErr(e:String);
}

enum SPair {
	P(a:SRes, b:SRes);
}

enum Opt {
	Some(v:String);
	None;
}

/**
 * Regression fixture for haxe.elixir.codex-d2g:
 * pattern binders that share a name with an outer local or parameter must bind
 * fresh shadowing variables rather than emitting Elixir pin patterns (`^name`).
 */
@:keep
class Main {
	static function main():Void {
		// Shape 1: outer local with binder's name (statement switch + return switch + param)
		Sys.println("s1_side_ok=" + shape1SideEffect(SOk("inner")));
		Sys.println("s1_side_same=" + shape1SideEffect(SOk("outer")));
		Sys.println("s1_side_err=" + shape1SideEffect(SErr("boom")));
		Sys.println("s1_param_side=" + shape1ParamSideEffect(SOk("inner"), "param_outer"));
		Sys.println("s1_ret_ok=" + shape1Return(SOk("inner")));
		Sys.println("s1_ret_err=" + shape1Return(SErr("boom")));

		// Shape 2: nested pattern P(SOk(value), SErr(e)) with outer locals value & e
		Sys.println("s2_side_match=" + shape2SideEffect(P(SOk("in_v"), SErr("in_e"))));
		Sys.println("s2_side_other=" + shape2SideEffect(P(SErr("x"), SOk("y"))));
		Sys.println("s2_ret_match=" + shape2Return(P(SOk("in_v"), SErr("in_e"))));

		// Shape 3: case Some(_v): v = _v (helper scrutinee and direct parameter)
		Sys.println("s3_some=" + shape3("x"));
		Sys.println("s3_none=" + shape3(""));
		Sys.println("s3_direct_some=" + shape3Direct(Some("x")));
		Sys.println("s3_direct_none=" + shape3Direct(None));

		// Shape 4: outer local assigned in sibling arm while shadowed by binder
		Sys.println("s4_ok=" + shape4SiblingAssign(SOk("inner")));
		Sys.println("s4_err=" + shape4SiblingAssign(SErr("boom")));

		// Shape 5: nested statement switch shadowing outer arm binder of same name
		Sys.println("s5_nested=" + shape5NestedStatement(SOk("first"), SOk("second")));
		Sys.println("s5_nested_err=" + shape5NestedStatement(SOk("first"), SErr("e2")));
	}

	static function find(s:String):Opt {
		return s == "" ? None : Some(s);
	}

	public static function shape1SideEffect(r:SRes):String {
		var value = "outer";
		switch (r) {
			case SOk(value):
				Sys.println("side:" + value);
			case SErr(e):
				Sys.println("side_err:" + e);
		}
		return value;
	}

	public static function shape1ParamSideEffect(r:SRes, value:String):String {
		switch (r) {
			case SOk(value):
				Sys.println("param_side:" + value);
			case SErr(e):
				Sys.println("param_err:" + e);
		}
		return value;
	}

	public static function shape1Return(r:SRes):String {
		var value = "outer";
		if (value == "")
			return "never";
		return switch (r) {
			case SOk(value): "ok:" + value;
			case SErr(e): "err:" + e;
		};
	}

	public static function shape2SideEffect(p:SPair):String {
		var value = "outer_v";
		var e = "outer_e";
		switch (p) {
			case P(SOk(value), SErr(e)):
				Sys.println("p:" + value + ":" + e);
			default:
				Sys.println("p:other");
		}
		return value + "," + e;
	}

	public static function shape2Return(p:SPair):String {
		var value = "outer_v";
		var e = "outer_e";
		if (value == "" || e == "")
			return "never";
		return switch (p) {
			case P(SOk(value), SErr(e)): value + ":" + e;
			default: "other";
		};
	}

	public static function shape3(k:String):String {
		var v = "d";
		switch (find(k)) {
			case Some(_v):
				v = _v;
			case None:
		}
		return v;
	}

	public static function shape3Direct(opt:Opt):String {
		var v = "d";
		switch (opt) {
			case Some(_v):
				v = _v;
			case None:
		}
		return v;
	}

	public static function shape4SiblingAssign(r:SRes):String {
		var value = "outer";
		var out = "none";
		switch (r) {
			case SOk(value):
				out = "got:" + value;
			case SErr(_):
				value = "changed";
		}
		return value + "|" + out;
	}

	public static function shape5NestedStatement(a:SRes, b:SRes):String {
		return switch (a) {
			case SOk(value):
				var inner = "init";
				switch (b) {
					case SOk(value):
						inner = "b=" + value;
					case SErr(e):
						inner = "be=" + e;
				}
				"a=" + value + "," + inner + ",after=" + value;
			case SErr(e):
				"ae=" + e;
		};
	}
}
