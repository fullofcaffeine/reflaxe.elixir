defmodule Template do
  defp __haxe_static_get__(key, init) do
    static_key = {:__haxe_static__, Template, key}
    (case Process.get(static_key) do
      {:set, value} -> value
      nil ->
        value = init
        Process.put(static_key, {:set, value})
        value
    end)
  end
  defp __haxe_static_put__(key, value) do
    static_key = {:__haxe_static__, Template, key}
    Process.put(static_key, {:set, value})
    value
  end
  def globals() do
    __haxe_static_get__(:globals, %{})
  end
  def globals(value) do
    __haxe_static_put__(:globals, value)
  end
  def new(str) do
    struct = %{:__reflaxe_class__ => Template, :expr => nil}
    struct = %{struct | expr: parse_template(str)}
    struct
  end
  def execute(struct, context, macros \\ nil) do
    execute_template(struct.expr, context, (if (Reflaxe.Elixir.HaxeFloat.eq(macros, nil)), do: %{}, else: macros), Template.globals())
  end
  defp parse_template(source) do

    tokens = parse_tokens(source)
    {node, rest} = parse_block(tokens)

    case rest do
      [] ->
        node

      [token | _] ->
        is_str = match?({:str, _}, token)
        raise Reflaxe.Elixir.HaxeThrow, value: "Unexpected '" <> Kernel.to_string(is_str) <> "'"
    end

  end
  defp parse_tokens(data) do

    splitter = ~r/(::[A-Za-z0-9_ ()&|!+=\/><*.\x22-]+::|\$\$([A-Za-z0-9_-]+)\()/
    parse_tokens_loop(splitter, data, [])

  end
  defp parse_tokens_loop(splitter, data, acc) do

    case Regex.run(splitter, data, return: :index) do
      nil ->
        tokens = if byte_size(data) > 0, do: [{:str, data} | acc], else: acc
        Enum.reverse(tokens)

      [{match_pos, match_len} | captures] ->
        acc_with_prefix =
          if match_pos > 0 do
            [{:str, binary_part(data, 0, match_pos)} | acc]
          else
            acc
          end

        after_match_pos = match_pos + match_len
        tail = binary_part(data, after_match_pos, byte_size(data) - after_match_pos)

        if :binary.at(data, match_pos) == ?: do
          body = binary_part(data, match_pos + 2, match_len - 4)
          parse_tokens_loop(splitter, tail, [{:tag, body} | acc_with_prefix])
        else
          {name_pos, name_len} = List.last(captures)
          macro_name = binary_part(data, name_pos, name_len)
          {params, remaining} = scan_macro_params(tail, 1, [], [])
          parse_tokens_loop(splitter, remaining, [{:macro, macro_name, params} | acc_with_prefix])
        end
    end

  end
  defp scan_macro_params(data, depth, current, acc) do

    case data do
      <<>> ->
        raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed macro parenthesis"

      <<?(, rest::binary>> ->
        scan_macro_params(rest, depth + 1, [?( | current], acc)

      <<?), rest::binary>> when depth == 1 ->
        part = IO.iodata_to_binary(Enum.reverse(current))
        {Enum.reverse([part | acc]), rest}

      <<?), rest::binary>> ->
        scan_macro_params(rest, depth - 1, [?) | current], acc)

      <<?,, rest::binary>> when depth == 1 ->
        part = IO.iodata_to_binary(Enum.reverse(current))
        scan_macro_params(rest, 1, [], [part | acc])

      <<byte, rest::binary>> ->
        scan_macro_params(rest, depth, [byte | current], acc)
    end

  end
  defp parse_block(tokens) do

    parse_block_loop(tokens, [])

  end
  defp parse_block_loop(tokens, acc) do

    case tokens do
      [] ->
        finalize_block(acc, [])

      [{:tag, body} | _] when body == "end" or body == "else" ->
        finalize_block(acc, tokens)

      [{:tag, "elseif " <> _} | _] ->
        finalize_block(acc, tokens)

      _ ->
        {node, rest} = parse_node(tokens)
        parse_block_loop(rest, [node | acc])
    end

  end
  defp finalize_block(acc, rest) do

    case Enum.reverse(acc) do
      [single] -> {single, rest}
      nodes -> {{:op_block, nodes}, rest}
    end

  end
  defp strip_keyword(body, keyword) do

    prefix_len = byte_size(keyword)

    if byte_size(body) >= prefix_len and binary_part(body, 0, prefix_len) == keyword do
      rest = binary_part(body, prefix_len, byte_size(body) - prefix_len)
      {:ok, strip_leading_spaces(rest)}
    else
      :none
    end

  end
  defp strip_leading_spaces(text) do

    case text do
      <<" ", rest::binary>> -> strip_leading_spaces(rest)
      other -> other
    end

  end
  defp parse_node(tokens) do

    [token | rest] = tokens

    case token do
      {:str, text} ->
        {{:op_str, text}, rest}

      {:macro, name, raw_params} ->
        parsed_params =
          Enum.map(raw_params, fn param_text ->
            {param_node, _} = parse_block(parse_tokens(param_text))
            param_node
          end)

        {{:op_macro, name, parsed_params}, rest}

      {:tag, body} ->
        case strip_keyword(body, "if") do
          {:ok, cond_text} ->
            cond_expr = parse_expr(cond_text)
            {then_node, rest_after_then} = parse_block(rest)

            case rest_after_then do
              [] ->
                raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed 'if'"

              [{:tag, "end"} | after_end] ->
                {{:op_if, cond_expr, then_node, nil}, after_end}

              [{:tag, "else"} | after_else] ->
                {else_node, rest_after_else} = parse_block(after_else)

                case rest_after_else do
                  [{:tag, "end"} | after_end] ->
                    {{:op_if, cond_expr, then_node, else_node}, after_end}

                  _ ->
                    raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed 'else'"
                end

              [{:tag, "elseif " <> elseif_rest} | tail] ->
                {else_node, after_elseif} = parse_node([{:tag, "if " <> elseif_rest} | tail])
                {{:op_if, cond_expr, then_node, else_node}, after_elseif}
            end

          :none ->
            case strip_keyword(body, "foreach") do
              {:ok, iter_text} ->
                iter_expr = parse_expr(iter_text)
                {loop_node, rest_after_loop} = parse_block(rest)

                case rest_after_loop do
                  [{:tag, "end"} | after_end] ->
                    {{:op_foreach, iter_expr, loop_node}, after_end}

                  _ ->
                    raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed 'foreach'"
                end

              :none ->
                if Regex.match?(expr_splitter_regex(), body) do
                  {{:op_expr, parse_expr(body)}, rest}
                else
                  {{:op_var, body}, rest}
                end
            end
        end
    end

  end
  defp expr_splitter_regex() do

    ~r/(\(|\)|[ \r\n\t]*\x22[^\x22]*\x22[ \r\n\t]*|(?<![A-Za-z0-9_).])(?:(?:\d+\.\d+|\.\d+)(?:[eE][+-]?\d+)?|\d+\.(?![A-Za-z0-9_])|\d+[eE][+-]?\d+)(?![A-Za-z0-9_])|[!+=\/><*.&|-]+)/

  end
  defp parse_expr(raw_expr) do

    tokens = lex_expr(expr_splitter_regex(), raw_expr, 0, [])

    try do
      {ast, rest} = make_expr(tokens)
      rest = skip_expr_spaces(rest)

      case rest do
        [] ->
          {:expr, ast, raw_expr}

        [{_, tok} | _] ->
          throw({:template_parse_error, tok})
      end
    catch
      :throw, {:template_parse_error, msg} ->
        raise Reflaxe.Elixir.HaxeThrow, value: "Unexpected '" <> msg <> "' in " <> raw_expr
    end

  end
  defp lex_expr(splitter, data, pos, acc) do

    case Regex.run(splitter, data, offset: pos, return: :index) do
      nil ->
        tail = binary_part(data, pos, byte_size(data) - pos)
        trimmed = strip_leading_spaces(tail)
        tokens = if byte_size(trimmed) > 0, do: [{:val, trimmed} | acc], else: acc
        Enum.reverse(tokens)

      [{match_pos, match_len} | _] ->
        acc_with_prefix =
          if match_pos > pos do
            [{:val, binary_part(data, pos, match_pos - pos)} | acc]
          else
            acc
          end

        matched = binary_part(data, match_pos, match_len)
        is_value = String.contains?(matched, <<34>>) or Regex.match?(~r/^(?:(?:\d+\.\d+|\.\d+)(?:[eE][+-]?\d+)?|\d+\.|\d+[eE][+-]?\d+)$/, matched)
        token = if is_value, do: {:val, matched}, else: {:op, matched}
        lex_expr(splitter, data, match_pos + match_len, [token | acc_with_prefix])
    end

  end
  defp skip_expr_spaces(tokens) do

    case tokens do
      [{:val, text} | rest] ->
        if strip_leading_spaces(text) == "" do
          skip_expr_spaces(rest)
        else
          tokens
        end

      other ->
        other
    end

  end
  defp make_expr(tokens) do

    {primary, rest} = make_expr_primary(tokens)
    make_path(primary, rest)

  end
  defp make_path(ast, tokens) do

    case tokens do
      [{:op, "."} | rest] ->
        case rest do
          [{:val, raw_field} | after_field] ->
            field = trim_expr_ident(raw_field)
            make_path({:field, ast, field}, skip_expr_spaces(after_field))

          [] ->
            throw({:template_parse_error, "<eof>"})

          [{:op, tok} | _] ->
            throw({:template_parse_error, tok})
        end

      other ->
        {ast, other}
    end

  end
  defp make_expr_primary(tokens) do

    case skip_expr_spaces(tokens) do
      [] ->
        throw({:template_parse_error, "<eof>"})

      [{:val, raw} | rest] ->
        {make_const(raw), skip_expr_spaces(rest)}

      [{:op, "("} | rest] ->
        {left, rest_after_left} = make_expr(skip_expr_spaces(rest))

        case skip_expr_spaces(rest_after_left) do
          [] ->
            throw({:template_parse_error, "<eof>"})

          [{:val, tok} | _] ->
            throw({:template_parse_error, tok})

          [{:op, ")"} | after_close] ->
            {left, skip_expr_spaces(after_close)}

          [{:op, op} | after_op] ->
            {right, rest_after_right} = make_expr(skip_expr_spaces(after_op))

            case skip_expr_spaces(rest_after_right) do
              [{:op, ")"} | after_close] ->
                if op in ["+", "-", "*", "/", ">", "<", ">=", "<=", "==", "!=", "&&", "||"] do
                  {{:binop, op, left, right}, skip_expr_spaces(after_close)}
                else
                  throw({:template_parse_error, "Unknown operation " <> op})
                end

              [] ->
                throw({:template_parse_error, "<eof>"})

              [{_, tok} | _] ->
                throw({:template_parse_error, tok})
            end
        end

      [{:op, "!"} | rest] ->
        {inner, after_inner} = make_expr(skip_expr_spaces(rest))
        {{:not, inner}, after_inner}

      [{:op, "-"} | rest] ->
        {inner, after_inner} = make_expr(skip_expr_spaces(rest))
        {{:neg, inner}, after_inner}

      [{:op, tok} | _] ->
        throw({:template_parse_error, tok})
    end

  end
  defp trim_expr_ident(raw) do

    case Regex.run(~r/^[ ]*([^ ]+)[ ]*$/, raw) do
      [_, value] -> value
      _ -> throw({:template_parse_error, raw})
    end

  end
  defp make_const(raw) do

    trimmed = String.trim(raw)

    if byte_size(trimmed) >= 2 and :binary.at(trimmed, 0) == 34 and :binary.at(trimmed, byte_size(trimmed) - 1) == 34 do
      {:lit, binary_part(trimmed, 1, byte_size(trimmed) - 2)}
    else
      value = trim_expr_ident(raw)

      cond do
        Regex.match?(~r/^[0-9]+$/, value) ->
          {:lit, String.to_integer(value)}

        Regex.match?(~r/^(?:(?:\d+\.\d+|\.\d+)(?:[eE][+-]?\d+)?|\d+\.|\d+[eE][+-]?\d+)$/, value) ->
          {:lit, Reflaxe.Elixir.HaxeFloat.parse(value)}

        Regex.match?(~r/^([+-]?)(?=\d|,\d)\d*(,\d*)?([Ee]([+-]?\d+))?$/, value) ->
          {:lit, Reflaxe.Elixir.HaxeFloat.parse(String.replace(value, ",", "."))}

        true ->
          {:var, value}
      end
    end

  end
  defp execute_template(node, context, macros, globals) do

    macro_context = if Kernel.is_nil(macros), do: %{}, else: macros
    global_context = if Kernel.is_nil(globals), do: %{}, else: globals
    eval_node(node, context, [], macro_context, global_context) |> IO.iodata_to_binary()

  end
  defp eval_node(node, context, stack, macros, globals) do

    case node do
      {:op_str, text} ->
        text

      {:op_var, name} ->
        resolve_value(name, context, stack, globals) |> stringify_value()

      {:op_expr, expr_ast} ->
        eval_expr(expr_ast, context, stack, globals) |> stringify_value()

      {:op_block, nodes} ->
        Enum.map(nodes, fn child -> eval_node(child, context, stack, macros, globals) end)

      {:op_if, cond_expr, then_node, else_node} ->
        value = eval_expr(cond_expr, context, stack, globals)

        if Kernel.is_nil(value) or value == false do
          if Kernel.is_nil(else_node), do: "", else: eval_node(else_node, context, stack, macros, globals)
        else
          eval_node(then_node, context, stack, macros, globals)
        end

      {:op_foreach, iter_expr, loop_node} ->
        value = eval_expr(iter_expr, context, stack, globals)
        items = to_iterable_items(value)
        next_stack = [context | stack]
        Enum.map(items, fn item -> eval_node(loop_node, item, next_stack, macros, globals) end)

      {:op_macro, name, param_nodes} ->
        invoke_macro(name, param_nodes, context, stack, macros, globals)
    end

  end
  defp eval_expr(expr_ast, context, stack, globals) do

    {:expr, ast, raw_expr} = expr_ast

    try do
      eval_expr_node(ast, context, stack, globals)
    rescue
      e in Reflaxe.Elixir.HaxeThrow ->
        raise Reflaxe.Elixir.HaxeThrow, value: "Error : " <> stringify_value(e.value) <> " in " <> raw_expr

      e ->
        raise Reflaxe.Elixir.HaxeThrow, value: "Error : " <> Exception.message(e) <> " in " <> raw_expr
    end

  end
  defp eval_expr_node(ast, context, stack, globals) do

    case ast do
      {:lit, value} ->
        value

      {:var, name} ->
        resolve_value(name, context, stack, globals)

      {:field, target_ast, field_name} ->
        target = eval_expr_node(target_ast, context, stack, globals)

        case fetch_field(target, field_name) do
          {:found, value} -> value
          :missing -> nil
        end

      {:not, inner_ast} ->
        value = eval_expr_node(inner_ast, context, stack, globals)
        Kernel.is_nil(value) or value == false

      {:neg, inner_ast} ->
        value = eval_expr_node(inner_ast, context, stack, globals)

        if Reflaxe.Elixir.HaxeFloat.is_haxe_float(value) do
          Reflaxe.Elixir.HaxeFloat.neg(value)
        else
          raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: -" <> stringify_value(value)
        end

      {:binop, "&&", left_ast, right_ast} ->
        left = eval_expr_node(left_ast, context, stack, globals)
        if left == true, do: eval_expr_node(right_ast, context, stack, globals), else: false

      {:binop, "||", left_ast, right_ast} ->
        left = eval_expr_node(left_ast, context, stack, globals)
        if Kernel.is_nil(left) or left == false, do: eval_expr_node(right_ast, context, stack, globals), else: left

      {:binop, op, left_ast, right_ast} ->
        left = eval_expr_node(left_ast, context, stack, globals)
        right = eval_expr_node(right_ast, context, stack, globals)
        apply_binary_op(op, left, right)
    end

  end
  defp apply_binary_op(op, left, right) do

    case op do
      "+" ->
        cond do
          is_binary(left) or is_binary(right) ->
            stringify_value(left) <> stringify_value(right)

          Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) ->
            Reflaxe.Elixir.HaxeFloat.add(left, right)

          true ->
            raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value(left) <> " + " <> stringify_value(right)
        end

      "-" ->
        if Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) do
          Reflaxe.Elixir.HaxeFloat.sub(left, right)
        else
          raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value(left) <> " - " <> stringify_value(right)
        end

      "*" ->
        if Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) do
          Reflaxe.Elixir.HaxeFloat.mul(left, right)
        else
          raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value(left) <> " * " <> stringify_value(right)
        end

      "/" ->
        if Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) do
          Reflaxe.Elixir.HaxeFloat.divide(left, right)
        else
          raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value(left) <> " / " <> stringify_value(right)
        end

      "==" ->
        Reflaxe.Elixir.HaxeFloat.eq(left, right)

      "!=" ->
        Reflaxe.Elixir.HaxeFloat.neq(left, right)

      "<" ->
        cond do
          is_binary(left) and is_binary(right) -> left < right
          Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) -> Reflaxe.Elixir.HaxeFloat.lt(left, right)
          true -> false
        end

      "<=" ->
        cond do
          is_binary(left) and is_binary(right) -> left <= right
          Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) -> Reflaxe.Elixir.HaxeFloat.lte(left, right)
          true -> false
        end

      ">" ->
        cond do
          is_binary(left) and is_binary(right) -> left > right
          Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) -> Reflaxe.Elixir.HaxeFloat.gt(left, right)
          true -> false
        end

      ">=" ->
        cond do
          is_binary(left) and is_binary(right) -> left >= right
          Reflaxe.Elixir.HaxeFloat.is_haxe_float(left) and Reflaxe.Elixir.HaxeFloat.is_haxe_float(right) -> Reflaxe.Elixir.HaxeFloat.gte(left, right)
          true -> false
        end
    end

  end
  defp resolve_value(name, context, stack, globals) do

    if name == "__current__" do
      context
    else
      case fetch_field(context, name) do
        {:found, value} ->
          value

        :missing ->
          found_in_stack =
            Enum.find_value(stack, :missing, fn ctx ->
              case fetch_field(ctx, name) do
                {:found, value} -> {:found, value}
                :missing -> nil
              end
            end)

          case found_in_stack do
            {:found, value} ->
              value

            :missing ->
              case fetch_field(globals, name) do
                {:found, value} -> value
                :missing -> nil
              end
          end
      end
    end

  end
  defp fetch_field(container, key) do

    cond do
      not is_map(container) ->
        :missing

      true ->
        case fetch_class_getter(container, key) do
          {:found, value} ->
            {:found, value}

          :missing ->
            if Map.has_key?(container, key) do
              {:found, Map.get(container, key)}
            else
              existing_atom_key(container, key)
            end
        end
    end

  end
  defp existing_atom_key(container, key) do

    candidates = Enum.uniq([key, camel_to_snake(key)])

    Enum.find_value(candidates, :missing, fn candidate ->
      try do
        atom_key = String.to_existing_atom(candidate)
        if Map.has_key?(container, atom_key), do: {:found, Map.get(container, atom_key)}, else: nil
      rescue
        ArgumentError -> nil
      end
    end)

  end
  defp fetch_class_getter(container, key) do

    mod = Map.get(container, :__reflaxe_class__)

    if is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) do
      snake = camel_to_snake(key)
      candidates = Enum.uniq(["get_" <> snake, "get_" <> key])

      Enum.find_value(candidates, :missing, fn getter_name ->
        try do
          atom_fn = String.to_existing_atom(getter_name)
          if function_exported?(mod, atom_fn, 1), do: {:found, apply(mod, atom_fn, [container])}, else: nil
        rescue
          ArgumentError -> nil
        end
      end)
    else
      :missing
    end

  end
  defp camel_to_snake(name) do

    name
    |> String.replace(~r/([A-Z]+)([A-Z][a-z])/, "\\1_\\2")
    |> String.replace(~r/([a-z\d])([A-Z])/, "\\1_\\2")
    |> String.downcase()

  end
  defp to_iterable_items(value) do

    cond do
      is_list(value) ->
        value

      is_map(value) ->
        mod = Map.get(value, :__reflaxe_class__)

        cond do
          is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) and function_exported?(mod, :iterator, 1) ->
            drain_iterator(mod.iterator(value), [])

          is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) and function_exported?(mod, :has_next, 1) and function_exported?(mod, :next, 1) ->
            drain_class_iterator(mod, value, [])

          true ->
            case fetch_field(value, "iterator") do
              {:found, iter_fn} when is_function(iter_fn, 0) ->
                drain_iterator(iter_fn.(), [])

              _ ->
                case {fetch_field(value, "hasNext"), fetch_field(value, "next")} do
                  {{:found, has_next_fn}, {:found, next_fn}} when is_function(has_next_fn, 0) and is_function(next_fn, 0) ->
                    drain_anon_iterator(has_next_fn, next_fn, [])

                  _ ->
                    if Kernel.is_nil(mod) and not Map.has_key?(value, :__struct__) do
                      Map.values(value)
                    else
                      raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value(value)
                    end
                end
            end
        end

      true ->
        raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value(value)
    end

  end
  defp drain_iterator(iter, acc) do

    cond do
      is_list(iter) ->
        iter

      is_map(iter) ->
        mod = Map.get(iter, :__reflaxe_class__)

        cond do
          is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) and function_exported?(mod, :has_next, 1) and function_exported?(mod, :next, 1) ->
            drain_class_iterator(mod, iter, acc)

          true ->
            case {fetch_field(iter, "hasNext"), fetch_field(iter, "next")} do
              {{:found, has_next_fn}, {:found, next_fn}} when is_function(has_next_fn, 0) and is_function(next_fn, 0) ->
                drain_anon_iterator(has_next_fn, next_fn, acc)

              _ ->
                raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value(iter)
            end
        end

      true ->
        raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value(iter)
    end

  end
  defp drain_class_iterator(mod, iter, acc) do

    if mod.has_next(iter) do
      case mod.next(iter) do
        {%{__reflaxe_class__: next_mod} = next_iter, item} when next_mod == mod ->
          drain_class_iterator(mod, next_iter, [item | acc])

        item ->
          drain_class_iterator(mod, iter, [item | acc])
      end
    else
      Enum.reverse(acc)
    end

  end
  defp drain_anon_iterator(has_next_fn, next_fn, acc) do

    if has_next_fn.() do
      drain_anon_iterator(has_next_fn, next_fn, [next_fn.() | acc])
    else
      Enum.reverse(acc)
    end

  end
  defp invoke_macro(name, param_nodes, context, stack, macros, globals) do

    resolver = fn key -> resolve_value(key, context, stack, globals) end

    empty_call =
      case param_nodes do
        [{:op_block, []}] -> true
        [{:op_str, text}] when is_binary(text) -> String.trim(text) == ""
        _ -> false
      end

    evaluated_params =
      Enum.map(param_nodes, fn param_node ->
        case param_node do
          {:op_var, var_name} ->
            resolve_value(var_name, context, stack, globals)

          other ->
            eval_node(other, context, stack, macros, globals) |> IO.iodata_to_binary()
        end
      end)

    args = [resolver | evaluated_params]

    try do
      result =
        case fetch_field(macros, name) do
          {:found, macro_fn} when is_function(macro_fn) ->
            if empty_call and :erlang.fun_info(macro_fn, :arity) == {:arity, 1} do
              apply(macro_fn, [resolver])
            else
              apply(macro_fn, args)
            end

          {:found, nil} ->
            raise Reflaxe.Elixir.HaxeThrow, value: "Cannot call null"

          {:found, other} ->
            raise Reflaxe.Elixir.HaxeThrow, value: "Cannot call " <> stringify_value(other)

          :missing ->
            call_macro_method(macros, name, args, empty_call)
        end

      stringify_value(result)
    rescue
      e in Reflaxe.Elixir.HaxeThrow ->
        raise Reflaxe.Elixir.HaxeThrow, value: format_macro_error(name, args, stringify_value(e.value))

      e ->
        raise Reflaxe.Elixir.HaxeThrow, value: format_macro_error(name, args, Exception.message(e))
    end

  end
  defp call_macro_method(macros, name, args, empty_call) do

    mod = if is_map(macros), do: Map.get(macros, :__reflaxe_class__), else: nil
    arity = length(args) + 1

    if is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) do
      candidates = Enum.uniq([camel_to_snake(name), name])

      find_exported = fn target_arity ->
        Enum.find_value(candidates, :missing, fn fn_name ->
          try do
            atom_fn = String.to_existing_atom(fn_name)
            if function_exported?(mod, atom_fn, target_arity), do: {:found, atom_fn}, else: nil
          rescue
            ArgumentError -> nil
          end
        end)
      end

      case find_exported.(arity) do
        {:found, atom_fn} ->
          apply(mod, atom_fn, [macros | args])

        :missing ->
          if empty_call do
            case find_exported.(2) do
              {:found, atom_fn} ->
                [resolver | _] = args
                apply(mod, atom_fn, [macros, resolver])

              :missing ->
                raise Reflaxe.Elixir.HaxeThrow, value: "Cannot call null"
            end
          else
            raise Reflaxe.Elixir.HaxeThrow, value: "Cannot call null"
          end
      end
    else
      raise Reflaxe.Elixir.HaxeThrow, value: "Cannot call null"
    end

  end
  defp format_macro_error(name, args, reason) do

    arg_text =
      Enum.map_join(args, ",", fn
        item when is_function(item) -> "#closure"
        item -> stringify_value(item)
      end)

    "Macro call " <> name <> "(" <> arg_text <> ") failed (" <> reason <> ")"

  end
  defp stringify_value(value) do

    case value do
      nil -> "null"
      true -> "true"
      false -> "false"
      text when is_binary(text) -> text
      other -> Reflaxe.Elixir.HaxeFloat.to_string(other)
    end

  end
end
