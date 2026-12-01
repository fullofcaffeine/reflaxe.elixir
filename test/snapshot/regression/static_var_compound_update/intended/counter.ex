defmodule Counter do
  defp __haxe_static_get__(key, init) do
    static_key = {:__haxe_static__, Counter, key}
    (case Process.get(static_key) do
      {:set, value} -> value
      nil ->
        value = init
        Process.put(static_key, {:set, value})
        value
    end)
  end
  defp __haxe_static_put__(key, value) do
    static_key = {:__haxe_static__, Counter, key}
    Process.put(static_key, {:set, value})
    value
  end
  def total() do
    __haxe_static_get__(:total, 10)
  end
  def total(value) do
    __haxe_static_put__(:total, value)
  end
  def camel_counter() do
    __haxe_static_get__(:camel_counter, 0)
  end
  def camel_counter(value) do
    __haxe_static_put__(:camel_counter, value)
  end
  def add_total(delta) do
    Counter.total(Counter.total() + delta)
  end
end
