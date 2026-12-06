defmodule Main do
  def main() do
    _names = Haxe.Resource.list_names()
    _text = Haxe.Resource.get_string("snap/greeting.txt")
    _bytes = Haxe.Resource.get_bytes("snap/sample.bin")
    _unix_quoted = SysTools.quote_unix_arg("hello 'world'")
    _win_quoted = SysTools.quote_win_arg("a b&c", true)
    nil
  end
end
