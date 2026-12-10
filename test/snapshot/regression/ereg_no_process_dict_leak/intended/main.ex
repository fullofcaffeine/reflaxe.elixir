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
  def static_pair() do
    __haxe_static_get__(:static_pair, EReg.new("([a-z]+)=([0-9]+)", ""))
  end
  def static_pair(value) do
    __haxe_static_put__(:static_pair, value)
  end
  def match_one(text) do
    rx = EReg.new("foo([0-9]+)", "")
    {rx, reflaxe_receiver_value_0} = apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :match, [rx, text])
    if (not reflaxe_receiver_value_0) do
      "none"
    else
      pos = apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :matched_pos, [rx])
      "#{apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :matched, [rx, 1])}|#{apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :matched_left, [rx])}|#{apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :matched_right, [rx])}|#{Reflaxe.Elixir.HaxeFloat.to_string(pos.pos)},#{Reflaxe.Elixir.HaxeFloat.to_string(pos.len)}"
    end
  end
  def ephemeral_match(text) do
    reflaxe_dispatch_receiver_node_0 = EReg.new("/(data|home)/", "")
    {_, reflaxe_receiver_value_1} = apply(Map.get(reflaxe_dispatch_receiver_node_0, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_0, :__struct__), :match, [reflaxe_dispatch_receiver_node_0, text])
    reflaxe_receiver_value_1
  end
  def discarded_statement_match(text) do
    rx = EReg.new("id=([0-9]+)", "")
    {rx, _} = apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :match, [rx, text])
    reflaxe_dispatch_receiver_node_1 = EReg.new("ignored", "")
    apply(Map.get(reflaxe_dispatch_receiver_node_1, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_1, :__struct__), :match, [reflaxe_dispatch_receiver_node_1, text])
    apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :matched, [rx, 1])
  end
  def short_circuit_static_preserves_prior_match(run_second, second_text) do
    reflaxe_dispatch_receiver_node_2 = Main.static_pair()
    {reflaxe_static_updated_node_3, reflaxe_static_value_node_3} = apply(Map.get(reflaxe_dispatch_receiver_node_2, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_2, :__struct__), :match, [reflaxe_dispatch_receiver_node_2, "old=1"])
    Main.static_pair(reflaxe_static_updated_node_3)
    _ = reflaxe_static_value_node_3
    matched_second = run_second and (fn ->
      reflaxe_dispatch_receiver_node_4 = Main.static_pair()
      {reflaxe_static_updated_node_5, reflaxe_static_value_node_5} = apply(Map.get(reflaxe_dispatch_receiver_node_4, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_4, :__struct__), :match, [reflaxe_dispatch_receiver_node_4, second_text])
      Main.static_pair(reflaxe_static_updated_node_5)
      reflaxe_static_value_node_5
    end).()
    Reflaxe.Elixir.HaxeFloat.to_string(matched_second) <> "|" <> (fn ->
      reflaxe_dispatch_receiver_node_6 = Main.static_pair()
      apply(Map.get(reflaxe_dispatch_receiver_node_6, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_6, :__struct__), :matched, [reflaxe_dispatch_receiver_node_6, 1])
    end).() <> ":" <> (fn ->
      reflaxe_dispatch_receiver_node_7 = Main.static_pair()
      apply(Map.get(reflaxe_dispatch_receiver_node_7, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_7, :__struct__), :matched, [reflaxe_dispatch_receiver_node_7, 2])
    end).()
  end
  def compare_static_matches(a, b) do
    reflaxe_dispatch_receiver_node_8 = Main.static_pair()
    {reflaxe_static_updated_node_9, reflaxe_static_value_node_9} = apply(Map.get(reflaxe_dispatch_receiver_node_8, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_8, :__struct__), :match, [reflaxe_dispatch_receiver_node_8, a])
    Main.static_pair(reflaxe_static_updated_node_9)
    reflaxe_dispatch_receiver_node_10 = Main.static_pair()
    {reflaxe_static_updated_node_11, reflaxe_static_value_node_11} = apply(Map.get(reflaxe_dispatch_receiver_node_10, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_10, :__struct__), :match, [reflaxe_dispatch_receiver_node_10, b])
    Main.static_pair(reflaxe_static_updated_node_11)
    reflaxe_static_value_node_9 == reflaxe_static_value_node_11
  end
  def instance_field_match(text) do
    box = MatcherBox.new()
    apply(Map.get(box, :__reflaxe_class__) || Map.get(box, :__struct__), :match_and_extract, [box, text])
  end
  def discarded_instance_field_match(text) do
    box = MatcherBox.new()
    "#{apply(Map.get(box, :__reflaxe_class__) || Map.get(box, :__struct__), :discarded_field_match, [box, text])}|#{apply(Map.get(box, :__reflaxe_class__) || Map.get(box, :__struct__), :parenthesized_this_match, [box, text])}"
  end
  def scan_all_local(text) do
    rx = EReg.new("([a-z]+)=([0-9]+)", "")
    out = []
    offset = 0
    {_rx, out, _offset} = Enum.reduce_while(Stream.iterate(0, fn n -> n + 1 end), {rx, out, offset}, fn _, {acc_rx, acc_out, acc_offset} ->
      try do
        if (acc_offset < StringTools.haxe_length(text)) do
          {acc_rx, reflaxe_receiver_value_2} = apply(Map.get(acc_rx, :__reflaxe_class__) || Map.get(acc_rx, :__struct__), :match_sub, [acc_rx, text, acc_offset, -1])
          if (reflaxe_receiver_value_2) do
            pos = apply(Map.get(acc_rx, :__reflaxe_class__) || Map.get(acc_rx, :__struct__), :matched_pos, [acc_rx])
            acc_out = [apply(Map.get(acc_rx, :__reflaxe_class__) || Map.get(acc_rx, :__struct__), :matched, [acc_rx, 1]) <> ":" <> apply(Map.get(acc_rx, :__reflaxe_class__) || Map.get(acc_rx, :__struct__), :matched, [acc_rx, 2]) <> "@" <> Reflaxe.Elixir.HaxeFloat.to_string(pos.pos) | acc_out]
            acc_offset = pos.pos + pos.len
            {:cont, {acc_rx, acc_out, acc_offset}}
          else
            {:halt, {acc_rx, Enum.reverse(acc_out), acc_offset}}
          end
        else
          {:halt, {acc_rx, Enum.reverse(acc_out), acc_offset}}
        end
      catch
        :throw, {:break, break_state} ->
          {:halt, break_state}
        :throw, {:continue, continue_state} ->
          {:cont, continue_state}
        :throw, :break ->
          {:halt, {acc_rx, Enum.reverse(acc_out), acc_offset}}
        :throw, :continue ->
          {:cont, {acc_rx, acc_out, acc_offset}}
      end
    end)
    Enum.join(out, ",")
  end
  def scan_all_static(text) do
    out = []
    offset = 0
    {out, _offset} = Enum.reduce_while(Stream.iterate(0, fn n -> n + 1 end), {out, offset}, fn _, {acc_out, acc_offset} ->
      try do
        if (acc_offset < StringTools.haxe_length(text)) do
          reflaxe_dispatch_receiver_node_12 = Main.static_pair()
          {reflaxe_static_updated_node_13, reflaxe_static_value_node_13} = apply(Map.get(reflaxe_dispatch_receiver_node_12, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_12, :__struct__), :match_sub, [reflaxe_dispatch_receiver_node_12, text, acc_offset, -1])
          Main.static_pair(reflaxe_static_updated_node_13)
          if (reflaxe_static_value_node_13) do
            reflaxe_dispatch_receiver_node_14 = Main.static_pair()
            pos = apply(Map.get(reflaxe_dispatch_receiver_node_14, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_14, :__struct__), :matched_pos, [reflaxe_dispatch_receiver_node_14])
            acc_out = [(fn ->
              reflaxe_dispatch_receiver_node_15 = Main.static_pair()
              apply(Map.get(reflaxe_dispatch_receiver_node_15, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_15, :__struct__), :matched, [reflaxe_dispatch_receiver_node_15, 1])
            end).() <> ":" <> (fn ->
              reflaxe_dispatch_receiver_node_16 = Main.static_pair()
              apply(Map.get(reflaxe_dispatch_receiver_node_16, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_16, :__struct__), :matched, [reflaxe_dispatch_receiver_node_16, 2])
            end).() <> "@" <> Reflaxe.Elixir.HaxeFloat.to_string(pos.pos) | acc_out]
            acc_offset = pos.pos + pos.len
            {:cont, {acc_out, acc_offset}}
          else
            {:halt, {Enum.reverse(acc_out), acc_offset}}
          end
        else
          {:halt, {Enum.reverse(acc_out), acc_offset}}
        end
      catch
        :throw, {:break, break_state} ->
          {:halt, break_state}
        :throw, {:continue, continue_state} ->
          {:cont, continue_state}
        :throw, :break ->
          {:halt, {Enum.reverse(acc_out), acc_offset}}
        :throw, :continue ->
          {:cont, {acc_out, acc_offset}}
      end
    end)
    Enum.join(out, ",")
  end
  def replace_once(text) do
    reflaxe_dispatch_receiver_node_17 = EReg.new("([0-9]+)", "")
    apply(Map.get(reflaxe_dispatch_receiver_node_17, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_17, :__struct__), :replace, [reflaxe_dispatch_receiver_node_17, text, "[$1]"])
  end
  def replace_all(text) do
    reflaxe_dispatch_receiver_node_18 = EReg.new("([0-9]+)", "g")
    apply(Map.get(reflaxe_dispatch_receiver_node_18, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_18, :__struct__), :replace, [reflaxe_dispatch_receiver_node_18, text, "[$1]"])
  end
  def map_once(text) do
    reflaxe_dispatch_receiver_node_19 = EReg.new("([a-z]+)", "")
    apply(Map.get(reflaxe_dispatch_receiver_node_19, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_19, :__struct__), :map, [reflaxe_dispatch_receiver_node_19, text, fn e -> "<" <> apply(Map.get(e, :__reflaxe_class__) || Map.get(e, :__struct__), :matched, [e, 1]) <> "@" <> Reflaxe.Elixir.HaxeFloat.to_string(apply(Map.get(e, :__reflaxe_class__) || Map.get(e, :__struct__), :matched_pos, [e]).pos) <> ">" end])
  end
  def map_all(text) do
    reflaxe_dispatch_receiver_node_20 = EReg.new("([a-z]+)", "g")
    apply(Map.get(reflaxe_dispatch_receiver_node_20, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_20, :__struct__), :map, [reflaxe_dispatch_receiver_node_20, text, fn e -> "<" <> apply(Map.get(e, :__reflaxe_class__) || Map.get(e, :__struct__), :matched, [e, 1]) <> "@" <> Reflaxe.Elixir.HaxeFloat.to_string(apply(Map.get(e, :__reflaxe_class__) || Map.get(e, :__struct__), :matched_pos, [e]).pos) <> ">" end])
  end
  def cleared_after_failed_match() do
    rx = EReg.new("([a-z]+)", "")
    {rx, reflaxe_receiver_value_3} = apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :match, [rx, "abc"])
    if (not reflaxe_receiver_value_3) do
      false
    else
      if (apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :matched, [rx, 1]) != "abc") do
        false
      else
        {rx, reflaxe_receiver_value_4} = apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :match, [rx, "12345"])
        if (reflaxe_receiver_value_4) do
          false
        else
          try do
            apply(Map.get(rx, :__reflaxe_class__) || Map.get(rx, :__struct__), :matched, [rx, 0])
            false
          rescue
            haxe_exception ->
              Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)
              (case {(case haxe_exception do
                %Reflaxe.Elixir.HaxeThrow{value: haxe_unwrapped_value} -> haxe_unwrapped_value
                _ -> haxe_exception
              end), haxe_exception} do
                {_haxe_catch_value, _} -> true
              end)
          end
        end
      end
    end
  end
  def main() do
    v = match_one("pre-foo42-post")
    IO.puts(v)
    v = "#{Reflaxe.Elixir.HaxeFloat.to_string(ephemeral_match("a/data/b"))},#{Reflaxe.Elixir.HaxeFloat.to_string(ephemeral_match("safe/path"))}"
    IO.puts(v)
    v = discarded_statement_match("k id=77 z")
    IO.puts(v)
    v = short_circuit_static_preserves_prior_match(false, "new=2")
    IO.puts(v)
    v = short_circuit_static_preserves_prior_match(true, "new=2")
    IO.puts(v)
    v = "#{Reflaxe.Elixir.HaxeFloat.to_string(compare_static_matches("a=1", "b=2"))},#{Reflaxe.Elixir.HaxeFloat.to_string(compare_static_matches("a=1", "nope"))}"
    IO.puts(v)
    v = instance_field_match("x box=ok9 y")
    IO.puts(v)
    v = discarded_instance_field_match("x box=ok9 y")
    IO.puts(v)
    v = scan_all_local("a=1 b=22 c=333")
    IO.puts(v)
    v = scan_all_static("x=9 y=88")
    IO.puts(v)
    v = replace_once("k=12 m=34")
    IO.puts(v)
    v = replace_all("k=12 m=34")
    IO.puts(v)
    v = map_once("12abc34def")
    IO.puts(v)
    v = map_all("12abc34def")
    IO.puts(v)
    v = cleared_after_failed_match()
    IO.puts(v)
  end
end
