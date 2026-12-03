# Runtime smoke check for regression/static_var_compound_update.
# Runs compiled Elixir Main.lines/0 on the BEAM and asserts exact parity with
# Haxe Eval (interpreter.txt), plus no dead local rebinding of static getters.

Code.ensure_loaded!(Main)
Code.ensure_loaded!(Counter)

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
counter_ex = File.read!(Path.join(File.cwd!(), "counter.ex"))

if String.contains?(main_ex, "sink = Main.sink()") or String.contains?(counter_ex, "total = Counter.total()") do
  raise "Unexpected dead local rebinding of static getter in generated Elixir"
end

IO.puts("PASS static_var_compound_update (#{length(actual)} parity lines)")
