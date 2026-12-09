package tools;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.FunctionResultContract;
import reflaxe.elixir.ast.ElixirAST.RawAuthority;
import reflaxe.elixir.ast.ElixirAST.ReceiverRepresentation;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirAST.makeRawAST;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.PassApplicability.PassScope;
import reflaxe.elixir.ast.PassContext;
import reflaxe.elixir.ast.SemanticLegality;
import reflaxe.elixir.ast.builders.CallExprBuilder;
import reflaxe.elixir.ast.transformers.ReceiverEffectLoweringTransforms;
import reflaxe.elixir.ast.SemanticLegality.PhaseLegalityStatus;
import reflaxe.elixir.ast.SemanticLegality.PostOwnerDisposition;
import reflaxe.elixir.ast.SemanticLegality.RawAuthorityClass;
import reflaxe.elixir.ast.SemanticLegality.SemanticFamilyContract;
import reflaxe.elixir.ast.SemanticLegality.SemanticFamilyId;
import reflaxe.elixir.ast.transformers.registry.PassIntrospection;
import reflaxe.elixir.ast.transformers.registry.PassInventory;
import reflaxe.elixir.ast.validation.FunctionResultInvariant;
import reflaxe.elixir.ast.validation.PhaseLegalityValidator;
import reflaxe.elixir.ast.validation.PhaseLegalityValidator.LegalityCheckpoint;

/** Focused executable contract for phase legality and typed raw authority. */
class TestPhaseLegality {
	public static function run():Expr {
		testPhaseFamilyMatrixAndOneOwnerUniqueness();
		testReportOnlyAttributionForCurrentDebt();
		testHardFailuresWithActionableDiagnostics();
		testPositiveRawAuthorityNotTextInferred();
		testDynamicLegalityPredicates();
		testCachedVersusForcedRecomputedInventory();
		testReusesFunctionResultInvariant();
		testDefaultBuildFailClosedAndMetadataPreservation();

		Sys.println("Phase legality and raw-authority contract passed");
		return macro null;
	}

	static function testPhaseFamilyMatrixAndOneOwnerUniqueness():Void {
		var phaseOrder = SemanticLegality.canonicalPhaseOrder();
		assertEquals(SemanticLegality.PHASE_BUILDER, phaseOrder[0], "canonical phase order begins at builder");
		assertEquals(SemanticLegality.PHASE_PRE_PRINTER, phaseOrder[phaseOrder.length - 1], "canonical phase order ends at pre-printer");
		assertEquals(PassInventory.phaseOrder().length + 2, phaseOrder.length, "canonical phase order wraps PassInventory.phaseOrder()");

		var contracts = PassIntrospection.legalityContracts();
		assertEquals(5, contracts.length, "only narrowly admitted correctness-bearing families are declared");
		assertEquals(0, SemanticLegality.validateContracts(contracts).length, "default semantic legality matrix is valid");

		// Duplicate family ID fails closed.
		var duplicateId:Array<SemanticFamilyContract> = [contracts[0], contracts[0]];
		expectThrows("duplicate family ID", () -> SemanticLegality.assertValidContracts(duplicateId), "Duplicate semantic family ID");

		// Shared owner violates one-owner uniqueness.
		var sharedOwner:Array<SemanticFamilyContract> = [
			contracts[0],
			{
				id: ManagedOperation,
				title: "Shared owner test",
				constructionDomain: "managed-representation-builder",
				firstPhase: SemanticLegality.PHASE_BUILDER,
				lastPhase: "core-lowering",
				owner: contracts[0].owner,
				postOwnerDisposition: HardError,
				dynamicPredicateSummary: "test"
			}
		];
		expectThrows("one-owner uniqueness", () -> SemanticLegality.assertValidContracts(sharedOwner), "is shared by");

		// Unknown phase fails closed.
		var unknownPhase:Array<SemanticFamilyContract> = [
			{
				id: PersistentReceiverEffect,
				title: "Unknown phase test",
				constructionDomain: "builder",
				firstPhase: "nonexistent-phase",
				lastPhase: "core-lowering",
				owner: "UniqueOwner",
				postOwnerDisposition: HardError,
				dynamicPredicateSummary: "test"
			}
		];
		expectThrows("unknown phase", () -> SemanticLegality.assertValidContracts(unknownPhase), "unknown firstPhase");

		// Reversed phase range fails closed.
		var reversedRange:Array<SemanticFamilyContract> = [
			{
				id: PersistentReceiverEffect,
				title: "Reversed phase range test",
				constructionDomain: "builder",
				firstPhase: "absolute-final",
				lastPhase: "bootstrap",
				owner: "UniqueOwner",
				postOwnerDisposition: HardError,
				dynamicPredicateSummary: "test"
			}
		];
		expectThrows("reversed phase range", () -> SemanticLegality.assertValidContracts(reversedRange), "reversed phase range");
	}

