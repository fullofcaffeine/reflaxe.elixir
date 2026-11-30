defmodule RecBox do
  def wrap_rec(arg0) do
    {0, arg0}
  end
  def empty_rec() do
    {1}
  end
  def __haxe_enum_constructs__() do
    ["WrapRec", "EmptyRec"]
  end
  def __haxe_enum_index__(value) do
    tag = case value do
      tuple when is_tuple(tuple) and tuple_size(tuple) > 0 -> elem(tuple, 0)
      atom when is_atom(atom) -> atom
      _ -> nil
    end
    case tag do
        0 -> 0
        :wrap_rec -> 0
        1 -> 1
        :empty_rec -> 1
        _ -> raise "Unknown enum value " <> Kernel.inspect(value) <> " for RecBox"
    end
  end
  def __haxe_enum_constructor__(value) do
    tag = case value do
      tuple when is_tuple(tuple) and tuple_size(tuple) > 0 -> elem(tuple, 0)
      atom when is_atom(atom) -> atom
      _ -> nil
    end
    case tag do
        0 -> "WrapRec"
        :wrap_rec -> "WrapRec"
        1 -> "EmptyRec"
        :empty_rec -> "EmptyRec"
        _ -> raise "Unknown enum value " <> Kernel.inspect(value) <> " for RecBox"
    end
  end
  def __haxe_enum_create_by_name__(constructor, params) do
    values = case params do
      nil -> []
      arr when is_list(arr) -> arr
      other -> List.wrap(other)
    end
    case constructor do
      "WrapRec" when length(values) == 1 -> List.to_tuple([:wrap_rec | values])
      "WrapRec" -> raise "Enum constructor WrapRec expects 1 params for RecBox"
      "EmptyRec" when values == [] -> List.to_tuple([:empty_rec | values])
      "EmptyRec" -> raise "Enum constructor EmptyRec expects 0 params for RecBox"
      other -> raise "Unknown enum constructor " <> Kernel.inspect(other) <> " for RecBox"
    end
  end
  def __haxe_enum_create_by_index__(index, params) do
    values = case params do
      nil -> []
      arr when is_list(arr) -> arr
      other -> List.wrap(other)
    end
    case index do
      0 when length(values) == 1 -> List.to_tuple([:wrap_rec | values])
      0 -> raise "Enum constructor WrapRec expects 1 params for RecBox"
      1 when values == [] -> List.to_tuple([:empty_rec | values])
      1 -> raise "Enum constructor EmptyRec expects 0 params for RecBox"
      other -> raise "Unknown enum constructor index " <> Kernel.inspect(other) <> " for RecBox"
    end
  end
  def __haxe_enum_all__() do
    [{:empty_rec}]
  end
  def __haxe_enum_eq__(left, right) do
    left_name = __haxe_enum_constructor__(left)
    right_name = __haxe_enum_constructor__(right)
    left_params = case left do
      tuple when is_tuple(tuple) and tuple_size(tuple) > 1 -> tl(Tuple.to_list(tuple))
      _ -> []
    end
    right_params = case right do
      tuple when is_tuple(tuple) and tuple_size(tuple) > 1 -> tl(Tuple.to_list(tuple))
      _ -> []
    end
    left_name == right_name and left_params == right_params
  end
end
