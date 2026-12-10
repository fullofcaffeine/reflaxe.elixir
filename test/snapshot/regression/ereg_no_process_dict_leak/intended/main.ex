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
          reflaxe_dispatch_receiver_node_1 = Main.static_pair()
          {reflaxe_static_updated_node_2, reflaxe_static_value_node_2} = apply(Map.get(reflaxe_dispatch_receiver_node_1, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_1, :__struct__), :match_sub, [reflaxe_dispatch_receiver_node_1, text, acc_offset, -1])
          Main.static_pair(reflaxe_static_updated_node_2)
          if (reflaxe_static_value_node_2) do
            reflaxe_dispatch_receiver_node_3 = Main.static_pair()
            pos = apply(Map.get(reflaxe_dispatch_receiver_node_3, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_3, :__struct__), :matched_pos, [reflaxe_dispatch_receiver_node_3])
            acc_out = [(fn ->
              reflaxe_dispatch_receiver_node_4 = Main.static_pair()
              apply(Map.get(reflaxe_dispatch_receiver_node_4, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_4, :__struct__), :matched, [reflaxe_dispatch_receiver_node_4, 1])
            end).() <> ":" <> (fn ->
              reflaxe_dispatch_receiver_node_5 = Main.static_pair()
              apply(Map.get(reflaxe_dispatch_receiver_node_5, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_5, :__struct__), :matched, [reflaxe_dispatch_receiver_node_5, 2])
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
    reflaxe_dispatch_receiver_node_6 = EReg.new("([0-9]+)", "")
    apply(Map.get(reflaxe_dispatch_receiver_node_6, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_6, :__struct__), :replace, [reflaxe_dispatch_receiver_node_6, text, "[$1]"])
  end
  def map_once(text) do
    reflaxe_dispatch_receiver_node_7 = EReg.new("([a-z]+)", "")
    apply(Map.get(reflaxe_dispatch_receiver_node_7, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_7, :__struct__), :map, [reflaxe_dispatch_receiver_node_7, text, fn e -> "<" <> apply(Map.get(e, :__reflaxe_class__) || Map.get(e, :__struct__), :matched, [e, 1]) <> "@" <> Reflaxe.Elixir.HaxeFloat.to_string(apply(Map.get(e, :__reflaxe_class__) || Map.get(e, :__struct__), :matched_pos, [e]).pos) <> ">" end])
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
    v = scan_all_local("a=1 b=22 c=333")
    IO.puts(v)
    v = scan_all_static("x=9 y=88")
    IO.puts(v)
    v = replace_once("k=12 m=34")
    IO.puts(v)
    v = map_once("12abc34def")
    IO.puts(v)
    v = cleared_after_failed_match()
    IO.puts(v)
  end
end
