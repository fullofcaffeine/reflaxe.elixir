defmodule Haxe.Resource do
  defp entries() do
    [%{name: "snap/greeting.txt", data: "SGVsbG8gZnJvbSBzbmFwc2hvdAo="}, %{name: "snap/sample.bin", data: "AAH/"}]
  end
  def list_names() do
    g_value = entries()
    g = Enum.map(g_value, fn entry -> entry.name end)
    g
  end
  def get_string(name) do
    bytes = get_bytes(name)
    if (Kernel.is_nil(bytes)) do
      nil
    else
      data = apply(Map.get(bytes, :__reflaxe_class__) || Map.get(bytes, :__struct__), :get_data, [bytes])
      case :unicode.characters_to_binary(data, :utf8) do valid when is_binary(valid) -> valid; _ -> data end
    end
  end
  def get_bytes(name) do
    if (Kernel.is_nil(name)) do
      nil
    else
      _g = 0
      g_value = entries()
      (case Enum.reduce_while(g_value, {:__reflaxe_continue__, {}}, fn entry, {:__reflaxe_continue__, {}} ->
        if (entry.name == name), do: {:halt, {:__reflaxe_return__, Haxe.Crypto.Base64.decode(entry.data, nil)}}, else: {:cont, {:__reflaxe_continue__, {}}}
      end) do
        {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
        {:__reflaxe_continue__, {}} ->
          {} = {}
          nil
      end)
    end
  end
end