	static function testReportOnlyAttributionForCurrentDebt():Void {
		var ast = wrapInModule("DebtSample", [
			makeRawAST("Enum.at(x, 0)", MigrationDebt("ElixirCompiler.enumMetadataFunctions", "haxe.elixir.codex-75i.4"), Context.currentPos()),
			makeRawAST('"hi #{name}"', MigrationDebt(SemanticLegality.PRODUCER_STRING_INTERPOLATION, "haxe.elixir.codex-75i.2"), Context.currentPos()),
			makeAST(ERaw("legacy_unclassified()"), Context.currentPos())
		]);
		var ctx = new PassContext("DebtSample", ast);
		ctx.beginPass("StringInterpolationPass", "guards-interpolation", PassScope.Core);

		var report = PhaseLegalityValidator.validateBoundary(ctx, PrePrinter);
		assertEquals(0, report.hardViolations.length, "current migration and unclassified debt stay report-only");
		assertEquals(4, report.debtReports.length, "migration debt, interpolation debt, and unclassified legacy raw are attributed");
		assertEquals(2, report.inventory.countsByRawClass.get(RawAuthorityClass.MigrationDebt), "two MigrationDebt ERaw nodes counted");
		assertEquals(1, report.inventory.countsByRawClass.get(RawAuthorityClass.UnclassifiedLegacy), "one unclassified legacy ERaw node counted");
		assertEquals(1, report.inventory.countsByFamily.get(SemanticFamilyId.StructuralInterpolation), "one interpolation debt occurrence counted");

		// Deterministic summary formatting.
		var summaryA = PhaseLegalityValidator.formatInventorySummary("DebtSample", report);
		var summaryB = PhaseLegalityValidator.formatInventorySummary("DebtSample", report);
		assertEquals(summaryA, summaryB, "inventory summary formatting is deterministic");
		assertTrue(summaryA.indexOf("migration-debt=2") >= 0, "summary reports migration-debt count");
		assertTrue(summaryA.indexOf("unclassified-legacy=1") >= 0, "summary reports unclassified-legacy count");

		// Strict new-raw mode rejects unclassified ERaw.
		expectThrows("strict unclassified raw rejection", () -> PhaseLegalityValidator.validateBoundary(ctx, PrePrinter, {rejectUnclassifiedRaw: true}),
			"every ERaw must declare explicit producer RawAuthority");
	}

