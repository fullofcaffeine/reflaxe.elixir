# Exercises EReg match, matchSub (local + static while loops), ephemeral match,
# replace, map, and failed-match reset inside one long-lived BEAM process,
# asserting exact results and zero `{:reflaxe_ereg, _}` process-dictionary growth.

unless Main.match_one("pre-foo42-post") == "42|pre-|-post|4,5" do
  raise("unexpected match_one: #{inspect(Main.match_one("pre-foo42-post"))}")
end

unless Main.match_one("nope") == "none" do
  raise("unexpected match_one miss: #{inspect(Main.match_one("nope"))}")
end

unless Main.ephemeral_match("a/data/b") == true and Main.ephemeral_match("safe/path") == false do
  raise("unexpected ephemeral_match result")
end

unless Main.discarded_statement_match("k id=77 z") == "77" do
  raise("unexpected discarded_statement_match: #{inspect(Main.discarded_statement_match("k id=77 z"))}")
end

unless Main.short_circuit_static_preserves_prior_match(false, "new=2") == "false|old:1" do
  raise("short-circuit static match evaluated RHS when LHS was false: #{inspect(Main.short_circuit_static_preserves_prior_match(false, "new=2"))}")
end

unless Main.short_circuit_static_preserves_prior_match(true, "new=2") == "true|new:2" do
  raise("short-circuit static match failed when LHS was true: #{inspect(Main.short_circuit_static_preserves_prior_match(true, "new=2"))}")
end

unless Main.compare_static_matches("a=1", "b=2") == true and Main.compare_static_matches("a=1", "nope") == false do
  raise("unexpected compare_static_matches result")
end

unless Main.instance_field_match("x box=ok9 y") == "ok9@2" and Main.instance_field_match("nope") == "miss" do
  raise("unexpected instance_field_match: #{inspect(Main.instance_field_match("x box=ok9 y"))}")
end

unless Main.discarded_instance_field_match("x box=ok9 y") == "ok9|ok9" do
  raise("unexpected discarded_instance_field_match: #{inspect(Main.discarded_instance_field_match("x box=ok9 y"))}")
end

unless Main.scan_all_local("a=1 b=22 c=333") == "a:1@0,b:22@4,c:333@9" do
  raise("unexpected scan_all_local: #{inspect(Main.scan_all_local("a=1 b=22 c=333"))}")
end

unless Main.scan_all_static("x=9 y=88") == "x:9@0,y:88@4" do
  raise("unexpected scan_all_static: #{inspect(Main.scan_all_static("x=9 y=88"))}")
end

unless Main.replace_once("k=12 m=34") == "k=[12] m=34" do
  raise("unexpected replace_once: #{inspect(Main.replace_once("k=12 m=34"))}")
end

unless Main.replace_all("k=12 m=34") == "k=[12] m=[34]" do
  raise("unexpected replace_all: #{inspect(Main.replace_all("k=12 m=34"))}")
end

unless Main.map_once("12abc34def") == "12<abc@2>34def" do
  raise("unexpected map_once: #{inspect(Main.map_once("12abc34def"))}")
end

unless Main.map_all("12abc34def") == "12<abc@2>34<def@7>" do
  raise("unexpected map_all: #{inspect(Main.map_all("12abc34def"))}")
end

unless Main.cleared_after_failed_match() == true do
  raise("expected matched(0) to throw after failed match")
end

# Warm static field once, then assert zero process-dictionary growth across 500 iterations.
_ = Main.scan_all_static("a=1")
pdict_before = length(Process.get())
ereg_before = Process.get() |> Enum.count(fn {k, _} -> match?({:reflaxe_ereg, _}, k) end)

for i <- 1..500 do
  _ = Main.match_one("pre-foo#{i}-post")
  _ = Main.ephemeral_match("prefix/data/u#{i}")
  _ = Main.discarded_statement_match("id=#{i}")
  _ = Main.short_circuit_static_preserves_prior_match(false, "new=#{i}")
  _ = Main.compare_static_matches("a=#{i}", "b=#{i}")
  _ = Main.instance_field_match("box=v#{i}")
  _ = Main.scan_all_local("a=#{i} b=#{i + 1}")
  _ = Main.scan_all_static("k=#{i} v=#{i + 2}")
  _ = Main.replace_once("v=#{i} n=9")
  _ = Main.replace_all("v=#{i} n=#{i + 1}")
  _ = Main.map_once("00abc#{i}def")
  _ = Main.map_all("00abc#{i}def")
end

pdict_after = length(Process.get())
ereg_after = Process.get() |> Enum.count(fn {k, _} -> match?({:reflaxe_ereg, _}, k) end)

unless ereg_before == 0 and ereg_after == 0 do
  raise("expected 0 {:reflaxe_ereg, _} process dictionary entries, got before=#{ereg_before} after=#{ereg_after}")
end

unless pdict_after == pdict_before do
  raise("expected constant process dictionary size across 500 EReg iterations, got before=#{pdict_before} after=#{pdict_after}")
end

IO.puts("PASS: EReg stores match state on struct with zero process-dictionary leak")
