# Regression: Static Variable Compound Assignments and Increment/Decrement

Verifies that compound assignments (`+=`, `-=`, `*=`, `|=`, `&=`, `^=`, `<<=`, `>>=`)
and prefix/postfix `++`/`--` on mutable static variables route through their generated
process-local setter (`Module.field/1`) rather than rebinding an unused local variable
or dropping the writeback.

Covers:
- Void helpers called from guarded/plain/split branches (`callVoid` shapes)
- Arithmetic, string, and bitwise compound assignments in statement and value positions
- Left-to-right evaluation order when the RHS mutates the same static variable
- Prefix and postfix `++`/`--` on `Int` and `Float` static variables (statement, value, multi-operand)
- Static updates inside `for`, `while`, `switch`, and closures
- Cross-class mutable static variable updates (`Counter.total`)

Reference output in `interpreter.txt` is produced by `haxe --interp` and verified on
the BEAM by `runtime.exs`.
