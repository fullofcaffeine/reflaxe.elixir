typedef CounterRecord = {
	var count:Int;
	var doubled:Int;
	var tag:String;
	var summary:String;
}

class Main {
	static function sameFieldUpdates(rec:CounterRecord):Int {
		rec.count = rec.count + 10;
		rec.count += 5;
		return rec.count;
	}

	static function crossFieldRead(rec:CounterRecord):Int {
		rec.count = 10;
		rec.doubled = rec.count * 2;
		return rec.doubled;
	}

	static function mixedSafeAndDependent(rec:CounterRecord):String {
		rec.count = 1;
		rec.tag = "ok";
		rec.doubled = rec.count + 2;
		rec.summary = '${rec.tag}:${rec.doubled}';
		return '${rec.count}:${rec.doubled}:${rec.tag}:${rec.summary}';
	}

	static function trailingSafeChainAfterDependent(rec:CounterRecord):String {
		rec.count = 10;
		rec.doubled = rec.count + 1;
		rec.tag = "done";
		return '${rec.count}:${rec.doubled}:${rec.tag}';
	}

	static function invokeInt(fn:Void->Int):Int {
		return fn();
	}

	static function contiguousClosureArgReadingUpdatedVar(rec:CounterRecord):Int {
		rec.count = 6;
		rec.doubled = invokeInt(() -> rec.count + 10);
		return rec.doubled;
	}

	static function rawRangeReadingUpdatedVar(rec:CounterRecord):String {
		rec.count = 3;
		rec.tag = untyped __elixir__("Enum.join(0..rec.count, \",\")");
		return rec.tag;
	}

	static function rawCommentApostropheReadingUpdatedVar(rec:CounterRecord):Int {
		rec.count = 10;
		rec.count = untyped __elixir__("# don't touch\nrec.count + 5");
		return rec.count;
	}

	static inline function closeBrace():String {
		return "}";
	}

	static function escapedBraceInterpolationReadingUpdatedVar(rec:CounterRecord):String {
		rec.tag = "ok";
		rec.summary = '${StringTools.replace("a" + closeBrace() + "b", closeBrace(), rec.tag)}';
		return rec.summary;
	}

	static function assertEq(label:String, actual:String, expected:String):Void {
		if (actual != expected) {
			throw 'Mismatch for $label: expected=$expected actual=$actual';
		}
	}

	public static function main():Void {
		var r1:CounterRecord = {
			count: 2,
			doubled: 0,
			tag: "",
			summary: ""
		};
		assertEq("sameFieldUpdates", Std.string(sameFieldUpdates(r1)), "17");

		var r2:CounterRecord = {
			count: 1,
			doubled: 0,
			tag: "",
			summary: ""
		};
		assertEq("crossFieldRead", Std.string(crossFieldRead(r2)), "20");

		var r3:CounterRecord = {
			count: 0,
			doubled: 0,
			tag: "init",
			summary: ""
		};
		assertEq("mixedSafeAndDependent", mixedSafeAndDependent(r3), "1:3:ok:ok:3");

		var r4:CounterRecord = {
			count: 0,
			doubled: 0,
			tag: "before",
			summary: ""
		};
		assertEq("trailingSafeChainAfterDependent", trailingSafeChainAfterDependent(r4), "10:11:done");

		var r5:CounterRecord = {
			count: 0,
			doubled: 0,
			tag: "",
			summary: ""
		};
		assertEq("contiguousClosureArgReadingUpdatedVar", Std.string(contiguousClosureArgReadingUpdatedVar(r5)), "16");

		var r6:CounterRecord = {
			count: 0,
			doubled: 0,
			tag: "",
			summary: ""
		};
		assertEq("rawRangeReadingUpdatedVar", rawRangeReadingUpdatedVar(r6), "0,1,2,3");

		var r7:CounterRecord = {
			count: 0,
			doubled: 0,
			tag: "",
			summary: ""
		};
		assertEq("rawCommentApostropheReadingUpdatedVar", Std.string(rawCommentApostropheReadingUpdatedVar(r7)), "15");

		var r8:CounterRecord = {
			count: 0,
			doubled: 0,
			tag: "before",
			summary: ""
		};
		assertEq("escapedBraceInterpolationReadingUpdatedVar", escapedBraceInterpolationReadingUpdatedVar(r8), "aokb");
	}
}
