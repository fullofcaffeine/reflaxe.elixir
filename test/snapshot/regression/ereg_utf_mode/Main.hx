/**
 * `EReg` compiles patterns in UTF/Unicode mode so `.`, `\w+`, `[^a]`,
 * multiline `^`/`$`, and literal non-ASCII patterns never split a codepoint.
 *
 * `runtime.exs` calls these functions on BEAM and compares the outputs against
 * `interpreter.txt`, produced by the Haxe interpreter.
 */
class Main {
	/** Matches once and returns `pos,len|left|matched|right` or `"none"`. */
	public static function found(text:String, pattern:String, options:String):String {
		var matcher = new EReg(pattern, options);
		if (!matcher.match(text))
			return "none";
		var at = matcher.matchedPos();
		return [
			at.pos + "," + at.len,
			matcher.matchedLeft(),
			matcher.matched(0),
			matcher.matchedRight()
		].join("|");
	}

	/** Replaces matches using the supplied pattern and flags. */
	public static function replaced(text:String, pattern:String, options:String, by:String):String {
		return new EReg(pattern, options).replace(text, by);
	}

	/** Maps each match to `<matched@pos:len>`. */
	public static function mapped(text:String, pattern:String, options:String):String {
		return new EReg(pattern, options).map(text, function(matcher) {
			var at = matcher.matchedPos();
			return "<" + matcher.matched(0) + "@" + at.pos + ":" + at.len + ">";
		});
	}

	/** Splits the text using the supplied pattern and flags. */
	public static function pieces(text:String, pattern:String, options:String):String {
		return new EReg(pattern, options).split(text).join("|");
	}

	/** Encodes control and non-ASCII codepoints as `\u{HEX}` for deterministic diffing. */
	static function plain(value:String):String {
		var out = new StringBuf();
		for (code in new haxe.iterators.StringIteratorUnicode(value)) {
			if (code < 32 || code > 126 || code == "\\".code)
				out.add("\\u{" + StringTools.hex(code) + "}");
			else
				out.addChar(code);
		}
		return out.toString();
	}

	static function show(label:String, text:String, pattern:String, options:String, withMap:Bool, withSplit:Bool = false):Void {
		Sys.println(label + " found " + plain(found(text, pattern, options)));
		Sys.println(label + " replaced " + plain(replaced(text, pattern, options, "|")));
		if (withMap)
			Sys.println(label + " mapped " + plain(mapped(text, pattern, options)));
		if (withSplit)
			Sys.println(label + " pieces " + plain(pieces(text, pattern, options)));
	}

	/**
	 * Prints the Haxe interpreter reference kept in `interpreter.txt`:
	 * `haxe -cp . -main Main --interp > interpreter.txt`.
	 */
	public static function main():Void {
		var accent = "e" + String.fromCharCode(0x301) + "x";
		var accentNeg = "ae" + String.fromCharCode(0x301) + "b";
		var flag = String.fromCharCode(0x1F1E7) + String.fromCharCode(0x1F1F7);
		var flagText = flag + "x";
		var flagNeg = "a" + flag + "b";
		var cjkText = "中文abc";
		var cjkNeg = "a中b";
		var crlfCjk = "ab\r\n中文\r\ncd";
		var lfCjk = "ab\n中文\ncd";

		show("dot_cjk", cjkText, ".", "g", true);
		show("dot_accent", accent, ".", "g", true);
		show("dot_flag", flagText, ".", "g", true);

		show("word_cjk", cjkText, "\\w+", "g", true);
		show("word_cjk_u", cjkText, "\\w+", "gu", true);
		show("word_accent", accent, "\\w+", "g", true);
		show("word_flag", flagText, "\\w+", "g", true);

		show("neg_cjk", cjkNeg, "[^a]", "g", true);
		show("neg_accent", accentNeg, "[^a]", "g", true);
		show("neg_flag", flagNeg, "[^a]", "g", true);

		show("caret_dot_crlf", crlfCjk, "^.", "mg", true);
		show("dot_dollar_crlf", crlfCjk, ".$", "mg", true);
		show("caret_dot_lf", lfCjk, "^.", "mg", true);
		show("dot_dollar_lf", lfCjk, ".$", "mg", true);

		// Zero-length `mg` map on non-ASCII raises Pcre2.Error(2) in Haxe Eval;
		// `runtime.exs` checks `mapped` for those directly on BEAM.
		show("caret_m_crlf", crlfCjk, "^", "m", true);
		show("dollar_m_crlf", crlfCjk, "$", "m", true);
		show("caret_mg_crlf", crlfCjk, "^", "mg", false);
		show("dollar_mg_crlf", crlfCjk, "$", "mg", false);
		show("caret_mg_lf", lfCjk, "^", "mg", false);
		show("dollar_mg_lf", lfCjk, "$", "mg", false);

		show("lit_cjk", crlfCjk, "中.", "g", true, true);
		show("lit_accent", accentNeg, "e" + String.fromCharCode(0x301), "g", true, true);
		show("lit_flag", flagNeg, flag, "g", true, true);
	}
}
