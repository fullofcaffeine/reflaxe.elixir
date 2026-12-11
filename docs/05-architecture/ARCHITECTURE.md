# Architecture Overview (AST Pipeline)

Reflaxe.Elixir is a Haxe → Elixir compiler built on Reflaxe. It builds one target-specific
`ElixirAST` IR, runs an ordered transformation pipeline, then prints Elixir. Deterministic,
request-local pass state and a formatting-only printer are architectural contracts under staged
migration; current static state and printer policy debt are not described as already solved.

This document is the canonical “how the compiler is structured today” overview. The previous pre-AST architecture writeup is kept in git history.

## Compilation Pipeline

1. **Haxe typing** produces `TypedExpr` trees.
2. **Builder** converts `TypedExpr` → `ElixirAST` (structural IR).
3. **Transformer** runs ordered passes over `ElixirAST` (normalize + rewrite + hygiene).
4. **Printer** turns `ElixirAST` → Elixir source code (formatting + surface syntax).
5. **Output** stages the complete file set, runs optional target formatting, validates manifest
   ownership/collisions, then transactionally publishes files and commits a content-hashed
   `_GeneratedFiles.json` last. On a compilation server, a cached rebuild whose files all equal
   the published files runs the same checks and then skips the transaction: no prepare folder,
   no journal, and no new manifest.

### Ownership check on a Haxe compilation server

Before the compiler changes a generated file, it reads the file and compares its
SHA-256 digest with `_GeneratedFiles.json`. A file that someone edited by hand
stops the build, and nothing is overwritten. The compiler does this two times for
each build: before staging, and again after the formatter hook.