	static function testHardFailuresWithActionableDiagnostics():Void {
		var pos = Context.currentPos();

		// 1. Unresolved persistent EReceiverEffect after single owner and at pre-printer.
		var unresolved = wrapInModule("UnresolvedSample", [receiverEffect("items", Persistent, pos, "CallExprBuilder.arrayPushLocal")]);
		var ctxUnresolved = new PassContext("UnresolvedSample", unresolved);
		ctxUnresolved.beginPass(SemanticLegality.OWNER_RECEIVER_EFFECT, "bootstrap", PassScope.Core);
		var afterOwnerMsg = expectThrows("unresolved receiver effect after owner",
			() -> PhaseLegalityValidator.validateBoundary(ctxUnresolved, AfterOwner(SemanticLegality.OWNER_RECEIVER_EFFECT, "bootstrap")),
			"family=persistent-receiver-effect");
		assertContains(afterOwnerMsg, "pass=ReceiverEffectLowering", "diagnostic includes stable pass ID");
		assertContains(afterOwnerMsg, "phase=bootstrap", "diagnostic includes phase");
		assertContains(afterOwnerMsg, "path=EModule(UnresolvedSample)", "diagnostic includes node path");
		assertContains(afterOwnerMsg, "producer=CallExprBuilder.arrayPushLocal", "diagnostic includes explicit producer");
		assertContains(afterOwnerMsg, "Remediation:", "diagnostic includes remediation");

		var noMarkersMsg = expectThrows("assertNoReceiverEffects rejects surviving or reintroduced marker",
			() -> PhaseLegalityValidator.assertNoReceiverEffects(ctxUnresolved, false), "family=persistent-receiver-effect");
		assertContains(noMarkersMsg, "producer=CallExprBuilder.arrayPushLocal", "assertNoReceiverEffects reports marker producer");

		expectThrows("assertPrePrinterLegal catches unresolved EReceiverEffect", () -> PhaseLegalityValidator.assertPrePrinterLegal(ctxUnresolved),
			"checkpoint=pre-printer");

		// 2. Managed/persistent conflict and missing representation fail closed immediately even at builder output.
		var conflict = wrapInModule("ConflictSample", [receiverEffect("shared_ref", Managed, pos)]);
		var ctxConflict = new PassContext("ConflictSample", conflict);
		ctxConflict.beginPass("ElixirASTBuilder", SemanticLegality.PHASE_BUILDER, PassScope.Core);
		expectThrows("managed receiver inside EReceiverEffect", () -> PhaseLegalityValidator.validateBoundary(ctxConflict, BuilderOutput),
			"managed receivers are illegal in EReceiverEffect");

		var missingRepresentation = wrapInModule("MissingRepSample", [
			makeAST(EReceiverEffect({
				receiver: {varId: 1, name: "items"},
				operation: makeAST(EVar("op"), pos),
				resultShape: UpdatedReceiver,
				valueProjection: ReceiverValue,
				writeback: Always
			}), pos)
		]);
		var ctxMissingRep = new PassContext("MissingRepSample", missingRepresentation);
		ctxMissingRep.beginPass("ElixirASTBuilder", SemanticLegality.PHASE_BUILDER, PassScope.Core);
		var missingRepMsg = expectThrows("missing representation inside EReceiverEffect",
			() -> PhaseLegalityValidator.validateBoundary(ctxMissingRep, BuilderOutput), "missing explicit receiver representation");
		assertContains(missingRepMsg, "representation=<missing>", "missing representation diagnostic does not forge persistent");

		// 3. Malformed EReceiverEffect payloads fail closed.
		var nullPayload = wrapInModule("NullEffectSample", [makeAST(EReceiverEffect(null), pos)]);
		var ctxMalformed = new PassContext("NullEffectSample", nullPayload);
		ctxMalformed.beginPass("ElixirASTBuilder", SemanticLegality.PHASE_BUILDER, PassScope.Core);
		expectThrows("null EReceiverEffect payload", () -> PhaseLegalityValidator.validateBoundary(ctxMalformed, BuilderOutput),
			"EReceiverEffect payload is null");

		var emptyReceiver = wrapInModule("EmptyReceiverSample", [
			makeAST(EReceiverEffect({
				receiver: {varId: 1, name: ""},
				operation: makeAST(EVar("op"), pos),
				resultShape: UpdatedReceiver,
				valueProjection: ReceiverValue,
				writeback: Always,
				representation: Persistent,
				producer: "TestPhaseLegality.emptyReceiver"
			}), pos)
		]);
		var ctxEmptyReceiver = new PassContext("EmptyReceiverSample", emptyReceiver);
		ctxEmptyReceiver.beginPass("ElixirASTBuilder", SemanticLegality.PHASE_BUILDER, PassScope.Core);
		expectThrows("empty EReceiverEffect receiver name with writeback", () -> PhaseLegalityValidator.validateBoundary(ctxEmptyReceiver, BuilderOutput),
			"requires a non-empty receiver name");

		// Non-writeback receiver effects (e.g. static setters / non-lvalue projections) may leave receiver.name empty.
		var noWritebackEmptyReceiver = wrapInModule("NoWritebackEmptyReceiverSample", [
			makeAST(EReceiverEffect({
				receiver: {varId: -1, name: ""},
				operation: makeAST(EVar("op"), pos),
				resultShape: UpdatedReceiver,
				valueProjection: ReceiverLength,
				writeback: Never,
				representation: Persistent,
				producer: "TestPhaseLegality.noWritebackEmptyReceiver"
			}), pos)
		]);
		var ctxNoWriteback = new PassContext("NoWritebackEmptyReceiverSample", noWritebackEmptyReceiver);
		var noWritebackReport = PhaseLegalityValidator.validateBoundary(ctxNoWriteback, BuilderOutput);
		assertEquals(0, noWritebackReport.hardViolations.length, "writeback=Never permits empty receiver name");

		// 4. Unauthorized new raw construction fails closed immediately.
		var unauthorizedRaw = wrapInModule("BadRawSample", [
			makeRawAST("foo()", InvalidOrdinaryLowering("MyCustomPass", "printed AST into raw text"), pos)
		]);
		var ctxBadRaw = new PassContext("BadRawSample", unauthorizedRaw);
		ctxBadRaw.beginPass("MyCustomPass", "core-lowering", PassScope.Core);
		var badRawMsg = expectThrows("unauthorized ordinary raw lowering",
			() -> PhaseLegalityValidator.validateBoundary(ctxBadRaw, PhaseBoundary("core-lowering")), "invalid-ordinary-lowering");
		assertContains(badRawMsg, "pass=MyCustomPass", "unauthorized raw diagnostic names pass");
		assertContains(badRawMsg, "producer=MyCustomPass", "unauthorized raw diagnostic names producer");
		expectThrows("assertPrePrinterLegal catches InvalidOrdinaryLowering", () -> PhaseLegalityValidator.assertPrePrinterLegal(ctxBadRaw),
			"invalid-ordinary-lowering");

		// 5. Malformed ValidatedExternalSource without validation contract fails closed.
		var badExternal = wrapInModule("BadExternalSample", [makeRawAST("raw_dsl()", ValidatedExternalSource("ExternalDsl", ""), pos)]);
		var ctxBadExternal = new PassContext("BadExternalSample", badExternal);
		expectThrows("missing validation contract on ValidatedExternalSource", () -> PhaseLegalityValidator.validateBoundary(ctxBadExternal, PrePrinter),
			"missing its validation contract");
	}

