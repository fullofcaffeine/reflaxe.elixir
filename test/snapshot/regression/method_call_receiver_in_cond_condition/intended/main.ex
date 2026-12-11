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
  def whole_number() do
    __haxe_static_get__(:whole_number, EReg.new("^[1-9][0-9]{0,8}$", ""))
  end
  def whole_number(value) do
    __haxe_static_put__(:whole_number, value)
  end
  def main() do

  end
  def guard_with_new_regex(value) do
    (case value do
      {:number_value, canonical} ->
        reflaxe_dispatch_receiver_node_0 = EReg.new("^[1-9][0-9]{0,8}$", "")
        {_, reflaxe_receiver_value_0} = apply(Map.get(reflaxe_dispatch_receiver_node_0, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_0, :__struct__), :match, [reflaxe_dispatch_receiver_node_0, canonical])
        if (reflaxe_receiver_value_0) do
          Reflaxe.Elixir.HaxeInt.parse(canonical)
        else
          -1
        end
      _ -> -1
    end)
  end
  def guard_with_static_regex(value) do
    (case value do
      {:number_value, canonical} ->
        reflaxe_dispatch_receiver_node_1 = Main.whole_number()
        {reflaxe_static_updated_node_2, reflaxe_static_value_node_2} = apply(Map.get(reflaxe_dispatch_receiver_node_1, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_1, :__struct__), :match, [reflaxe_dispatch_receiver_node_1, canonical])
        Main.whole_number(reflaxe_static_updated_node_2)
        if (reflaxe_static_value_node_2) do
          Reflaxe.Elixir.HaxeInt.parse(canonical)
        else
          -1
        end
      _ -> -1
    end)
  end
  def condition_with_new_regex(value) do
    (case value do
      {:number_value, canonical} ->
        reflaxe_dispatch_receiver_node_3 = EReg.new("^[1-9][0-9]{0,8}$", "")
        {_, reflaxe_receiver_value_1} = apply(Map.get(reflaxe_dispatch_receiver_node_3, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_3, :__struct__), :match, [reflaxe_dispatch_receiver_node_3, canonical])
        if (reflaxe_receiver_value_1) do
          Reflaxe.Elixir.HaxeInt.parse(canonical)
        else
          -1
        end
      _ -> -2
    end)
  end
end
