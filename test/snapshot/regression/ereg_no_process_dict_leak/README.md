# EReg No Process Dictionary Leak Regression

Verifies that `EReg` stores match state directly on the `%EReg{}` struct via
persistent receiver-effect lowering (`ReceiverReturnConventions`) rather than
calling `Process.put/2` on `{:reflaxe_ereg, struct.ref}`.

## Protected Contract
- `EReg.match/2` and `EReg.match_sub/4` return `{updated_struct, matched?}`.
- `EReg.matched/2`, `matched_left/1`, `matched_right/1`, `matched_pos/1`,
  `replace/3`, and `map/3` read `struct.match_state` with zero Process
  Dictionary writes.
- Local variables, ephemeral regex literals (`~/.../.match(s)`), `while` loops
  with short-circuit `&&`, and `static final` `EReg` fields all compile cleanly
  under `--warnings-as-errors` and leave zero `{:reflaxe_ereg, _}` entries in
  `Process.get()` across 500 iterations in one BEAM process.
