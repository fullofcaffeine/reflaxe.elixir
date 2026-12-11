defmodule Main do
  def int_vs_literal_eq(n) do
    n == 1.5
  end
  def int_vs_literal_neq(n) do
    n != 1.5
  end
  def int_vs_literal_lt(n) do
    n < 1.5
  end
  def int_vs_literal_lte(n) do
    n <= 1.5
  end
  def int_vs_literal_gt(n) do
    n > 1.5
  end
  def int_vs_literal_gte(n) do
    n >= 1.5
  end
  def neg_finite_order(flag) do
    Reflaxe.Elixir.HaxeFloat.neg((if (flag), do: 1.5, else: 2.5)) < 0
  end
  def branch_finite_order(flag) do
    (if (flag), do: 1, else: 2.5) < 2
  end
  def nullable_int_eq(n) do
    n == 1.5
  end
  def side_effect_order(tag) do
    order = []
    order = order ++ ["#{tag}:L"]
    order = order ++ ["#{tag}:R"]
    lt_result = 1.5 < 2.5
    "#{Enum.join(order, ",")}:#{if (lt_result), do: "true", else: "false"}"
  end
  def unknown_float_eq(x) do
    Reflaxe.Elixir.HaxeFloat.eq(x, 1.5)
  end
  def unknown_float_lt(x) do
    Reflaxe.Elixir.HaxeFloat.lt(x, 1.5)
  end
  def nullable_int_lt(n) do
    Reflaxe.Elixir.HaxeFloat.lt(n, 1.5)
  end
  def dynamic_eq(v) do
    Reflaxe.Elixir.HaxeFloat.eq(v, 1.5)
  end
  def nan_self_eq() do
    Reflaxe.Elixir.HaxeFloat.eq(Reflaxe.Elixir.HaxeFloat.nan(), Reflaxe.Elixir.HaxeFloat.nan())
  end
  def nan_self_neq() do
    Reflaxe.Elixir.HaxeFloat.neq(Reflaxe.Elixir.HaxeFloat.nan(), Reflaxe.Elixir.HaxeFloat.nan())
  end
  def infinity_gt() do
    Reflaxe.Elixir.HaxeFloat.gt(Reflaxe.Elixir.HaxeFloat.positive_infinity(), 1.5)
  end
  def division_eq(a, b) do
    Reflaxe.Elixir.HaxeFloat.eq(Reflaxe.Elixir.HaxeFloat.divide(a, b), 1.5)
  end
  def float_add_lt(a, b) do
    Reflaxe.Elixir.HaxeFloat.lt(Reflaxe.Elixir.HaxeFloat.add(a, b), 1.5)
  end
  def parsed_float_eq(s) do
    Reflaxe.Elixir.HaxeFloat.eq(Reflaxe.Elixir.HaxeFloat.parse(s), 1.5)
  end
  def unboxed_enum_cast_eq(a, b) do
    fa = elem(a, 1)
    fb = elem(b, 1)
    Reflaxe.Elixir.HaxeFloat.eq(fa, fb)
  end
  def direct_unboxed_enum_cast_eq(a, b) do
    Reflaxe.Elixir.HaxeFloat.eq(elem(a, 1), elem(b, 1))
  end
  def underscore_finite_lt(n) do
    1000.5 < n
  end
  def main() do
    _ = int_vs_literal_eq(1)
    _ = int_vs_literal_neq(2)
    _ = int_vs_literal_lt(1)
    _ = int_vs_literal_lte(1)
    _ = int_vs_literal_gt(2)
    _ = int_vs_literal_gte(2)
    _ = neg_finite_order(true)
    _ = branch_finite_order(true)
    _ = nullable_int_eq(nil)
    _ = unknown_float_eq(1.5)
    _ = unknown_float_lt(1)
    _ = nullable_int_lt(nil)
    _ = dynamic_eq(1.5)
    _ = nan_self_eq()
    _ = nan_self_neq()
    _ = infinity_gt()
    _ = division_eq(3, 2)
    _ = float_add_lt(0.5, 0.5)
    _ = parsed_float_eq("1.5")
    _ = unboxed_enum_cast_eq({:box, Reflaxe.Elixir.HaxeFloat.nan()}, {:box, Reflaxe.Elixir.HaxeFloat.nan()})
    _ = direct_unboxed_enum_cast_eq({:box, Reflaxe.Elixir.HaxeFloat.nan()}, {:box, Reflaxe.Elixir.HaxeFloat.nan()})
    _ = underscore_finite_lt(1001)
    _order = side_effect_order("init")
    _count = 22
  end
end
