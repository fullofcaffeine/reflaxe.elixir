defmodule MatcherBox do
  def new() do
    struct = %{:__reflaxe_class__ => MatcherBox, :rx => nil}
    struct = %{struct | rx: EReg.new("box=([a-z0-9]+)", "")}
    struct
  end
  def match_and_extract(struct, text) do
    reflaxe_dispatch_receiver_node_0 = struct.rx
    {reflaxe_field_updated_node_1, reflaxe_field_value_node_1} = apply(Map.get(reflaxe_dispatch_receiver_node_0, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_0, :__struct__), :match, [reflaxe_dispatch_receiver_node_0, text])
    {struct, reflaxe_receiver_value_0} = {%{struct | rx: reflaxe_field_updated_node_1}, reflaxe_field_value_node_1}
    if (not reflaxe_receiver_value_0) do
      "miss"
    else
      reflaxe_dispatch_receiver_node_2 = struct.rx
      pos = apply(Map.get(reflaxe_dispatch_receiver_node_2, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_2, :__struct__), :matched_pos, [reflaxe_dispatch_receiver_node_2])
      (fn ->
        reflaxe_dispatch_receiver_node_3 = struct.rx
        apply(Map.get(reflaxe_dispatch_receiver_node_3, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_3, :__struct__), :matched, [reflaxe_dispatch_receiver_node_3, 1])
      end).() <> "@" <> Reflaxe.Elixir.HaxeFloat.to_string(pos.pos)
    end
  end
  def discarded_field_match(struct, text) do
    reflaxe_dispatch_receiver_node_4 = struct.rx
    {reflaxe_field_updated_node_5, _} = apply(Map.get(reflaxe_dispatch_receiver_node_4, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_4, :__struct__), :match, [reflaxe_dispatch_receiver_node_4, text])
    struct = %{struct | rx: reflaxe_field_updated_node_5}
    reflaxe_dispatch_receiver_node_6 = struct.rx
    apply(Map.get(reflaxe_dispatch_receiver_node_6, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_6, :__struct__), :matched, [reflaxe_dispatch_receiver_node_6, 1])
  end
  def parenthesized_this_match(struct, text) do
    reflaxe_dispatch_receiver_node_7 = struct.rx
    {reflaxe_field_updated_node_8, reflaxe_field_value_node_8} = apply(Map.get(reflaxe_dispatch_receiver_node_7, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_7, :__struct__), :match, [reflaxe_dispatch_receiver_node_7, text])
    {struct, reflaxe_receiver_value_2} = {%{struct | rx: reflaxe_field_updated_node_8}, reflaxe_field_value_node_8}
    if (not reflaxe_receiver_value_2) do
      "miss"
    else
      reflaxe_dispatch_receiver_node_9 = struct.rx
      apply(Map.get(reflaxe_dispatch_receiver_node_9, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_9, :__struct__), :matched, [reflaxe_dispatch_receiver_node_9, 1])
    end
  end
end
