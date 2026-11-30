defmodule Main do
  def main() do
    v = "compare_diff=#{compare_three({:ok, "new"}, {:ok, "old"}, {:ok, "digest-a"})}"
    IO.puts(v)
    v = "compare_same=#{compare_three({:ok, "same"}, {:ok, "same"}, {:ok, "digest-b"})}"
    IO.puts(v)
    v = "compare_err_first=#{compare_three({:err, "e-first"}, {:ok, "old"}, {:ok, "digest-c"})}"
    IO.puts(v)
    v = "compare_err_second=#{compare_three({:ok, "new"}, {:err, "e-second"}, {:ok, "digest-d"})}"
    IO.puts(v)
    v = "compare_err_third=#{compare_three({:ok, "new"}, {:ok, "old"}, {:err, "e-third"})}"
    IO.puts(v)
    v = "inner_named_value=#{inner_named_value({:ok, "outer-payload"}, {:ok, "inner-payload"})}"
    IO.puts(v)
    v = "inner_named_value_err=#{inner_named_value({:ok, "outer-payload"}, {:err, "boom"})}"
    IO.puts(v)
    v = "pair_ok=#{pair_ok({:ok, "first-ok"}, {:ok, "second-ok"})}"
    IO.puts(v)
    v = "pair_ok_err=#{pair_ok({:ok, "first-ok"}, {:err, "nope"})}"
    IO.puts(v)
    v = "three_payloads=#{combine_three({:ok, "alpha"}, {:ok, "beta"}, {:ok, "gamma"})}"
    IO.puts(v)
    v = "three_payloads_err=#{combine_three({:ok, "alpha"}, {:err, "nope"}, {:ok, "gamma"})}"
    IO.puts(v)
    v = "nested_boxes=#{combine_boxes({:wrap, "left"}, {:wrap, "right"})}"
    IO.puts(v)
    v = "nested_boxes_empty=#{combine_boxes({:wrap, "left"}, {:empty})}"
    IO.puts(v)
    v = "boxes_guard_eq=#{compare_boxes_guard({:wrap, "same"}, {:wrap, "same"})}"
    IO.puts(v)
    v = "boxes_guard_diff=#{compare_boxes_guard({:wrap, "outer-val"}, {:wrap, "inner-val"})}"
    IO.puts(v)
    v = "boxes_guard_none=#{compare_boxes_guard({:wrap, "outer-val"}, {:empty})}"
    IO.puts(v)
    v = "nested_cf_boxes=#{nested_control_flow_boxes({:hold, "first"}, {:hold, "second"})}"
    IO.puts(v)
    v = "nested_cf_boxes_fallback=#{nested_control_flow_boxes({:hold, "first"}, {:empty_slot})}"
    IO.puts(v)
    v = "closure_outer_payload=#{closure_shadows_outer_payload({:ok, "outer-c"}, {:ok, "second-c"})}"
    IO.puts(v)
    v = "closure_cf_payload=#{closure_shadows_control_flow({:ok, "outer-cf"}, {:ok, "second-cf"})}"
    IO.puts(v)
    v = "unused_inner_outer_value=#{unused_inner_with_outer_value({:hold, "ignored"}, "outer-param")}"
    IO.puts(v)
    v = "unused_inner_outer_empty=#{unused_inner_with_outer_value({:empty_slot}, "outer-param")}"
    IO.puts(v)
  end
  def compare_three(current, previous, digest_result) do
    (case current do
      {:ok, value} ->
        (case previous do
          {:ok, payload_value} ->
            (case digest_result do
              {:ok, digest} ->
                same = value
                before = payload_value
                if (same == before) do
                  "unchanged:#{same}"
                else
                  "advance:#{digest}"
                end
              {:err, error} -> "err:#{error}"
            end)
          {:err, error} -> "err:#{error}"
        end)
      {:err, error} -> "err:#{error}"
    end)
  end
  def inner_named_value(first, second) do
    (case first do
      {:ok, payload_value} ->
        (case second do
          {:ok, value} ->
            outer = payload_value
            "#{outer}/#{value}"
          {:err, error} -> "err:#{error}"
        end)
      {:err, error} -> "err:#{error}"
    end)
  end
  def pair_ok(first, second) do
    (case first do
      {:ok, value} ->
        (case second do
          {:ok, y} ->
            x = value
            "#{x}:#{y}"
          {:err, error} -> "err:#{error}"
        end)
      {:err, error} -> "err:#{error}"
    end)
  end
  def combine_three(first, second, third) do
    (case first do
      {:ok, left} ->
        (case second do
          {:ok, middle} ->
            (case third do
              {:ok, right} -> "#{left}:#{middle}:#{right}"
              _ -> "other"
            end)
          _ -> "other"
        end)
      _ -> "other"
    end)
  end
  def combine_boxes(left, right) do
    (case left do
      {:wrap, value} ->
        g = value
        (case right do
          {:wrap, second} ->
            first = value
            "#{first}+#{second}"
          {:empty} ->
            first = g
            "#{first}+empty"
        end)
      {:empty} -> "empty"
    end)
  end
  def compare_boxes_guard(left, right) do
    (case left do
      {:wrap, payload_value} ->
        (case right do
          {:wrap, inner} ->
            if (payload_value == inner) do
              "eq:#{payload_value}"
            else
              value = inner
              same = payload_value
              "#{same}/#{value}"
            end
          _ -> "none"
        end)
      _ -> "none"
    end)
  end
  def nested_control_flow_boxes(left, right) do
    (case left do
      {:hold, outer} ->
        (case right do
          {:hold, value} -> "#{outer}|#{value}"
          _ -> "#{outer}|other"
        end)
      _ -> "none"
    end)
  end
  def closure_shadows_outer_payload(first, second) do
    (case first do
      {:ok, payload_value} ->
        (case second do
          {:ok, second_val} ->
            outer = payload_value
            combine = fn value -> outer <> ":" <> value <> ":" <> second_val end
            combine.("closure")
          {:err, error} -> "err:#{error}"
        end)
      {:err, error} -> "err:#{error}"
    end)
  end
  def closure_shadows_control_flow(first, second) do
    (case first do
      {:ok, outer} ->
        (case second do
          {:ok, second_val} ->
            combine = fn value -> outer <> ":" <> value <> ":" <> second_val end
            combine.("closure")
          _ -> "other"
        end)
      _ -> "other"
    end)
  end
  def unused_inner_with_outer_value(box, value) do
    (case box do
      {:hold, _} -> "hold:#{value}"
      _ -> "other:#{value}"
    end)
  end
end
