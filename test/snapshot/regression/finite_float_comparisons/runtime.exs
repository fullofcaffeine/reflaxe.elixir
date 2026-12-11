ExUnit.start()

defmodule FiniteFloatComparisonsRuntimeTest do
  use ExUnit.Case

  test "proven-finite comparisons match Haxe semantics" do
    assert Main.int_vs_literal_eq(1) == false
    assert Main.int_vs_literal_neq(2) == true
    assert Main.int_vs_literal_lt(1) == true
    assert Main.int_vs_literal_lt(2) == false
    assert Main.int_vs_literal_lte(1) == true
    assert Main.int_vs_literal_lte(2) == false
    assert Main.int_vs_literal_gt(2) == true
    assert Main.int_vs_literal_gt(1) == false
    assert Main.int_vs_literal_gte(2) == true
    assert Main.int_vs_literal_gte(1) == false
    assert Main.neg_finite_order(true) == true
    assert Main.neg_finite_order(false) == true
    assert Main.branch_finite_order(true) == true
    assert Main.branch_finite_order(false) == false
    assert Main.nullable_int_eq(nil) == false
    assert Main.nullable_int_eq(1) == false
  end

  test "side-effecting finite operands evaluate left-to-right exactly once" do
    assert Main.side_effect_order("ev") == "ev:L,ev:R:true"
  end

  test "unknown, nullable-ordered, NaN, infinity, and arithmetic comparisons keep HaxeFloat semantics" do
    nan = Reflaxe.Elixir.HaxeFloat.nan()
    pos_inf = Reflaxe.Elixir.HaxeFloat.positive_infinity()
    neg_inf = Reflaxe.Elixir.HaxeFloat.negative_infinity()

    assert Main.unknown_float_eq(1.5) == true
    assert Main.unknown_float_eq(nan) == false
    assert Main.unknown_float_lt(1.0) == true
    assert Main.unknown_float_lt(nan) == false
    assert Main.unknown_float_lt(neg_inf) == true
    assert Main.unknown_float_lt(pos_inf) == false

    # Ordered comparison with nil must return false (native Elixir 1 < nil is true).
    assert Main.nullable_int_lt(nil) == false
    assert Main.nullable_int_lt(1) == true

    assert Main.dynamic_eq(1.5) == true
    assert Main.dynamic_eq(nan) == false
    assert Main.nan_self_eq() == false
    assert Main.nan_self_neq() == true
    assert Main.infinity_gt() == true
    assert Main.division_eq(3, 2) == true
    assert Main.division_eq(0, 0) == false
    assert Main.float_add_lt(0.5, 0.5) == true
    assert Main.float_add_lt(nan, 0.5) == false
    assert Main.parsed_float_eq("1.5") == true
    assert Main.parsed_float_eq("not-a-number") == false
    assert Main.unboxed_enum_cast_eq({:box, nan}, {:box, nan}) == false
    assert Main.direct_unboxed_enum_cast_eq({:box, nan}, {:box, nan}) == false
    assert Main.underscore_finite_lt(1001) == true
    assert Main.underscore_finite_lt(1000) == false
  end
end
