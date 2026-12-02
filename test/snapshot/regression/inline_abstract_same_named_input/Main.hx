package;

import phoenix.PresenceKey;

extern abstract Token(String) from String to String {
	public inline function new(value:String) {
		this = value;
	}

	public static inline function of(value:String):Token {
		return new Token(value);
	}

	public static inline function tagged(value:String):Token {
		return new Token("tok:" + value);
	}
}

extern abstract TrimmedToken(String) from String to String {
	public inline function new(value:String) {
		var trimmed = StringTools.trim(value);
		this = trimmed;
	}

	public static inline function of(value:String):TrimmedToken {
		return new TrimmedToken(value);
	}
}

class Main {
	static var effectCalls:Int = 0;

	static function nextEffectValue(input:String):String {
		effectCalls = effectCalls + 1;
		return input + "#" + Std.string(effectCalls);
	}

	static inline function consume(topic:String, key:Token):String {
		return topic + key;
	}

	static inline function consumeTrimmed(topic:String, key:TrimmedToken):String {
		return topic + key;
	}

	static inline function nestedConsume(prefix:String, key:Token):String {
		return consume(prefix + ":", Token.of(key));
	}

	static inline function presenceLookup(topic:String, key:PresenceKey):String {
		return topic + "/" + key.toString();
	}

	public static function converted(key:String):String {
		return consume("users:", Token.of(key));
	}

	public static function plain(key:String):String {
		return consume("users:", key);
	}

	public static function distinctName(other:String):String {
		return consume("users:", Token.of(other));
	}

	public static function direct(key:String):String {
		return Token.of(key);
	}

	public static function nested(key:String):String {
		return nestedConsume("room", Token.of(key));
	}

	public static function repeated(key:String):String {
		var first = consume("a:", Token.tagged(key));
		var second = consume("b:", Token.of(key));
		return first + "|" + second + "|" + key;
	}

	public static function multiStatement(key:String):String {
		return consumeTrimmed("users:", TrimmedToken.of(key));
	}

	public static function branchExpr(key:String, flag:Bool):String {
		var selected = flag ? Token.of(key) : Token.of("fallback:" + key);
		return "branch:" + selected + "|" + key;
	}

	public static function presenceKeySameName(key:String):String {
		return presenceLookup("presence:users", PresenceKey.of(key));
	}

	public static function effectfulOnce(key:String):String {
		effectCalls = 0;
		var out = consume("eff:", Token.of(nextEffectValue(key)));
		return out + "|calls=" + Std.string(effectCalls) + "|key=" + key;
	}

	public static function lines():Array<String> {
		return [
			"converted=" + converted("reader"),
			"plain=" + plain("reader"),
			"distinctName=" + distinctName("reader"),
			"direct=" + direct("reader"),
			"nested=" + nested("reader"),
			"repeated=" + repeated("reader"),
			"multiStatement=" + multiStatement("  reader  "),
			"branchTrue=" + branchExpr("reader", true),
			"branchFalse=" + branchExpr("reader", false),
			"presenceKey=" + presenceKeySameName("reader"),
			"effectfulOnce=" + effectfulOnce("reader")
		];
	}

	public static function main():Void {
		for (line in lines()) {
			Sys.println(line);
		}
	}
}
