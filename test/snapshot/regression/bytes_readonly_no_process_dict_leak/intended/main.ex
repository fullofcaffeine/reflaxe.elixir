defmodule Main do
  def read_only_digest(text) do
    b = Bytes.of_string(text, {:utf8})
    sub = apply(Map.get(b, :__reflaxe_class__) || Map.get(b, :__struct__), :sub, [b, 0, b.length])
    roundtrip = apply(Map.get(sub, :__reflaxe_class__) || Map.get(sub, :__struct__), :to_string, [sub])
    from_hex = Bytes.of_hex(apply(Map.get(sub, :__reflaxe_class__) || Map.get(sub, :__struct__), :to_hex, [sub]))
    cmp = apply(Map.get(b, :__reflaxe_class__) || Map.get(b, :__struct__), :compare, [b, from_hex])
    first_byte = if (b.length > 0) do
      apply(Map.get(b, :__reflaxe_class__) || Map.get(b, :__struct__), :get, [b, 0])
    else
      -1
    end
    reflaxe_dispatch_receiver_node_0 = Haxe.Crypto.Sha256.make(Bytes.of_string(roundtrip, {:utf8}))
    digest = apply(Map.get(reflaxe_dispatch_receiver_node_0, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_0, :__struct__), :to_hex, [reflaxe_dispatch_receiver_node_0])
    "#{Reflaxe.Elixir.HaxeFloat.to_string(cmp)}|#{Reflaxe.Elixir.HaxeFloat.to_string(first_byte)}|#{digest}"
  end
  def shared_mutation() do
    buf = Bytes.alloc(4)
    alias_ = buf
    apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :set, [buf, 0, 65])
    apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :set, [buf, 1, 66])
    src = Bytes.of_string("CD", {:utf8})
    apply(Map.get(alias_, :__reflaxe_class__) || Map.get(alias_, :__struct__), :blit, [alias_, 2, src, 0, 2])
    "#{apply(Map.get(buf, :__reflaxe_class__) || Map.get(buf, :__struct__), :to_string, [buf])}|#{apply(Map.get(alias_, :__reflaxe_class__) || Map.get(alias_, :__struct__), :to_string, [alias_])}"
  end
  def main() do
    read_only_digest("hello")
    shared_mutation()
  end
end
