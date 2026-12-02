enum ArmResult {
	Ok(value:String);
	Err(reason:String);
}

enum NumOpt {
	Some(value:Int);
	None;
}

@:keep
class Main {
	static function id(n:Int):Int {
		return n;
	}

	static function nestedSwitchTrailingCompound(a:ArmResult, b:ArmResult):String {
		var log = "";
		switch (a) {
			case Ok(value):
				log += "a=" + value;
				switch (b) {
					case Ok(value):
						log += ",b=" + value;
					case Err(e):
						log += ",be=" + e;
				}
				log += ",after=" + value;
			case Err(e):
				log += "ae=" + e;
		}
		return log;
	}

	static function trailingNewOuterAssign(a:ArmResult):String {
		var log = "";
		var code = 0;
		switch (a) {
			case Ok(value):
				var tmp = value.length;
				log = "len=" + tmp;
				code = tmp + 10;
			case Err(e):
				log = "err=" + e;
		}
		return log + "/code=" + code;
	}

	static function armLocalShadowWithTrailingOuterUpdate(o:NumOpt):String {
		var value = 100;
		var n = 0;
		switch (o) {
			case Some(x):
				value = x;
				var n = id(x);
				value = value + n;
			case None:
				n = -1;
		}
		return value + "/" + n;
	}

	static function innerSwitchAndTrailingOuterUpdate(a:ArmResult, b:ArmResult):String {
		var log = "";
		var count = 0;
		switch (a) {
			case Ok(value):
				var tag = value;
				switch (b) {
					case Ok(v):
						log += v;
					case Err(e):
						log += e;
				}
				count = tag.length;
			case Err(_):
		}
		return log + "/" + count;
	}

	static function armLocalTrailingReassignDoesNotEscape(o:NumOpt):String {
		var acc = 0;
		var n = 10;
		switch (o) {
			case Some(x):
				acc = x;
				var n = id(x) + 1;
				n = n * 2;
			case None:
				n = -1;
		}
		return acc + "/" + n;
	}

	static function valuePositionBlockTrailingAssign(x:Int):String {
		var acc = 1;
		var t = 99;
		var res = {
			var t = id(x);
			acc += t;
			acc += 10;
		};
		return res + "/" + acc + "/" + t;
	}

	static function valuePositionTrailingNewOuterAssign(x:Int):String {
		var code = 0;
		var log = "";
		var res = {
			var tmp = id(x) + 1;
			log = "v=" + tmp;
			code = tmp * 2;
		};
		return res + "/" + log + "/" + code;
	}

	public static function main():Void {
		Sys.println("nested1:" + nestedSwitchTrailingCompound(Ok("first"), Ok("second")));
		Sys.println("nested2:" + nestedSwitchTrailingCompound(Ok("first"), Err("boom")));
		Sys.println("nested3:" + nestedSwitchTrailingCompound(Err("top"), Ok("ignored")));
		Sys.println("trail1:" + trailingNewOuterAssign(Ok("abc")));
		Sys.println("trail2:" + trailingNewOuterAssign(Err("x")));
		Sys.println("va5_some:" + armLocalShadowWithTrailingOuterUpdate(Some(3)));
		Sys.println("va5_none:" + armLocalShadowWithTrailingOuterUpdate(None));
		Sys.println("inner1:" + innerSwitchAndTrailingOuterUpdate(Ok("abc"), Ok("hit")));
		Sys.println("inner2:" + innerSwitchAndTrailingOuterUpdate(Ok("abc"), Err("miss")));
		Sys.println("local_some:" + armLocalTrailingReassignDoesNotEscape(Some(4)));
		Sys.println("local_none:" + armLocalTrailingReassignDoesNotEscape(None));
		Sys.println("valblock:" + valuePositionBlockTrailingAssign(5));
		Sys.println("valnew:" + valuePositionTrailingNewOuterAssign(6));
	}
}
