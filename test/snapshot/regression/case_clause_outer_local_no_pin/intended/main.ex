defmodule Main do
  def main() do
    v = "s1_side_ok=#{shape1_side_effect({:s_ok, "inner"})}"
    IO.puts(v)
    v = "s1_side_same=#{shape1_side_effect({:s_ok, "outer"})}"
    IO.puts(v)
    v = "s1_side_err=#{shape1_side_effect({:s_err, "boom"})}"
    IO.puts(v)
    v = "s1_param_side=#{shape1_param_side_effect({:s_ok, "inner"}, "param_outer")}"
    IO.puts(v)
    v = "s1_ret_ok=#{shape1_return({:s_ok, "inner"})}"
    IO.puts(v)
    v = "s1_ret_err=#{shape1_return({:s_err, "boom"})}"
    IO.puts(v)
    v = "s2_side_match=#{shape2_side_effect({:p, {:s_ok, "in_v"}, {:s_err, "in_e"}})}"
    IO.puts(v)
    v = "s2_side_other=#{shape2_side_effect({:p, {:s_err, "x"}, {:s_ok, "y"}})}"
    IO.puts(v)
    v = "s2_ret_match=#{shape2_return({:p, {:s_ok, "in_v"}, {:s_err, "in_e"}})}"
    IO.puts(v)
    v = "s3_some=#{shape3("x")}"
    IO.puts(v)
    v = "s3_none=#{shape3("")}"
    IO.puts(v)
    v = "s3_direct_some=#{shape3_direct({:some, "x"})}"
    IO.puts(v)
    v = "s3_direct_none=#{shape3_direct({:none})}"
    IO.puts(v)
    v = "s4_ok=#{shape4_sibling_assign({:s_ok, "inner"})}"
    IO.puts(v)
    v = "s4_err=#{shape4_sibling_assign({:s_err, "boom"})}"
    IO.puts(v)
    v = "s5_nested=#{shape5_nested_statement({:s_ok, "first"}, {:s_ok, "second"})}"
    IO.puts(v)
    v = "s5_nested_err=#{shape5_nested_statement({:s_ok, "first"}, {:s_err, "e2"})}"
    IO.puts(v)
  end
  defp find(s) do
    if (s == ""), do: {:none}, else: {:some, s}
  end
  def shape1_side_effect(r) do
    value = "outer"
    (case r do
      {:s_ok, value} -> IO.puts("side:" <> value)
      {:s_err, e} -> IO.puts("side_err:" <> e)
    end)
    value
  end
  def shape1_param_side_effect(r, value) do
    (case r do
      {:s_ok, value} -> IO.puts("param_side:" <> value)
      {:s_err, e} -> IO.puts("param_err:" <> e)
    end)
    value
  end
  def shape1_return(r) do
    value = "outer"
    if (value == "") do
      "never"
    else
      switch_result_1 = (case r do
        {:s_ok, value} -> "ok:#{value}"
        {:s_err, e} -> "err:#{e}"
      end)
      switch_result_1
    end
  end
  def shape2_side_effect(p) do
    value = "outer_v"
    e = "outer_e"
    g = elem(p, 1)
    g1 = elem(p, 2)
    (case g do
      {:s_ok, value_shadow} ->
        (case g1 do
          {:s_err, e_shadow} -> IO.puts("p:" <> value_shadow <> ":" <> e_shadow)
          _ -> IO.puts("p:other")
        end)
      _ -> IO.puts("p:other")
    end)
    "#{value},#{e}"
  end
  def shape2_return(p) do
    value = "outer_v"
    e = "outer_e"
    if (value == "" or e == "") do
      "never"
    else
      g = elem(p, 1)
      g_value = elem(p, 2)
      (case g do
        {:s_ok, value} ->
          (case g_value do
            {:s_err, e} -> "#{value}:#{e}"
            _ -> "other"
          end)
        _ -> "other"
      end)
    end
  end
  def shape3(k) do
    v = "d"
    g = find(k)
    v = (case g do
      {:some, payload_v} ->
        v = payload_v
        v
      {:none} -> v
    end)
    v
  end
  def shape3_direct(opt) do
    v = "d"
    v = (case opt do
      {:some, payload_v} ->
        v = payload_v
        v
      {:none} -> v
    end)
    v
  end
  def shape4_sibling_assign(r) do
    value = "outer"
    out = "none"
    reflaxe_outer_value_1 = value
    {out, value} = (case r do
      {:s_ok, value} ->
        out = "got:#{value}"
        {out, reflaxe_outer_value_1}
      {:s_err, _} ->
        value = "changed"
        {out, value}
    end)
    "#{value}|#{out}"
  end
  def shape5_nested_statement(a, b) do
    (case a do
      {:s_ok, value} ->
        inner = (case b do
          {:s_ok, value} ->
            inner = "b=#{value}"
            inner
          {:s_err, e} ->
            inner = "be=#{e}"
            inner
        end)
        "a=#{value},#{inner},after=#{value}"
      {:s_err, e} -> "ae=#{e}"
    end)
  end
end
