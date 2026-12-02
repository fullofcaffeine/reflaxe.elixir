defmodule Main do
  defp __haxe_static_get__(key, init) do
    static_key = {:__haxe_static__, Main, key}
    (case Process.get(static_key) do
      {:set, value} -> value
      nil ->
        value = init
        Process.put(static_key, {:set, value})
        value
    end)
  end
  defp __haxe_static_put__(key, value) do
    static_key = {:__haxe_static__, Main, key}
    Process.put(static_key, {:set, value})
    value
  end
  def effect_calls() do
    __haxe_static_get__(:effect_calls, 0)
  end
  def effect_calls(value) do
    __haxe_static_put__(:effect_calls, value)
  end
  defp next_effect_value(input) do
    Main.effect_calls(Main.effect_calls() + 1)
    "#{input}##{Reflaxe.Elixir.HaxeFloat.to_string(Main.effect_calls())}"
  end
  def converted(key) do
    "users:#{key}"
  end
  def plain(key) do
    "users:#{key}"
  end
  def distinct_name(other) do
    key = other
    "users:#{key}"
  end
  def direct(key) do
    key
  end
  def nested(key) do
    "room:#{key}"
  end
  def repeated(key) do
    key_shadow = "tok:#{key}"
    first = "a:#{key_shadow}"
    key_shadow = key
    second = "b:#{key_shadow}"
    "#{first}|#{second}|#{key}"
  end
  def multi_statement(key) do
    trimmed = StringTools.ltrim(StringTools.rtrim(key))
    key = trimmed
    "users:#{key}"
  end
  def branch_expr(key, flag) do
    selected = if (flag) do
      key
    else
      "fallback:#{key}"
    end
    "branch:#{selected}|#{key}"
  end
  def presence_key_same_name(key) do
    "presence:users/#{key}"
  end
  def effectful_once(key) do
    Main.effect_calls(0)
    value = next_effect_value(key)
    key_shadow = value
    out = "eff:#{key_shadow}"
    "#{out}|calls=#{Reflaxe.Elixir.HaxeFloat.to_string(Main.effect_calls())}|key=#{key}"
  end
  def lines() do
    ["converted=#{converted("reader")}", "plain=#{plain("reader")}", "distinctName=#{distinct_name("reader")}", "direct=#{direct("reader")}", "nested=#{nested("reader")}", "repeated=#{repeated("reader")}", "multiStatement=#{multi_statement("  reader  ")}", "branchTrue=#{branch_expr("reader", true)}", "branchFalse=#{branch_expr("reader", false)}", "presenceKey=#{presence_key_same_name("reader")}", "effectfulOnce=#{effectful_once("reader")}"]
  end
  def main() do
    _g = 0
    g_value = lines()
    Enum.each(g_value, fn line -> IO.puts(line) end)
  end
end