	static function testPositiveRawAuthorityNotTextInferred():Void {
		var pos = Context.currentPos();
		var ast = wrapInModule("PositiveRawSample", [
			makeRawAST("Process.self()", ExplicitUserInjection("ElixirCompiler.targetCodeInjection"), pos),
			makeRawAST("assigns.user", ValidatedExternalSource("HeexFragmentBuilder.eexTag", "heex-eex-expression"), pos)
		]);
		var ctx = new PassContext("PositiveRawSample", ast);
		ctx.beginPass("ElixirASTBuilder", SemanticLegality.PHASE_BUILDER, PassScope.Core);

		var report = PhaseLegalityValidator.validateBoundary(ctx, PrePrinter, {rejectUnclassifiedRaw: true});
		assertEquals(0, report.hardViolations.length, "explicit-user and validated-external raw authorities are legal");
		assertEquals(0, report.debtReports.length, "authorized raw boundaries do not generate debt reports");
		assertEquals(1, report.inventory.countsByRawClass.get(RawAuthorityClass.ExplicitUserInjection), "explicit-user raw counted");
		assertEquals(1, report.inventory.countsByRawClass.get(RawAuthorityClass.ValidatedExternalSource), "validated-external raw counted");
		PhaseLegalityValidator.assertPrePrinterLegal(ctx);

		// Raw content that looks like __elixir__ or HEEx MUST NOT be inferred as authorized without metadata.
		var deceptiveText = wrapInModule("TextNotInferredSample", [makeAST(ERaw('__elixir__("Phoenix.LiveView.Heex")'), pos)]);
		var ctxDeceptive = new PassContext("TextNotInferredSample", deceptiveText);
		var deceptiveReport = PhaseLegalityValidator.evaluateBoundary(ctxDeceptive, PrePrinter);
		assertEquals(1, deceptiveReport.inventory.countsByRawClass.get(RawAuthorityClass.UnclassifiedLegacy),
			"raw authority is never inferred from target text");
		assertEquals(null, deceptiveReport.inventory.countsByRawClass.get(RawAuthorityClass.ExplicitUserInjection),
			"text mentioning __elixir__ is not inferred as ExplicitUserInjection");
	}

