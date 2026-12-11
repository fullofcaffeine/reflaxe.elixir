import haxe.crypto.Sha256;
import haxe.io.Bytes;

@:keep
class Main {
	public static function readOnlyDigest(text:String):String {
		var b = Bytes.ofString(text);
		var sub = b.sub(0, b.length);
		var roundtrip = sub.toString();
		var fromHex = Bytes.ofHex(sub.toHex());
		var cmp = b.compare(fromHex);
		var firstByte = b.length > 0 ? b.get(0) : -1;
		var digest = Sha256.make(Bytes.ofString(roundtrip)).toHex();
		return cmp + "|" + firstByte + "|" + digest;
	}

	public static function sharedMutation():String {
		var buf = Bytes.alloc(4);
		var alias = buf;
		buf.set(0, 65);
		buf.set(1, 66);
		var src = Bytes.ofString("CD");
		alias.blit(2, src, 0, 2);
		return buf.toString() + "|" + alias.toString();
	}

	public static function main():Void {
		readOnlyDigest("hello");
		sharedMutation();
	}
}
