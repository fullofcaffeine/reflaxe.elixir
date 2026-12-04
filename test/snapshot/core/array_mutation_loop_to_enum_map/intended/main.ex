defmodule Main do
  def double_in_place(values) do
    values = Enum.map(values, fn item -> item * 2 end)
    values
  end
  def add_index_in_place(values) do
    values = Enum.with_index(values) |> Enum.map(fn {item, index} -> item + index end)
    values
  end
  def keep_stateful_when_counter_observed(values) do
    i = 0
    {_values, i} = Enum.reduce_while(Stream.iterate(0, fn n -> n + 1 end), {values, i}, fn _, {acc_values, acc_i} ->
      try do
        if (acc_i < length(acc_values)) do
          array_assign_idx_node_2 = acc_i
          array_assign_val_node_2 = Enum.at(acc_values, acc_i) * 2
          _reflaxe_receiver_value_0 = array_assign_val_node_2
          acc_values = cond do
            array_assign_idx_node_2 < 0 -> acc_values
            array_assign_idx_node_2 < length(acc_values) -> List.replace_at(acc_values, array_assign_idx_node_2, array_assign_val_node_2)
            true -> acc_values ++ List.duplicate(nil, (array_assign_idx_node_2 - length(acc_values))) ++ [array_assign_val_node_2]
          end
          acc_i = acc_i + 1
          {:cont, {acc_values, acc_i}}
        else
          {:halt, {acc_values, acc_i}}
        end
      catch
        :throw, {:break, break_state} ->
          {:halt, break_state}
        :throw, {:continue, continue_state} ->
          {:cont, continue_state}
        :throw, :break ->
          {:halt, {acc_values, acc_i}}
        :throw, :continue ->
          {:cont, {acc_values, acc_i}}
      end
    end)
    i
  end
  def main() do
    double_in_place([1, 2, 3])
    add_index_in_place([1, 2, 3])
    keep_stateful_when_counter_observed([1, 2, 3])
  end
end
