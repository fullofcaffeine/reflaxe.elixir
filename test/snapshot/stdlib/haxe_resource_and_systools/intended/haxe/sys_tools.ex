defmodule SysTools do
  defp __haxe_static_get__(key, init) do
    static_key = {:__haxe_static__, SysTools, key}
    (case Process.get(static_key) do
      {:set, value} -> value
      nil ->
        value = init
        Process.put(static_key, {:set, value})
        value
    end)
  end
  defp __haxe_static_put__(key, value) do
    static_key = {:__haxe_static__, SysTools, key}
    Process.put(static_key, {:set, value})
    value
  end
  def win_meta_characters() do
    __haxe_static_get__(:win_meta_characters, [32, 40, 41, 37, 33, 94, 34, 60, 62, 38, 124, 10, 13, 44, 59])
  end
  def win_meta_characters(value) do
    __haxe_static_put__(:win_meta_characters, value)
  end
  def quote_unix_arg(argument) do
    if (argument == "") do
      "''"
    else
      reflaxe_dispatch_receiver_node_0 = EReg.new("[^a-zA-Z0-9_@%+=:,./-]", "")
      {_, reflaxe_receiver_value_0} = apply(Map.get(reflaxe_dispatch_receiver_node_0, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_0, :__struct__), :match, [reflaxe_dispatch_receiver_node_0, argument])
      if (not reflaxe_receiver_value_0) do
        argument
      else
        "'#{StringTools.replace(argument, "'", "'\"'\"'")}'"
      end
    end
  end
  def quote_win_arg(argument, escape_meta_characters) do
    reflaxe_dispatch_receiver_node_1 = EReg.new("^(/)?[^ \t/\\\\\"]+$", "")
    {_, reflaxe_receiver_value_1} = apply(Map.get(reflaxe_dispatch_receiver_node_1, :__reflaxe_class__) || Map.get(reflaxe_dispatch_receiver_node_1, :__struct__), :match, [reflaxe_dispatch_receiver_node_1, argument])
    argument = if (not reflaxe_receiver_value_1) do
      result = StringBuf.new()
      needquote = StringTools.haxe_index_of(argument, " ", 0) != -1 or StringTools.haxe_index_of(argument, "\t", 0) != -1 or argument == "" or StringTools.haxe_index_of(argument, "/", 0) > 0
      result = if (needquote) do
        apply(Map.get(result, :__reflaxe_class__) || Map.get(result, :__struct__), :add, [result, "\""])
      else
        result
      end
      bs_buf = StringBuf.new()
      argument_length = StringTools.haxe_length(argument)
      {result, bs_buf} = Enum.reduce(0..(argument_length - 1)//1, {result, bs_buf}, fn i, {result_acc, bs_buf_acc} ->
        g = StringTools.haxe_char_code_at(argument, i)
        {bs_buf_acc, result_acc} = if (Kernel.is_nil(g)) do
          c = g
          {bs_buf_acc, result_acc} = if (StringBuf.get_length(bs_buf_acc) > 0) do
            result_acc = apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add, [result_acc, apply(Map.get(bs_buf_acc, :__reflaxe_class__) || Map.get(bs_buf_acc, :__struct__), :to_string, [bs_buf_acc])])
            bs_buf_acc = StringBuf.new()
            {bs_buf_acc, result_acc}
          else
            {bs_buf_acc, result_acc}
          end
          result_acc = apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add_char, [result_acc, c])
          {bs_buf_acc, result_acc}
        else
          {bs_buf_acc, result_acc} = (case g do
            34 ->
              bs = apply(Map.get(bs_buf_acc, :__reflaxe_class__) || Map.get(bs_buf_acc, :__struct__), :to_string, [bs_buf_acc])
              result_acc = apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add, [result_acc, bs])
              result_acc = apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add, [result_acc, bs])
              bs_buf_acc = StringBuf.new()
              result_acc = apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add, [result_acc, "\\\""])
              {bs_buf_acc, result_acc}
            92 ->
              bs_buf_acc = apply(Map.get(bs_buf_acc, :__reflaxe_class__) || Map.get(bs_buf_acc, :__struct__), :add, [bs_buf_acc, "\\"])
              {bs_buf_acc, result_acc}
            _ ->
              c = g
              {bs_buf_acc, result_acc} = if (StringBuf.get_length(bs_buf_acc) > 0) do
                result_acc = apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add, [result_acc, apply(Map.get(bs_buf_acc, :__reflaxe_class__) || Map.get(bs_buf_acc, :__struct__), :to_string, [bs_buf_acc])])
                bs_buf_acc = StringBuf.new()
                {bs_buf_acc, result_acc}
              else
                {bs_buf_acc, result_acc}
              end
              result_acc = apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add_char, [result_acc, c])
              {bs_buf_acc, result_acc}
          end)
          {bs_buf_acc, result_acc}
        end
        {result_acc, bs_buf_acc}
      end)
      result = apply(Map.get(result, :__reflaxe_class__) || Map.get(result, :__struct__), :add, [result, apply(Map.get(bs_buf, :__reflaxe_class__) || Map.get(bs_buf, :__struct__), :to_string, [bs_buf])])
      result = if (needquote) do
        result = apply(Map.get(result, :__reflaxe_class__) || Map.get(result, :__struct__), :add, [result, apply(Map.get(bs_buf, :__reflaxe_class__) || Map.get(bs_buf, :__struct__), :to_string, [bs_buf])])
        apply(Map.get(result, :__reflaxe_class__) || Map.get(result, :__struct__), :add, [result, "\""])
      else
        result
      end
      apply(Map.get(result, :__reflaxe_class__) || Map.get(result, :__struct__), :to_string, [result])
    else
      argument
    end
    if (escape_meta_characters) do
      result = StringBuf.new()
      _g = 0
      argument_length = StringTools.haxe_length(argument)
      result = Enum.reduce(0..(argument_length - 1)//1, result, fn i, result_acc ->
        c = StringTools.haxe_char_code_at(argument, i)
        array_index_receiver_node_2 = SysTools.win_meta_characters()
        result_acc = if (((case Enum.find_index(array_index_receiver_node_2, fn item -> item == c end) do
          nil -> -1
          index -> index
        end) >= 0)) do
          apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add_char, [result_acc, 94])
        else
          result_acc
        end
        apply(Map.get(result_acc, :__reflaxe_class__) || Map.get(result_acc, :__struct__), :add_char, [result_acc, c])
      end)
      apply(Map.get(result, :__reflaxe_class__) || Map.get(result, :__struct__), :to_string, [result])
    else
      argument
    end
  end
end
