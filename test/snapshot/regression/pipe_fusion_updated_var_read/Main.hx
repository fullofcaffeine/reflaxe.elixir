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

	static function closureReadingUpdatedVar(rec:CounterRecord):Int {
		rec.count = 5;
		var compute = function() return rec.count + 10;
		rec.doubled = compute();
		return rec.doubled;
	}

	static function inlineClosureArgReadingUpdatedVar(rec:CounterRecord):Int {
		rec.count = 6;
		rec.doubled = (function() return rec.count + 10)();
		return rec.doubled;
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
		assertEq("closureReadingUpdatedVar", Std.string(closureReadingUpdatedVar(r5)), "15");

		var r6:CounterRecord = {
			count: 0,
			doubled: 0,
			tag: "",
			summary: ""
		};
		assertEq("inlineClosureArgReadingUpdatedVar", Std.string(inlineClosureArgReadingUpdatedVar(r6)), "16");
	}
}
