defmodule TriBox do
  def hold(arg0) do
    {0, arg0}
  end
  def empty_slot() do
    {1}
  end
  def closed_slot() do
    {2}
  end
  def __haxe_enum_constructs__() do
    ["Hold", "EmptySlot", "ClosedSlot"]
  end
  def __haxe_enum_index__(value) do
    tag = case value do
      tuple when is_tuple(tuple) and tuple_size(tuple) > 0 -> elem(tuple, 0)
      atom when is_atom(atom) -> atom
      _ -> nil
    end
    case tag do
        0 -> 0
        :hold -> 0
        1 -> 1
        :empty_slot -> 1
        2 -> 2
        :closed_slot -> 2
        _ -> raise "Unknown enum value " <> Kernel.inspect(value) <> " for TriBox"
    end
  end
  def __haxe_enum_constructor__(value) do
    tag = case value do
      tuple when is_tuple(tuple) and tuple_size(tuple) > 0 -> elem(tuple, 0)
      atom when is_atom(atom) -> atom
      _ -> nil
    end
    case tag do
        0 -> "Hold"
        :hold -> "Hold"
        1 -> "EmptySlot"
        :empty_slot -> "EmptySlot"
        2 -> "ClosedSlot"
        :closed_slot -> "ClosedSlot"
        _ -> raise "Unknown enum value " <> Kernel.inspect(value) <> " for TriBox"
    end
  end
  def __haxe_enum_create_by_name__(constructor, params) do
    values = case params do
      nil -> []
      arr when is_list(arr) -> arr
      other -> List.wrap(other)
    end
    case constructor do
      "Hold" when length(values) == 1 -> List.to_tuple([:hold | values])
      "Hold" -> raise "Enum constructor Hold expects 1 params for TriBox"
      "EmptySlot" when values == [] -> List.to_tuple([:empty_slot | values])
      "EmptySlot" -> raise "Enum constructor EmptySlot expects 0 params for TriBox"
      "ClosedSlot" when values == [] -> List.to_tuple([:closed_slot | values])
      "ClosedSlot" -> raise "Enum constructor ClosedSlot expects 0 params for TriBox"
      other -> raise "Unknown enum constructor " <> Kernel.inspect(other) <> " for TriBox"
    end
  end
  def __haxe_enum_create_by_index__(index, params) do
    values = case params do
      nil -> []
      arr when is_list(arr) -> arr
      other -> List.wrap(other)
    end
    case index do
      0 when length(values) == 1 -> List.to_tuple([:hold | values])
      0 -> raise "Enum constructor Hold expects 1 params for TriBox"
      1 when values == [] -> List.to_tuple([:empty_slot | values])
      1 -> raise "Enum constructor EmptySlot expects 0 params for TriBox"
      2 when values == [] -> List.to_tuple([:closed_slot | values])
      2 -> raise "Enum constructor ClosedSlot expects 0 params for TriBox"
      other -> raise "Unknown enum constructor index " <> Kernel.inspect(other) <> " for TriBox"
    end
  end
  def __haxe_enum_all__() do
    [{:empty_slot}, {:closed_slot}]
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
