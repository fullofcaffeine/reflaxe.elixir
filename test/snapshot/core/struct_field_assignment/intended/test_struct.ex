defmodule TestStruct do
  def new() do
    struct = %{:__reflaxe_class__ => TestStruct, :field => nil}
    struct = %{struct | field: ""}
    struct
  end
  def write(struct, value) do
    g = Type.typeof(value)
    struct = (case g do
      {:t_null} ->
        struct = %{struct | field: struct.field <> "null"}
        struct
      {:t_int} ->
        struct = %{struct | field: struct.field <> Reflaxe.Elixir.HaxeFloat.to_string(value)}
        struct
      _ ->
        struct = %{struct | field: struct.field <> "other"}
        struct
    end)
    struct
  end
end
