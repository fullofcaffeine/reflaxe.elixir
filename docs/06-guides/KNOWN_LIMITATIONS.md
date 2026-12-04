# Known Limitations

This page documents the remaining sharp edges and experimental surfaces that may surprise early adopters.
Reflaxe.Elixir is currently on the pre-1.0 (`v0.x`) release line. Some features remain
opt-in/experimental. See [Versioning & Stability](VERSIONING_AND_STABILITY.md) for the canonical
current version, release line, and compatibility policy.

If you hit something not covered here, please open an issue and include your **Haxe/Elixir/OTP/Phoenix versions** and a small repro.

## Stability expectations

- **API surface (`std/phoenix` + `std/ecto`)**: documented surfaces use the stable compatibility
  tier. While the project is pre-1.0, incompatible changes require an explicitly documented minor
  release; publishing 1.0 as stable has not yet been approved.
- **Compiler output**: intended to be idiomatic and readable, but edge‑case semantics may change as the transformer passes mature.
- **Examples**: treated as “living docs”; they may evolve as patterns improve.

## Recently fixed compiler bugs

The compiler bugs found during the 1.0 review are fixed:

- loops keep the right accumulated value when they use `break` or `continue` (`3qh.23`);
- a list comprehension inside another list comprehension keeps the inner results (`3qh.24`);
- a loop inside another loop keeps its own accumulated value instead of mixing it up with the outer
  loop's value (`3qh.25`); and
- a callback written directly inside a `Result` switch branch keeps its own parameter. It can still
  intentionally use the branch value, and nested callbacks can safely reuse a parameter name
  (`3qh.26`).

The Haxe-authored runtime suites under `test/runtime/loop_control_accumulators` and
`test/runtime/nested_dynamic_comprehensions` exercise the source-language operations directly. This
evidence closes those known bugs. The callback fix additionally has snapshot and runtime coverage in
`test/snapshot/regression/result_switch_lambda_binders`, and the OTP runtime test now writes Agent
callbacks directly inside the successful `Result` branch. This does not imply that every Haxe
program is supported. The stable surface is still being listed under `haxe.elixir.codex-0yn.5`. See
[Production Readiness](PRODUCTION_READINESS.md) for the full 1.0 checklist.

## The Haxe standard library is not complete yet

Version 1.0 will not ship until every public Haxe standard-library API that belongs on an Elixir
system target works and has a real behavior test. Many APIs already use either a Reflaxe.Elixir
implementation or Haxe's own portable implementation, but some still fail early or implement only a
subset. Current examples include `haxe.ds.ObjectMap`, `haxe.ds.ListSort`, parts of serialization and
templates, caller-buffer socket reads, parts of SSL and lifecycle handling, and `sys.db.*`.

Failing at compile time is safer than silently generating incorrect Elixir, but it is only the current
pre-1.0 behavior—not the finished compatibility promise. The
[Stdlib Support Matrix](../04-api-reference/STDLIB_SUPPORT_MATRIX.md) lists the known gaps, and
[Standard Libraries And Packages](../08-roadmap/stdlib-and-package-ecosystem.md) explains what
“complete” means and how the release policy enforces it.

## String positions count codepoints

Every Haxe `String` and `EReg` position and length counts Unicode codepoints, as on the Haxe
interpreter: `"\r\n".length` is 2, and a flag emoji has length 2. `s.length` compiles to
`StringTools.haxe_length(s)`, not to Elixir's `String.length/1`, which counts graphemes
(characters as a reader sees them). Use `elixir.ElixirString` when you need graphemes.

Things to know:

- **Lone surrogates.** A Haxe string on JavaScript or the interpreter can hold half of a UTF-16
  surrogate pair, such as `String.fromCharCode(0xD800)`. A BEAM string cannot. On this target that
  call raises `ArgumentError`, and the three bytes other systems write for such a code (`ED A0 80`,
  known as WTF-8) count as three positions when they arrive from outside.
- **Kept index.** After a process reads a string of 256 bytes or more by position, it keeps that
  string and a position index in its process dictionary until it reads another large string. The
  string stays in memory, and it appears in `:sys.get_status/1` output and in crash reports. Call
  `StringTools.releaseIndex()` in a long-lived process when it has finished with a large or
  sensitive string.
- **Two large strings.** A loop that reads two different strings of 256 bytes or more in turn is
  correct but slow.
- **Large slices and very large text.** Each read of a slice of a much larger binary (a
  `String.split/2` part, a decoded JSON field, a regex capture) compares it with a kept copy: fast
  for tens of KB, slow for hundreds. Copy a large slice with `:binary.copy/1` before a character
  loop. Above 1,048,576 codepoints a loop grows faster than linear.
