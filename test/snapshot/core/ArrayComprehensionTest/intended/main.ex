defmodule Main do
  def main() do
    _matrix = [(fn ->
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
    g = []
    g = g ++ [0]
    g = g
    g = g ++ [2]
    g = g
    g = g ++ [4]
    g = g
    g = g ++ [6]
    g = g
    g = g ++ [8]
    g = g
    _evens = g
    multiplier = 2
    _doubled = [0 * multiplier, multiplier, 2 * multiplier, 3 * multiplier, 4 * multiplier]
    nil
  end
end
