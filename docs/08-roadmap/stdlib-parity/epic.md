# Epic: Stdlib Parity vs `haxe.compilerdev.reference`

Owner: Compiler/stdlib

## Goal

Close the Elixir-target stdlib parity gap so that every public Haxe standard-library API applicable to
generated Elixir programs compiles and runs correctly on BEAM, with outputs that are idiomatic and
maintainable. Version 1.0 now requires complete support; see
[Standard Libraries And Packages](../stdlib-and-package-ecosystem.md).

This epic is module-level scoped first (coverage), then drills into API/behavior parity within each module.

## Design stance (important)

This epic optimizes for two properties:

1) **Idiomatic Elixir output** (human-reviewable BEAM code, minimal runtime scaffolding)
2) **Predictable Haxe semantics** (stdlib users should not need “target folklore” to avoid traps)

In practice, this means:

- **Boundary terms stay native**: payloads coming from Phoenix/JSON (e.g. params, Presence) are native `%{}` maps/terms and should be accessed via Elixir-native helpers (`ElixirMap`, `WirePayload`, etc.).
- **Haxe containers are honest**: if something is an ordinary mutable Haxe
  `Array`, `Map`, `List`, or similar object, aliases must observe the writes
  required by the pinned Haxe contract. A native `%{}`/list plus caller
  rebinding is compatible only when aliasing is impossible or the type is an
  explicitly target-native immutable value.

This is why we treat “Map parity” as a first-class workstream: it is the highest leverage way to remove gotchas while still generating idiomatic Elixir.

Related work:
- Iterator + `IMap` runtime canonicalization (task `haxe.elixir-hm47.23`):
  - canonical iterator runtime now lives in `std/elixir/_std/haxe/iterators/*.hx` for array, map key/value, and string iterator surfaces
  - transformer iterator fallback was removed; iterator behavior is owned by stdlib/runtime modules
  - current map implementation: built-in `Map`/`StringMap`/`IntMap` lower to
    native `%{}` and `Map.*`; this preserves many direct-receiver flows but is
    not the final representation decision because aliases do not observe
    discarded or one-binding updates
  - accepted direction: ordinary mutable Haxe map families join the typed
    managed-collection audit; explicit target-native immutable maps remain raw
    `%{}` values

## Inputs

- Module-level gap report: `docs/08-roadmap/stdlib-parity/gap-report.json`
- Regeneration script: `scripts/stdlib-parity-report.sh`
- CI drift guard (local-state consistency): `npm run guard:stdlib-parity`
- Reference repo: `$HAXE_ELIXIR_REFERENCE` (local env var path)

## Current status (rolling)

- Latest gap report: **88 Haxe stdlib modules/classes without a local Elixir-target override** (see
  `docs/08-roadmap/stdlib-parity/gap-report.md`). This is an ownership count, not a support score;
  verified official fallback is valid support.
- Recently closed or implemented within their stated evidence boundary (high leverage):
  - `haxe.Int32`, `haxe.Int64`, `haxe.Int64Helper` (deterministic overflow + bitwise semantics on BEAM)
  - structural `haxe.ds.Map` + `haxe.ds.StringMap`/`IntMap` lowering to native
    `%{}`/`Map.*` for direct-receiver flows; shared-alias semantics remain a
    1.0 blocker, and `ObjectMap` remains deliberately unsupported
  - `haxe.DynamicAccess` + iterators (typed dynamic map access for JSON/string-key payloads)
  - `Reflect` improvements for string-key JSON maps vs atom-key “object literal” maps
  - `haxe.crypto.Adler32`, `haxe.crypto.Crc32` (BEAM-native `:erlang.adler32/1,2` and `:erlang.crc32/1,2` for runtime, pure Haxe fallback for macro context)
  - `haxe.crypto.Md5`, `haxe.crypto.Sha1`, `haxe.crypto.Sha224`, `haxe.crypto.Sha256` (BEAM-native `:crypto.hash/2` for runtime, pure Haxe fallback for macro context)
  - `haxe.crypto.BaseCode` (runtime BEAM binary construction plus pure-Haxe macro fallback for arbitrary power-of-two dictionaries)
  - `UnicodeString` (UTF-8 validation + codepoint/key-value iteration on BEAM strings)
  - `haxe.Http` / `sys.Http` / `haxe.http.HttpBase` (OTP `:httpc` mapping with Haxe callback/state semantics)
  - `haxe.ds.List` ordered-snapshot lowering with receiver rebinding and upstream
    `unitstd` coverage; alias-visible mutators remain a 1.0 blocker

