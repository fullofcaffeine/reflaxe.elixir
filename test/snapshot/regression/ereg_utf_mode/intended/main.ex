defmodule Main do
  def found(text, pattern, options) do
    matcher = EReg.new(pattern, options)
    {matcher, reflaxe_receiver_value_0} = apply(Map.get(matcher, :__reflaxe_class__) || Map.get(matcher, :__struct__), :match, [matcher, text])
    if (not reflaxe_receiver_value_0) do
      "none"
    else
      at = apply(Map.get(matcher, :__reflaxe_class__) || Map.get(matcher, :__struct__), :matched_pos, [matcher])
      Enum.join(["#{Reflaxe.Elixir.HaxeFloat.to_string(at.pos)},#{Reflaxe.Elixir.HaxeFloat.to_string(at.len)}", apply(Map.get(matcher, :__reflaxe_class__) || Map.get(matcher, :__struct__), :matched_left, [matcher]), apply(Map.get(matcher, :__reflaxe_class__) || Map.get(matcher, :__struct__), :matched, [matcher, 0]), apply(Map.get(matcher, :__reflaxe_class__) || Map.get(matcher, :__struct__), :matched_right, [matcher])], "|")
    end
  end
  def replaced(text, pattern, options, by) do
    reflaxe_dispatch_receiver_node_0 = EReg.new(pattern, options)
    apply(Map.get(reflaxe_dispatch_receiver_node_0, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_0, :__struct__), :replace, [reflaxe_dispatch_receiver_node_0, text, by])
  end
  def mapped(text, pattern, options) do
    reflaxe_dispatch_receiver_node_1 = EReg.new(pattern, options)
    apply(Map.get(reflaxe_dispatch_receiver_node_1, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_1, :__struct__), :map, [reflaxe_dispatch_receiver_node_1, text, fn matcher ->
      at = apply(Map.get(matcher, :__reflaxe_class__) || Map.get(matcher, :__struct__), :matched_pos, [matcher])
      "<" <> apply(Map.get(matcher, :__reflaxe_class__) || Map.get(matcher, :__struct__), :matched, [matcher, 0]) <> "@" <> Reflaxe.Elixir.HaxeFloat.to_string(at.pos) <> ":" <> Reflaxe.Elixir.HaxeFloat.to_string(at.len) <> ">"
    end])
  end
  def pieces(text, pattern, options) do
    Enum.join(
      (fn ->
         reflaxe_dispatch_receiver_node_2 = EReg.new(pattern, options)
         apply(Map.get(reflaxe_dispatch_receiver_node_2, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_2, :__struct__), :split, [reflaxe_dispatch_receiver_node_2, text])
       end).(),
      "|"
    )
  end
  defp plain(value) do
    out = StringBuf.new()
    g_offset = 0
    g_s = value
    {out, _g_offset} = Enum.reduce_while(Stream.iterate(0, fn n -> n + 1 end), {out, g_offset}, fn _, {acc_out, acc__g_offset} ->
      try do
        if (StringTools.haxe_char_at(g_s, acc__g_offset) != "") do
          reflaxe_call_value_2 = g_s
          reflaxe_receiver_value_1 = acc__g_offset
          acc__g_offset = acc__g_offset + 1
          code = StringTools.fast_code_at(reflaxe_call_value_2, reflaxe_receiver_value_1)
          acc_out = if (code < 32 or code > 126 or code == 92) do
            apply(Map.get(acc_out, :__reflaxe_class__) || Map.get(acc_out, :__struct__), :add, [acc_out, "\\u{" <> StringTools.hex(code, nil) <> "}"])
          else
            apply(Map.get(acc_out, :__reflaxe_class__) || Map.get(acc_out, :__struct__), :add_char, [acc_out, code])
          end
          {:cont, {acc_out, acc__g_offset}}
        else
          {:halt, {acc_out, acc__g_offset}}
        end
      catch
        :throw, {:break, break_state} ->
          {:halt, break_state}
        :throw, {:continue, continue_state} ->
          {:cont, continue_state}
        :throw, :break ->
          {:halt, {acc_out, acc__g_offset}}
        :throw, :continue ->
          {:cont, {acc_out, acc__g_offset}}
      end
    end)
    apply(Map.get(out, :__reflaxe_class__) || Map.get(out, :__struct__), :to_string, [out])
  end
  defp show(label, text, pattern, options, with_map, with_split) do
    v = "#{label} found #{plain(found(text, pattern, options))}"
    IO.puts(v)
    v = "#{label} replaced #{plain(replaced(text, pattern, options, "|"))}"
    IO.puts(v)
    if (with_map) do
      v = "#{label} mapped #{plain(mapped(text, pattern, options))}"
      IO.puts(v)
    end
    if (with_split) do
      v = "#{label} pieces #{plain(pieces(text, pattern, options))}"
      IO.puts(v)
    end
  end
  def main() do
    accent = "e#{<<769::utf8>>}x"
    accent_neg = "ae#{<<769::utf8>>}b"
    flag = "#{<<127463::utf8>>}#{<<127479::utf8>>}"
    flag_text = "#{flag}x"
    flag_neg = "a#{flag}b"
    cjk_text = "中文abc"
    cjk_neg = "a中b"
    crlf_cjk = "ab\r\n中文\r\ncd"
    lf_cjk = "ab\n中文\ncd"
    show("dot_cjk", cjk_text, ".", "g", true, false)
    show("dot_accent", accent, ".", "g", true, false)
    show("dot_flag", flag_text, ".", "g", true, false)
    show("word_cjk", cjk_text, "\\w+", "g", true, false)
    show("word_cjk_u", cjk_text, "\\w+", "gu", true, false)
    show("word_accent", accent, "\\w+", "g", true, false)
    show("word_flag", flag_text, "\\w+", "g", true, false)
    show("neg_cjk", cjk_neg, "[^a]", "g", true, false)
    show("neg_accent", accent_neg, "[^a]", "g", true, false)
    show("neg_flag", flag_neg, "[^a]", "g", true, false)
    show("caret_dot_crlf", crlf_cjk, "^.", "mg", true, false)
    show("dot_dollar_crlf", crlf_cjk, ".$", "mg", true, false)
    show("caret_dot_lf", lf_cjk, "^.", "mg", true, false)
    show("dot_dollar_lf", lf_cjk, ".$", "mg", true, false)
    show("caret_m_crlf", crlf_cjk, "^", "m", true, false)
    show("dollar_m_crlf", crlf_cjk, "$", "m", true, false)
    show("caret_mg_crlf", crlf_cjk, "^", "mg", false, false)
    show("dollar_mg_crlf", crlf_cjk, "$", "mg", false, false)
    show("caret_mg_lf", lf_cjk, "^", "mg", false, false)
    show("dollar_mg_lf", lf_cjk, "$", "mg", false, false)
    show("lit_cjk", crlf_cjk, "中.", "g", true, true)
    show("lit_accent", accent_neg, "e#{<<769::utf8>>}", "g", true, true)
    show("lit_flag", flag_neg, flag, "g", true, true)
  end
end
