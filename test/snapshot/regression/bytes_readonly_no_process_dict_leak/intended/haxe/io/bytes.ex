defmodule Bytes do
  import Kernel, except: [to_string: 1], warn: false
  defp new(length_param, b_param) do
    struct = %{:__reflaxe_class__ => Bytes, :length => nil, :b => nil, :ref_id => nil, :dict_key => nil}
    struct = %{struct | length: length_param}
    struct = %{struct | b: b_param}
    struct = %{struct | ref_id: :erlang.unique_integer([:positive])}
    struct = %{struct | dict_key: {:reflaxe_bytes, struct.ref_id}}
    struct
  end
  def get_string(struct, pos, len, _encoding \\ nil) do
    if (pos < 0 or len < 0 or pos + len > struct.length) do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Out of bounds"]
    end
    data = Process.get(struct.dict_key)
    data = if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b
    slice = :binary.part(data, pos, len)
    :unicode.characters_to_binary(slice, :utf8)
  end
  def to_string(struct) do
    apply(Map.get(struct, :__reflaxe_class__) || Map.get(struct, :__struct__), :get_string, [struct, 0, struct.length, nil])
  end
  def get(struct, pos) do
    if (pos < 0 or pos >= struct.length) do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Out of bounds"]
    end
    :binary.at((fn -> data = Process.get(struct.dict_key)
    if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b end).(), pos)
  end
  def set(struct, pos, v) do
    if (pos < 0 or pos >= struct.length) do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Out of bounds"]
    end
    data = Process.get(struct.dict_key)
    data = if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b
    before_part = if (pos > 0) do
      :binary.part(data, 0, pos)
    else
      <<>>
    end
    after_part = if (pos < (struct.length - 1)) do
      :binary.part(data, pos + 1, ((struct.length - pos) - 1))
    else
      <<>>
    end
    data = <<before_part::binary, v::8, after_part::binary>>
    struct = %{struct | b: data}
    Process.put(struct.dict_key, data)
  end
  def blit(struct, pos, src, srcpos, len) do
    if (pos < 0 or srcpos < 0 or len < 0 or pos + len > struct.length or srcpos + len > src.length) do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Out of bounds"]
    end
    data = Process.get(struct.dict_key)
    data = if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b
    src_slice = :binary.part(apply(Map.get(src, :__reflaxe_class__) || Map.get(src, :__struct__), :get_data, [src]), srcpos, len)
    before_part = if (pos > 0) do
      :binary.part(data, 0, pos)
    else
      <<>>
    end
    after_part = if (pos + len < struct.length) do
      :binary.part(data, pos + len, ((struct.length - pos) - len))
    else
      <<>>
    end
    data = <<before_part::binary, src_slice::binary, after_part::binary>>
    struct = %{struct | b: data}
    Process.put(struct.dict_key, data)
  end
  def sub(struct, pos, len) do
    if (pos < 0 or len < 0 or pos + len > struct.length) do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Out of bounds"]
    end
    sub_binary = (:binary.part((fn -> data = Process.get(struct.dict_key)
    if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b end).(), pos, len))
    new(len, sub_binary)
  end
  def compare(struct, other) do
    cond do
                (fn -> data = Process.get(struct.dict_key)
    if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b end).() < apply(Map.get(other, :__reflaxe_class__) || Map.get(other, :__struct__), :get_data, [other]) -> -1
                (fn -> data = Process.get(struct.dict_key)
    if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b end).() > apply(Map.get(other, :__reflaxe_class__) || Map.get(other, :__struct__), :get_data, [other]) -> 1
                true -> 0
            end
  end
  def get_data(struct) do
    data = Process.get(struct.dict_key)
    if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b
  end
  def to_hex(struct) do
    Base.encode16((fn -> data = Process.get(struct.dict_key)
    if (Reflaxe.Elixir.HaxeFloat.neq(data, nil)), do: data, else: struct.b end).(), case: :lower)
  end
  def alloc(length_param) do
    b = :binary.copy(<<0>>, length_param)
    new(length_param, b)
  end
  def of_string(s, _encoding \\ {:utf8}) do
    binary = :unicode.characters_to_binary(s, :utf8)
    length = byte_size(binary)
    new(length, binary)
  end
  def of_hex(s) do
    binary = Base.decode16!(s, case: :mixed)
    length = byte_size(binary)
    new(length, binary)
  end
  def of_data(b_param) do
    length = byte_size(b_param)
    new(length, b_param)
  end
end
