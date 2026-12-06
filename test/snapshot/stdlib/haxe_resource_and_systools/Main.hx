import haxe.Resource;
import haxe.SysTools;

class Main {
	public static function main():Void {
		var names = Resource.listNames();
		var text = Resource.getString("snap/greeting.txt");
		var bytes = Resource.getBytes("snap/sample.bin");
		var unixQuoted = SysTools.quoteUnixArg("hello 'world'");
		var winQuoted = SysTools.quoteWinArg("a b&c", true);
		trace(names.length);
		trace(text);
		trace(bytes != null ? bytes.length : -1);
		trace(unixQuoted);
		trace(winQuoted);
	}
}
