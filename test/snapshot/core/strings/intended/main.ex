defmodule Main do
  def string_basics() do
    str1 = "Hello"
    str2 = "World"
    _str3 = "#{str1} #{str2}"
    nil
  end
  def string_interpolation() do
    nil
  end
  def string_methods() do
    text = "Hello, World!"
    parts = StringTools.haxe_split(text, ", ")
    _joined = Enum.join(parts, " - ")
    _replaced = StringTools.replace(text, "World", "Haxe")
    nil
  end
  def string_comparison() do
    str1 = "apple"
    str2 = "Apple"
    str4 = "banana"
    if (str1 < str4), do: nil
    if (String.downcase(str1) == String.downcase(str2)), do: nil
  end
  def string_building() do
    buf = StringBuf.new()
    buf = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :add, [buf, "Building "])
    buf = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :add, [buf, "a "])
    buf = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :add, [buf, "string "])
    buf = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :add, [buf, "efficiently"])
    buf = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :add, [buf, "!"])
    buf = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :add, [buf, "!"])
    buf = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :add, [buf, "!"])
    _result = apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :to_string, [buf])
    parts = []
    parts = parts ++ ["Item #{Reflaxe.Elixir.HaxeFloat.to_string(1)}"]
    parts = parts ++ ["Item #{Reflaxe.Elixir.HaxeFloat.to_string(2)}"]
    parts = parts ++ ["Item #{Reflaxe.Elixir.HaxeFloat.to_string(3)}"]
    parts = parts ++ ["Item #{Reflaxe.Elixir.HaxeFloat.to_string(4)}"]
    parts = parts ++ ["Item #{Reflaxe.Elixir.HaxeFloat.to_string(5)}"]
    _list = Enum.join(parts, ", ")
    nil
  end
  def regex_operations() do
    text = "The year is 2024 and the time is 15:30"
    digit_regex = EReg.new("\\d+", "")
    {_digit_regex, reflaxe_receiver_value_0} = apply(Map.get(digit_regex, :__reflaxe_class__) || Map.get(digit_regex, :__struct__), :match, [digit_regex, text])
    if (reflaxe_receiver_value_0), do: nil
    all_numbers = EReg.new("\\d+", "g")
    numbers = []
    temp = text
    {_all_numbers, _numbers, _temp} = Enum.reduce_while(Stream.iterate(0, fn n -> n + 1 end), {all_numbers, numbers, temp}, fn _, {acc_all_numbers, acc_numbers, acc_temp} ->
      try do
        {acc_all_numbers, reflaxe_receiver_value_1} = apply(Map.get(acc_all_numbers, :__reflaxe_class__) || Map.get(acc_all_numbers, :__struct__), :match, [acc_all_numbers, acc_temp])
        if (reflaxe_receiver_value_1) do
          acc_numbers = [apply(Map.get(acc_all_numbers, :__reflaxe_class__) || Map.get(acc_all_numbers, :__struct__), :matched, [acc_all_numbers, 0]) | acc_numbers]
          acc_temp = apply(Map.get(acc_all_numbers, :__reflaxe_class__) || Map.get(acc_all_numbers, :__struct__), :matched_right, [acc_all_numbers])
          {:cont, {acc_all_numbers, acc_numbers, acc_temp}}
        else
          {:halt, {acc_all_numbers, Enum.reverse(acc_numbers), acc_temp}}
        end
      catch
        :throw, {:break, break_state} ->
          {:halt, break_state}
        :throw, {:continue, continue_state} ->
          {:cont, continue_state}
        :throw, :break ->
          {:halt, {acc_all_numbers, Enum.reverse(acc_numbers), acc_temp}}
        :throw, :continue ->
          {:cont, {acc_all_numbers, acc_numbers, acc_temp}}
      end
    end)
    reflaxe_dispatch_receiver_node_0 = EReg.new("\\d+", "")
    _replaced = apply(Map.get(reflaxe_dispatch_receiver_node_0, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_0, :__struct__), :replace, [reflaxe_dispatch_receiver_node_0, text, "XXX"])
    _email_regex = EReg.new("^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$", "")
    nil
  end
  def string_formatting() do
    num = 42
    _padded = StringTools.lpad(Reflaxe.Elixir.HaxeFloat.to_string(num), "0", 5)
    text = "Hi"
    _rpadded = "#{StringTools.rpad(text, " ", 10)}|"
    _hex = StringTools.hex(255, nil)
    url = "Hello World!"
    encoded = StringTools.url_encode(url)
    _decoded = StringTools.url_decode(encoded)
    nil
  end
  def unicode_strings() do
    nil
  end
  def main() do
    string_basics()
    string_interpolation()
    string_methods()
    string_comparison()
    string_building()
    regex_operations()
    string_formatting()
    unicode_strings()
  end
end