- **EReg byte mode.** Patterns compile without the `u` flag, so `.` or a character class can match
  one byte of a multi-byte character. Global `replace`, `map` and `split` also differ from the Haxe
  interpreter for patterns that match the empty string.
- **Not yet on this rule:** `haxe.Template`.
- **`array.push` in a loop** is linear when the array is new and empty at the loop and the loop
  body only pushes to it. Other loop shapes still copy the array on each `push`; see
  [Imperative to functional lowering](../02-user-guide/IMPERATIVE_TO_FUNCTIONAL_LOWERING.md).

See [String positions count codepoints](../05-architecture/STRING_INDEX_UNITS.md).

## Shared Haxe references are not complete yet

The current persistent map/list lowering can update one lexical variable without
updating another variable that aliases the same ordinary Haxe object or
collection:

```haxe
var values = [1];
var alias = values;
values.push(2);
trace(alias.length); // Haxe requires 2
```

A lowering such as `values = values ++ [2]` leaves `alias` at `[1]`. The same
class of bug can affect ordinary class fields, anonymous objects, Haxe maps,
lists, stacks, and buffers. Existing direct-receiver tests or same-scope
receiver rebinding do not prove alias behavior.

The compiler rejects the exact example above in project-local source. It recognizes a fresh Array
literal, one direct local alias, `push`, and a later peer `length` read in one straight-line block.
The error points to `push`, before the compiler can emit known-wrong Elixir.
The direct `push` result can be unused, assigned, or stored in a new local variable.
The check also scans constructors and class initialization.

This safeguard is deliberately narrow. It stops when a nested block or function can change the
order of operations. It also stops at branches, loops, escapes, overwrites, another mutation,
or an unproved reference shape.

The check scans typed source below the compilation working directory. It excludes exact compiler
and framework classpaths through marker files. It does not reserve user directory names.
A vendored dependency below the working directory is inside this initial safety boundary.
Dependency source outside the working directory is not scanned.

The compiler also rejects project-local instance methods that write to a field of `this`
(`this.field = ...`, `this.field += ...`, `this.field++`, or unqualified `field = ...`) when the
updated `this` struct cannot reach the caller — for example in a `Void` method, a cursor method
that updates `this.index` and returns another value, a write inside a loop whose updated `this` is
not returned in that same iteration, or a write inside a closure. Constructors and fluent methods
that return `this` (or return a value containing `this`, such as `{ok: this}`) remain allowed.
When you hit this error, pass state explicitly and return the updated value.

It does not cover other Array observations, other collection mutators, nested object fields, maps,
lists, stacks, buffers, or aliases that move through functions. No diagnostic means only that the
narrow patterns did not match. It does not prove that another shared-alias pattern is safe.

Use explicit value flow when shared identity is not required:

```haxe
var values = [1];
values = values.concat([2]);
trace(values.length);
```

The compiler has accepted one typed selective managed-reference direction, not
two Portable/Elixir semantic modes. Ordinary reference-bearing Haxe values will
use managed shared storage where their audited contract requires it; explicitly
native Ecto/Phoenix/OTP/JSON and immutable collection values remain raw BEAM
terms.

None of that managed behavior is shipped yet. Use explicit BEAM state passing
or OTP processes for application state today, and do not rely on ordinary Haxe
aliases observing mutators until the relevant support gate is complete. See the
[beginner explanation and architecture contract](../05-architecture/MANAGED_REFERENCE_ABI.md) and
the [reference-semantics evidence audit](../05-architecture/HAXE_REFERENCE_SEMANTICS_AUDIT.md).

## Macro inputs outside the build graph

Mix freshness now fingerprints the effective discoverable build: recursive HXML and defines, all
direct classpaths such as `src_shared`, resources, resolved libraries and package configuration, the
Haxe toolchain/standard library, relevant environment, and output-affecting Mix options. Fingerprints
use file content rather than timestamps.

Haxe macros can still read arbitrary non-Haxe files that are not declared as HXML resources. Mix
cannot infer those reads, even when a file lives below a classpath or resolved library. Declare them
explicitly:

```elixir
haxe: [
  # ...
  extra_inputs: ["config/haxe/**/*.json"]
]
```

Files, directories, and globs are accepted. Keep clean full generation in release validation as a
defense-in-depth check, not as a substitute for declaring macro inputs.

## Generated file ownership

Compiler writes, optional formatting, stale deletion, interrupted-build recovery, and `mix clean`
now share the version 2 `_GeneratedFiles.json` ownership protocol. In-place output rejects an
existing unowned target before publication, and clean deletes only validated manifest-owned paths.
An isolated generated root is still useful because it makes review and source-of-truth boundaries
more obvious; it is no longer required to compensate for marker-based cleanup.

