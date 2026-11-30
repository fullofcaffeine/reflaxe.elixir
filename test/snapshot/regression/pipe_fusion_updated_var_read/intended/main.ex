defmodule Main do
  defp same_field_updates(rec) do
    rec = Map.put(rec, :count, rec.count + 10)
    rec = Map.put(rec, :count, rec.count + 5)
    rec.count
  end
  defp cross_field_read(rec) do
    rec = Map.put(rec, :count, 10)
    rec = Map.put(rec, :doubled, rec.count * 2)
    rec.doubled
  end
  defp mixed_safe_and_dependent(rec) do
    rec = rec |> Map.put(:count, 1) |> Map.put(:tag, "ok")
    rec = Map.put(rec, :doubled, rec.count + 2)
    rec = Map.put(rec, :summary, "#{rec.tag}:#{Reflaxe.Elixir.HaxeFloat.to_string(rec.doubled)}")
    "#{Reflaxe.Elixir.HaxeFloat.to_string(rec.count)}:#{Reflaxe.Elixir.HaxeFloat.to_string(rec.doubled)}:#{rec.tag}:#{rec.summary}"
  end
  defp trailing_safe_chain_after_dependent(rec) do
    rec = Map.put(rec, :count, 10)
    rec = rec |> Map.put(:doubled, rec.count + 1) |> Map.put(:tag, "done")
    "#{Reflaxe.Elixir.HaxeFloat.to_string(rec.count)}:#{Reflaxe.Elixir.HaxeFloat.to_string(rec.doubled)}:#{rec.tag}"
  end
  defp invoke_int(fn_param) do
    fn_param.()
  end
  defp contiguous_closure_arg_reading_updated_var(rec) do
    rec = Map.put(rec, :count, 6)
    rec = Map.put(rec, :doubled, invoke_int(fn -> rec.count + 10 end))
    rec.doubled
  end
  defp raw_range_reading_updated_var(rec) do
    rec = Map.put(rec, :count, 3)
    rec = Map.put(rec, :tag, Enum.join(0..rec.count, ","))
    rec.tag
  end
  defp raw_comment_apostrophe_reading_updated_var(rec) do
    rec = Map.put(rec, :count, 10)
    rec = Map.put(rec, :count, (# don't touch
    rec.count + 5))
    rec.count
  end
  defp escaped_brace_interpolation_reading_updated_var(rec) do
    rec = Map.put(rec, :tag, "ok")
    rec = Map.put(rec, :summary, "#{StringTools.replace("a" <> "}" <> "b", "}", rec.tag)}")
    rec.summary
  end
  defp assert_eq(label, actual, expected) do
    if (actual != expected) do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Mismatch for " <> label <> ": expected=" <> expected <> " actual=" <> actual]
    end
  end
  def main() do
    r1 = %{count: 2, doubled: 0, tag: "", summary: ""}
    assert_eq("sameFieldUpdates", Reflaxe.Elixir.HaxeFloat.to_string(same_field_updates(r1)), "17")
    r2 = %{count: 1, doubled: 0, tag: "", summary: ""}
    assert_eq("crossFieldRead", Reflaxe.Elixir.HaxeFloat.to_string(cross_field_read(r2)), "20")
    r3 = %{count: 0, doubled: 0, tag: "init", summary: ""}
    assert_eq("mixedSafeAndDependent", mixed_safe_and_dependent(r3), "1:3:ok:ok:3")
    r4 = %{count: 0, doubled: 0, tag: "before", summary: ""}
    assert_eq("trailingSafeChainAfterDependent", trailing_safe_chain_after_dependent(r4), "10:11:done")
    r5 = %{count: 0, doubled: 0, tag: "", summary: ""}
    assert_eq("contiguousClosureArgReadingUpdatedVar", Reflaxe.Elixir.HaxeFloat.to_string(contiguous_closure_arg_reading_updated_var(r5)), "16")
    r6 = %{count: 0, doubled: 0, tag: "", summary: ""}
    assert_eq("rawRangeReadingUpdatedVar", raw_range_reading_updated_var(r6), "0,1,2,3")
    r7 = %{count: 0, doubled: 0, tag: "", summary: ""}
    assert_eq("rawCommentApostropheReadingUpdatedVar", Reflaxe.Elixir.HaxeFloat.to_string(raw_comment_apostrophe_reading_updated_var(r7)), "15")
    r8 = %{count: 0, doubled: 0, tag: "before", summary: ""}
    assert_eq("escapedBraceInterpolationReadingUpdatedVar", escaped_brace_interpolation_reading_updated_var(r8), "aokb")
  end
end