	static function testDynamicLegalityPredicates():Void {
		var pos = Context.currentPos();
		var persistentContract = SemanticLegality.contractFor(PersistentReceiverEffect);
		assertEquals(PhaseLegalityStatus.Legal, SemanticLegality.evaluatePhaseStatus(persistentContract, SemanticLegality.PHASE_BUILDER, false),
			"persistent receiver effect is legal at builder");
		assertEquals(PhaseLegalityStatus.Legal, SemanticLegality.evaluatePhaseStatus(persistentContract, "bootstrap", false),
			"persistent receiver effect is legal in bootstrap before its owner");
		assertEquals(PhaseLegalityStatus.Illegal, SemanticLegality.evaluatePhaseStatus(persistentContract, "bootstrap", true),
			"persistent receiver effect is illegal immediately after its single owner");
		assertEquals(PhaseLegalityStatus.Illegal, SemanticLegality.evaluatePhaseStatus(persistentContract, "core-lowering", false),
			"persistent receiver effect is illegal in post-bootstrap phases");
		assertEquals(PhaseLegalityStatus.Illegal, SemanticLegality.evaluatePhaseStatus(persistentContract, SemanticLegality.PHASE_PRE_PRINTER, false),
			"persistent receiver effect is illegal at pre-printer");

		var persistentTree = wrapInModule("DynamicPredicateSample", [receiverEffect("acc", Persistent, pos)]);
		var ctxPersistent = new PassContext("DynamicPredicateSample", persistentTree);
		var beforeReport = PhaseLegalityValidator.validateBoundary(ctxPersistent, BeforeOwner(SemanticLegality.OWNER_RECEIVER_EFFECT, "bootstrap"));
		assertEquals(0, beforeReport.hardViolations.length, "persistent EReceiverEffect is legal immediately before its single owner");
		expectThrows("persistent EReceiverEffect is illegal in core-lowering",
			() -> PhaseLegalityValidator.validateBoundary(ctxPersistent, PhaseBoundary("core-lowering")), "family=persistent-receiver-effect");

		// Managed operation is legal in core-lowering, illegal in hxx-heex and pre-printer.
		var managedNode = makeASTWithMeta(EVar("managed_cell"), {managedOperationKind: "managed_put"}, pos);
		var managedTree = wrapInModule("ManagedPhaseSample", [managedNode]);
		var ctxManaged = new PassContext("ManagedPhaseSample", managedTree);
		var coreReport = PhaseLegalityValidator.validateBoundary(ctxManaged, PhaseBoundary("core-lowering"));
		assertEquals(0, coreReport.hardViolations.length, "managed operation is legal through core-lowering");
		expectThrows("managed operation past core-lowering", () -> PhaseLegalityValidator.validateBoundary(ctxManaged, PhaseBoundary("hxx-heex")),
			"family=managed-operation");
		expectThrows("assertPrePrinterLegal catches unresolved managed operation", () -> PhaseLegalityValidator.assertPrePrinterLegal(ctxManaged),
			"family=managed-operation");
	}

	static function testCachedVersusForcedRecomputedInventory():Void {
		var pos = Context.currentPos();
		var firstTree = wrapInModule("CacheSample", [makeRawAST("a()", ExplicitUserInjection("UserA"), pos)]);
		var secondTree = wrapInModule("CacheSample", [
			makeRawAST("a()", ExplicitUserInjection("UserA"), pos),
			makeRawAST("b()", ExplicitUserInjection("UserB"), pos)
		]);

		var ctx = new PassContext("CacheSample", firstTree, true);
		var initialReport = PhaseLegalityValidator.evaluateBoundary(ctx, BuilderOutput);
		assertTrue(ctx.analyses.isCached(PhaseLegalityValidator.INVENTORY_ANALYSIS_ID), "family inventory is cached in AnalysisManager");
		assertEquals(1, initialReport.inventory.occurrences.length, "initial inventory records one occurrence");

		// Unchanged outcome retains cached inventory and passes differential check.
		ctx.beginPass("noop-pass", "bootstrap", PassScope.Core);
		ctx.finish({ast: firstTree, change: Unchanged, preservedAnalyses: []});
		assertTrue(ctx.analyses.isCached(PhaseLegalityValidator.INVENTORY_ANALYSIS_ID), "Unchanged preserves cached inventory");
		var cachedReport = PhaseLegalityValidator.evaluateBoundary(ctx, PhaseBoundary("bootstrap"));
		assertEquals(1, cachedReport.inventory.occurrences.length, "cached read matches forced recomputation");

		// Replacing tree without advancing revision triggers stale-cache detection under validateAnalysisCache=true.
		ctx.analyses.retainRevision(secondTree);
		expectThrows("stale family inventory detected", () -> PhaseLegalityValidator.evaluateBoundary(ctx, PhaseBoundary("bootstrap")), "returned stale data");

		// Explicit forced recomputation refreshes cleanly.
		var refreshed = PhaseLegalityValidator.evaluateBoundary(ctx, PhaseBoundary("bootstrap"), null, true);
		assertEquals(2, refreshed.inventory.occurrences.length, "forced recomputation sees updated inventory");

		// Changed outcome without preservation invalidates cached inventory.
		ctx.beginPass("mutating-pass", "core-lowering", PassScope.Core);
		ctx.finish({ast: firstTree, change: Changed, preservedAnalyses: []});
		assertFalse(ctx.analyses.isCached(PhaseLegalityValidator.INVENTORY_ANALYSIS_ID), "Changed without preservation invalidates inventory");
	}