## Root Layout (source of truth)

Stdlib overrides live under `std/elixir/_std/` and are supplied before typing by scoped source HXML,
with bootstrap fallback for supported consumer paths.
Some modules also need a host-side companion during macro typing.

Local roots considered by the gap report:
- `std/elixir/_std/` — authored Elixir stdlib overrides; packaged Reflaxe builds can materialize them as `.cross.hx`
- `std/` — target-owned extern/support surfaces
- `src/**/*.macro.hx` — focused host-side companions for proven macro requirements

## Definition of Done (incremental)

### Phase 0 — Classification (required first)
- A module listed as "not yet covered by the Elixir target stdlib surface" is
  not automatically an override to add. First classify it as one of:
  - upstream fallback works through the official Haxe stdlib; add tests/docs or
    tracking only, not a duplicate local file
  - compiler lowering should own the behavior and emit ordinary Elixir
  - BEAM-specific override needed for correct semantics or idiomatic generated
    Elixir
  - small runtime helper needed because the BEAM cannot directly represent the
    required Haxe semantics
  - currently unsupported/fail-fast on the Elixir target, with diagnostics and docs while the real
    implementation is developed
- Do not copy an unchanged upstream stdlib file into `std/` or
  `src/haxe/` just to reduce the missing count.
- If an upstream-fallback module needs confidence, add a Haxe-authored ExUnit
  or upstream `unitstd` fixture and track the classification in Beads.
- A runtime-relevant API may be temporarily classified as unsupported or partial during development,
  but `haxe.elixir.codex-0yn.10` and major 1 cannot close with that state.
- Classify reference behavior as well as module ownership. A passing direct
  receiver test is insufficient for a mutator: copy the receiver to another
  variable, mutate through one alias, and read through the other.
- Complete the pinned first-party audit described in
  `docs/05-architecture/HAXE_REFERENCE_SEMANTICS_AUDIT.md` before freezing the
  managed/native representation table. Keep observed, inferred, proposed, and
  unknown conclusions separate.

### Phase 1 — Coverage (modules exist)
- Each priority module exists under `std/` (or `src/haxe/` for early-resolved consumer-install overrides).
- Compiles cleanly in snapshot suite and todo-app under `--warnings-as-errors`.

### Phase 2 — API parity (surface area)
- Public functions/types match Haxe std expectations (signatures, nullability, exceptions).
- No new `Dynamic` on public surfaces unless unavoidable.

### Phase 3 — Behavioral parity (runtime semantics)
- Snapshot tests cover core behaviors per module.
- Add at least one Haxe-authored ExUnit runtime test per priority module to prove BEAM semantics (see `docs/02-user-guide/exunit-testing.md`).
- Example app(s) exercise common code paths.

## Testing policy (non-negotiable)

For stdlib work we require **both**:

- **Snapshots** (shape/regression): lock in emitted Elixir shape where it matters.
- **Haxe-authored ExUnit runtime tests** (semantics): prove behavior on BEAM.

Rationale: snapshots alone do not catch subtle semantic drift (edge cases, exceptions, ordering, identity).

### Runtime parity harness (concrete)

Stdlib runtime semantics are tested by compiling Haxe tests into ExUnit and executing them on BEAM as part of the normal `mix test` suite:

- Haxe-authored tests live under:
  - `test/haxe_exunit/stdlib_parity/src_haxe/**`
- Compilation + loading is wired in:
  - `test/exunit/test_helper.exs`
- Focused command:
  - `npm run test:haxe-exunit-stdlib`
- Primary command (fast CI-friendly):
  - `npm run test:mix-fast`

## Priority / sequencing (task-ready)

The gap report is large; we focus on the smallest set that unlocks real-world libraries quickly while avoiding semantic traps.

### Phase 0 — Parity harness + conventions (done)

**Task: “Stdlib runtime parity harness (Haxe→ExUnit)”**
- Status: implemented. The focused command is `npm run test:haxe-exunit-stdlib`,
  and the CI `Tests` job runs the same lane.
- Convention for stdlib runtime tests:
  - One test module per stdlib module touched (fast, deterministic).
  - Each module’s task must include at least one runtime test that exercises sharp edges.
- Coverage: tests compile from Haxe and run on BEAM in CI; the command is
  documented in `package.json`, `docs/02-user-guide/exunit-testing.md`, and
  `docs/03-compiler-development/TESTING_INFRASTRUCTURE.md`.

