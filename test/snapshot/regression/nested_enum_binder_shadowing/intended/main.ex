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
    v = "nested_boxes_if=#{combine_boxes_if({:wrap, "first"}, {:wrap, "second"})}"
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
  def combine_boxes_if(left, right) do
    if ((case left do
      {:wrap, _} -> true
      _ -> false
    end)) do
      outer_text = (case left do
        {:wrap, value} -> value
        {:empty} -> ""
      end)
      if ((case right do
        {:wrap, _} -> true
        _ -> false
      end)) do
        switch_result_1 = (case right do
          {:wrap, value} -> "#{outer_text}|#{value}"
          {:empty} -> outer_text
        end)
        switch_result_1
      else
        "none"
      end
    else
      "none"
    end
  end
end
