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

IO.puts("PASS: EReg UTF mode matches Haxe interpreter across CJK, emoji, accents, multiline anchors, and rejects invalid UTF-8")