Notes learned from early parity work:
- Prefer semantic tests that exercise real BEAM behaviors (immutability, exceptions, key types) rather than relying on print-shape snapshots alone.
- Avoid introducing generic variable binders inside `__elixir__()` snippets (e.g. `x = ...`), since injected bindings occur in the caller’s scope and can clobber user variables after inlining. Use descriptive `reflaxe_*` binders or avoid binding entirely.

Suggested command coverage:
- Snapshot layer: `make -C test summary`
- Runtime layer (stdlib-focused): `npm run test:haxe-exunit-stdlib`

### Phase 1 — Map family parity (high leverage; removes gotchas)

Goal: make `Map` usage predictable without confusing an ordinary mutable Haxe
map with an explicitly target-native immutable `%{}`.

**Current structural implementation: `haxe.ds.StringMap` and `IntMap`**

- `get/exists/keys/iterator` and direct-receiver flows lower to Elixir-native
  `Map.*`.
- Existing missing-key, overwrite, deletion, key, and iteration tests remain
  useful but do not close shared alias semantics.
- Add an alias regression for `set`, `remove`, and `clear`. Under the pinned Haxe
  contract, `alias = map; map.set(...)` must be observable through `alias`.
- Reclassify the ordinary Haxe map family as a managed mutable collection unless
  the primary-source audit proves a narrower semantics-preserving
  representation.
- Keep raw `%{}` plus persistent updates for a distinct, explicit native map
  boundary. Do not infer that boundary from Elixir-first style or local use.

**Task: `haxe.ds.ObjectMap` identity runtime (explicit, separate)**
- Current state: rejected until there is a real identity-key runtime; this is a 1.0 blocker, not a
  permanent exclusion.
- Haxe’s object identity does not translate cleanly to BEAM structural terms, so the compiler rejects ObjectMap construction/calls instead of lowering them to `%{}` and silently merging distinct-but-equal objects.
- Accepted implementation direction: the gated selective managed-reference ABI in
  `docs/05-architecture/MANAGED_REFERENCE_ABI.md`. Identity is assigned at allocation, fields are
  shared through every alias, and ObjectMap is a managed mutable identity map. Insertion-time wrappers
  and structural fallbacks are explicitly rejected.
- Bounded runtime feasibility evidence lives in
  `docs/05-architecture/MANAGED_REFERENCE_FEASIBILITY.md`; it does not enable the API or remove the
  current diagnostic.

**Task: `Map<K,V>` dispatch rules (Elixir target)**

- Ensure `Map<K,V>` chooses the correct managed/native backing and carries that
  decision across generic and separately compiled boundaries.
- Preserve idiomatic raw `Map.*` output for explicitly target-native values.
- Do not prohibit managed handles or helper calls merely to optimize snapshot
  appearance; exact aliases and identity come first.
- Diagnose native values used where managed object-key identity is required
  unless the developer performs an explicit future boxing operation.

### Phase 1b — Ordinary mutable Haxe collections

This is a new blocking slice from the representation-boundary review. It is not
part of the feasibility spike and does not become supported merely because a
managed heap exists.

- Audit `Array`, `Map` specializations, `List`, `GenericStack`, `HashMap`,
  `StringBuf`, `BytesBuffer`, checksums, iterators, and every other current
  receiver-return convention against Haxe 4.3.7 primary sources and reference
  targets.
- Give each complete collection family one representation. Do not make `push`
  shared while `sort` or indexed assignment still updates only one alias.
- Test direct aliases, nested aliases, collection fields, generic helpers,
  exceptions, callbacks, iteration, and separately compiled boundaries through
  ordinary Haxe APIs.
- Keep dedicated target representations when they independently prove the same
  semantics; for example, process-backed storage may be valid for a specific
  type even if it is not the general managed heap.
- Define a distinct typed contract for explicitly target-native immutable lists
  and maps. Current extern signatures that spell raw terms with ordinary
  `Array`/`Map` types are an ABI ambiguity to resolve, not a final design.
- Do not update inventory rows to complete/reference-ready until both runtime
  behavior and generated representation evidence pass.

### Phase 2 — Core “ecosystem blockers” (small set; big payoff)

**Task: `haxe.CallStack`**
- Status: implemented for BEAM stack capture/formatting and integrated with generated `try/catch` plus `haxe.Exception.details()`.
- Contract: `callStack()` captures `Process.info(self(), :current_stacktrace)`; generated rescues save `__STACKTRACE__` so `exceptionStack()` can return the last caught stack.
- Coverage: `test/snapshot/stdlib/haxe_callstack` and Haxe-authored ExUnit runtime tests in `test:haxe-exunit-stdlib`.