	static function testReusesFunctionResultInvariant():Void {
		var pos = Context.currentPos();
		var fnMeta:ElixirMetadata = {
			functionResultContract: FunctionResultContract.Value,
			functionResultMayBeNil: false,
			functionResultContractId: "ResultSample.compute/0"
		};
		var validTree = makeAST(EModule("ResultSample", [], [
			makeASTWithMeta(EDef("compute", [], null, makeAST(EInteger(42), pos)), fnMeta, pos)
		]), pos);
		var degradedTree = makeAST(EModule("ResultSample", [], [
			makeASTWithMeta(EDef("compute", [], null, makeAST(EBlock([]), pos)), fnMeta, pos)
		]), pos);

		var initialStates = FunctionResultInvariant.capture(validTree, "ResultSample");
		var degradedStates = FunctionResultInvariant.validateTransition(degradedTree, "ResultSample", "SimulatedDropPass", initialStates);

		var ctx = new PassContext("ResultSample", degradedTree);
		ctx.beginPass("SimulatedDropPass", "final-hygiene", PassScope.Core);
		var report = PhaseLegalityValidator.evaluateBoundary(ctx, PhaseBoundary("final-hygiene"), {
			functionResultStates: degradedStates
		});
		assertEquals(1, report.inventory.authoredResultCount, "authored non-Void function counted in inventory");
		assertEquals(1, report.hardViolations.length, "degraded FunctionResultInvariant surfaces as AuthoredResultContract violation");
		assertEquals(SemanticFamilyId.AuthoredResultContract, report.hardViolations[0].familyId, "violation family is AuthoredResultContract");
		assertEquals("SimulatedDropPass", report.hardViolations[0].passId, "degrading pass attribution is preserved");
	}

