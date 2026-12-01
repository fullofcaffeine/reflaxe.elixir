# Runtime smoke check for regression/inline_abstract_same_named_input.
# Runs compiled Elixir Main.lines/0 on the BEAM and asserts exact parity with
# Haxe Eval (interpreter.txt), plus no `key = nil` or `_this1` temp leaks in main.ex.

Code.ensure_loaded!(Main)

expected =
  Path.join(__DIR__, "interpreter.txt")
  |> File.read!()
  |> String.split("\n", trim: true)

actual = Main.lines()

if actual != expected do
  raise """
  BEAM output diverged from Haxe Eval interpreter.txt:
  expected: #{inspect(expected)}
  actual:   #{inspect(actual)}
  """
end

main_ex = File.read!(Path.join(File.cwd!(), "main.ex"))

if String.contains?(main_ex, "key = nil") do
  raise "Unexpected `key = nil` clobber in generated main.ex:\n#{main_ex}"
end

if String.contains?(main_ex, "_this1") or String.contains?(main_ex, "this1 =") do
  raise "Unexpected leaked `this1` temporary in generated main.ex:\n#{main_ex}"
end

IO.puts("PASS inline_abstract_same_named_input (#{length(actual)} parity lines)")
