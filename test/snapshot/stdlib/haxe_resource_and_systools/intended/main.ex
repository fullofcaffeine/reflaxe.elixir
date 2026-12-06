defmodule Main do
  def main() do
    names = Haxe.Resource.list_names()
    text = Haxe.Resource.get_string("snap/greeting.txt")
    bytes = Haxe.Resource.get_bytes("snap/sample.bin")
    unix_quoted = SysTools.quote_unix_arg("hello 'world'")
    win_quoted = SysTools.quote_win_arg("a b&c", true)
    Log.__get_trace().(length(names), %{file_name: "Main.hx", line_number: 11, class_name: "Main", method_name: "main"})
    Log.__get_trace().(text, %{file_name: "Main.hx", line_number: 12, class_name: "Main", method_name: "main"})
    Log.__get_trace().((if (not Kernel.is_nil(bytes)), do: bytes.length, else: -1), %{file_name: "Main.hx", line_number: 13, class_name: "Main", method_name: "main"})
    Log.__get_trace().(unix_quoted, %{file_name: "Main.hx", line_number: 14, class_name: "Main", method_name: "main"})
    Log.__get_trace().(win_quoted, %{file_name: "Main.hx", line_number: 15, class_name: "Main", method_name: "main"})
  end
end