Which files it checks: a full build, a build with a legacy manifest, and a build
with the formatter on check every owned file, because they write, delete, or copy
each one. A warm cached rebuild with the formatter off checks only the owned files
that it renders again. It does not read, write, or delete the other files, and the
new manifest keeps their digests from the old one. A hand edit of such a file
stays until a build renders that module again or a full build runs; both refuse.
Before this rule, each warm request read every owned file two times (about 0.13 s
for the todo-app's 124 files on a loaded machine).

Haxe runs this check in its macro interpreter, where SHA-256 is slow. For 185
generated files the two checks took about 2 seconds of each warm build. On a
compilation server (`haxe --wait`) the compiler now keeps, for each owned path,
the bytes that it last hashed and their digest. The check still reads each file
from disk each time. If all bytes equal the remembered bytes, the remembered
digest is used; any other content is hashed again. A file time, a file size, or a
shorter hash is never trusted. The result of each check is therefore the same as
before, and a hand edit that keeps the size and the file time is still refused.

The same rule covers `_GeneratedFiles.json` itself. When its bytes equal the
bytes that this server last validated, the parsed result is reused, and the
digest of the previous manifest comes from the remembered bytes. When the owned
paths and digests do not change, the previous generation digest is reused.

Nothing is remembered on disk. A new compiler process, and a server after a
compiler source change, hashes each file. `-D reflaxe_elixir_full_ownership_check`
makes each check compute SHA-256 and check every owned file, which is useful to
compare the two paths. The `tampered-output` case of
`npm run test:reflaxe-server-cache` edits a generated file that a warm request
renders again and requires the refusal; it also edits one that the request does
not render, and requires that the warm request keeps it and a fresh build refuses.

## Accepted staged evolution: structure before text

The unified pipeline remains the architecture. Before adding another node family, generic child and
pattern traversal must become exhaustive and the mature pass order must become fail-closed and
observable through transparent groups. The pipeline may use a **focused semantic plan** before a
particular Elixir form is selected when one observable Haxe invariant otherwise needs repeated raw
text/target-shape inference or synchronized side tables. Receiver-effect intent and function-result
validation are current focused forms. `LoopIR` is a closed, validated builder-local plan (`LoopPlanResult`
with explicit `NoMatch` reasons and plan-only emission) rather than a whole-compiler CFG.

This is not a second backend or a copy of haxe.c's whole-program HxcIR. Ordinary lowering should
enrich `ElixirAST` instead. Structural interpolation is the first new node after exhaustive
traversal, pass-boundary, and result-flow prerequisites. The admission test, raw-authority taxonomy,
managed-reference
coordination, and staged work are defined in
[Structural Elixir AST and Focused Semantic Plans](SEMANTIC_PLANS_AND_STRUCTURAL_AST.md).

## Key Source Locations

- `src/reflaxe/elixir/ElixirCompiler.hx`
  - Main `GenericCompiler<ElixirAST>` entrypoint (drives builder → transformer → printer → output).
- `src/reflaxe/elixir/GeneratedOutputManager.hx` and `GeneratedOutputOwnership.hx`
  - Complete-set staging, formatter hook, fail-closed path/digest ownership, stale deletion, and
    interrupted-publication recovery.
- `src/reflaxe/elixir/ast/`
  - `ElixirASTBuilder.hx`: TypedExpr → ElixirAST lowering.
  - `ElixirASTTransformer.hx`: pass runner + orchestration.
  - `ElixirASTPrinter.hx`: ElixirAST → `.ex` text.
  - `ast/transformers/registry/`: pass registry + ordering (grouped, documented).

## Where to Implement Features (Rule of Thumb)

- **Builder**: when you need to *shape* raw Haxe constructs into a visible AST form (avoid `ERaw` when possible).
- **Transformer pass**: when you need to rewrite/normalize already-shaped AST (idiomatic Elixir, naming, hygiene, framework patterns).
- **Printer**: when you only need to change rendering of existing AST nodes (spacing, delimiters, surface syntax).

## Standard Library + Extern Boundary

This repo uses a layered approach:

- `std/elixir/_std/**/*.hx`: Haxe-facing stdlib overrides that compile to idiomatic Elixir when targeting Elixir (may use `__elixir__()` where justified).
- `std/elixir/**` excluding `_std`: typed externs for existing Elixir/Erlang/Phoenix/Ecto modules (API-faithful; no invented functions).
- plain `std/**/*.hx`: target-owned support APIs that do not replace upstream Haxe std namespaces are added to the active classpath **only when compiling to Elixir** (see `src/reflaxe/elixir/CompilerBootstrap.hx`).

## Phoenix App Stubs vs Framework Implementations

Phoenix requires certain *application-namespaced* modules (e.g. `MyAppWeb.ErrorHTML`, `MyAppWeb.ErrorJSON`) that are referenced from endpoint configuration. These are Phoenix-specific as a concept, but they are **app-specific as modules** because the namespace (`MyAppWeb`) differs per project.

**Directive**
- Put the *generic implementation* in the framework layer (`std/phoenix/**`) as reusable helpers/modules.
- In apps/examples, keep only **thin stubs** under the app namespace that delegate to the shared implementation.

**Why**
- Avoid duplicating the same Phoenix boilerplate across examples/apps.
- Avoid app code using `__elixir__()` to reach Phoenix internals; that’s a smell and belongs in std/framework (if needed at all).
- Preserve portability: std/framework code stays Phoenix-specific; app code stays app-namespaced and minimal.

**Pattern**
- Framework provides: `phoenix.errors.DefaultErrorHTML` / `phoenix.errors.DefaultErrorJSON`.
- App provides (tiny stubs): `MyAppWeb.ErrorHTML` / `MyAppWeb.ErrorJSON` delegating to the framework modules.

## Migrations (Typed DSL)

Migrations are authored in Haxe via the typed DSL in `std/ecto/Migration.hx` and marked with `@:migration`.

- `src/reflaxe/elixir/macros/MigrationBuilder.hx` performs compile-time scanning/metadata injection.
- AST passes handle migration module shaping/nowarn/stubs where needed (see `src/reflaxe/elixir/ast/transformers/`).

## Further Reading

- `docs/05-architecture/AST_PIPELINE_MIGRATION.md` (migration rationale + ordering)
- `docs/03-compiler-development/COMPILATION_PIPELINE_ARCHITECTURE.md` (TypedExpr → AST details)
- `docs/05-architecture/AUTHORING_PROFILE_CONTRACT.md` (portable vs Elixir-first compiler contract)
- `docs/05-architecture/PHOENIX_OUTPUT_MODEL.md` (Phoenix app source roots, target namespaces, and output modes)
- `docs/05-architecture/HAXE_FLOAT_SPECIAL_VALUES.md` (NaN/Infinity representation and numeric lowering contract)
- `docs/05-architecture/MANAGED_REFERENCE_ABI.md` (accepted, gated object identity, alias mutation, lifecycle, and native-boundary contract)
- `docs/05-architecture/HAXE_REFERENCE_SEMANTICS_AUDIT.md` (pinned evidence for ordinary object/collection aliases and unresolved classification work)
- `docs/05-architecture/SEMANTIC_PLANS_AND_STRUCTURAL_AST.md` (accepted boundary between TypedExpr,
  focused semantic plans, structural ElixirAST, raw authority, passes, and printer)
- `docs/05-architecture/HXML_ARCHITECTURE.md` (build configuration patterns)