**Task: `haxe.Int64`**
- Status: implemented for deterministic 64-bit wrapping, parsing/printing,
  comparison, high/low construction, shifts, and overflow-aware `toInt`.
- Contract: BEAM integers are arbitrary precision, but the Haxe-facing
  `Int64` abstract normalizes operations back to Haxe's signed 64-bit range so
  portable Haxe code sees wrapping semantics instead of unbounded integers.
- Coverage: Haxe-authored ExUnit runtime tests in `test:haxe-exunit-stdlib`
  cover overflow/underflow wrapping, high/low round-trip, unsigned shift, and
  `toInt` overflow behavior.

**Task cluster: `haxe.Serializer` + `haxe.Unserializer`**
- Status: portable data subset implemented for BEAM (`null`/bool/int/float/string, arrays/lists, native maps/anonymous objects).
- Contract: emits standard Haxe wire prefixes for supported values; map values round-trip as native BEAM maps because target maps do not carry the original Haxe map abstract at runtime.
- Remaining: class instances, enums, `Date`, `Bytes`, object/reference caches, custom `hxSerialize` / `hxUnserialize`, and resolver behavior.
- Coverage: `test/snapshot/stdlib/haxe_serializer_basic` and Haxe-authored ExUnit runtime tests in `test:haxe-exunit-stdlib`.

**Task: `haxe.Template`**
- Status: full Haxe `Template` expression contract implemented with an eager immutable BEAM-native parser and evaluator.
- Contract: supports `::name::` / dotted field and getter paths, parenthesized arithmetic/comparison/logical expressions, unary `!`/`-`, `::if::` / `::elseif::` / `::else::` / `::end::`, `::foreach::` over lists/iterables/iterators/maps, template-fragment and raw-`OpVar` `$$macro(...)` calls, `Template.globals`, and exact parse/runtime/macro error reporting.
- Coverage: unchanged upstream `test/upstream_unitstd/upstream/haxe/Template.unit.hx`, `test/snapshot/stdlib/haxe_template_basic`, and Haxe-authored ExUnit runtime tests in `test:haxe-exunit-stdlib`.

### Phase 3 — `sys.*` integration (BEAM/OTP idioms; explicitly scoped)

The gap report shows remaining `sys.*` gaps are smaller host/process surfaces. `sys.db.*` is currently
unsupported; Ecto remains the recommended Elixir-first API, but portable `sys.db.*` compatibility is
required before 1.0.
These require careful design on BEAM; we should not “fake” POSIX semantics.

**Task: `haxe.Http` / `sys.Http`**
- Status: implemented with OTP `:httpc` behind `sys.Http`, with `haxe.Http` as the standard sys-target alias.
- Contract: mutable Haxe request/response state is represented by an opaque process-dictionary reference; callback fields (`onStatus`, `onData`, `onBytes`, `onError`) are stored on the generated Elixir struct and invoked through target helpers.
- Supported: `requestUrl`, GET query params, POST form params, explicit request body bytes/data, custom methods (`GET`, `POST`, `HEAD`, `OPTIONS`, `PUT`, `DELETE`, `TRACE`, `PATCH`), response bytes/data, response headers, and duplicate header values.
- Unsupported: caller-supplied sockets and `PROXY` fail with target-specific guidance.
- Coverage: `test/snapshot/stdlib/sys_http_basic` includes a generated-runtime smoke against a local TCP server for success, callbacks, duplicate headers, POST, custom PUT, and HTTP error behavior.

**Task cluster: `sys.net.*`**
- Status: implemented for IPv4 `Host`, TCP `Socket` via `:gen_tcp`, and UDP `UdpSocket` via `:gen_udp`. `Address` value behavior works in one process, but exact cross-process identity remains open.
- Contract: Haxe socket mutability is represented with an opaque BEAM reference and process-dictionary-backed state so `connect()`/`bind()`/`listen()` update the socket observed by existing `input`/`output` values.
- Blocking: `setTimeout(seconds)` maps to BEAM millisecond timeouts; `setBlocking(false)` uses zero-timeout read behavior. `Socket.select()` is a compatibility readiness helper, not full POSIX `select(2)`.
- UDP receive: `UdpSocket.readFrom(...)` updates the caller buffer and sender address. It returns the copied byte count.
- Unsupported: `Socket.input.readBytes(...)` still raises `Error.Custom` on the Elixir target.
- Coverage: snapshots and Haxe runtime tests cover Host, Address, socket setup, UDP send, UDP receive, truncation, and blocked reads.

