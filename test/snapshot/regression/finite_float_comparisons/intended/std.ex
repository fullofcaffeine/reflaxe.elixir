defmodule Std do
  def string(value) do
    Reflaxe.Elixir.HaxeFloat.to_string(value)
  end
  def parse_float(str) do
    Reflaxe.Elixir.HaxeFloat.parse(str)
  end
end