	static function testDefaultBuildFailClosedAndMetadataPreservation():Void {
		var pos = Context.currentPos();

		// 1. Default builds (ReceiverEffectLoweringTransforms.pass without legality defines)
		// must fail closed on Managed representation and malformed EReceiverEffect payloads
		// instead of silently lowering them into persistent variable rebinding.
		var managedTree = wrapInModule("DefaultManagedSample", [receiverEffect("shared_ref", Managed, pos)]);
		expectThrows("ReceiverEffectLoweringTransforms rejects Managed receiver in default build", () -> ReceiverEffectLoweringTransforms.pass(managedTree),
			"managed receivers are illegal in EReceiverEffect");

		var malformedTree = wrapInModule("DefaultMalformedSample", [makeAST(EReceiverEffect(null), pos)]);
		expectThrows("ReceiverEffectLoweringTransforms rejects null EReceiverEffect in default build",
			() -> ReceiverEffectLoweringTransforms.pass(malformedTree), "EReceiverEffect payload is null");

		// 2. ERaw carrying managedOperationKind must NOT shadow ManagedOperation accounting or rejection.
		var rawWithManaged = makeRawAST("managed_op()", ExplicitUserInjection("UserRaw"), pos);
		rawWithManaged.metadata.managedOperationKind = "managed_get";
		var shadowedTree = wrapInModule("RawManagedSample", [rawWithManaged]);
		var ctxShadowed = new PassContext("RawManagedSample", shadowedTree);
		var shadowedReport = PhaseLegalityValidator.evaluateBoundary(ctxShadowed, PrePrinter);
		assertEquals(1, shadowedReport.inventory.countsByFamily.get(SemanticFamilyId.RawAuthorityFamily), "ERaw still counts under RawAuthorityFamily");
		assertEquals(1, shadowedReport.inventory.countsByFamily.get(SemanticFamilyId.ManagedOperation),
			"ERaw carrying managedOperationKind is not shadowed out of ManagedOperation");
		expectThrows("assertPrePrinterLegal rejects ERaw carrying managedOperationKind", () -> PhaseLegalityValidator.assertPrePrinterLegal(ctxShadowed),
			"family=managed-operation");

		// 3. Shared structural traversal preserves EReceiverEffect.representation and producer across child rewrites.
		var transformedManaged = ElixirASTTransformer.transformNode(receiverEffect("shared_ref", Managed, pos, "TestProducer"), node -> switch (node.def) {
			case EVar("op"): makeASTWithMeta(EVar("op_renamed"), node.metadata, node.pos);
			default: node;
		});
		switch (transformedManaged.def) {
			case EReceiverEffect(effect):
				assertEquals(ReceiverRepresentation.Managed, effect.representation, "transformNode preserves EReceiverEffect.representation");
				assertEquals("TestProducer", effect.producer, "transformNode preserves EReceiverEffect.producer");
			default:
				throw "Expected EReceiverEffect after transformNode";
		}

		// 3b. Request-local collision-aware temp allocation, deterministic repeat lowering, and
		// throw/raise/pin/use/receive-timeout positions leave zero surviving EReceiverEffect markers
		// and hoist preludes before the enclosing expression.
		var pairEffect = makeAST(EReceiverEffect({
			receiver: {varId: 7, name: "items"},
			operation: makeAST(ETuple([makeAST(EVar("items"), pos), makeAST(EInteger(1), pos)]), pos),
			resultShape: UpdatedReceiverAndValue,
			valueProjection: CompanionValue,
			writeback: Always,
			representation: Persistent,
			producer: "TestPhaseLegality.pairEffect"
		}), pos);
		var collisionTree = wrapInModule("CollisionSample", [
			makeAST(EMatch(PVar("reflaxe_receiver_value_0"), makeAST(EInteger(99), pos)), pos),
			makeAST(EThrow(pairEffect), pos),
			makeAST(ERaise(pairEffect, pairEffect), pos),
			makeAST(EPin(pairEffect), pos),
			makeAST(EUse("SampleMod", [pairEffect]), pos),
			makeAST(EReceive([], {
				timeout: pairEffect,
				body: makeAST(ENil, pos)
			}), pos)
		]);
		var loweredFirst = ReceiverEffectLoweringTransforms.pass(collisionTree, false, SemanticLegality.OWNER_RECEIVER_EFFECT, "bootstrap",
			new PassContext("CollisionSample", collisionTree));
		var loweredSecond = ReceiverEffectLoweringTransforms.pass(collisionTree, false, SemanticLegality.OWNER_RECEIVER_EFFECT, "bootstrap",
			new PassContext("CollisionSample", collisionTree));
		assertEquals(0, PhaseLegalityValidator.countReceiverEffects(loweredFirst), "throw/raise/pin/use/receive-timeout lowering leaves zero markers");
		assertEquals(reflaxe.elixir.ast.ElixirASTStructuralDigest.digest(loweredFirst), reflaxe.elixir.ast.ElixirASTStructuralDigest.digest(loweredSecond),
			"request-local lowering is deterministic across repeated invocations");
		var firstCtxAfter = new PassContext("CollisionSample", loweredFirst);
		firstCtxAfter.beginPass(SemanticLegality.OWNER_RECEIVER_EFFECT, "bootstrap", PassScope.Core);
		PhaseLegalityValidator.assertNoReceiverEffects(firstCtxAfter, false);
		var loweredPrinted = reflaxe.elixir.ast.ElixirASTPrinter.printAST(loweredFirst);
		assertContains(loweredPrinted, "reflaxe_receiver_value_1", "collision-aware allocator skips existing reflaxe_receiver_value_0");
		assertEquals(1, loweredPrinted.split("reflaxe_receiver_value_0").length - 1,
			"existing reflaxe_receiver_value_0 binding is never rebound or shadowed by lowering");
		assertTrue(loweredPrinted.indexOf("reflaxe_receiver_value_1") < loweredPrinted.indexOf("throw("), "throw prelude evaluates before throw expression");
		assertTrue(loweredPrinted.indexOf("reflaxe_receiver_value_2") < loweredPrinted.indexOf("raise "), "raise prelude evaluates before raise expression");
		assertTrue(loweredPrinted.indexOf("reflaxe_receiver_value_4") < loweredPrinted.indexOf("^reflaxe_receiver_value_4"),
			"pin prelude evaluates before pinned expression");
		assertTrue(loweredPrinted.indexOf("reflaxe_receiver_value_5") < loweredPrinted.indexOf("use SampleMod"), "use prelude evaluates before use expression");
		assertTrue(loweredPrinted.indexOf("reflaxe_receiver_value_6") < loweredPrinted.indexOf("after"),
			"receive timeout prelude evaluates before receive after clause");
		var traceLine = PhaseLegalityValidator.formatReceiverEffectTrace("CollisionSample", "builder", "ElixirASTBuilder", "builder", collisionTree);
		assertContains(traceLine, "count=6", "receiver trace counts all markers");
		assertContains(traceLine, "TestPhaseLegality.pairEffect=6", "receiver trace attributes producers");

		// 4. CallExprBuilder.unwrapDef preserves inner RawAuthority and does not forge ExplicitUserInjection.
		var debtRaw = makeRawAST("legacy_expr()", MigrationDebt("LegacyProducer", "haxe.elixir.codex-75i.4"), pos);
		var wrapperMeta:ElixirMetadata = {};
		var unwrapped = CallExprBuilder.unwrapDef(debtRaw, wrapperMeta);
		var wrappedNode = makeASTWithMeta(unwrapped, wrapperMeta, pos);
		var wrappedClass = SemanticLegality.classifyRawAuthority(wrappedNode.metadata.rawAuthority);
		assertEquals(RawAuthorityClass.MigrationDebt, wrappedClass.classId, "unwrapDef preserves MigrationDebt rawAuthority");
		assertEquals("LegacyProducer", wrappedClass.producer, "unwrapDef preserves original raw producer");

		var unclassifiedRaw = makeAST(ERaw("unclassified_expr()"), pos);
		var unclassifiedMeta:ElixirMetadata = {};
		CallExprBuilder.unwrapDef(unclassifiedRaw, unclassifiedMeta);
		assertEquals(null, unclassifiedMeta.rawAuthority, "unwrapDef never forges ExplicitUserInjection for unclassified ERaw");

		// 5. Shared ElixirAST.unwrapASTDef preserves ExplicitUserInjection and managedOperationKind.
		var userRawWithManaged = makeRawAST("1 + 1", ExplicitUserInjection("CallExprBuilder.targetCodeInjection"), pos);
		userRawWithManaged.metadata.managedOperationKind = "managed_call";
		var returnMeta:ElixirMetadata = {fromReturn: true};
		reflaxe.elixir.ast.ElixirAST.unwrapASTDef(userRawWithManaged, returnMeta);
		var returnClass = SemanticLegality.classifyRawAuthority(returnMeta.rawAuthority);
		assertEquals(RawAuthorityClass.ExplicitUserInjection, returnClass.classId, "unwrapASTDef preserves ExplicitUserInjection across return unwrap");
		assertEquals("managed_call", returnMeta.managedOperationKind, "unwrapASTDef preserves managedOperationKind across return unwrap");
		assertEquals(true, returnMeta.fromReturn, "unwrapASTDef preserves existing target metadata fields");
	}

