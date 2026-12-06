defmodule Main do
  def simple_nested() do
    [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [0]
      g_shadow = g_shadow ++ [1]
      g_shadow ++ [2]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [3]
      g_shadow = g_shadow ++ [4]
      g_shadow ++ [5]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [6]
      g_shadow = g_shadow ++ [7]
      g_shadow ++ [8]
    end).()]
  end
  def constant_range_unrolled() do
    [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [0]
      g_shadow ++ [1]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [0]
      g_shadow ++ [1]
    end).()]
  end
  def nested_with_condition() do
    [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [0]
      g_shadow ++ [2]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [5]
      g_shadow ++ [7]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [8]
      g_shadow ++ [10]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [13]
      g_shadow ++ [15]
    end).()]
  end
  def deeply_nested() do
    [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [0]
        g_shadow_b ++ [1]
      end).()]
      g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [2]
        g_shadow_b ++ [3]
      end).()]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [4]
        g_shadow_b ++ [5]
      end).()]
      g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [6]
        g_shadow_b ++ [7]
      end).()]
    end).()]
  end
  def four_level_nesting() do
    [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [0]
          g_shadow_c ++ [1]
        end).()]
        g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [2]
          g_shadow_c ++ [3]
        end).()]
      end).()]
      g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [4]
          g_shadow_c ++ [5]
        end).()]
        g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [6]
          g_shadow_c ++ [7]
        end).()]
      end).()]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [8]
          g_shadow_c ++ [9]
        end).()]
        g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [10]
          g_shadow_c ++ [11]
        end).()]
      end).()]
      g_shadow ++ [(fn ->
        g_shadow_b = []
        g_shadow_b = g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [12]
          g_shadow_c ++ [13]
        end).()]
        g_shadow_b ++ [(fn ->
          g_shadow_c = []
          g_shadow_c = g_shadow_c ++ [14]
          g_shadow_c ++ [15]
        end).()]
      end).()]
    end).()]
  end
  def nested_with_expression() do
    [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(0) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(0)]
      g_shadow = g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(0) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(1)]
      g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(0) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(2)]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(1) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(0)]
      g_shadow = g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(1) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(1)]
      g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(1) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(2)]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(2) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(0)]
      g_shadow = g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(2) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(1)]
      g_shadow ++ ["R" <> Reflaxe.Elixir.HaxeFloat.to_string(2) <> "C" <> Reflaxe.Elixir.HaxeFloat.to_string(2)]
    end).()]
  end
  def nested_with_block() do
    [(fn ->
      g_shadow = []
      temp = 0
      g_shadow = g_shadow ++ [temp]
      temp = 0
      g_shadow = g_shadow ++ [temp + 1]
      temp = 0
      g_shadow ++ [temp + 2]
    end).(), (fn ->
      g_shadow = []
      temp = 0
      g_shadow = g_shadow ++ [temp + 1]
      temp = 1
      g_shadow = g_shadow ++ [temp + 2]
      temp = 2
      g_shadow ++ [temp + 3]
    end).(), (fn ->
      g_shadow = []
      temp = 0
      g_shadow = g_shadow ++ [temp + 2]
      temp = 2
      g_shadow = g_shadow ++ [temp + 3]
      temp = 4
      g_shadow ++ [temp + 4]
    end).()]
  end
  def mixed_constant_variable() do
    n = 3
    g2 = n
    g = Enum.map(0..(g2 - 1)//1, fn i ->
      (fn ->
        g_shadow = []
        g_shadow = g_shadow ++ [i]
        g_shadow ++ [i + 1]
      end).()
    end)
    g
  end
  def nested_in_expression() do
    sum = 0
    data = [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [0]
      g_shadow = g_shadow ++ [1]
      g_shadow ++ [2]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [1]
      g_shadow = g_shadow ++ [2]
      g_shadow ++ [3]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [2]
      g_shadow = g_shadow ++ [3]
      g_shadow ++ [4]
    end).()]
    sum = Enum.reduce(data, sum, fn row, sum_acc -> Enum.reduce(row, sum_acc, fn val, sum_acc -> sum_acc + val end) end)
    sum
  end
  def with_meta_and_parens() do
    [(fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [0]
      g_shadow ++ [1]
    end).(), (fn ->
      g_shadow = []
      g_shadow = g_shadow ++ [2]
      g_shadow ++ [3]
    end).()]
  end
  def mixed_with_literals() do
    [(fn ->
      g = []
      g = g ++ [0]
      g = g ++ [2]
      g = g ++ [4]
      g
    end).(), [10, 20, 30], (fn ->
      g = []
      g = g ++ [100]
      g = g ++ [101]
      g = g ++ [102]
      g
    end).()]
  end
  def comprehension_from_iterable() do
    source = [1, 2, 3]
    g = []
    Enum.reverse(Enum.reduce(source, g, fn x, g_acc -> [Enum.map(source, fn y -> x * y end) | g_acc] end))
  end
  def empty_comprehensions() do
    []
  end
  def single_element_nested() do
    [(fn ->
      g_shadow = []
      g_shadow ++ [0]
    end).()]
  end
  def main() do
    simple_nested()
    constant_range_unrolled()
    nested_with_condition()
    deeply_nested()
    four_level_nesting()
    nested_with_expression()
    nested_with_block()
    mixed_constant_variable()
    nested_in_expression()
    with_meta_and_parens()
    mixed_with_literals()
    comprehension_from_iterable()
    empty_comprehensions()
    single_element_nested()
    nil
  end
end