**Task cluster: `sys.ssl.*`**
- Status: implemented for TLS `Socket` via `:ssl`, DER `Certificate` chains with X.509 metadata, transferable opaque `Key` containers, digest algorithm constants, hashing, signing, and verification.
- Contract: SSL sockets use generated target module `SslSocket` to avoid colliding with TCP `Socket`; Haxe-facing code still imports `sys.ssl.Socket`.
- Certificate behavior: `subject`, `issuer`, `commonName`, alternative names, and validity dates use OTP's public X.509 decoder. PEM and DER certificates can form a chain in one Haxe thread.
- Key behavior: `loadFile` detects PEM and DER files. PEM readers support encrypted private keys with a passphrase. Decoded immutable OTP key terms remain usable after same-node process transfer.
- Blocking: Certificate chain mutation uses process-local state. A certificate does not preserve its mutable identity after transfer to another Haxe thread. SNI certificate callbacks and buffer-mutating `input.readBytes` also remain unsupported.
- Coverage: Haxe-authored runtime tests cover certificate metadata and chains, every digest algorithm, signatures, all public key loaders, passphrase errors, key process transfer, and cleanup. Focused snapshots protect certificate metadata, digest behavior, and SSL socket output.

**Task cluster: `sys.thread.*`**
- Status: core thread and synchronization primitives use BEAM processes and mailboxes, not OS threads.
- Contract: `Thread` wraps BEAM pids. Message passing uses tagged mailboxes.
- `Deque`, `Lock`, `Semaphore`, and `Mutex` use small BEAM server processes. These servers share state across spawned processes.
- Condition variables use one BEAM server for the re-entrant mutex and both waiter queues. A wait restores its complete recursive hold count.
- Event loop: direct queue, promise, wait, progress, and timer delivery paths have runtime evidence. Repeating-loop lifetime and exact cancellation timing remain partial.
- Pools: implementations exist, but exact shutdown state and process-count behavior remain incomplete.
- Blocking: state servers need managed-reference lifecycle work before they can stop when their last Haxe handle becomes unreachable.
- Coverage: snapshots and Haxe-authored runtime tests cover messages, event-loop availability, blocking deque handoff, TLS isolation, and synchronization primitives.

**Task cluster: `sys.db.*`**
- Status: currently unsupported with compile-time rejection for `sys.db.Connection`,
  `sys.db.ResultSet`, `sys.db.Mysql`, and `sys.db.Sqlite`; complete compatibility is tracked by
  `haxe.elixir.codex-0yn.10.4`.
- Current guidance: generated Elixir applications should normally use Ecto schemas, changesets,
  typed queries, Repo externs, or Elixir boundary modules while the compatibility implementation is
  incomplete.
- Coverage: `test/snapshot/negative/sys_db_unsupported` verifies the APIs fail to compile instead of emitting runtime stubs.
- Docs: see `docs/04-api-reference/STDLIB_SUPPORT_MATRIX.md` and `docs/07-patterns/ECTO_INTEGRATION_PATTERNS.md`.

## Current owners for remaining core work

The API policy file is the machine-readable owner record. Each Beads task names its runtime evidence and required commands.

- `haxe.elixir.codex-0yn.10.3.9` owns core reflection, RTTI, JSON, and graph serialization.
- `haxe.elixir.codex-0yn.10.3.14.2` owns the remaining `Map` contract.
- `haxe.elixir.codex-0yn.10.3.14.6` owns stateful iterators and the `Xml` family.
- `haxe.elixir.codex-0yn.10.3.14.7` owns `Lambda`, `haxe.Rest`, and their iterators.
- `haxe.elixir.codex-0yn.10.3.15` owns target exceptions and native-value boundaries.
- `haxe.elixir.codex-0yn.10.3.17` owns scalar, enum, and other core value utilities.
- `haxe.elixir.codex-0yn.10.3.18` owns text encoding and base-code utilities.
- `haxe.elixir.codex-0yn.10.3.19` owns logging, stack, and source-position utilities.
- `haxe.elixir.codex-0yn.10.3.20` owns embedded resources and shell quoting.
- `haxe.elixir.codex-0yn.10.3.21` completed the full `haxe.Template` expression contract and enabled upstream `haxe/Template.unit.hx` on BEAM.
- `haxe.elixir.codex-0yn.10.3.22` owns ZIP streams and archive utilities.
- `haxe.elixir.codex-0yn.10.4.1` owns atomic values and their concurrency contract.

