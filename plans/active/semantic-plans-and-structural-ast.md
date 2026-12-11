# Structural Elixir AST and focused semantic plans

Status: active implementation contract; regression, traversal, strict pass-order, transparent-group, request-local context, phase-legality, and persistent receiver-effect foundations complete

External source: [GitHub issue #38](https://github.com/fullofcaffeine/reflaxe.elixir/issues/38)

Architecture decision: [Structural Elixir AST and focused semantic plans](../../docs/05-architecture/SEMANTIC_PLANS_AND_STRUCTURAL_AST.md)

## Decision summary

`ElixirAST` is the compiler's existing target-specific intermediate representation. Keep the
existing `TypedExpr -> ElixirAST -> ordered passes -> printer` compiler; do not add a parallel
universal IR, copy haxe.c's whole-program HxcIR, or introduce another backend. Strengthen the current
IR in bounded slices. The architecture review changed the immediate order: safety infrastructure
comes before another node family.

1. freeze no-regression evidence with existing guards/tests and record reviewed architecture debt;
2. centralize exhaustive `ElixirAST` child and `EPattern` traversal;
3. make registry failures strict without rescheduling the 578-pass effective list;
4. expose granular passes through transparent nested groups;
5. add request-local pass state, conservative invalidation, and phase legality;
6. consolidate receiver effects under one owner and detach result flow from printer repair;
7. add structural interpolation, de-semanticize the printer, and tighten `LoopIR`; and
8. extract only proven owners after parity evidence.

The managed-reference program retains ownership of representation analysis, managed semantic nodes,
runtime ABI, and release gates. This plan supplies reusable structural traversal and pass-invariant
infrastructure without re-planning that work.

## Beads graph

| ID | Work item | Status |
| --- | --- | --- |
| `haxe.elixir.codex-75i` | Strengthen semantic plans and structural AST boundaries | P1, open |
| `haxe.elixir.codex-75i.1` | Freeze architecture-refactor regression baselines | P1, complete |
| `haxe.elixir.codex-75i.2` | Keep Elixir string interpolation structural through printing | P2, complete |
| `haxe.elixir.codex-75i.3` | Complete the persistent receiver-effect semantic plan | P1, complete |
| `haxe.elixir.codex-75i.4` | Establish phase legality and raw/runtime-intent contracts | P1, complete |
| `haxe.elixir.codex-75i.5` | Extract proven semantic owners from the mega-transformer | P2, complete |
| `haxe.elixir.codex-75i.6` | Centralize exhaustive ElixirAST child and pattern traversal | P1, complete |
| `haxe.elixir.codex-75i.7` | Freeze effective pass order and fail closed on registry errors | P1, complete |
| `haxe.elixir.codex-75i.8` | Make pass bundles transparent nested pipeline groups | P1, complete |
| `haxe.elixir.codex-75i.9` | Add request-local pass context and conservative analysis invalidation | P1, complete |
| `haxe.elixir.codex-75i.10` | Detach result correctness from printer sentinel behavior | P1, complete |
| `haxe.elixir.codex-75i.11` | Move semantic policy out of ElixirASTPrinter | P1, complete |
| `haxe.elixir.codex-75i.12` | Tighten LoopIR into a closed builder-local plan | P2, complete |

Intended blocking graph:

```text
haxe.elixir.codex-75i.1
└── haxe.elixir.codex-75i.6
    └── haxe.elixir.codex-75i.7
        └── haxe.elixir.codex-75i.8
            └── haxe.elixir.codex-75i.9
                └── haxe.elixir.codex-75i.4
                    └── haxe.elixir.codex-75i.3
                        └── haxe.elixir.codex-75i.10
                            └── haxe.elixir.codex-75i.2
                                ├── haxe.elixir.codex-75i.11
                                └── haxe.elixir.codex-75i.12

haxe.elixir.codex-75i.11 + haxe.elixir.codex-75i.12
└── haxe.elixir.codex-75i.5
```

Traceability (non-blocking):

- `haxe.elixir.codex-75i` is discovered from closed architecture audit `haxe.elixir-bqv` and
  GitHub issue #38.
- `haxe.elixir.codex-75i` is related to generated-output epic `haxe.elixir.codex-3qh`.
- `haxe.elixir.codex-75i.3` and `.4` are related to managed representation scaffolding
  `haxe.elixir.codex-0yn.10.3.4`; they do not replace or block its representation/runtime work.
- `haxe.elixir.codex-75i.10`, `.11`, and `.12` are related to generated-output epic
  `haxe.elixir.codex-3qh`.

## Slice 1: regression baselines, not an architecture receipt

Use the repository's existing executable evidence before changing architecture:

- the checked pass inventory and scope guards freeze the healthy 578-pass effective order;
- snapshot and result-invariant suites freeze generated behavior and value contracts;
- scoped-versus-all-pass comparisons freeze pass-selection equivalence;
- Haxe-authored runtime, example, package, and determinism checks cover the affected public paths;
  and
- the architecture decision records the currently observed traversal, receiver, printer, static
  state, and `LoopIR` debt with source references and explicit uncertainty.

Do not add a regex-generated source receipt, string-anchor catalog, or parallel architecture
database. Those artifacts couple CI to incidental implementation text without proving compiler
behavior. Each later slice adds the smallest focused Haxe test for the contract it introduces—for
example exhaustive child preservation, fail-closed registry validation, transparent pass
attribution, or conservative analysis invalidation—alongside ordinary source-level regressions and
byte/runtime parity. One-off discovery scripts remain disposable investigation aids.

## Slice 2: exhaustive traversal foundation

Delivered by one no-default fused AST child switch in `ElixirASTTransformer` plus the coordinated
exhaustive `ElixirPatternChildren` mapper. One-level map/visit and recursive walk APIs derive from
that engine instead of owning separate constructor switches. Mapping preserves metadata, positions,
optional record fields, and HEEx attribute spans; internal object identity is not a public contract.

This does not create three replacement walkers. The fused engine owns structural children only.
Scope-sensitive passes keep the smallest explicit binder policy they need, raw target nodes remain
opaque, and AST-valued metadata remains preserved but untraversed until a concrete analysis proves
that entering it is necessary. The migration's expanded traversal exposed an anonymous-function
binder omission in `ClauseUndefinedRefRewrite`; the owning pass now establishes clause binders, and
`core/maps` protects the reducer/enum-switch case with ordinary Haxe source.

## Slice 3: strict and transparent pass management

The strict-registry slice materialized the current 578-pass effective order as behavioral data,
distinguished hard and optional ordering edges, and now fails on duplicates, missing hard edges,
cycles, effective-order violations, and phase regressions without rescheduling the mature list.

The transparent-group implementation replaces the seven executable bundle functions with seven
named `PassPipeline` scheduling groups. Their 578 ordinary `PassConfig` children execute through the
single main runner, so diagnostics, result checks, timing, snapshots, and later legality/invalidation
hooks see the actual child ID. Focused contracts and three-way complete-tree comparison protect the
grouped, direct-granular, and all-pass paths while preserving the existing phase-level capability
snapshot cadence. The committed package, local full-suite, example, runtime/browser, bounded
performance, exact-head CI, and CodeQL gates are green.

## Slice 4: request-local state, analysis, and legality

Add request-local pass context, collision-aware naming, AST revisions, conservative analysis
invalidation, and forced-recompute differential checks. The context stays local to one transformer
invocation and is passed explicitly to outcome-aware passes; it is not hidden in
`CompilationContext`. Legacy passes report `Unknown` rather than claiming false preservation. The
analysis manager owns the AST/revision pair, rejects dependency cycles, and retains a dependent result
only when its full dependency chain is proven preserved. `PassApplicability` keeps its existing
phase-boundary cadence until a separate cached-versus-fresh and performance migration proves a
change safe.

Phase legality (`SemanticLegality` and `PhaseLegalityValidator`) now covers the five admitted
correctness-bearing families (`persistent-receiver-effect`, `managed-operation`, `raw-authority`,
`structural-interpolation`, and `authored-result-contract`) on top of `PassInventory.phaseOrder()`,
`PassContext.analyses`, and `FunctionResultInvariant`. Established rules fail closed at pre-printer
and owner boundaries, raw authority is declared strictly at producers (`makeRawAST`), and current
migration debt stays attributed and report-only until its owning structural slice lands.

## Slice 5: persistent receiver-effect plan

Persistent receiver effects (`EReceiverEffect`) now have one named lowering owner
(`ReceiverEffectLowering`) running once in `"bootstrap"` on the request-local `PassContext`. Every
builder producer attaches explicit `Persistent` representation and producer attribution through
`makePersistentReceiverEffect`, `ReceiverEffectLoweringTransforms` allocates collision-aware
temporaries via `PassContext.allocateIndexedTemps` (no static temp counter) and lowers all
expression contexts including `throw`/`raise`/`pin`/`use`/`receive` timeout, and
`PhaseLegalityValidator.assertNoReceiverEffects` enforces zero surviving markers immediately after
the owner (while pre-printer catches any late post-owner reintroduction in default builds,
`-D reflaxe_elixir_validate_legality` narrows it to the phase boundary where it first appears, and
`-D reflaxe_elixir_receiver_effect_report=<path>` or the marker's `producer=` identifies the exact
reintroducing pass). The historical
`ReceiverEffectLowering_Final` and `ReduceWhileAccumulator_Final` replays are removed after full
snapshot byte-parity and BEAM runtime verification. Managed receivers remain categorically forbidden
in `EReceiverEffect`, and ambiguous `Dynamic`, non-lvalue `Array`, or unsupported nested/deep-field
`Array` indexed writes (`=`, `<op>=`, and `++`/`--`) fail closed at the builder boundary.

## Slice 6: printer-independent result flow

Numeric-sentinel ownership is now detached from `ElixirASTPrinter` (`EDo` numeric tail dropping,
`0 = call(...)` rewriting, and `printFunctionArg` sentinel filtering are removed; `DropStandaloneLiteralOne`
and `EFnNumericSentinelCleanup` preserve final numeric values in `EFn` bodies alongside `EBlock`/`EDo`).
`FunctionResultInvariant` models `NormalValue`, `NormalNil`, `NormalUnit`, `Abrupt`, `OpaqueRaw`, and
`Missing` completions explicitly using producer `RawAuthority` and `RawResultRole` (`Expression` vs
`Statement`). Authored and `ElixirCompiler`-synthesized definitions carry explicit `Value` or `Void`
`FunctionResultContract` metadata (`Unchecked` is available for intentionally unchecked definitions,
and uncontracted pass-synthesized definitions are skipped), and first-degrading granular pass
attribution is preserved.

## Slice 7: structural interpolation

`ElixirASTDef` now includes `EInterpolatedString(parts:Array<EInterpolationPart>)` (`Literal(text)`
and `Expr(expr)`). `stringInterpolationPass` flattens `StringConcat` chains left-to-right, merges
adjacent literal parts, and emits `EInterpolatedString` instead of `ERaw` (zero
`StructuralInterpolation` `ERaw` debt on compiled output). The fused traversal engine, shallow
equality, structural digest, `OptimizedVarUseAnalyzer`, `VariableUsageCollector`, `ScopedVarRewriter`,
`UnusedDefpPrune`, `ControlFlowStateHoistTransforms`, `TrivialIIFEUnwrapTransforms`,
`ShadowedInitAssignPruneTransforms`, `KnownStringLengthFieldRewriteTransforms`,
`ReceiverEffectLoweringTransforms`, `InlineUnderscoreTempUsedOnceTransforms`,
`ClosureUnusedAssignmentDiscardTransforms`, `EFnArgCleanupTransforms`,
`DefParamUsedBaseNamePromotionFinalTransforms`, and `HygieneTransforms` handle
`EInterpolatedString` structurally. `InterpolateIIFEWrapTransforms` owns structural IIFE wrapping
for multi-statement/assignment `Expr` parts (by inspecting AST nodes, never printed text), while
`ElixirASTPrinter` alone owns quoting, coalesced literal escaping, literal `\#{`, and `#{child}`
emission.

## Slice 8: printer policy and closed local plans

Printer semantic de-coupling (`haxe.elixir.codex-75i.11`) is shipped: `ElixirASTPrinter` renders
through an explicit immutable `PrintContext` with zero mutable static state (`loopIdCounter`,
`sourceMapMarkerEmitter`, `currentModuleName`, `observedAppPrefix` removed); `defexception`
declarations are emitted structurally by `ModuleBuilder.buildDefexceptionNode` and
`StdHaxeRuntimeOverrideTransforms`; print-time `require Ecto.Query`, `assign_multiple`, `while_loop`,
`changeset`, `Ecto.Query.from`, `Repo`/`Presence`/struct qualification, and `Phoenix.Component`
rewrites are removed (leaving zero `PhoenixMapper`, `ElixirCompiler`, or `StdModuleWhitelist`
coupling in `ElixirASTPrinter`); `applyIdiomaticEnumTransformation` is moved out of `ElixirAST.hx`
into `IdiomaticEnumReplayTransforms`; and `tools/TestPrinterPolicy.hx` (`npm run test:printer-policy`)
verifies repeat/order determinism, context isolation, and fail-closed printer legality. Slice 8
`LoopIR` tightening is also complete (`haxe.elixir.codex-75i.12`): `LoopIR.hx` defines closed
`LoopPlanResult` (`Matched(plan)` / `NoMatch(reason)`), `LoopPlan` (`RangeFor`, `CollectionFor`,
`While`), supported `LoopEmissionStrategy` variants only, and `LoopPlanValidator.validate`
(rejecting `ENil` placeholders, zero steps, and unmodeled accumulators/early exits);
`LoopBuilder.emitFromPlan` accepts only `LoopPlan` (no `TypedExpr` / `buildExpr` / `originalExpr`);
`RangeIterationAnalyzer.findIncrement` matches typed increments directly and refuses to fabricate
`start = 0` for standalone `while` loops; and `tools/TestLoopIR.hx` (`npm run test:loop-ir`)
verifies the closed-plan contracts.

## Slice 9: ownership extraction

Complete (`haxe.elixir.codex-75i.5`): proven semantic owners live in focused modules outside
`ElixirASTTransformer.hx` while preserving stable pass IDs, exact order, applicability scopes,
request-local state, metadata, and generated byte parity:

- `src/reflaxe/elixir/ast/transformers/StringInterpolationTransforms.hx` owns `StringInterpolation`
  (registered directly in `CoreGuardsAndInterpolation.hx`; `alias_stringInterpolationPass` and the
  inlined `stringInterpolationPass` are removed from `ElixirASTTransformer.hx` and guarded in
  `tools/TestStructuralInterpolation.hx`).
- `src/reflaxe/elixir/ast/transformers/ReceiverEffectLoweringTransforms.hx` owns persistent receiver-effect lowering.
- `src/reflaxe/elixir/ast/validation/PhaseLegalityValidator.hx` and
  `src/reflaxe/elixir/ast/validation/FunctionResultInvariant.hx` own phase legality and result-preservation invariants.

## Cross-cutting invariants

- One compiler and one source semantic contract.
- `ElixirAST` remains the single target-specific IR; focused plans enrich it or feed it at an owned
  boundary rather than forming a parallel general-purpose compiler pipeline.
- Structural AST before target text for ordinary compiler-owned lowering.
- A semantic plan must pass the admission test in the architecture decision.
- No generic structural traversal has a catch-all leaf case. Scope-sensitive behavior is explicit
  in the pass that owns it; raw target code and AST-valued metadata are opaque by default.
- Current effective pass order is behavioral data and is not changed by infrastructure work.
- Pass groups are scheduling structure, not hidden runners.
- Changed or unknown passes invalidate cached facts unless preservation is proven.
- Printer owns syntax and escaping only.
- Explicit raw authority remains distinct and source-attributable.
- No app, path, profile, function-name, or printed-shape heuristic establishes semantic ownership.
- Managed representation and runtime ABI remain owned by `haxe.elixir.codex-0yn.10.3.*`.
- HXX/HEEx stays structural where current nodes permit; broader template modeling requires focused
  evidence, a typed authority audit, and a separately decision-complete follow-up.
- Public behavior and generated output do not change during baseline capture or mechanical
  extraction.
- Compiler changes update docs/examples and generated outputs in the same slice when behavior moves.

## Transformer compatibility contract

Existing transformers remain valid when their declared input is structural `ElixirAST`, but current
generic traversal is not safe enough for another child-bearing node. Compatibility is enforced by
structure, policy, phase, and ownership:

- one exhaustive immediate-child schema covers all `ElixirASTDef` constructors, and one coordinated
  mapper covers every `EPattern` variant;
- structural traversal does not pretend to understand lexical scope, completion flow, or metadata
  semantics; a pass adds only the local policy required by its real rewrite;
- exactly one named semantic owner validates and consumes each focused plan;
- a structural transform that cannot interpret an unresolved semantic node must run after lowering
  or reject it through typed applicability or an invariant;
- exhaustive `ElixirAST` handling is updated when a new structural or semantic case is admitted; and
- no legacy transform may recover source intent from printed text, target names, or map/struct shape.

Focused constructor-set, child-count, identity-map, deterministic-order, raw-opacity, and boundary
tests enforce the schema. Complete snapshot/runtime/example parity then catches behavior changes
when previously invisible children become reachable. A newly exposed scope bug is fixed in its
owning pass with a source-level regression; it does not justify another universal walker or audit
artifact. This makes compatibility an executable migration property, not an assumption.

## LLVM and MLIR lessons we adopt

The applicable LLVM-project lessons are pass discipline, not LLVM IR:

- declare which node families are legal, illegal, or conditionally legal at each lowering phase;
- verify those contracts immediately after the owning pass;
- explicitly preserve or invalidate cached analyses when a transform changes relevant structure;
- keep stable pass identities and debuggable before/after evidence; and
- lower progressively from admitted semantic intent to structural Elixir nodes.

We do not adopt low-level SSA as the universal representation, force Elixir through a C-like CFG,
add an MLIR dependency, or build a general dialect framework. The lightweight legality and analysis
contracts belong to the existing pass registry and `ElixirAST`.

## No-regression migration gate

This work uses a parity-first, slice-by-slice migration:

1. Capture complete generated-output, runtime, package, pass-order, and determinism baselines.
2. Require traversal schema, strict registry, transparent groups, context/analysis scaffolding, and
   mechanical ownership extraction to remain byte-identical.
3. Differential-test old/new behavior where useful, then classify every generated or runtime
   difference; do not build a permanent parallel traversal framework merely for migration.
4. Admit one node or semantic owner at a time only after constructor coverage and legality exist.
5. Keep the old behavior until ordinary-Haxe semantic, evaluation-order, exception, and runtime
   regressions distinguish the replacement from a cosmetic rewrite.
6. Run pass order/scope/result guards, affected full snapshot chunks, handwritten-output review,
   examples, source/package parity, and bounded runtime/browser evidence when applicable.
7. Land and push each closed child separately, then require exact-head CI and CodeQL before starting
   the next child.

An intentional bug fix may change reviewed generated output only with a source-level regression that
proves the corrected behavior. If parity or semantics cannot be established, split a narrower
prerequisite; do not preserve progress through printer repair, disabled invariants, or a semantic
feature flag.

## Rollout and rollback

This is 1.x compiler architecture work and does not block `haxe.elixir.codex-0yn` or the 1.0 release
decision. Each child is independently reviewable and revertible. Structural nodes and validation can
ship internally without a user flag. No profile or feature flag may select different semantics.

If a slice cannot prove semantic and byte/runtime parity, retain the current path, record the exact
counterexample in its Bead, and split a narrower prerequisite. Do not disable invariants, repair
printed output, or replace ordinary Haxe test input with raw Elixir.

## Verification contract

Planning changes run Beads lint/ready/dependency checks, docs links, diff checks, and path hygiene.
Implementation tasks must state bounded focused commands and then run the applicable pass inventory,
pass scope, snapshot, result-invariant, handwritten-output, Haxe-authored ExUnit/stdlib, examples,
source/package, and async todo-app QA gates required by `AGENTS.md`.