The intentional sharp edge is fail-closed behavior: hand-editing a generated file changes its
recorded digest, deleting/corrupting the manifest removes overwrite authority, and a malformed
reserved transaction path blocks recovery. Resolve the ownership/source decision explicitly rather
than adding paths to the manifest by hand. See
[Generated Output Ownership And Safe Cleanup](../02-user-guide/GENERATED_OUTPUT_OWNERSHIP.md).

## OTP support boundary

The planned 1.0 promise now covers a small runtime-tested local subset: selected Process operations,
Task success/timeout/shutdown, Agent state lifecycle and cast ordering, plus the documented
application/typed-child-spec boot shapes. Those calls compile to normal Elixir/OTP functions.

Custom `@:genserver` callbacks, `@:supervisor` lifecycle and restart/failure policy, Registry,
TaskSupervisor, raw mailbox/monitor behavior, abnormal cross-process failures, distributed OTP, and
hot upgrades remain experimental or outside 1.0. Successful compilation alone is not lifecycle
evidence. See the [OTP Support Contract](../04-api-reference/OTP_SUPPORT_CONTRACT.md) for the exact
operations, generated Elixir, tests, and exclusions.

## Licensing and notices

Project-owned code in this repository is licensed under the MIT License (relicensed from GPL-3.0 on
2026-11-29; releases through `v0.42.33` used GPL-3.0), while vendored Reflaxe and Haxe Standard
Library MIT notices remain intact. Review [Licensing & Distribution](LICENSING_AND_DISTRIBUTION.md)
for package boundaries and notice duties; formal 1.0 legal review remains tracked by
`haxe.elixir.codex-0yn.4`.

## Escape hatches (and where they belong)

Reflaxe.Elixir supports escape hatches when you need to cross an untyped boundary:

- Prefer **typed externs** in `std/elixir`, `std/phoenix`, `std/ecto` for anything reusable.
- In application code, prefer `elixir.types.Term` as the boundary type, then decode into typed structures.
- Use `__elixir__()` / `Syntax.code()` only as a last resort.

Important policy:

- **Avoid `__elixir__()` in application code**. If something is Phoenix‑specific but not app‑specific, promote it into the Phoenix std/framework layer so every app benefits.

See [Elixir Injection](../04-api-reference/ELIXIR_INJECTION_GUIDE.md) and
[Escape Hatches](../02-user-guide/ESCAPE_HATCHES.md).

## Typing boundaries (avoid `Dynamic`/`Any`/`untyped`)

Haxe can model BEAM values precisely, but not every external shape is known at compile time.

Preferred patterns:

- Use `elixir.types.Term` for untyped inputs (params/session/messages) and decode at the boundary.
- Keep assigns typed via `typedef Assigns = { ... }` and `Socket<Assigns>`.
- For JS interop, prefer explicit externs; use `reflaxe.js.Unknown` only at the boundary and narrow immediately.

In general: if you feel you “need `Dynamic`”, that’s a signal a missing extern/abstraction should be added to `std/` (or a small app‑local wrapper) instead.

## `fast_boot` (opt‑in development profile)

`fast_boot` is an **opt‑in** compilation profile intended for faster iteration while editing Haxe code in large Phoenix projects.

What it does:

- Enables `-D fast_boot`, which **disables or simplifies** some expensive macro/transform work.
- Keeps semantic correctness passes active. Fast builds may differ in cosmetic output hygiene, but
  must preserve the same Haxe program behavior as full builds.

What it does *not* guarantee:

- Fully idiomatic final output across all edge cases.

How to use it:

```bash
HAXE_FAST_BOOT=1 mix compile
```

Recommendation:

- Use `fast_boot` for **local dev iteration**, but do full compiles in CI/production builds.

## Tooling / watcher port conflicts

Phoenix watchers (`mix phx.server`) can own one or more Haxe compilation servers.
If another process is already bound to a preferred server port, the managed
watcher normally relocates to a free port.

Fix options:

- Stop the process using the port and restart.
- Set another preferred port with `HAXE_SERVER_PORT=<port>`; a second managed
  server in the same app can still relocate automatically.
- Disable Haxe server usage for a single build with `HAXE_NO_SERVER=1` (see `docs/06-guides/PRODUCTION_DEPLOYMENT.md`).

See also the [Haxe compilation server guide](WATCHER_WORKFLOW.md) and
`docs/06-guides/TROUBLESHOOTING.md`.

## Coverage notes

For what is supported vs experimental, see:

- [Features](../04-api-reference/FEATURES.md)
- [Support Matrix](SUPPORT_MATRIX.md)

For examples of intentionally rejected/invalid DSL usages (stable compile-time errors), see:

- [`test/snapshot/negative/**`](../../test/snapshot/negative/)
