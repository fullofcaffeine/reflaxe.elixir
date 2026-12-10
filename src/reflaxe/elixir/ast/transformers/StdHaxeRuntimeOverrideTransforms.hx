package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.ElixirMetadata;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.builders.ModuleBuilder;

/**
 * StdHaxeRuntimeOverrideTransforms
 *
 * WHAT
 * - Provides minimal target-native fallbacks for select Haxe std runtime modules.
 * - Overrides `PosException`, `NotImplementedException`, and `EReg` with known-safe runtime blocks.
 *
 * WHY
 * - These modules need stable BEAM-native behavior that is easier to express as target runtime
 *   blocks than by compiling the upstream Haxe implementations directly.
 *
 * HOW
 * - For `PosException`, `NotImplementedException`, and `EReg`, replace module bodies with stable runtime implementations.
 *
 * See also: `docs/05-architecture/ITERATOR_RUNTIME_MODEL.md`.
 *
 * EXAMPLES
 * - Generated `PosException` module: replace body with runtime-safe constructor/formatter.
 * - Generated `NotImplementedException` module: preserve the official default message when
 *   callsites pass nil for omitted optional constructor args.
 * - Generated `EReg` module: replace body with BEAM `Regex`-backed implementation.
 */
class StdHaxeRuntimeOverrideTransforms {
	public static function transformPass(ast:ElixirAST):ElixirAST {
		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			return switch (n.def) {
				case EDefmodule(name, doBlock):
					if (name == "PosException") posExceptionDef(n) else if (name == "NotImplementedException") notImplementedExceptionDef(n) else
						if (name == "EReg") eRegDef(n) else n;
				case EModule(name, attrs, body):
					if (name == "PosException") {
						var posExceptionBlockNode = posExceptionBlock(n.metadata, n.pos);
						var stmts = [ModuleBuilder.buildDefexceptionNode(n.metadata, true), posExceptionBlockNode];
						makeASTWithMeta(EModule(name, attrs, stmts), n.metadata, n.pos);
					} else if (name == "NotImplementedException") {
						var notImplementedExceptionBlockNode = notImplementedExceptionBlock(n.metadata, n.pos);
						var stmts = [
							ModuleBuilder.buildDefexceptionNode(n.metadata, true),
							notImplementedExceptionBlockNode
						];
						makeASTWithMeta(EModule(name, attrs, stmts), n.metadata, n.pos);
					} else if (name == "EReg") {
						var eRegBlockNode = eRegBlock(n.metadata, n.pos);
						makeASTWithMeta(EModule(name, attrs, [eRegBlockNode]), n.metadata, n.pos);
					} else n;
				default:
					n;
			}
		});
	}

	static inline function posExceptionDef(orig:ElixirAST):ElixirAST {
		var bodyBlock = posExceptionBlock(orig.metadata, orig.pos);
		var stmts = orig.metadata != null
			&& orig.metadata.isException == true ? [ModuleBuilder.buildDefexceptionNode(orig.metadata, false), bodyBlock] : [bodyBlock];
		return makeASTWithMeta(EDefmodule("PosException", makeASTWithMeta(EBlock(stmts), orig.metadata, orig.pos)), orig.metadata, orig.pos);
	}

	static inline function posExceptionBlock(meta:ElixirMetadata, pos:haxe.macro.Expr.Position):ElixirAST {
		// Ensure `defexception [...]` includes the fields used by this override even if Haxe DCE
		// prunes them from the type surface (e.g., when PosException.toString() is eliminated).
		//
		// Without this, `%__MODULE__{..., pos_infos: ...}` can fail at Elixir compile-time with:
		//   ** (KeyError) key :pos_infos not found expanding struct: PosException.__struct__/1
		if (meta != null) {
			if (meta.instanceFields == null)
				meta.instanceFields = [];
			if (meta.instanceFields.indexOf("pos_infos") == -1) {
				meta.instanceFields.push("pos_infos");
				meta.instanceFields.sort(function(a, b) return a < b ? -1 : (a > b ? 1 : 0));
			}
		}
		var raw = makeAST(ERaw("  def new(message, previous, pos) do\n"
			+ "    pos_infos =\n"
			+ "      if Kernel.is_nil(pos) do\n"
			+ "        %{:fileName => \"(unknown)\", :lineNumber => 0, :className => \"(unknown)\", :methodName => \"(unknown)\"}\n"
			+ "      else\n"
			+ "        pos\n"
			+ "      end\n"
			+ "    %__MODULE__{message: message, previous: previous, native: nil, stack: [], pos_infos: pos_infos}\n"
			+ "  end\n"
			+ "  defp pos_field(pos_infos, camel_key, snake_key) do\n"
			+ "    Map.get(pos_infos, camel_key) || Map.get(pos_infos, snake_key)\n"
			+ "  end\n"
			+ "  def to_string(struct) do\n"
			+ "    class_name = pos_field(struct.pos_infos, :className, :class_name)\n"
			+ "    method_name = pos_field(struct.pos_infos, :methodName, :method_name)\n"
			+ "    file_name = pos_field(struct.pos_infos, :fileName, :file_name)\n"
			+ "    line_number = pos_field(struct.pos_infos, :lineNumber, :line_number)\n"
			+ "    \"#{Kernel.to_string(struct.message)} in #{class_name}.#{method_name} at #{file_name}:#{line_number}\"\n"
			+ "  end\n"));
		return makeASTWithMeta(EBlock([raw]), meta, pos);
	}

	static inline function notImplementedExceptionDef(orig:ElixirAST):ElixirAST {
		return makeASTWithMeta(EDefmodule("NotImplementedException", notImplementedExceptionBlock(orig.metadata, orig.pos)), orig.metadata, orig.pos);
	}

	static inline function notImplementedExceptionBlock(meta:ElixirMetadata, pos:haxe.macro.Expr.Position):ElixirAST {
		var raw = makeAST(ERaw("  def new(message_param, previous_param, pos) do\n"
			+ "    message = if Kernel.is_nil(message_param), do: \"Not implemented\", else: message_param\n"
			+ "    struct = %__MODULE__{}\n"
			+ "    struct = Map.merge(struct, Map.drop(PosException.new(message, previous_param, pos), [:__struct__, :__reflaxe_class__]))\n"
			+ "    struct\n"
			+ "  end\n"
			+ "  def to_string(struct) do\n"
			+ "    PosException.to_string(struct)\n"
			+ "  end\n"));
		return makeASTWithMeta(EBlock([raw]), meta, pos);
	}

	static inline function eRegDef(orig:ElixirAST):ElixirAST {
		return makeASTWithMeta(EDefmodule("EReg", eRegBlock(orig.metadata, orig.pos)), orig.metadata, orig.pos);
	}

	static inline function eRegBlock(meta:ElixirMetadata, pos:haxe.macro.Expr.Position):ElixirAST {
		var raw = makeAST(ERaw("  @max_state_entries 32\n"
			+ "  defstruct regex: nil, global: false, cap_count: 0, ref: nil\n"
			+ "  def new(pattern, options) do\n"
			+ "    opts = if Kernel.is_nil(options), do: \"\", else: options\n"
			+ "    global = String.contains?(opts, \"g\")\n"
			+ "    base_opts = String.replace(opts, \"g\", \"\")\n"
			+ "    compile_opts = if String.contains?(base_opts, \"u\"), do: base_opts, else: base_opts <> \"u\"\n"
			+ "    regex = Regex.compile!(pattern, compile_opts)\n"
			+ "    cap_count = elem(regex.re_pattern, 1)\n"
			+ "    %__MODULE__{regex: regex, global: global, cap_count: cap_count, ref: make_ref()}\n"
			+ "  end\n"
			+ "  def match(struct, s), do: match_sub(struct, s, 0, -1)\n"
			+ "  def match_sub(struct, s, pos, len \\\\ -1) do\n"
			+ "    subject = s\n"
			+ "    pos_g = max(pos, 0)\n"
			+ "    len_g = len\n"
			+ "    total_g = unit_count(subject)\n"
			+ "    pos_g = if pos_g > total_g, do: total_g, else: pos_g\n"
			+ "    end_g = if len_g < 0, do: total_g, else: min(pos_g + len_g, total_g)\n"
			+ "    prefix = unit_slice(subject, 0, end_g)\n"
			+ "    offset_b = byte_size(unit_slice(subject, 0, pos_g))\n"
			+ "    indices = Regex.run(struct.regex, prefix, [return: :index, offset: offset_b])\n"
			+ "    if indices == nil do\n"
			+ "      delete_state(struct.ref)\n"
			+ "      false\n"
			+ "    else\n"
			+ "      expected = struct.cap_count + 1\n"
			+ "      missing = expected - length(indices)\n"
			+ "      pad = if missing > 0, do: List.duplicate({-1, 0}, missing), else: []\n"
			+ "      padded = indices ++ pad\n"
			+ "      [{mpos_b, mlen_b} | _] = padded\n"
			+ "      mpos_g = if mpos_b < 0, do: -1, else: unit_count(binary_part(subject, 0, mpos_b))\n"
			+ "      mlen_g = if mpos_b < 0, do: 0, else: unit_count(binary_part(subject, mpos_b, mlen_b))\n"
			+ "      matches =\n"
			+ "        Enum.map(padded, fn\n"
			+ "          {p, l} when is_integer(p) and p >= 0 -> binary_part(subject, p, l)\n"
			+ "          _ -> nil\n"
			+ "        end)\n"
			+ "      put_state(struct.ref, %{subject: subject, matches: matches, pos: mpos_g, len: mlen_g, byte_pos: mpos_b, byte_len: mlen_b})\n"
			+ "      true\n"
			+ "    end\n"
			+ "  end\n"
			+ "  def matched(struct, n) do\n"
			+ "    state = get_state(struct.ref)\n"
			+ "    if state == nil, do: haxe_throw(\"EReg::matched\")\n"
			+ "    matches = state.matches\n"
			+ "    if n >= 0 and n < length(matches), do: Enum.at(matches, n), else: haxe_throw(\"EReg::matched\")\n"
			+ "  end\n"
			+ "  def matched_left(struct) do\n"
			+ "    state = get_state(struct.ref)\n"
			+ "    if state == nil, do: haxe_throw(\"No string matched\")\n"
			+ "    binary_part(state.subject, 0, state.byte_pos)\n"
			+ "  end\n"
			+ "  def matched_right(struct) do\n"
			+ "    state = get_state(struct.ref)\n"
			+ "    if state == nil, do: haxe_throw(\"No string matched\")\n"
			+ "    start = state.byte_pos + state.byte_len\n"
			+ "    binary_part(state.subject, start, byte_size(state.subject) - start)\n"
			+ "  end\n"
			+ "  def matched_pos(struct) do\n"
			+ "    state = get_state(struct.ref)\n"
			+ "    if state == nil, do: haxe_throw(\"No string matched\")\n"
			+ "    %{pos: state.pos, len: state.len}\n"
			+ "  end\n"
			+ "  def split(struct, s) do\n"
			+ "    if struct.global do\n"
			+ "      Regex.split(struct.regex, s)\n"
			+ "    else\n"
			+ "      Regex.split(struct.regex, s, parts: 2)\n"
			+ "    end\n"
			+ "  end\n"
			+ "  def replace(struct, s, by) do\n"
			+ "    parts = String.split(by, \"$\", trim: false)\n"
			+ "    total = unit_count(s)\n"
			+ "    buf = replace_loop(struct, s, parts, 0, total, total, [])\n"
			+ "    IO.iodata_to_binary(buf)\n"
			+ "  end\n"
			+ "  defp replace_loop(struct, s, parts, pos, len, total, buf) do\n"
			+ "    if not match_sub(struct, s, pos, len) do\n"
			+ "      [buf, unit_slice(s, pos, len)]\n"
			+ "    else\n"
			+ "      %{pos: mpos, len: mlen} = matched_pos(struct)\n"
			+ "      buf = [buf, unit_slice(s, pos, mpos - pos), build_replacement(struct, parts)]\n"
			+ "      next_pos = mpos + mlen\n"
			+ "      next_len = total - next_pos\n"
			+ "      cond do\n"
			+ "        not struct.global ->\n"
			+ "          [buf, unit_slice(s, next_pos, next_len)]\n"
			+ "        mlen == 0 and mpos >= total ->\n"
			+ "          buf\n"
			+ "        mlen == 0 ->\n"
			+ "          replace_loop(struct, s, parts, mpos + 1, total - (mpos + 1), total, [buf, unit_slice(s, mpos, 1)])\n"
			+ "        true ->\n"
			+ "          replace_loop(struct, s, parts, next_pos, next_len, total, buf)\n"
			+ "      end\n"
			+ "    end\n"
			+ "  end\n"
			+ "  defp build_replacement(struct, parts) do\n"
			+ "    case parts do\n"
			+ "      [] -> \"\"\n"
			+ "      [head | tail] ->\n"
			+ "        state = get_state(struct.ref)\n"
			+ "        matches = if state == nil, do: [], else: state.matches\n"
			+ "        build_replace_tail(struct, matches, tail, [head])\n"
			+ "    end\n"
			+ "  end\n"
			+ "  defp build_replace_tail(_struct, _matches, [], acc), do: acc\n"
			+ "  defp build_replace_tail(struct, matches, [k | rest], acc) do\n"
			+ "    if k == \"\" do\n"
			+ "      case rest do\n"
			+ "        [] -> build_replace_tail(struct, matches, [], [acc, \"$\"])\n"
			+ "        [next | rest2] ->\n"
			+ "          acc2 = if next == \"\", do: [acc, \"$\"], else: [acc, \"$\", next]\n"
			+ "          build_replace_tail(struct, matches, rest2, acc2)\n"
			+ "      end\n"
			+ "    else\n"
			+ "      <<c, tail::binary>> = k\n"
			+ "      if c >= ?1 and c <= ?9 do\n"
			+ "        group_index = c - ?0\n"
			+ "        if group_index > struct.cap_count do\n"
			+ "          build_replace_tail(struct, matches, rest, [acc, \"$\", k])\n"
			+ "        else\n"
			+ "          capture = Enum.at(matches, group_index)\n"
			+ "          acc2 = if capture == nil, do: [acc, tail], else: [acc, capture, tail]\n"
			+ "          build_replace_tail(struct, matches, rest, acc2)\n"
			+ "        end\n"
			+ "      else\n"
			+ "        build_replace_tail(struct, matches, rest, [acc, \"$\", k])\n"
			+ "      end\n"
			+ "    end\n"
			+ "  end\n"
			+ "  def map(struct, s, f) do\n"
			+ "    total = unit_count(s)\n"
			+ "    {buf, offset} = map_loop(struct, s, f, 0, total, [])\n"
			+ "    buf = if not struct.global and offset > 0 and offset < total, do: [buf, unit_slice(s, offset, total - offset)], else: buf\n"
			+ "    IO.iodata_to_binary(buf)\n"
			+ "  end\n"
			+ "  defp map_loop(struct, s, f, offset, total, buf) do\n"
			+ "    cond do\n"
			+ "      offset >= total -> {buf, offset}\n"
			+ "      not match_sub(struct, s, offset, -1) -> {[buf, unit_slice(s, offset, total - offset)], total}\n"
			+ "      true ->\n"
			+ "        %{pos: mpos, len: mlen} = matched_pos(struct)\n"
			+ "        buf = [buf, unit_slice(s, offset, mpos - offset), f.(struct)]\n"
			+ "        {buf, new_offset} =\n"
			+ "          if mlen == 0 do\n"
			+ "            {[buf, unit_slice(s, mpos, 1)], mpos + 1}\n"
			+ "          else\n"
			+ "            {buf, mpos + mlen}\n"
			+ "          end\n"
			+ "        if struct.global, do: map_loop(struct, s, f, new_offset, total, buf), else: {buf, new_offset}\n"
			+ "    end\n"
			+ "  end\n"
			+ "  def escape(s), do: Regex.escape(s)\n" // Positions and lengths count codepoints, as every Haxe String operation does
			// (docs/05-architecture/STRING_INDEX_UNITS.md). These helpers are private so
			// the module does not depend on StringTools being emitted. A byte that is not
			// valid UTF-8 counts as one position.
			+ "  defp unit_count(s), do: unit_count(s, 0)\n"
			+ "  defp unit_count(<<_::utf8, rest::binary>>, n), do: unit_count(rest, n + 1)\n"
			+ "  defp unit_count(<<_, rest::binary>>, n), do: unit_count(rest, n + 1)\n"
			+ "  defp unit_count(<<>>, n), do: n\n"
			+ "  defp unit_slice(s, pos, len) do\n"
			+ "    rest = unit_drop(s, max(pos, 0))\n"
			+ "    binary_part(rest, 0, byte_size(rest) - byte_size(unit_drop(rest, max(len, 0))))\n"
			+ "  end\n"
			+ "  defp unit_drop(s, 0), do: s\n"
			+ "  defp unit_drop(<<_::utf8, rest::binary>>, n), do: unit_drop(rest, n - 1)\n"
			+ "  defp unit_drop(<<_, rest::binary>>, n), do: unit_drop(rest, n - 1)\n"
			+ "  defp unit_drop(<<>>, _n), do: <<>>\n"
			+ "  defp put_state(ref, state) do\n"
			+ "    {order, states} =\n"
			+ "      case Process.get(:reflaxe_ereg_states) do\n"
			+ "        {existing_order, existing_states} -> {existing_order, existing_states}\n"
			+ "        _ -> {[], %{}}\n"
			+ "      end\n"
			+ "    order = [ref | List.delete(order, ref)]\n"
			+ "    states = Map.put(states, ref, state)\n"
			+ "    {order, states} =\n"
			+ "      if length(order) > @max_state_entries do\n"
			+ "        {keep, drop} = Enum.split(order, @max_state_entries)\n"
			+ "        {keep, Map.drop(states, drop)}\n"
			+ "      else\n"
			+ "        {order, states}\n"
			+ "      end\n"
			+ "    Process.put(:reflaxe_ereg_states, {order, states})\n"
			+ "  end\n"
			+ "  defp get_state(ref) do\n"
			+ "    case Process.get(:reflaxe_ereg_states) do\n"
			+ "      {_order, states} -> Map.get(states, ref)\n"
			+ "      _ -> nil\n"
			+ "    end\n"
			+ "  end\n"
			+ "  defp delete_state(ref) do\n"
			+ "    case Process.get(:reflaxe_ereg_states) do\n"
			+ "      {order, states} ->\n"
			+ "        if Map.has_key?(states, ref) do\n"
			+ "          next_order = List.delete(order, ref)\n"
			+ "          next_states = Map.delete(states, ref)\n"
			+ "          if map_size(next_states) == 0 do\n"
			+ "            Process.delete(:reflaxe_ereg_states)\n"
			+ "          else\n"
			+ "            Process.put(:reflaxe_ereg_states, {next_order, next_states})\n"
			+ "          end\n"
			+ "        else\n"
			+ "          :ok\n"
			+ "        end\n"
			+ "      _ -> :ok\n"
			+ "    end\n"
			+ "  end\n"
			+ "  defp haxe_throw(value), do: raise(Reflaxe.Elixir.HaxeThrow, [value: value])\n"));
		return makeASTWithMeta(EBlock([raw]), meta, pos);
	}

	// Reflect and Type overrides were transitional. They now live in std/elixir/_std
	// and are gated via target-conditional classpath injection.
}
#end
