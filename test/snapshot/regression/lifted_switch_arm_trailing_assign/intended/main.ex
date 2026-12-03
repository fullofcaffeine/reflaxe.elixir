defmodule Main do
  defp id(n) do
    n
  end
  defp nested_switch_trailing_compound(a, b) do
    log = ""
    log = (case a do
      {:ok, value} ->
        log = "#{log}a=#{value}"
        log = (case b do
          {:ok, value} ->
            log = "#{log},b=#{value}"
            log
          {:err, e} ->
            log = "#{log},be=#{e}"
            log
        end)
        log = "#{log},after=#{value}"
        log
      {:err, e} ->
        log = "#{log}ae=#{e}"
        log
    end)
    log
  end
  defp trailing_new_outer_assign(a) do
    code = 0
    {code, log} = (case a do
      {:ok, value} ->
        tmp = StringTools.haxe_length(value)
        log = "len=#{Reflaxe.Elixir.HaxeFloat.to_string(tmp)}"
        code = tmp + 10
        {code, log}
      {:err, e} ->
        log = "err=#{e}"
        {code, log}
    end)
    "#{log}/code=#{Reflaxe.Elixir.HaxeFloat.to_string(code)}"
  end
  defp arm_local_shadow_with_trailing_outer_update(o) do
    value = 100
    n = 0
    {n, value} = (case o do
      {:some, x} ->
        value = x
        n_shadow = id(x)
        value = value + n_shadow
        {n, value}
      {:none} ->
        n = -1
        {n, value}
    end)
    "#{Reflaxe.Elixir.HaxeFloat.to_string(value)}/#{Reflaxe.Elixir.HaxeFloat.to_string(n)}"
  end
  defp inner_switch_and_trailing_outer_update(a, b) do
    log = ""
    count = 0
    {count, log} = (case a do
      {:ok, value} ->
        tag = value
        log = (case b do
          {:ok, v} ->
            log = "#{log}#{v}"
            log
          {:err, e} ->
            log = "#{log}#{e}"
            log
        end)
        count = StringTools.haxe_length(tag)
        {count, log}
      {:err, _} -> {count, log}
    end)
    "#{log}/#{Reflaxe.Elixir.HaxeFloat.to_string(count)}"
  end
  defp arm_local_trailing_reassign_does_not_escape(o) do
    acc = 0
    n = 10
    {acc, n} = (case o do
      {:some, x} ->
        acc = x
        n_shadow = id(x) + 1
        _ = n_shadow * 2
        {acc, n}
      {:none} ->
        n = -1
        {acc, n}
    end)
    "#{Reflaxe.Elixir.HaxeFloat.to_string(acc)}/#{Reflaxe.Elixir.HaxeFloat.to_string(n)}"
  end
  defp value_position_block_trailing_assign(x) do
    acc = 1
    t = 99
    {acc, reflaxe_call_value_0} = (fn ->
      t_shadow = id(x)
      acc = acc + t_shadow
      acc = acc + 10
      {acc, acc}
    end).()
    res = reflaxe_call_value_0
    "#{Reflaxe.Elixir.HaxeFloat.to_string(res)}/#{Reflaxe.Elixir.HaxeFloat.to_string(acc)}/#{Reflaxe.Elixir.HaxeFloat.to_string(t)}"
  end
  defp value_position_trailing_new_outer_assign(x) do
    {log, code, reflaxe_call_value_1} = (fn ->
      tmp = id(x) + 1
      log = "v=" <> Reflaxe.Elixir.HaxeFloat.to_string(tmp)
      code = tmp * 2
      {log, code, code}
    end).()
    res = reflaxe_call_value_1
    "#{Reflaxe.Elixir.HaxeFloat.to_string(res)}/#{log}/#{Reflaxe.Elixir.HaxeFloat.to_string(code)}"
  end
  def main() do
    v = "nested1:#{nested_switch_trailing_compound({:ok, "first"}, {:ok, "second"})}"
    IO.puts(v)
    v = "nested2:#{nested_switch_trailing_compound({:ok, "first"}, {:err, "boom"})}"
    IO.puts(v)
    v = "nested3:#{nested_switch_trailing_compound({:err, "top"}, {:ok, "ignored"})}"
    IO.puts(v)
    v = "trail1:#{trailing_new_outer_assign({:ok, "abc"})}"
    IO.puts(v)
    v = "trail2:#{trailing_new_outer_assign({:err, "x"})}"
    IO.puts(v)
    v = "va5_some:#{arm_local_shadow_with_trailing_outer_update({:some, 3})}"
    IO.puts(v)
    v = "va5_none:#{arm_local_shadow_with_trailing_outer_update({:none})}"
    IO.puts(v)
    v = "inner1:#{inner_switch_and_trailing_outer_update({:ok, "abc"}, {:ok, "hit"})}"
    IO.puts(v)
    v = "inner2:#{inner_switch_and_trailing_outer_update({:ok, "abc"}, {:err, "miss"})}"
    IO.puts(v)
    v = "local_some:#{arm_local_trailing_reassign_does_not_escape({:some, 4})}"
    IO.puts(v)
    v = "local_none:#{arm_local_trailing_reassign_does_not_escape({:none})}"
    IO.puts(v)
    v = "valblock:#{value_position_block_trailing_assign(5)}"
    IO.puts(v)
    v = "valnew:#{value_position_trailing_new_outer_assign(6)}"
    IO.puts(v)
  end
end
