# Exercises read-only Bytes construction, slicing, comparison, hex encoding,
# and SHA-256 hashing across 500 iterations in one long-lived BEAM process,
# asserting exact results and zero `{:reflaxe_bytes, _}` process-dictionary growth,
# while preserving shared mutable Bytes semantics when mutators are called.

expected_hello_sha256 = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"

unless Main.read_only_digest("hello") == "0|104|#{expected_hello_sha256}" do
  raise("unexpected read_only_digest: #{inspect(Main.read_only_digest("hello"))}")
end

pdict_before = length(Process.get())
bytes_before = Process.get() |> Enum.count(fn {k, _} -> match?({:reflaxe_bytes, _}, k) end)

for i <- 1..500 do
  _ = Main.read_only_digest("payload-#{i}")
end

pdict_after = length(Process.get())
bytes_after = Process.get() |> Enum.count(fn {k, _} -> match?({:reflaxe_bytes, _}, k) end)

unless bytes_before == 0 and bytes_after == 0 do
  raise("expected 0 {:reflaxe_bytes, _} process dictionary entries for read-only Bytes, got before=#{bytes_before} after=#{bytes_after}")
end

unless pdict_after == pdict_before do
  raise("expected constant process dictionary size across 500 read-only Bytes iterations, got before=#{pdict_before} after=#{pdict_after}")
end

unless Main.shared_mutation() == "ABCD|ABCD" do
  raise("unexpected shared_mutation result: #{inspect(Main.shared_mutation())}")
end

IO.puts("PASS: read-only Bytes uses zero process-dictionary entries while preserving mutable Bytes semantics")
