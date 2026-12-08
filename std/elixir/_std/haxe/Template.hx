package haxe;

/**
 * BEAM-native implementation of Haxe's `haxe.Template` contract.
 *
 * Parses templates eagerly in `new(str)` into an immutable AST and executes
 * them purely in `execute(context, ?macros)` without mutating instance fields:
 * - `::name::`, dotted field paths `::a.b.c::` / `::(a).b::`, and `__current__`
 * - Parenthesized expressions with `+`, `-`, `*`, `/`, `<`, `<=`, `>`, `>=`,
 *   `==`, `!=`, `&&`, `||`, unary `!`, unary `-`, string/int/float literals,
 *   and `Reflaxe.Elixir.HaxeFloat` special values (`NaN`, `Infinity`, `-Infinity`)
 * - `::if expr::...::elseif expr::...::else::...::end::`
 * - `::foreach expr::...::end::` over lists, Haxe iterables/iterators, and BEAM maps
 * - `$$macro(arg, ...)` with template-fragment arguments, raw `OpVar` passing,
 *   nested macro calls, and exact macro/parse/runtime error reporting
 * - `Template.globals` fallback and `String.to_existing_atom` field lookup
 *   (no dynamic atom creation)
 */
class Template {
	public static var globals:Dynamic = {};

	var expr:Dynamic;

	public function new(str:String) {
		expr = parseTemplate(str);
	}

	public function execute(context:Dynamic, ?macros:Dynamic):String {
		return executeTemplate(expr, context, macros == null ? {} : macros, globals);
	}