	static function wrapInModule(name:String, body:Array<ElixirAST>):ElixirAST {
		var pos = Context.currentPos();
		return makeAST(EModule(name, [], [makeAST(EDef("run", [], null, makeAST(EBlock(body), pos)), pos)]), pos);
	}

	static function receiverEffect(name:String, representation:ReceiverRepresentation, pos:Position, ?producer:String):ElixirAST {
		return makeAST(EReceiverEffect({
			receiver: {varId: 1, name: name},
			operation: makeAST(EVar("op"), pos),
			resultShape: UpdatedReceiver,
			valueProjection: ReceiverValue,
			writeback: Always,
			representation: representation,
			producer: producer != null ? producer : "ElixirASTBuilder.receiverEffect"
		}), pos);
	}

	static function expectThrows(label:String, operation:Void->Void, expectedMessage:String):String {
		try {
			operation();
		} catch (err:haxe.macro.Error) {
			var message = err.message;
			if (message.indexOf(expectedMessage) < 0)
				throw '$label produced the wrong diagnostic: $message';
			return message;
		} catch (err:haxe.Exception) {
			var message = err.message;
			if (message.indexOf(expectedMessage) < 0)
				throw '$label produced the wrong diagnostic: $message';
			return message;
		}
		throw '$label did not fail';
	}

	static function assertContains(haystack:String, needle:String, label:String):Void {
		if (haystack.indexOf(needle) < 0)
			throw '$label: expected "$needle" in "$haystack"';
	}

	static function assertTrue(condition:Bool, label:String):Void {
		if (!condition)
			throw label;
	}

	static function assertFalse(condition:Bool, label:String):Void {
		assertTrue(!condition, label);
	}

	static function assertEquals<T>(expected:T, actual:T, label:String):Void {
		if (expected != actual)
			throw '$label: expected $expected, got $actual';
	}
}
#end
