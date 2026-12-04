defmodule GenServerOptionBuilder do
  def with_name(name, options \\ nil) do
    options = if (Kernel.is_nil(options)), do: %{}, else: options
    options = Map.put(options, :name, elixir__.("String.to_atom(#{name})"))
    options
  end
  def with_via(module, name, options \\ nil) do
    options = if (Kernel.is_nil(options)), do: %{}, else: options
    options = Map.put(options, :name, elixir__.("{:via, #{Reflaxe.Elixir.HaxeFloat.to_string(module)}, #{Reflaxe.Elixir.HaxeFloat.to_string(name)}}"))
    options
  end
  def with_global_name(name, options \\ nil) do
    options = if (Kernel.is_nil(options)), do: %{}, else: options
    options = Map.put(options, :name, elixir__.("{:global, String.to_atom(#{name})}"))
    options
  end
  def with_infinite_timeout(options \\ nil) do
    options = if (Kernel.is_nil(options)), do: %{}, else: options
    options = Map.put(options, :timeout, :infinity)
    options
  end
  def with_trace(options \\ nil) do
    options = if (Kernel.is_nil(options)), do: %{}, else: options
    options = if (Kernel.is_nil(Map.get(options, :debug))) do
      Map.put(options, :debug, [])
    else
      options
    end
    _ = Map.get(options, :debug) ++ [:trace]
    options
  end
  def with_log(options \\ nil) do
    options = if (Kernel.is_nil(options)), do: %{}, else: options
    options = if (Kernel.is_nil(Map.get(options, :debug))) do
      Map.put(options, :debug, [])
    else
      options
    end
    _ = Map.get(options, :debug) ++ [:log]
    options
  end
  def with_statistics(options \\ nil) do
    options = if (Kernel.is_nil(options)), do: %{}, else: options
    options = if (Kernel.is_nil(Map.get(options, :debug))) do
      Map.put(options, :debug, [])
    else
      options
    end
    _ = Map.get(options, :debug) ++ [:statistics]
    options
  end
end
