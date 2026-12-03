defmodule Main do
  defp run(label, f) do
    v = "#{label}: #{f.()}"
    IO.puts(v)
  end
  def pe1(xs) do
    n = 0
    (case Enum.reduce_while(xs, {:__reflaxe_continue__, n}, fn x, {:__reflaxe_continue__, n_acc} ->
      n_acc = n_acc + 1
      if (x > 5), do: {:halt, {:__reflaxe_return__, "no:" <> Reflaxe.Elixir.HaxeFloat.to_string(n_acc)}}, else: {:cont, {:__reflaxe_continue__, n_acc}}
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, reflaxe_continue_n} ->
        n = reflaxe_continue_n
        "n#{Reflaxe.Elixir.HaxeFloat.to_string(n)}"
    end)
  end
  def pe2(xs) do
    n = 0
    (case Enum.reduce_while(xs, {:__reflaxe_continue__, n}, fn x, {:__reflaxe_continue__, n_acc} ->
      ok = x < 5
      n_acc = n_acc + 1
      if (not ok), do: {:halt, {:__reflaxe_return__, "no:" <> Reflaxe.Elixir.HaxeFloat.to_string(n_acc)}}, else: {:cont, {:__reflaxe_continue__, n_acc}}
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, reflaxe_continue_n} ->
        n = reflaxe_continue_n
        "n#{Reflaxe.Elixir.HaxeFloat.to_string(n)}"
    end)
  end
  def lp12(names) do
    seen = false
    n = 0
    (case Enum.reduce_while(names, {:__reflaxe_continue__, {seen, n}}, fn name, {:__reflaxe_continue__, {seen_acc, n_acc}} ->
      {ok, seen_acc} = if (name == "order") do
        seen_acc = true
        {StringTools.haxe_length(name) > 0, seen_acc}
      else
        {StringTools.haxe_length(name) > 0, seen_acc}
      end
      n_acc = n_acc + 1
      if (not ok), do: {:halt, {:__reflaxe_return__, "no:" <> Reflaxe.Elixir.HaxeFloat.to_string(n_acc)}}, else: {:cont, {:__reflaxe_continue__, {seen_acc, n_acc}}}
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, {reflaxe_continue_seen, reflaxe_continue_n}} ->
        {seen, n} = {reflaxe_continue_seen, reflaxe_continue_n}
        tail = if (seen), do: "seen", else: "unseen"
        "#{tail}#{Reflaxe.Elixir.HaxeFloat.to_string(n)}"
    end)
  end
  def lc6(rs) do
    log = ""
    (case Enum.reduce_while(rs, {:__reflaxe_continue__, log}, fn r, {:__reflaxe_continue__, log_acc} ->
      value = 100
      reflaxe_outer_value_1 = value
      {ok, value} = (case r do
        {:ok, value} -> {value > 0, reflaxe_outer_value_1}
        {:error, _} ->
          value = value + 1
          {false, value}
      end)
      log_acc = log_acc <> Reflaxe.Elixir.HaxeFloat.to_string(value) <> ","
      if (not ok and StringTools.haxe_length(log_acc) > 16), do: {:halt, {:__reflaxe_return__, "stop:" <> log_acc}}, else: {:cont, {:__reflaxe_continue__, log_acc}}
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, reflaxe_continue_log} ->
        log = reflaxe_continue_log
        log
    end)
  end
  def while_pre_return(xs) do
    n = 0
    (case Enum.reduce_while(xs, {:__reflaxe_continue__, n}, fn x, {:__reflaxe_continue__, n_acc} ->
      n_acc = n_acc + 1
      if (x > 5), do: {:halt, {:__reflaxe_return__, "stop:" <> Reflaxe.Elixir.HaxeFloat.to_string(n_acc)}}, else: {:cont, {:__reflaxe_continue__, n_acc}}
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, reflaxe_continue_n} ->
        n = reflaxe_continue_n
        "n#{Reflaxe.Elixir.HaxeFloat.to_string(n)}"
    end)
  end
  def true_while_pre_return(start, limit) do
    v = start
    n = 0
    (case Enum.reduce_while(Stream.iterate(0, fn n -> n + 1 end), {:__reflaxe_continue__, {v, n}}, fn _, {:__reflaxe_continue__, {acc_v, acc_n}} ->
      try do
        if (acc_v < limit) do
          acc_n = acc_n + 1
          acc_v = acc_v * 2 + 1
          if (acc_v > 10), do: {:halt, {:__reflaxe_return__, "stop:" <> Reflaxe.Elixir.HaxeFloat.to_string(acc_n) <> "/" <> Reflaxe.Elixir.HaxeFloat.to_string(acc_v)}}, else: {:cont, {:__reflaxe_continue__, {acc_v, acc_n}}}
        else
          {:halt, {:__reflaxe_continue__, {acc_v, acc_n}}}
        end
      catch
        :throw, {:break, break_state} ->
          {:halt, {:__reflaxe_continue__, break_state}}
        :throw, {:continue, continue_state} ->
          {:cont, {:__reflaxe_continue__, continue_state}}
        :throw, :break ->
          {:halt, {:__reflaxe_continue__, {acc_v, acc_n}}}
        :throw, :continue ->
          {:cont, {:__reflaxe_continue__, {acc_v, acc_n}}}
      end
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, {reflaxe_continue_v, reflaxe_continue_n}} ->
        {v, n} = {reflaxe_continue_v, reflaxe_continue_n}
        "done:#{Reflaxe.Elixir.HaxeFloat.to_string(n)}/#{Reflaxe.Elixir.HaxeFloat.to_string(v)}"
    end)
  end
  def range_pre_return(limit) do
    total = 0
    _g = 0
    g_value = limit
    (case Enum.reduce_while(0..(g_value - 1)//1, {:__reflaxe_continue__, total}, fn i, {:__reflaxe_continue__, total_acc} ->
      total_acc = total_acc + i + 1
      if (total_acc > 5), do: {:halt, {:__reflaxe_return__, "stop:" <> Reflaxe.Elixir.HaxeFloat.to_string(total_acc)}}, else: {:cont, {:__reflaxe_continue__, total_acc}}
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, reflaxe_continue_total} ->
        total = reflaxe_continue_total
        "t#{Reflaxe.Elixir.HaxeFloat.to_string(total)}"
    end)
  end
  def multi_update_pre_return(xs) do
    total = 0
    (case Enum.reduce_while(xs, {:__reflaxe_continue__, total}, fn x, {:__reflaxe_continue__, total_acc} ->
      total_acc = total_acc + x
      total_acc = total_acc * 2
      if (total_acc > 10), do: {:halt, {:__reflaxe_return__, "stop:" <> Reflaxe.Elixir.HaxeFloat.to_string(total_acc)}}, else: {:cont, {:__reflaxe_continue__, total_acc}}
    end) do
      {:__reflaxe_return__, reflaxe_return_value} -> reflaxe_return_value
      {:__reflaxe_continue__, reflaxe_continue_total} ->
        total = reflaxe_continue_total
        "t#{Reflaxe.Elixir.HaxeFloat.to_string(total)}"
    end)
  end
  def main() do
    run("pe1a", fn -> pe1([1, 2, 3]) end)
    run("pe1b", fn -> pe1([1, 7, 3]) end)
    run("pe2a", fn -> pe2([1, 2, 3]) end)
    run("pe2b", fn -> pe2([1, 5, 3]) end)
    run("lp12a", fn -> lp12(["a", "order", "b"]) end)
    run("lp12b", fn -> lp12(["a", "x", "b"]) end)
    run("lp12c", fn -> lp12(["order", "", "b"]) end)
    run("lc6a", fn -> lc6([{:ok, 3}, {:error, "bad"}, {:ok, 9}]) end)
    run("lc6b", fn -> lc6([{:error, "a"}, {:error, "b"}, {:error, "c"}, {:error, "d"}, {:error, "e"}, {:ok, 1}]) end)
    run("whileA", fn -> while_pre_return([1, 2, 3]) end)
    run("whileB", fn -> while_pre_return([1, 8, 3]) end)
    run("trueWhileA", fn -> true_while_pre_return(1, 6) end)
    run("trueWhileB", fn -> true_while_pre_return(1, 20) end)
    run("rangeA", fn -> range_pre_return(2) end)
    run("rangeB", fn -> range_pre_return(5) end)
    run("multiA", fn -> multi_update_pre_return([1, 1]) end)
    run("multiB", fn -> multi_update_pre_return([2, 3, 4]) end)
  end
end
