/**
 * Verifies that `EReg` stores match state on the `%EReg{}` struct via
 * persistent receiver-effect lowering instead of leaking entries into the
 * BEAM process dictionary (`Process.put/2`).
 *
 * Covers:
 * - local `EReg` match + matched/matchedLeft/matchedRight/matchedPos
 * - ephemeral inline `~/.../.match(text)` (no unused-var warnings)
 * - `while (offset < text.length && rx.matchSub(text, offset))` with both a
 *   local receiver and a `static final` receiver
 * - global and non-global `replace` / `map`
 * - clearing match state when a subsequent match fails
 */
class Main {
	static final StaticPair = ~/([a-z]+)=([0-9]+)/;

	public static function matchOne(text:String):String {
		var rx = ~/foo([0-9]+)/;
		if (!rx.match(text))
			return "none";
		var pos = rx.matchedPos();
		return rx.matched(1) + "|" + rx.matchedLeft() + "|" + rx.matchedRight() + "|" + pos.pos + "," + pos.len;
	}

	public static function ephemeralMatch(text:String):Bool {
		return ~/\/(data|home)\//.match(text);
	}

	public static function scanAllLocal(text:String):String {
		var rx = ~/([a-z]+)=([0-9]+)/;
		var out:Array<String> = [];
		var offset = 0;
		while (offset < text.length && rx.matchSub(text, offset)) {
			var pos = rx.matchedPos();
			out.push(rx.matched(1) + ":" + rx.matched(2) + "@" + pos.pos);
			offset = pos.pos + pos.len;
		}
		return out.join(",");
	}

	public static function scanAllStatic(text:String):String {
		var out:Array<String> = [];
		var offset = 0;
		while (offset < text.length && StaticPair.matchSub(text, offset)) {
			var pos = StaticPair.matchedPos();
			out.push(StaticPair.matched(1) + ":" + StaticPair.matched(2) + "@" + pos.pos);
			offset = pos.pos + pos.len;
		}
		return out.join(",");
	}

	public static function replaceOnce(text:String):String {
		return ~/([0-9]+)/.replace(text, "[$1]");
	}

	public static function mapOnce(text:String):String {
		return ~/([a-z]+)/.map(text, function(e) {
			return "<" + e.matched(1) + "@" + e.matchedPos().pos + ">";
		});
	}

	public static function clearedAfterFailedMatch():Bool {
		var rx = ~/([a-z]+)/;
		if (!rx.match("abc"))
			return false;
		if (rx.matched(1) != "abc")
			return false;
		if (rx.match("12345"))
			return false;
		try {
			rx.matched(0);
			return false;
		} catch (_:Dynamic) {
			return true;
		}
	}

	public static function main():Void {
		Sys.println(matchOne("pre-foo42-post"));
		Sys.println(ephemeralMatch("a/data/b") + "," + ephemeralMatch("safe/path"));
		Sys.println(scanAllLocal("a=1 b=22 c=333"));
		Sys.println(scanAllStatic("x=9 y=88"));
		Sys.println(replaceOnce("k=12 m=34"));
		Sys.println(mapOnce("12abc34def"));
		Sys.println(clearedAfterFailedMatch());
	}
}
