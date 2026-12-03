# Loop Pre-Early-Return Statement Preservation Regression

Regression fixture for `haxe.elixir.codex-34j7` and the `lc6` loop-local + switch + early-return shape from `haxe.elixir.codex-cgvm`.

Verifies that `ReduceWhileAccumulatorTransform` preserves accumulator updates executed before an early-return check (or read by that check / updated sequentially) inside `for` (array and range) and `while` loops lowered to `Enum.reduce_while/3`.
