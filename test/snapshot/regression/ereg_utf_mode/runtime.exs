# Build the inputs natively in Elixir so the compiler cannot rewrite them.
accent = "e" <> <<0x301::utf8>> <> "x"
accent_neg = "ae" <> <<0x301::utf8>> <> "b"
flag = <<0x1F1E7::utf8, 0x1F1F7::utf8>>
flag_text = flag <> "x"
flag_neg = "a" <> flag <> "b"
cjk_text = "中文abc"
cjk_neg = "a中b"
crlf_cjk = "ab\r\n中文\r\ncd"
lf_cjk = "ab\n中文\ncd"

cases = [
  {"dot_cjk", cjk_text, ".", "g", true},
  {"dot_accent", accent, ".", "g", true},
  {"dot_flag", flag_text, ".", "g", true},
  {"word_cjk", cjk_text, "\\w+", "g", true},
  {"word_cjk_u", cjk_text, "\\w+", "gu", true},
  {"word_accent", accent, "\\w+", "g", true},
  {"word_flag", flag_text, "\\w+", "g", true},
  {"neg_cjk", cjk_neg, "[^a]", "g", true},
  {"neg_accent", accent_neg, "[^a]", "g", true},
  {"neg_flag", flag_neg, "[^a]", "g", true},
  {"caret_dot_crlf", crlf_cjk, "^.", "mg", true},
  {"dot_dollar_crlf", crlf_cjk, ".$", "mg", true},
  {"caret_dot_lf", lf_cjk, "^.", "mg", true},
  {"dot_dollar_lf", lf_cjk, ".$", "mg", true},
  {"caret_m_crlf", crlf_cjk, "^", "m", true},
  {"dollar_m_crlf", crlf_cjk, "$", "m", true},
  {"caret_mg_crlf", crlf_cjk, "^", "mg", false},
  {"dollar_mg_crlf", crlf_cjk, "$", "mg", false},
  {"caret_mg_lf", lf_cjk, "^", "mg", false},
  {"dollar_mg_lf", lf_cjk, "$", "mg", false},
  {"lit_cjk", crlf_cjk, "中.", "g", true, true},
  {"lit_accent", accent_neg, "e" <> <<0x301::utf8>>, "g", true, true},
  {"lit_flag", flag_neg, flag, "g", true, true}
]

plain = fn text ->
  for <<code::utf8 <- text>>, into: "" do
    if code < 32 or code > 126 or code == ?\\,
      do: "\\u{" <> Integer.to_string(code, 16) <> "}",
      else: <<code::utf8>>
  end
end

actual =
  Enum.flat_map(cases, fn row ->
    {label, text, pattern, options, with_map, with_split} =
      case row do
        {l, t, p, o, m, s} -> {l, t, p, o, m, s}
        {l, t, p, o, m} -> {l, t, p, o, m, false}
      end

    [
      "#{label} found #{plain.(Main.found(text, pattern, options))}",
      "#{label} replaced #{plain.(Main.replaced(text, pattern, options, "|"))}"
    ] ++
      if(with_map, do: ["#{label} mapped #{plain.(Main.mapped(text, pattern, options))}"], else: []) ++
      if(with_split, do: ["#{label} pieces #{plain.(Main.pieces(text, pattern, options))}"], else: [])
  end)

expected = __DIR__ |> Path.join("interpreter.txt") |> File.read!() |> String.split("\n", trim: true)

unless length(actual) == length(expected),
  do: raise("expected #{length(expected)} lines, got #{length(actual)}")

failures =
  for {want, got} <- Enum.zip(expected, actual),
      want != got,
      do: "  interpreter: #{want}\n  BEAM:        #{got}"

unless failures == [],
  do: raise("EReg UTF mode results differ from Haxe interpreter:\n" <> Enum.join(failures, "\n"))

# Direct BEAM verification for zero-length multiline map over multi-byte UTF-8:
# must match at whole line starts/ends without splitting "中".
mapped_caret = Main.mapped(crlf_cjk, "^", "mg")
want_caret = "<@0:0>ab\r\n<@4:0>中文\r\n<@8:0>cd"
unless mapped_caret == want_caret,
  do: raise("caret mg map mismatch: expected #{inspect(want_caret)}, got #{inspect(mapped_caret)}")

mapped_dollar = Main.mapped(crlf_cjk, "$", "mg")
want_dollar = "ab\r<@3:0>\n中文\r<@7:0>\ncd<@10:0>"
unless mapped_dollar == want_dollar,
  do: raise("dollar mg map mismatch: expected #{inspect(want_dollar)}, got #{inspect(mapped_dollar)}")

# Both default and explicit `u` flags enable UTF + UCP mode (`[:unicode, :ucp]`)
# without duplicating `u` in the formatted regex options.
compiled_default = EReg.new("\\w+", "")
compiled_u = EReg.new("\\w+", "gu")
unless Regex.opts(compiled_default.regex) == [:unicode, :ucp] and Regex.opts(compiled_u.regex) == [:unicode, :ucp] do
  raise("expected [:unicode, :ucp] options, got default=#{inspect(Regex.opts(compiled_default.regex))}, gu=#{inspect(Regex.opts(compiled_u.regex))}")
end
unless inspect(compiled_u.regex) == "~r/\\w+/u" do
  raise("expected deduplicated ~r/\\w+/u, got #{inspect(compiled_u.regex)}")
