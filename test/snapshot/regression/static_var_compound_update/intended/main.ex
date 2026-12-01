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
  def sink() do
    __haxe_static_get__(:sink, 0)
  end
  def sink(value) do
    __haxe_static_put__(:sink, value)
  end
  def log() do
    __haxe_static_get__(:log, "")
  end
  def log(value) do
    __haxe_static_put__(:log, value)
  end
  def bits() do
    __haxe_static_get__(:bits, 1)
  end
  def bits(value) do
    __haxe_static_put__(:bits, value)
  end
  def count() do
    __haxe_static_get__(:count, 0)
  end
  def count(value) do
    __haxe_static_put__(:count, value)
  end
  def frac() do
    __haxe_static_get__(:frac, 1.5)
  end
  def frac(value) do
    __haxe_static_put__(:frac, value)
  end
  defp add_void(delta) do
    Main.sink(Main.sink() + delta)
  end
  defp call_void_guarded(x) do
    Main.sink(0)
    if (not Kernel.is_nil(x) and x > 0), do: add_void(x * 10), else: add_void(1)
    Main.sink()
  end
  defp call_void_plain(x) do
    Main.sink(0)
    if (not Kernel.is_nil(x) and x > 0), do: add_void(x * 10)
    Main.sink()
  end
  defp call_void_split(x) do
    Main.sink(0)
    ok = not Kernel.is_nil(x) and x > 0
    if (ok), do: add_void(x * 10), else: add_void(1)
    Main.sink()
  end
  defp bump_sink() do
    Main.sink(100)
    5
  end
  defp compound_ops() do
    Main.sink(10)
    r1 = Main.sink(Main.sink() + 7)
    Main.sink((Main.sink() - 3))
    Main.sink(Main.sink() * 2)
    Main.sink(rem(Main.sink(), 9))
    Main.frac(9)
    Main.frac(Reflaxe.Elixir.HaxeFloat.divide(Main.frac(), 2))
    Main.log("a")
    Main.log("#{Main.log()}-b")
    Main.log("#{Main.log()}-c")
    Main.bits(1)
    Main.bits(Bitwise.bor(Main.bits(), 4))
    Main.bits(Bitwise.bsl(Main.bits(), 1))
    Main.bits(Bitwise.band(Main.bits(), 10))
    Main.bits(Bitwise.bxor(Main.bits(), 2))
    Main.bits(Bitwise.bsr(Main.bits(), 1))
    Main.bits(Bitwise.bsr(Main.bits(), 1))
    "#{Reflaxe.Elixir.HaxeFloat.to_string(r1)}:#{Reflaxe.Elixir.HaxeFloat.to_string(Main.sink())}:#{Reflaxe.Elixir.HaxeFloat.to_string(Main.frac())}:#{Main.log()}:#{Reflaxe.Elixir.HaxeFloat.to_string(Main.bits())}"
  end
  defp rhs_side_effect_order() do
    Main.sink(1)
    res = Main.sink(Main.sink() + bump_sink())
    "#{Reflaxe.Elixir.HaxeFloat.to_string(res)}:#{Reflaxe.Elixir.HaxeFloat.to_string(Main.sink())}"
  end
  defp inc_dec_ops() do
    Main.count(0)
    short_circuit = (fn reflaxe_static_prev ->
      Main.count(reflaxe_static_prev + 1)
      reflaxe_static_prev
    end).(Main.count()) == 0 and Main.count(Main.count() + 1) == 2
    reflaxe_static_prev = 99
    after_short = (fn reflaxe_static_prev ->
      Main.count(reflaxe_static_prev + 1)
      reflaxe_static_prev
    end).(Main.count())
    a = (fn reflaxe_static_prev ->
      Main.count(reflaxe_static_prev + 1)
      reflaxe_static_prev
    end).(Main.count())
    b = Main.count(Main.count() + 1)
    pair = (fn reflaxe_static_prev ->
      Main.count(reflaxe_static_prev + 1)
      reflaxe_static_prev
    end).(Main.count()) * 10 + (fn reflaxe_static_prev ->
      Main.count(reflaxe_static_prev + 1)
      reflaxe_static_prev
    end).(Main.count())
    c = (fn reflaxe_static_prev ->
      Main.count((reflaxe_static_prev - 1))
      reflaxe_static_prev
    end).(Main.count())
    d = Main.count((Main.count() - 1))
    Main.frac(1.5)
    f1 = (fn reflaxe_static_prev ->
      Main.frac(Reflaxe.Elixir.HaxeFloat.add(reflaxe_static_prev, 1))
      reflaxe_static_prev
    end).(Main.frac())
    f2 = Main.frac(Reflaxe.Elixir.HaxeFloat.add(Main.frac(), 1))
    f3 = (fn reflaxe_static_prev ->
      Main.frac(Reflaxe.Elixir.HaxeFloat.sub(reflaxe_static_prev, 1))
      reflaxe_static_prev
    end).(Main.frac())
    f4 = Main.frac(Reflaxe.Elixir.HaxeFloat.sub(Main.frac(), 1))
    "#{Reflaxe.Elixir.HaxeFloat.to_string(short_circuit)}:#{Reflaxe.Elixir.HaxeFloat.to_string(reflaxe_static_prev)}:#{Reflaxe.Elixir.HaxeFloat.to_string(after_short)}:#{Reflaxe.Elixir.HaxeFloat.to_string(a)}:#{Reflaxe.Elixir.HaxeFloat.to_string(b)}:#{Reflaxe.Elixir.HaxeFloat.to_string(pair)}:#{Reflaxe.Elixir.HaxeFloat.to_string(c)}:#{Reflaxe.Elixir.HaxeFloat.to_string(d)}:#{Reflaxe.Elixir.HaxeFloat.to_string(Main.count())}:#{Reflaxe.Elixir.HaxeFloat.to_string(f1)}:#{Reflaxe.Elixir.HaxeFloat.to_string(f2)}:#{Reflaxe.Elixir.HaxeFloat.to_string(f3)}:#{Reflaxe.Elixir.HaxeFloat.to_string(f4)}:#{Reflaxe.Elixir.HaxeFloat.to_string(Main.frac())}"
  end
  defp control_flow_and_closure() do
    Main.sink(0)
    Main.sink(Main.sink() + 1)
    Main.sink(Main.sink() + 2)
    Main.sink(Main.sink() + 3)
    Main.sink(Main.sink() + 4)
    j = 0
    {_j} = Enum.reduce_while(Stream.iterate(0, fn n -> n + 1 end), {j}, fn _, {acc_j} ->
      try do
        if (acc_j < 3) do
          Main.sink(Main.sink() + 10)
          acc_j = acc_j + 1
          {:cont, {acc_j}}
        else
          {:halt, {acc_j}}
        end
      catch
        :throw, {:break, break_state} ->
          {:halt, break_state}
        :throw, {:continue, continue_state} ->
          {:cont, continue_state}
        :throw, :break ->
          {:halt, {acc_j}}
        :throw, :continue ->
          {:cont, {acc_j}}
      end
    end)
    g = Main.sink()
    if (g == 40) do
      Main.sink(Main.sink() + 2)
    else
      Main.sink(Main.sink() + 999)
    end
    bump = fn -> Main.sink(Main.sink() + 8) end
    bump.()
    Reflaxe.Elixir.HaxeFloat.to_string(Main.sink())
  end
  defp cross_class_static() do
    Counter.total(10)
    Counter.add_total(5)
    Counter.total(Counter.total() + 2)
    prev = (fn reflaxe_static_prev ->
      Counter.total(reflaxe_static_prev + 1)
      reflaxe_static_prev
    end).(Counter.total())
    next = Counter.total(Counter.total() + 1)
    Counter.camel_counter(4)
    Counter.camel_counter(Counter.camel_counter() + 3)
    camel_prev = (fn reflaxe_static_prev ->
      Counter.camel_counter(reflaxe_static_prev + 1)
      reflaxe_static_prev
    end).(Counter.camel_counter())
    "#{Reflaxe.Elixir.HaxeFloat.to_string(prev)}:#{Reflaxe.Elixir.HaxeFloat.to_string(next)}:#{Reflaxe.Elixir.HaxeFloat.to_string(Counter.total())}:#{Reflaxe.Elixir.HaxeFloat.to_string(camel_prev)}:#{Reflaxe.Elixir.HaxeFloat.to_string(Counter.camel_counter())}"
  end
  def lines() do
    ["guarded_null=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_guarded(nil))}", "guarded_zero=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_guarded(0))}", "guarded_one=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_guarded(1))}", "guarded_three=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_guarded(3))}", "plain_null=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_plain(nil))}", "plain_two=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_plain(2))}", "split_null=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_split(nil))}", "split_four=#{Reflaxe.Elixir.HaxeFloat.to_string(call_void_split(4))}", "compound=#{compound_ops()}", "rhs_order=#{rhs_side_effect_order()}", "incdec=#{inc_dec_ops()}", "control_closure=#{control_flow_and_closure()}", "cross_class=#{cross_class_static()}"]
  end
  def main() do
    _g = 0
    g_value = lines()
    Enum.each(g_value, fn line -> IO.puts(line) end)
  end
end
