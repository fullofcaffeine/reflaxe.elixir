# Case Clause Outer Local Must Not Be Pinned (`haxe.elixir.codex-d2g`)

In Haxe, a pattern variable in a `switch` clause always binds a fresh local
variable that shadows any outer local or parameter with the same name. It never
compares equality with the outer variable via Elixir's pin operator (`^name`).

Previously, `CaseClausePinExistingBindingsTransforms` rewrote top-level `case`
and `with` patterns by wrapping any `PVar(name)` already declared in the
enclosing function body into `PPin(PVar(name))` (`^name`). That caused:

- `CaseClauseError` when a statement `switch` bound `case SOk(value):` while an
  outer local or parameter named `value` was in scope with a different value;
- silent mismatch into fallback clauses for nested patterns such as
  `case P(SOk(value), SErr(e)):`;
- broken matches on `case Some(_v): v = _v` whenever the pattern binder resolved
  to the outer variable's name.

Removing `CaseClausePinExistingBindingsTransforms` preserves standard Haxe
pattern-binding semantics. All `expected.stdout` outputs in this fixture are
compared against `haxe --interp` on the BEAM via `scripts/test-runtime-smoke.sh`.