end

# Invalid UTF-8 binaries must fail closed with ArgumentError instead of
# silently matching partial bytes.
for bad <- [<<0xFF, "a">>, <<0xE4, 0xB8>>] do
  for {op, fun} <- [
        {:found, fn -> Main.found(bad, ".", "") end},
        {:replaced, fn -> Main.replaced(bad, ".", "g", "_") end},
        {:mapped, fn -> Main.mapped(bad, ".", "g") end},
        {:pieces, fn -> Main.pieces(bad, ".", "g") end}
      ] do
    raised =
      try do
        fun.()
        :no_error
      rescue
        ArgumentError -> :argument_error
        other -> {:unexpected, other}
      end

    unless raised == :argument_error do
      raise("expected ArgumentError for #{op} on invalid UTF-8 #{inspect(bad)}, got #{inspect(raised)}")
    end
  end
end

# Bounded BEAM Process Dictionary state (prevents unbounded GenServer/Channel leaks):
# 1. Matching 200 distinct temporary EReg instances must keep a single key
#    (:reflaxe_ereg_states) capped at 32 entries with zero {:reflaxe_ereg, _} keys.
task =
  Task.async(fn ->
    initial_keys = Process.info(self(), :dictionary) |> elem(1) |> Keyword.keys() |> MapSet.new()

    regexes =
      for i <- 1..200 do
        r = EReg.new("item-(\\d+)", "")
        unless EReg.match(r, "prefix item-#{i} suffix"), do: raise("expected match for #{i}")
        {i, r}
      end

    final_dict = Process.info(self(), :dictionary) |> elem(1)
    added_keys = final_dict |> Keyword.keys() |> MapSet.new() |> MapSet.difference(initial_keys)

    unless added_keys == MapSet.new([:reflaxe_ereg_states]) do
      raise("expected only :reflaxe_ereg_states added to process dictionary, got #{inspect(MapSet.to_list(added_keys))}")
    end

    {order, states} = Process.get(:reflaxe_ereg_states)

    unless length(order) == 32 and map_size(states) == 32 do
      raise("expected bounded 32-entry cache, got order=#{length(order)} states=#{map_size(states)}")
    end

    # Latest 32 regexes retain exact match state; oldest entries were evicted.
    for {i, r} <- Enum.take(regexes, -32) do
      unless EReg.matched(r, 1) == Integer.to_string(i) do
        raise("expected retained capture #{i}, got #{inspect(EReg.matched(r, 1))}")
      end
    end

    {_, oldest} = hd(regexes)

    evicted =
      try do
        EReg.matched(oldest, 0)
        :still_present
      rescue
        Reflaxe.Elixir.HaxeThrow -> :evicted
      end

    unless evicted == :evicted do
      raise("expected oldest EReg entry to be evicted past cap, got #{inspect(evicted)}")
    end

    # 2. Re-matching an active EReg refreshes its LRU recency so it survives 31 later matches.
    r_keep = EReg.new("keep-(\\w+)", "")
    unless EReg.match(r_keep, "a keep-first b"), do: raise("expected r_keep initial match")

    for i <- 1..31 do
      tmp = EReg.new("pad-#{i}", "")
      unless EReg.match(tmp, "pad-#{i}"), do: raise("expected pad match")
    end

    unless EReg.match(r_keep, "x keep-refreshed y"), do: raise("expected r_keep refresh match")

    for i <- 32..62 do
      tmp = EReg.new("pad-#{i}", "")
      unless EReg.match(tmp, "pad-#{i}"), do: raise("expected pad match")
    end

    unless EReg.matched(r_keep, 1) == "refreshed" and
             EReg.matched_left(r_keep) == "x " and
             EReg.matched_right(r_keep) == " y" and
             EReg.matched_pos(r_keep) == %{pos: 2, len: 14} do
      raise("r_keep lost match state after LRU refresh")
    end

    # 3. Clean process-dictionary key deletion when the last active entry fails to match.
    clean_task =
      Task.async(fn ->
        r_one = EReg.new("hello", "")
        unless EReg.match(r_one, "hello world"), do: raise("expected r_one match")
        unless Process.get(:reflaxe_ereg_states) != nil, do: raise("expected state present")
        if EReg.match(r_one, "goodbye"), do: raise("expected r_one miss")

        unless Process.get(:reflaxe_ereg_states) == nil do
          raise("expected :reflaxe_ereg_states deleted when empty, got #{inspect(Process.get(:reflaxe_ereg_states))}")
        end

        # Global replace with 100 temporary EReg instances leaves zero process-dict state.
        for i <- 1..100 do
          out = EReg.replace(EReg.new("a", "g"), "a#{i}a", "b")
          unless out == "b#{i}b", do: raise("unexpected replace result #{inspect(out)}")
        end

        unless Process.get(:reflaxe_ereg_states) == nil do
          raise("expected global replace to leave empty process-dict state")
        end

        :ok
      end)

    :ok = Task.await(clean_task, 10_000)
    :ok
  end)

:ok = Task.await(task, 10_000)

IO.puts("PASS: EReg UTF mode matches Haxe interpreter across CJK, emoji, accents, multiline anchors, rejects invalid UTF-8, and keeps BEAM process dictionary strictly bounded")