	static function parseTemplate(source:String):Dynamic {
		return untyped __elixir__('
tokens = parse_tokens({0})
{node, rest} = parse_block(tokens)

case rest do
  [] ->
    node

  [token | _] ->
    is_str = match?({:str, _}, token)
    raise Reflaxe.Elixir.HaxeThrow, value: "Unexpected \'" <> Kernel.to_string(is_str) <> "\'"
end
', source);
	}

	@:keep
	static function parseTokens(data:String):Dynamic {
		return untyped __elixir__('
splitter = ~r/(::[A-Za-z0-9_ ()&|!+=\\/><*.\\x22-]+::|\\$\\$([A-Za-z0-9_-]+)\\()/
parse_tokens_loop(splitter, {0}, [])
', data);
	}

	@:keep
	static function parseTokensLoop(splitter:Dynamic, data:String, acc:Dynamic):Dynamic {
		return untyped __elixir__('
case Regex.run({0}, {1}, return: :index) do
  nil ->
    tokens = if byte_size({1}) > 0, do: [{:str, {1}} | {2}], else: {2}
    Enum.reverse(tokens)

  [{match_pos, match_len} | captures] ->
    acc_with_prefix =
      if match_pos > 0 do
        [{:str, binary_part({1}, 0, match_pos)} | {2}]
      else
        {2}
      end

    after_match_pos = match_pos + match_len
    tail = binary_part({1}, after_match_pos, byte_size({1}) - after_match_pos)

    if :binary.at({1}, match_pos) == ?: do
      body = binary_part({1}, match_pos + 2, match_len - 4)
      parse_tokens_loop({0}, tail, [{:tag, body} | acc_with_prefix])
    else
      {name_pos, name_len} = List.last(captures)
      macro_name = binary_part({1}, name_pos, name_len)
      {params, remaining} = scan_macro_params(tail, 1, [], [])
      parse_tokens_loop({0}, remaining, [{:macro, macro_name, params} | acc_with_prefix])
    end
end
', splitter, data, acc);
	}

	@:keep
	static function scanMacroParams(data:String, depth:Int, current:Dynamic, acc:Dynamic):Dynamic {
		return untyped __elixir__('
case {0} do
  <<>> ->
    raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed macro parenthesis"

  <<?(, rest::binary>> ->
    scan_macro_params(rest, {1} + 1, [?( | {2}], {3})

  <<?), rest::binary>> when {1} == 1 ->
    part = IO.iodata_to_binary(Enum.reverse({2}))
    {Enum.reverse([part | {3}]), rest}

  <<?), rest::binary>> ->
    scan_macro_params(rest, {1} - 1, [?) | {2}], {3})

  <<?,, rest::binary>> when {1} == 1 ->
    part = IO.iodata_to_binary(Enum.reverse({2}))
    scan_macro_params(rest, 1, [], [part | {3}])

  <<byte, rest::binary>> ->
    scan_macro_params(rest, {1}, [byte | {2}], {3})
end
', data, depth, current, acc);
	}

	@:keep
	static function parseBlock(tokens:Dynamic):Dynamic {
		return untyped __elixir__('
parse_block_loop({0}, [])
', tokens);
	}

	@:keep
	static function parseBlockLoop(tokens:Dynamic, acc:Dynamic):Dynamic {
		return untyped __elixir__('
case {0} do
  [] ->
    finalize_block({1}, [])

  [{:tag, body} | _] when body == "end" or body == "else" ->
    finalize_block({1}, {0})

  [{:tag, "elseif " <> _} | _] ->
    finalize_block({1}, {0})

  _ ->
    {node, rest} = parse_node({0})
    parse_block_loop(rest, [node | {1}])
end
', tokens, acc);
	}

	@:keep
	static function finalizeBlock(acc:Dynamic, rest:Dynamic):Dynamic {
		return untyped __elixir__('
case Enum.reverse({0}) do
  [single] -> {single, {1}}
  nodes -> {{:op_block, nodes}, {1}}
end
', acc, rest);
	}

	@:keep
	static function stripKeyword(body:String, keyword:String):Dynamic {
		return untyped __elixir__('
prefix_len = byte_size({1})

if byte_size({0}) >= prefix_len and binary_part({0}, 0, prefix_len) == {1} do
  rest = binary_part({0}, prefix_len, byte_size({0}) - prefix_len)
  {:ok, strip_leading_spaces(rest)}
else
  :none
end
', body, keyword);
	}

	@:keep
	static function stripLeadingSpaces(text:String):String {
		return untyped __elixir__('
case {0} do
  <<" ", rest::binary>> -> strip_leading_spaces(rest)
  other -> other
end
', text);
	}

	@:keep
	static function parseNode(tokens:Dynamic):Dynamic {
		return untyped __elixir__('
[token | rest] = {0}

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
            raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed \'if\'"

          [{:tag, "end"} | after_end] ->
            {{:op_if, cond_expr, then_node, nil}, after_end}

          [{:tag, "else"} | after_else] ->
            {else_node, rest_after_else} = parse_block(after_else)

            case rest_after_else do
              [{:tag, "end"} | after_end] ->
                {{:op_if, cond_expr, then_node, else_node}, after_end}

              _ ->
                raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed \'else\'"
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
                raise Reflaxe.Elixir.HaxeThrow, value: "Unclosed \'foreach\'"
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
', tokens);
	}

	@:keep
	static function exprSplitterRegex():Dynamic {
		return untyped __elixir__('
~r/(\\(|\\)|[ \\r\\n\\t]*\\x22[^\\x22]*\\x22[ \\r\\n\\t]*|(?<![A-Za-z0-9_).])(?:(?:\\d+\\.\\d+|\\.\\d+)(?:[eE][+-]?\\d+)?|\\d+\\.(?![A-Za-z0-9_])|\\d+[eE][+-]?\\d+)(?![A-Za-z0-9_])|[!+=\\/><*.&|-]+)/
');
	}

	@:keep
	static function parseExpr(rawExpr:String):Dynamic {
		return untyped __elixir__('
tokens = lex_expr(expr_splitter_regex(), {0}, 0, [])

try do
  {ast, rest} = make_expr(tokens)
  rest = skip_expr_spaces(rest)

  case rest do
    [] ->
      {:expr, ast, {0}}

    [{_, tok} | _] ->
      throw({:template_parse_error, tok})
  end
catch
  :throw, {:template_parse_error, msg} ->
    raise Reflaxe.Elixir.HaxeThrow, value: "Unexpected \'" <> msg <> "\' in " <> {0}
end
', rawExpr);
	}

	@:keep
	static function lexExpr(splitter:Dynamic, data:String, pos:Int, acc:Dynamic):Dynamic {
		return untyped __elixir__('
case Regex.run({0}, {1}, offset: {2}, return: :index) do
  nil ->
    tail = binary_part({1}, {2}, byte_size({1}) - {2})
    trimmed = strip_leading_spaces(tail)
    tokens = if byte_size(trimmed) > 0, do: [{:val, trimmed} | {3}], else: {3}
    Enum.reverse(tokens)

  [{match_pos, match_len} | _] ->
    acc_with_prefix =
      if match_pos > {2} do
        [{:val, binary_part({1}, {2}, match_pos - {2})} | {3}]
      else
        {3}
      end

    matched = binary_part({1}, match_pos, match_len)
    is_value = String.contains?(matched, <<34>>) or Regex.match?(~r/^(?:(?:\\d+\\.\\d+|\\.\\d+)(?:[eE][+-]?\\d+)?|\\d+\\.|\\d+[eE][+-]?\\d+)$/, matched)
    token = if is_value, do: {:val, matched}, else: {:op, matched}
    lex_expr({0}, {1}, match_pos + match_len, [token | acc_with_prefix])
end
', splitter, data, pos, acc);
	}

	@:keep
	static function skipExprSpaces(tokens:Dynamic):Dynamic {
		return untyped __elixir__('
case {0} do
  [{:val, text} | rest] ->
    if strip_leading_spaces(text) == "" do
      skip_expr_spaces(rest)
    else
      {0}
    end

  other ->
    other
end
', tokens);
	}

	@:keep
	static function makeExpr(tokens:Dynamic):Dynamic {
		return untyped __elixir__('
{primary, rest} = make_expr_primary({0})
make_path(primary, rest)
', tokens);
	}

	@:keep
	static function makePath(ast:Dynamic, tokens:Dynamic):Dynamic {
		return untyped __elixir__('
case {1} do
  [{:op, "."} | rest] ->
    case rest do
      [{:val, raw_field} | after_field] ->
        field = trim_expr_ident(raw_field)
        make_path({:field, {0}, field}, skip_expr_spaces(after_field))

      [] ->
        throw({:template_parse_error, "<eof>"})

      [{:op, tok} | _] ->
        throw({:template_parse_error, tok})
    end

  other ->
    {{0}, other}
end
', ast, tokens);
	}

	@:keep
	static function makeExprPrimary(tokens:Dynamic):Dynamic {
		return untyped __elixir__('
case skip_expr_spaces({0}) do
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
', tokens);
	}

	@:keep
	static function trimExprIdent(raw:String):String {
		return untyped __elixir__('
case Regex.run(~r/^[ ]*([^ ]+)[ ]*$/, {0}) do
  [_, value] -> value
  _ -> throw({:template_parse_error, {0}})
end
', raw);
	}

	@:keep
	static function makeConst(raw:String):Dynamic {
		return untyped __elixir__('
trimmed = String.trim({0})

if byte_size(trimmed) >= 2 and :binary.at(trimmed, 0) == 34 and :binary.at(trimmed, byte_size(trimmed) - 1) == 34 do
  {:lit, binary_part(trimmed, 1, byte_size(trimmed) - 2)}
else
  value = trim_expr_ident({0})

  cond do
    Regex.match?(~r/^[0-9]+$/, value) ->
      {:lit, String.to_integer(value)}

    Regex.match?(~r/^(?:(?:\\d+\\.\\d+|\\.\\d+)(?:[eE][+-]?\\d+)?|\\d+\\.|\\d+[eE][+-]?\\d+)$/, value) ->
      {:lit, Reflaxe.Elixir.HaxeFloat.parse(value)}

    Regex.match?(~r/^([+-]?)(?=\\d|,\\d)\\d*(,\\d*)?([Ee]([+-]?\\d+))?$/, value) ->
      {:lit, Reflaxe.Elixir.HaxeFloat.parse(String.replace(value, ",", "."))}

    true ->
      {:var, value}
  end
end
', raw);
	}

	static function executeTemplate(node:Dynamic, context:Dynamic, macros:Dynamic, globals:Dynamic):String {
		return untyped __elixir__('
macro_context = if Kernel.is_nil({2}), do: %{}, else: {2}
global_context = if Kernel.is_nil({3}), do: %{}, else: {3}
eval_node({0}, {1}, [], macro_context, global_context) |> IO.iodata_to_binary()
', node, context, macros, globals);
	}

	@:keep
	static function evalNode(node:Dynamic, context:Dynamic, stack:Dynamic, macros:Dynamic, globals:Dynamic):Dynamic {
		return untyped __elixir__('
case {0} do
  {:op_str, text} ->
    text

  {:op_var, name} ->
    resolve_value(name, {1}, {2}, {4}) |> stringify_value()

  {:op_expr, expr_ast} ->
    eval_expr(expr_ast, {1}, {2}, {4}) |> stringify_value()

  {:op_block, nodes} ->
    Enum.map(nodes, fn child -> eval_node(child, {1}, {2}, {3}, {4}) end)

  {:op_if, cond_expr, then_node, else_node} ->
    value = eval_expr(cond_expr, {1}, {2}, {4})

    if Kernel.is_nil(value) or value == false do
      if Kernel.is_nil(else_node), do: "", else: eval_node(else_node, {1}, {2}, {3}, {4})
    else
      eval_node(then_node, {1}, {2}, {3}, {4})
    end

  {:op_foreach, iter_expr, loop_node} ->
    value = eval_expr(iter_expr, {1}, {2}, {4})
    items = to_iterable_items(value)
    next_stack = [{1} | {2}]
    Enum.map(items, fn item -> eval_node(loop_node, item, next_stack, {3}, {4}) end)

  {:op_macro, name, param_nodes} ->
    invoke_macro(name, param_nodes, {1}, {2}, {3}, {4})
end
', node, context, stack, macros, globals);
	}

	@:keep
	static function evalExpr(exprAst:Dynamic, context:Dynamic, stack:Dynamic, globals:Dynamic):Dynamic {
		return untyped __elixir__('
{:expr, ast, raw_expr} = {0}

try do
  eval_expr_node(ast, {1}, {2}, {3})
rescue
  e in Reflaxe.Elixir.HaxeThrow ->
    raise Reflaxe.Elixir.HaxeThrow, value: "Error : " <> stringify_value(e.value) <> " in " <> raw_expr

  e ->
    raise Reflaxe.Elixir.HaxeThrow, value: "Error : " <> Exception.message(e) <> " in " <> raw_expr
end
', exprAst, context, stack, globals);
	}

	@:keep
	static function evalExprNode(ast:Dynamic, context:Dynamic, stack:Dynamic, globals:Dynamic):Dynamic {
		return untyped __elixir__('
case {0} do
  {:lit, value} ->
    value

  {:var, name} ->
    resolve_value(name, {1}, {2}, {3})

  {:field, target_ast, field_name} ->
    target = eval_expr_node(target_ast, {1}, {2}, {3})

    case fetch_field(target, field_name) do
      {:found, value} -> value
      :missing -> nil
    end

  {:not, inner_ast} ->
    value = eval_expr_node(inner_ast, {1}, {2}, {3})
    Kernel.is_nil(value) or value == false

  {:neg, inner_ast} ->
    value = eval_expr_node(inner_ast, {1}, {2}, {3})

    if Reflaxe.Elixir.HaxeFloat.is_haxe_float(value) do
      Reflaxe.Elixir.HaxeFloat.neg(value)
    else
      raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: -" <> stringify_value(value)
    end

  {:binop, "&&", left_ast, right_ast} ->
    left = eval_expr_node(left_ast, {1}, {2}, {3})
    if left == true, do: eval_expr_node(right_ast, {1}, {2}, {3}), else: false

  {:binop, "||", left_ast, right_ast} ->
    left = eval_expr_node(left_ast, {1}, {2}, {3})
    if Kernel.is_nil(left) or left == false, do: eval_expr_node(right_ast, {1}, {2}, {3}), else: left

  {:binop, op, left_ast, right_ast} ->
    left = eval_expr_node(left_ast, {1}, {2}, {3})
    right = eval_expr_node(right_ast, {1}, {2}, {3})
    apply_binary_op(op, left, right)
end
', ast, context, stack, globals);
	}

	@:keep
	static function applyBinaryOp(op:String, left:Dynamic, right:Dynamic):Dynamic {
		return untyped __elixir__('
case {0} do
  "+" ->
    cond do
      is_binary({1}) or is_binary({2}) ->
        stringify_value({1}) <> stringify_value({2})

      Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) ->
        Reflaxe.Elixir.HaxeFloat.add({1}, {2})

      true ->
        raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value({1}) <> " + " <> stringify_value({2})
    end

  "-" ->
    if Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) do
      Reflaxe.Elixir.HaxeFloat.sub({1}, {2})
    else
      raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value({1}) <> " - " <> stringify_value({2})
    end

  "*" ->
    if Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) do
      Reflaxe.Elixir.HaxeFloat.mul({1}, {2})
    else
      raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value({1}) <> " * " <> stringify_value({2})
    end

  "/" ->
    if Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) do
      Reflaxe.Elixir.HaxeFloat.divide({1}, {2})
    else
      raise Reflaxe.Elixir.HaxeThrow, value: "Invalid operation: " <> stringify_value({1}) <> " / " <> stringify_value({2})
    end

  "==" ->
    Reflaxe.Elixir.HaxeFloat.eq({1}, {2})

  "!=" ->
    Reflaxe.Elixir.HaxeFloat.neq({1}, {2})

  "<" ->
    cond do
      is_binary({1}) and is_binary({2}) -> {1} < {2}
      Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) -> Reflaxe.Elixir.HaxeFloat.lt({1}, {2})
      true -> false
    end

  "<=" ->
    cond do
      is_binary({1}) and is_binary({2}) -> {1} <= {2}
      Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) -> Reflaxe.Elixir.HaxeFloat.lte({1}, {2})
      true -> false
    end

  ">" ->
    cond do
      is_binary({1}) and is_binary({2}) -> {1} > {2}
      Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) -> Reflaxe.Elixir.HaxeFloat.gt({1}, {2})
      true -> false
    end

  ">=" ->
    cond do
      is_binary({1}) and is_binary({2}) -> {1} >= {2}
      Reflaxe.Elixir.HaxeFloat.is_haxe_float({1}) and Reflaxe.Elixir.HaxeFloat.is_haxe_float({2}) -> Reflaxe.Elixir.HaxeFloat.gte({1}, {2})
      true -> false
    end
end
', op, left, right);
	}

	@:keep
	static function resolveValue(name:String, context:Dynamic, stack:Dynamic, globals:Dynamic):Dynamic {
		return untyped __elixir__('
if {0} == "__current__" do
  {1}
else
  case fetch_field({1}, {0}) do
    {:found, value} ->
      value

    :missing ->
      found_in_stack =
        Enum.find_value({2}, :missing, fn ctx ->
          case fetch_field(ctx, {0}) do
            {:found, value} -> {:found, value}
            :missing -> nil
          end
        end)

      case found_in_stack do
        {:found, value} ->
          value

        :missing ->
          case fetch_field({3}, {0}) do
            {:found, value} -> value
            :missing -> nil
          end
      end
  end
end
', name, context, stack, globals);
	}

	@:keep
	static function fetchField(container:Dynamic, key:String):Dynamic {
		return untyped __elixir__('
cond do
  not is_map({0}) ->
    :missing

  true ->
    case fetch_class_getter({0}, {1}) do
      {:found, value} ->
        {:found, value}

      :missing ->
        if Map.has_key?({0}, {1}) do
          {:found, Map.get({0}, {1})}
        else
          existing_atom_key({0}, {1})
        end
    end
end
', container, key);
	}

	@:keep
	static function existingAtomKey(container:Dynamic, key:String):Dynamic {
		return untyped __elixir__('
candidates = Enum.uniq([{1}, camel_to_snake({1})])

Enum.find_value(candidates, :missing, fn candidate ->
  try do
    atom_key = String.to_existing_atom(candidate)
    if Map.has_key?({0}, atom_key), do: {:found, Map.get({0}, atom_key)}, else: nil
  rescue
    ArgumentError -> nil
  end
end)
', container, key);
	}

	@:keep
	static function fetchClassGetter(container:Dynamic, key:String):Dynamic {
		return untyped __elixir__('
mod = Map.get({0}, :__reflaxe_class__)

if is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) do
  snake = camel_to_snake({1})
  candidates = Enum.uniq(["get_" <> snake, "get_" <> {1}])

  Enum.find_value(candidates, :missing, fn getter_name ->
    try do
      atom_fn = String.to_existing_atom(getter_name)
      if function_exported?(mod, atom_fn, 1), do: {:found, apply(mod, atom_fn, [{0}])}, else: nil
    rescue
      ArgumentError -> nil
    end
  end)
else
  :missing
end
', container, key);
	}

	@:keep
	static function camelToSnake(name:String):String {
		return untyped __elixir__('
{0}
|> String.replace(~r/([A-Z]+)([A-Z][a-z])/, "\\\\1_\\\\2")
|> String.replace(~r/([a-z\\d])([A-Z])/, "\\\\1_\\\\2")
|> String.downcase()
', name);
	}

	@:keep
	static function toIterableItems(value:Dynamic):Dynamic {
		return untyped __elixir__('
cond do
  is_list({0}) ->
    {0}

  is_map({0}) ->
    mod = Map.get({0}, :__reflaxe_class__)

    cond do
      is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) and function_exported?(mod, :iterator, 1) ->
        drain_iterator(mod.iterator({0}), [])

      is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) and function_exported?(mod, :has_next, 1) and function_exported?(mod, :next, 1) ->
        drain_class_iterator(mod, {0}, [])

      true ->
        case fetch_field({0}, "iterator") do
          {:found, iter_fn} when is_function(iter_fn, 0) ->
            drain_iterator(iter_fn.(), [])

          _ ->
            case {fetch_field({0}, "hasNext"), fetch_field({0}, "next")} do
              {{:found, has_next_fn}, {:found, next_fn}} when is_function(has_next_fn, 0) and is_function(next_fn, 0) ->
                drain_anon_iterator(has_next_fn, next_fn, [])

              _ ->
                if Kernel.is_nil(mod) and not Map.has_key?({0}, :__struct__) do
                  Map.values({0})
                else
                  raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value({0})
                end
            end
        end
    end

  true ->
    raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value({0})
end
', value);
	}

	@:keep
	static function drainIterator(iter:Dynamic, acc:Dynamic):Dynamic {
		return untyped __elixir__('
cond do
  is_list({0}) ->
    {0}

  is_map({0}) ->
    mod = Map.get({0}, :__reflaxe_class__)

    cond do
      is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) and function_exported?(mod, :has_next, 1) and function_exported?(mod, :next, 1) ->
        drain_class_iterator(mod, {0}, {1})

      true ->
        case {fetch_field({0}, "hasNext"), fetch_field({0}, "next")} do
          {{:found, has_next_fn}, {:found, next_fn}} when is_function(has_next_fn, 0) and is_function(next_fn, 0) ->
            drain_anon_iterator(has_next_fn, next_fn, {1})

          _ ->
            raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value({0})
        end
    end

  true ->
    raise Reflaxe.Elixir.HaxeThrow, value: "Cannot iter on " <> stringify_value({0})
end
', iter, acc);
	}

	@:keep
	static function drainClassIterator(mod:Dynamic, iter:Dynamic, acc:Dynamic):Dynamic {
		return untyped __elixir__('
if {0}.has_next({1}) do
  case {0}.next({1}) do
    {%{__reflaxe_class__: next_mod} = next_iter, item} when next_mod == {0} ->
      drain_class_iterator({0}, next_iter, [item | {2}])

    item ->
      drain_class_iterator({0}, {1}, [item | {2}])
  end
else
  Enum.reverse({2})
end
', mod, iter, acc);
	}

	@:keep
	static function drainAnonIterator(hasNextFn:Dynamic, nextFn:Dynamic, acc:Dynamic):Dynamic {
		return untyped __elixir__('
if {0}.() do
  drain_anon_iterator({0}, {1}, [{1}.() | {2}])
else
  Enum.reverse({2})
end
', hasNextFn, nextFn, acc);
	}

	@:keep
	static function invokeMacro(name:String, paramNodes:Dynamic, context:Dynamic, stack:Dynamic, macros:Dynamic, globals:Dynamic):String {
		return untyped __elixir__('
resolver = fn key -> resolve_value(key, {2}, {3}, {5}) end

empty_call =
  case {1} do
    [{:op_block, []}] -> true
    [{:op_str, text}] when is_binary(text) -> String.trim(text) == ""
    _ -> false
  end

evaluated_params =
  Enum.map({1}, fn param_node ->
    case param_node do
      {:op_var, var_name} ->
        resolve_value(var_name, {2}, {3}, {5})

      other ->
        eval_node(other, {2}, {3}, {4}, {5}) |> IO.iodata_to_binary()
    end
  end)

args = [resolver | evaluated_params]

try do
  result =
    case fetch_field({4}, {0}) do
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
        call_macro_method({4}, {0}, args, empty_call)
    end

  stringify_value(result)
rescue
  e in Reflaxe.Elixir.HaxeThrow ->
    raise Reflaxe.Elixir.HaxeThrow, value: format_macro_error({0}, args, stringify_value(e.value))

  e ->
    raise Reflaxe.Elixir.HaxeThrow, value: format_macro_error({0}, args, Exception.message(e))
end
', name, paramNodes, context, stack, macros, globals);
	}

	@:keep
	static function callMacroMethod(macros:Dynamic, name:String, args:Dynamic, emptyCall:Bool):Dynamic {
		return untyped __elixir__('
mod = if is_map({0}), do: Map.get({0}, :__reflaxe_class__), else: nil
arity = length({2}) + 1

if is_atom(mod) and not Kernel.is_nil(mod) and Code.ensure_loaded?(mod) do
  candidates = Enum.uniq([camel_to_snake({1}), {1}])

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
      apply(mod, atom_fn, [{0} | {2}])

    :missing ->
      if {3} do
        case find_exported.(2) do
          {:found, atom_fn} ->
            [resolver | _] = {2}
            apply(mod, atom_fn, [{0}, resolver])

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
', macros, name, args, emptyCall);
	}

	@:keep
	static function formatMacroError(name:String, args:Dynamic, reason:String):String {
		return untyped __elixir__('
arg_text =
  Enum.map_join({1}, ",", fn
    item when is_function(item) -> "#closure"
    item -> stringify_value(item)
  end)

"Macro call " <> {0} <> "(" <> arg_text <> ") failed (" <> {2} <> ")"
', name, args, reason);
	}

	@:keep
	static function stringifyValue(value:Dynamic):String {
		return untyped __elixir__('
case {0} do
  nil -> "null"
  true -> "true"
  false -> "false"
  text when is_binary(text) -> text
  other -> Reflaxe.Elixir.HaxeFloat.to_string(other)
end
', value);
	}
}
