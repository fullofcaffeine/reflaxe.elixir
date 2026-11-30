# Nested Enum Binder Shadowing (`haxe.elixir.codex-e1do`)

Regression test ensuring nested `case` matches on the same enum constructor
never pick an Elixir pattern binder name that is already bound by an enclosing
`ClauseContext`.

## Why this failed

In a tuple switch such as:

```haxe
switch [current, previous, digestResult] {
    case [Ok(same), Ok(before), Ok(_)] if (same == before): ...
    case [Ok(_), Ok(_), Ok(digest)]: ...
    case [Err(error), _, _] | [_, Err(error), _] | [_, _, Err(error)]: ...
}
```

Haxe lowers nested switches on `Outcome.Ok(value)` where `same` and `before`
are extracted inside the innermost arm. The outer clause synthesized
`{:ok, value}`, and because `SwitchBuilder.collectLocalNamesInScope` only
walked Haxe `TVar` declarations on the build stack, the middle clause also
chose `{:ok, value}` — shadowing the outer payload so `same` and `before` both
bound to the inner `value` and `same == before` became unconditionally true.

## Verification

- Snapshot: `make -C test test-regression__nested_enum_binder_shadowing`
- Runtime parity against `haxe --interp`:
  `scripts/test-runtime-smoke.sh --fixture test/snapshot/regression/nested_enum_binder_shadowing`
