defmodule EReg do
  @max_state_entries 32
  defstruct regex: nil, global: false, cap_count: 0, ref: nil
  def new(pattern, options) do
    opts = if Kernel.is_nil(options), do: "", else: options
    global = String.contains?(opts, "g")
    base_opts = String.replace(opts, "g", "")
    compile_opts = if String.contains?(base_opts, "u"), do: base_opts, else: base_opts <> "u"
    regex = Regex.compile!(pattern, compile_opts)
    cap_count = elem(regex.re_pattern, 1)
    %__MODULE__{regex: regex, global: global, cap_count: cap_count, ref: make_ref()}
  end
  def match(struct, s), do: match_sub(struct, s, 0, -1)
  def match_sub(struct, s, pos, len \\ -1) do
    subject = s
    pos_g = max(pos, 0)
    len_g = len
    total_g = unit_count(subject)
    pos_g = if pos_g > total_g, do: total_g, else: pos_g
    end_g = if len_g < 0, do: total_g, else: min(pos_g + len_g, total_g)
    prefix = unit_slice(subject, 0, end_g)
    offset_b = byte_size(unit_slice(subject, 0, pos_g))
    indices = Regex.run(struct.regex, prefix, [return: :index, offset: offset_b])
    if indices == nil do
      delete_state(struct.ref)
      false
    else
      expected = struct.cap_count + 1
      missing = expected - length(indices)
      pad = if missing > 0, do: List.duplicate({-1, 0}, missing), else: []
      padded = indices ++ pad
      [{mpos_b, mlen_b} | _] = padded
      mpos_g = if mpos_b < 0, do: -1, else: unit_count(binary_part(subject, 0, mpos_b))
      mlen_g = if mpos_b < 0, do: 0, else: unit_count(binary_part(subject, mpos_b, mlen_b))
      matches =
        Enum.map(padded, fn
          {p, l} when is_integer(p) and p >= 0 -> binary_part(subject, p, l)
          _ -> nil
        end)
      put_state(struct.ref, %{subject: subject, matches: matches, pos: mpos_g, len: mlen_g, byte_pos: mpos_b, byte_len: mlen_b})
      true
    end
  end
  def matched(struct, n) do
    state = get_state(struct.ref)
    if state == nil, do: haxe_throw("EReg::matched")
    matches = state.matches
    if n >= 0 and n < length(matches), do: Enum.at(matches, n), else: haxe_throw("EReg::matched")
  end
  def matched_left(struct) do
    state = get_state(struct.ref)
    if state == nil, do: haxe_throw("No string matched")
    binary_part(state.subject, 0, state.byte_pos)
  end
  def matched_right(struct) do
    state = get_state(struct.ref)
    if state == nil, do: haxe_throw("No string matched")
    start = state.byte_pos + state.byte_len
    binary_part(state.subject, start, byte_size(state.subject) - start)
  end
  def matched_pos(struct) do
    state = get_state(struct.ref)
    if state == nil, do: haxe_throw("No string matched")
    %{pos: state.pos, len: state.len}
  end
  def split(struct, s) do
    if struct.global do
      Regex.split(struct.regex, s)
    else
      Regex.split(struct.regex, s, parts: 2)
    end
  end
  def replace(struct, s, by) do
    parts = String.split(by, "$", trim: false)
    total = unit_count(s)
    buf = replace_loop(struct, s, parts, 0, total, total, [])
    IO.iodata_to_binary(buf)
  end
  defp replace_loop(struct, s, parts, pos, len, total, buf) do
    if not match_sub(struct, s, pos, len) do
      [buf, unit_slice(s, pos, len)]
    else
      %{pos: mpos, len: mlen} = matched_pos(struct)
      buf = [buf, unit_slice(s, pos, mpos - pos), build_replacement(struct, parts)]
      next_pos = mpos + mlen
      next_len = total - next_pos
      cond do
        not struct.global ->
          [buf, unit_slice(s, next_pos, next_len)]
        mlen == 0 and mpos >= total ->
          buf
        mlen == 0 ->
          replace_loop(struct, s, parts, mpos + 1, total - (mpos + 1), total, [buf, unit_slice(s, mpos, 1)])
        true ->
          replace_loop(struct, s, parts, next_pos, next_len, total, buf)
      end
    end
  end
  defp build_replacement(struct, parts) do
    case parts do
      [] -> ""
      [head | tail] ->
        state = get_state(struct.ref)
        matches = if state == nil, do: [], else: state.matches
        build_replace_tail(struct, matches, tail, [head])
    end
  end
  defp build_replace_tail(_struct, _matches, [], acc), do: acc
  defp build_replace_tail(struct, matches, [k | rest], acc) do
    if k == "" do
      case rest do
        [] -> build_replace_tail(struct, matches, [], [acc, "$"])
        [next | rest2] ->
          acc2 = if next == "", do: [acc, "$"], else: [acc, "$", next]
          build_replace_tail(struct, matches, rest2, acc2)
      end
    else
      <<c, tail::binary>> = k
      if c >= ?1 and c <= ?9 do
        group_index = c - ?0
        if group_index > struct.cap_count do
          build_replace_tail(struct, matches, rest, [acc, "$", k])
        else
          capture = Enum.at(matches, group_index)
          acc2 = if capture == nil, do: [acc, tail], else: [acc, capture, tail]
          build_replace_tail(struct, matches, rest, acc2)
        end
      else
        build_replace_tail(struct, matches, rest, [acc, "$", k])
      end
    end
  end
  def map(struct, s, f) do
    total = unit_count(s)
    {buf, offset} = map_loop(struct, s, f, 0, total, [])
    buf = if not struct.global and offset > 0 and offset < total, do: [buf, unit_slice(s, offset, total - offset)], else: buf
    IO.iodata_to_binary(buf)
  end
  defp map_loop(struct, s, f, offset, total, buf) do
    cond do
      offset >= total -> {buf, offset}
      not match_sub(struct, s, offset, -1) -> {[buf, unit_slice(s, offset, total - offset)], total}
      true ->
        %{pos: mpos, len: mlen} = matched_pos(struct)
        buf = [buf, unit_slice(s, offset, mpos - offset), f.(struct)]
        {buf, new_offset} =
          if mlen == 0 do
            {[buf, unit_slice(s, mpos, 1)], mpos + 1}
          else
            {buf, mpos + mlen}
          end
        if struct.global, do: map_loop(struct, s, f, new_offset, total, buf), else: {buf, new_offset}
    end
  end
  def escape(s), do: Regex.escape(s)
  defp unit_count(s), do: unit_count(s, 0)
  defp unit_count(<<_::utf8, rest::binary>>, n), do: unit_count(rest, n + 1)
  defp unit_count(<<_, rest::binary>>, n), do: unit_count(rest, n + 1)
  defp unit_count(<<>>, n), do: n
  defp unit_slice(s, pos, len) do
    rest = unit_drop(s, max(pos, 0))
    binary_part(rest, 0, byte_size(rest) - byte_size(unit_drop(rest, max(len, 0))))
  end
  defp unit_drop(s, 0), do: s
  defp unit_drop(<<_::utf8, rest::binary>>, n), do: unit_drop(rest, n - 1)
  defp unit_drop(<<_, rest::binary>>, n), do: unit_drop(rest, n - 1)
  defp unit_drop(<<>>, _n), do: <<>>
  defp put_state(ref, state) do
    {order, states} =
      case Process.get(:reflaxe_ereg_states) do
        {existing_order, existing_states} -> {existing_order, existing_states}
        _ -> {[], %{}}
      end
    order = [ref | List.delete(order, ref)]
    states = Map.put(states, ref, state)
    {order, states} =
      if length(order) > @max_state_entries do
        {keep, drop} = Enum.split(order, @max_state_entries)
        {keep, Map.drop(states, drop)}
      else
        {order, states}
      end
    Process.put(:reflaxe_ereg_states, {order, states})
  end
  defp get_state(ref) do
    case Process.get(:reflaxe_ereg_states) do
      {_order, states} -> Map.get(states, ref)
      _ -> nil
    end
  end
  defp delete_state(ref) do
    case Process.get(:reflaxe_ereg_states) do
      {order, states} ->
        if Map.has_key?(states, ref) do
          next_order = List.delete(order, ref)
          next_states = Map.delete(states, ref)
          if map_size(next_states) == 0 do
            Process.delete(:reflaxe_ereg_states)
          else
            Process.put(:reflaxe_ereg_states, {next_order, next_states})
          end
        else
          :ok
        end
      _ -> :ok
    end
  end
  defp haxe_throw(value), do: raise(Reflaxe.Elixir.HaxeThrow, [value: value])
end