These owners do not mark an API as supported. Task `haxe.elixir.codex-0yn.10.5` still requires exact API evidence from source and release packages.

## Tracking

Create one task per module (or small module cluster) with:
- The reference file(s) used for parity decisions.
- Snapshot(s) added/updated that lock in the intended Elixir shape and semantics.
- A runtime ExUnit test that executes on BEAM for key behavior (avoid “snapshot-only” confidence).

## Future Task Checklist

For new stdlib parity work, open one task per module/cluster, each including:
   - Current classification: upstream fallback, BEAM-specific override, temporarily
     unsupported/fail-fast, or docs/tests-only. Any applicable temporary unsupported state must link
     to its 1.0 implementation task.
   - Reference link(s) to `haxe.compilerdev.reference`
   - Snapshots + Haxe-authored ExUnit runtime semantics test(s)
   - WAE criteria: `npm run test:mix-fast`, `npm run test:examples-elixir`, and todo-app QA sentinel

## Task template (copy/paste)

For each module/cluster task:

- Scope: which module(s), which functions are in-scope now (explicit).
- Classification: upstream fallback vs BEAM-specific override vs a temporary unsupported/fail-fast
  state with an owning 1.0 implementation task.
- Reference: link to `haxe.compilerdev.reference` source file(s) used.
- Implementation:
  - `std/elixir/_std/**/*.hx` for normal upstream-colliding stdlib overrides
  - target-owned plain `std/**/*.hx` for Elixir/Phoenix/Ecto/API support modules
  - matched `src/**/*.macro.hx` companions only when macro/eval behavior requires them
  - never check in generated source-tree `.cross.hx` files
  - any compiler transforms required (shape-driven; no app-specific heuristics)
- Tests:
  - Snapshot(s) updated/added (list)
  - Haxe-authored ExUnit runtime test(s) added (list)
- Acceptance:
  - WAE clean in todo-app + dogfood + sentinel
  - No new `Dynamic` public surfaces

## Notes / Non-goals

- This epic does not imply 1:1 parity with hxcpp/js quirks—parity target is the reference Elixir stdlib + Haxe std semantics.
- Prefer BEAM-native idioms where they preserve Haxe semantics; avoid runtime-only “string patch” fixes.

## Tracking Epic (copy/paste template)

Title:
- `Stdlib parity vs haxe.compilerdev.reference (phase 1–3)`

Description:
- Goal: close stdlib parity gaps for Haxe→Elixir while keeping output idiomatic and typed.
- Inputs:
  - `docs/08-roadmap/stdlib-parity/gap-report.json`
  - `docs/08-roadmap/stdlib-parity/gap-report.md`
  - `scripts/stdlib-parity-report.sh`
  - Reference repo: `$HAXE_ELIXIR_REFERENCE`
- Acceptance:
  - Priority modules implemented in `std/` (or `src/haxe/` when required by consumer-install ordering).
  - Snapshot coverage + Haxe-authored ExUnit runtime tests for behaviors.
  - Todo-app + dogfood + sentinel remain green under `--warnings-as-errors`.

Task breakdown suggestion:
- 1 task per module (or small cluster), each with:
  - “Parity notes” link to reference source(s)
  - Snapshot(s) added/updated
  - ExUnit runtime test(s) proving BEAM behavior

## GPT‑5 Pro escalation (when needed)

If a parity decision is subtle (semantics vs BEAM idioms), ask GPT‑5 Pro with a small repomix
containing only the relevant std module + test scaffolding.

Suggested repomix inputs (edit per module):
- `docs/08-roadmap/stdlib-parity/gap-report.json`
- `scripts/stdlib-parity-report.sh`
- `docs/01-getting-started/cross-hx.md`
- `docs/03-compiler-development/CROSS_FILES_STAGING_MECHANISM.md`
- `src/reflaxe/elixir/CompilerBootstrap.hx`
- `src/reflaxe/elixir/CompilerInit.hx`
- `std/elixir/_std/<Module>.hx` for normal stdlib overrides
- `src/<Module>.macro.hx` only for a proven host-side companion
- `test/snapshot/**` cases relevant to the module
- `docs/02-user-guide/exunit-testing.md`
