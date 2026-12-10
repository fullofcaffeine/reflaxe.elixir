defmodule Main do
  def main() do
    test_simple_interpolation()
    test_complex_conditional()
    test_nested_function_calls()
    test_multiple_interpolations()
    test_nil_handling()
    test_in_raise()
  end
  defp test_simple_interpolation() do
    error_code = 404
    try do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Error code: " <> Reflaxe.Elixir.HaxeFloat.to_string(error_code)]
    rescue
      haxe_exception ->
        Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)
        (case {(case haxe_exception do
          %Reflaxe.Elixir.HaxeThrow{value: haxe_unwrapped_value} -> haxe_unwrapped_value
          _ -> haxe_exception
        end), haxe_exception} do
          {e, _} when is_binary(e) -> nil
          _ ->
            reraise(haxe_exception, __STACKTRACE__)
        end)
    end
  end
  defp test_complex_conditional() do
    changeset = %{errors: ["name is required", "email is invalid"]}
    try do
      errors = get_errors_map(changeset)
      raise Reflaxe.Elixir.HaxeThrow, [value: "Changeset has errors: " <> (if (not Kernel.is_nil(errors)), do: errors.to_string.(), else: "null")]
    rescue
      haxe_exception ->
        Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)
        (case {(case haxe_exception do
          %Reflaxe.Elixir.HaxeThrow{value: haxe_unwrapped_value} -> haxe_unwrapped_value
          _ -> haxe_exception
        end), haxe_exception} do
          {e, _} when is_binary(e) -> nil
          _ ->
            reraise(haxe_exception, __STACKTRACE__)
        end)
    end
  end
  defp test_nested_function_calls() do
    data = %{id: 123, name: "Test"}
    try do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Failed to process: " <> format_data(process_data(data))]
    rescue
      haxe_exception ->
        Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)
        (case {(case haxe_exception do
          %Reflaxe.Elixir.HaxeThrow{value: haxe_unwrapped_value} -> haxe_unwrapped_value
          _ -> haxe_exception
        end), haxe_exception} do
          {e, _} when is_binary(e) -> nil
          _ ->
            reraise(haxe_exception, __STACKTRACE__)
        end)
    end
  end
  defp test_multiple_interpolations() do
    user = "Alice"
    action = "delete"
    resource = "post"
    try do
      raise Reflaxe.Elixir.HaxeThrow, [value: "User " <> user <> " cannot " <> action <> " resource " <> resource]
    rescue
      haxe_exception ->
        Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)
        (case {(case haxe_exception do
          %Reflaxe.Elixir.HaxeThrow{value: haxe_unwrapped_value} -> haxe_unwrapped_value
          _ -> haxe_exception
        end), haxe_exception} do
          {e, _} when is_binary(e) -> nil
          _ ->
            reraise(haxe_exception, __STACKTRACE__)
        end)
    end
  end
  defp test_nil_handling() do
    maybe_value = nil
    try do
      raise Reflaxe.Elixir.HaxeThrow, [value: "Value is: " <> Reflaxe.Elixir.HaxeFloat.to_string(maybe_value || "nil")]
    rescue
      haxe_exception ->
        Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)
        (case {(case haxe_exception do
          %Reflaxe.Elixir.HaxeThrow{value: haxe_unwrapped_value} -> haxe_unwrapped_value
          _ -> haxe_exception
        end), haxe_exception} do
          {e, _} when is_binary(e) -> nil
          _ ->
            reraise(haxe_exception, __STACKTRACE__)
        end)
    end
  end
  defp test_in_raise() do
    module = "UserController"
    func = "show"
    try do
      raise Reflaxe.Elixir.HaxeThrow, [value: CustomError.new("Error in " <> module <> "." <> func)]
    rescue
      haxe_exception ->
        Process.put(:__reflaxe_last_stacktrace__, __STACKTRACE__)
        (case {(case haxe_exception do
          %Reflaxe.Elixir.HaxeThrow{value: haxe_unwrapped_value} -> haxe_unwrapped_value
          _ -> haxe_exception
        end), haxe_exception} do
          {e, _} when is_struct(e, CustomError) or is_map(e) and is_map_key(e, :__reflaxe_class__) and :erlang.map_get(:__reflaxe_class__, e) == CustomError -> nil
          _ ->
            reraise(haxe_exception, __STACKTRACE__)
        end)
    end
  end
  defp get_errors_map(changeset) do
    (case changeset do
      dyn_obj ->
        (case Map.fetch(dyn_obj, "errors") do
          {:ok, dyn_value} -> dyn_value
          _ ->
            Map.get(dyn_obj, :errors)
        end)
    end)
  end
  defp process_data(data) do
    %{processed: true, original: data}
  end
  defp format_data(data) do
    Reflaxe.Elixir.HaxeFloat.to_string(data)
  end
end
