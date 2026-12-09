package reflaxe.elixir.ast.validation;

#if (macro || reflaxe_runtime)
import haxe.macro.Expr.Position;
import reflaxe.elixir.ast.AnalysisManager.AnalysisDefinition;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.FunctionResultContract;
import reflaxe.elixir.ast.ElixirAST.ReceiverEffectData;
import reflaxe.elixir.ast.ElixirAST.ReceiverRepresentation;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.PassContext;
import reflaxe.elixir.ast.SemanticLegality;
import reflaxe.elixir.ast.SemanticLegality.PhaseLegalityStatus;
import reflaxe.elixir.ast.SemanticLegality.RawAuthorityClass;
import reflaxe.elixir.ast.SemanticLegality.SemanticFamilyContract;
import reflaxe.elixir.ast.SemanticLegality.SemanticFamilyId;
import reflaxe.elixir.ast.validation.FunctionResultInvariant.FunctionResultState;

using StringTools;

/** Bounded pipeline checkpoints where phase legality is evaluated. */
enum LegalityCheckpoint {
	BuilderOutput;
	BeforeOwner(ownerId:String, phase:String);
	AfterOwner(ownerId:String, phase:String);
	PhaseBoundary(phase:String);
	PrePrinter;
}

/** Severity of one legality observation. */
enum abstract LegalitySeverity(String) from String to String {
	var Error = "error";
	var ReportOnly = "report-only";
}

/** One recorded occurrence of an admitted semantic or authority family in an AST. */
typedef FamilyOccurrence = {
	final familyId:SemanticFamilyId;
	final nodePath:String;
	final pos:Null<Position>;
	final actualSummary:String;
	final producer:String;
	final rawClass:Null<RawAuthorityClass>;
	final rawTrackingId:Null<String>;
	final malformedReason:Null<String>;
	final managedConflict:Bool;
	final isInterpolationDebt:Bool;
}

/** Request-local cached inventory of admitted semantic and raw-authority families. */
typedef SemanticFamilyInventory = {
	final occurrences:Array<FamilyOccurrence>;
	final countsByFamily:Map<String, Int>;
	final countsByRawClass:Map<String, Int>;
	final countsByProducer:Map<String, Int>;
	final authoredResultCount:Int;
}

/** Actionable diagnostic emitted for a legality violation or report-only debt item. */
typedef LegalityDiagnostic = {
	final severity:LegalitySeverity;
	final passId:String;
	final phase:String;
	final checkpoint:String;
	final familyId:SemanticFamilyId;
	final nodePath:String;
	final pos:Null<Position>;
	final expectedLegality:String;
	final actualSummary:String;
	final producer:String;
	final remediation:String;
}

/** Optional validation controls for focused tests and strict raw-authority gates. */
typedef LegalityValidationOptions = {
	/** When true, unclassified legacy `ERaw` nodes fail closed instead of staying report-only. */
	@:optional final rejectUnclassifiedRaw:Bool;

	/** Optional custom contract table (defaults to `SemanticLegality.defaultContracts()`). */
	@:optional final contracts:Array<SemanticFamilyContract>;

	/** Optional prior authored-result state captured via `FunctionResultInvariant`. */
	@:optional final functionResultStates:Map<String, FunctionResultState>;

	/** When true (used by compiler pipelines), emit `Context.error` with exact `pos` instead of throwing. */
	@:optional final reportViaCompilerError:Bool;
}

/** Result of evaluating phase legality at one bounded checkpoint. */
typedef LegalityReport = {
	final checkpoint:String;
	final phase:String;
	final passId:String;
	final inventory:SemanticFamilyInventory;
	final hardViolations:Array<LegalityDiagnostic>;
	final debtReports:Array<LegalityDiagnostic>;
}

/**
 * Evaluates phase legality and raw-authority contracts at bounded pipeline points.
 *
 * WHAT
 * - Computes a request-local `SemanticFamilyInventory` cached in `PassContext.analyses`
 *   so repeated reads at the same AST revision reuse the inventory and differential
 *   analysis validation (`-D reflaxe_elixir_validate_analysis_cache`) can prove
 *   freshness against forced recomputation.
 * - Checks only admitted correctness-bearing families at bounded checkpoints:
 *   builder output, before/after owners, phase boundaries, and pre-printer.
 * - Fails closed on established correctness bugs: unresolved `EReceiverEffect` at
 *   pre-printer or after `ReceiverEffectLowering`, malformed receiver-effect
 *   payloads, persistent-versus-managed representation conflicts, unresolved
 *   managed operations past their owner, and `InvalidOrdinaryLowering` or malformed
 *   `RawAuthority` records.
 * - Attributes existing `MigrationDebt`, unclassified legacy `ERaw`, and
 *   interpolation debt report-only so unresolved legacy sites stay visible without
 *   breaking ordinary builds before their owners migrate.
 * - Reuses `FunctionResultInvariant` for authored non-Void result contracts instead
 *   of duplicating tail-expression rules.
 *
 * WHY
 * - Whole-tree legality validation after all 578 passes would regress compile speed,
 *   while leaving semantic markers unchecked lets invalid nodes escape to later
 *   passes or the printer.
 * - Bounded checkpoints plus cached inventories keep normal builds fast and provide
 *   exact pass, phase, node-path, source-position, producer, and remediation facts
 *   when a boundary fails.
 *
 * HOW
 * - `assertPrePrinterLegal()` performs a zero-allocation fast scan on clean trees
 *   in normal builds and builds full diagnostics only when a violation occurs.
 * - `validateBoundary()` evaluates the full contract matrix via `INVENTORY_ANALYSIS`
 *   for opt-in validation (`-D reflaxe_elixir_validate_legality`), inventory reports
 *   (`-D reflaxe_elixir_raw_authority_report=<path>`), and focused tests.
 */
class PhaseLegalityValidator {
	public static inline final INVENTORY_ANALYSIS_ID = "semantic-family-inventory";

	/** Cached request-local analysis definition registered on `PassContext.analyses`. */
	public static final INVENTORY_ANALYSIS:AnalysisDefinition<SemanticFamilyInventory> = {
		id: INVENTORY_ANALYSIS_ID,
		dependencies: [],
		compute: computeInventory,
		equals: inventoriesEqual
	};

	/** Compute a deterministic semantic-family inventory for `ast`. */
	public static function computeInventory(ast:ElixirAST):SemanticFamilyInventory {
		var occurrences:Array<FamilyOccurrence> = [];
		var countsByFamily = new Map<String, Int>();
		var countsByRawClass = new Map<String, Int>();
		var countsByProducer = new Map<String, Int>();
		var authoredResultCount = 0;

		visitWithPath(ast, "", function(node:ElixirAST, nodePath:String):Void {
			if (node.metadata != null && node.metadata.functionResultContract == FunctionResultContract.Value) {
				switch (node.def) {
					case EDef(_, _, _, _) | EDefp(_, _, _, _):
						authoredResultCount++;
						increment(countsByFamily, SemanticFamilyId.AuthoredResultContract);
					default:
				}
			}

			switch (node.def) {
				case EReceiverEffect(effect):
					var malformed = SemanticLegality.checkReceiverEffectPayload(effect);
					var managedConflict = SemanticLegality.isManagedReceiverConflict(effect, node.metadata);
					var effectProducer = receiverEffectProducer(effect);
					increment(countsByFamily, SemanticFamilyId.PersistentReceiverEffect);
					increment(countsByProducer, effectProducer);
					occurrences.push({
						familyId: PersistentReceiverEffect,
						nodePath: nodePath,
						pos: node.pos,
						actualSummary: summarizeReceiverEffect(effect, node.metadata),
						producer: effectProducer,
						rawClass: null,
						rawTrackingId: null,
						malformedReason: malformed,
						managedConflict: managedConflict,
						isInterpolationDebt: false
					});

				case ERaw(_):
					var classification = SemanticLegality.classifyRawAuthority(node.metadata != null ? node.metadata.rawAuthority : null);
					increment(countsByFamily, SemanticFamilyId.RawAuthorityFamily);
					increment(countsByRawClass, classification.classId);
					increment(countsByProducer, classification.producer);
					occurrences.push({
						familyId: RawAuthorityFamily,
						nodePath: nodePath,
						pos: node.pos,
						actualSummary: summarizeRawAuthority(classification),
						producer: classification.producer,
						rawClass: classification.classId,
						rawTrackingId: classification.trackingId,
						malformedReason: classification.contractError,
						managedConflict: false,
						isInterpolationDebt: classification.isInterpolationDebt
					});
					if (classification.isInterpolationDebt) {
						increment(countsByFamily, SemanticFamilyId.StructuralInterpolation);
						occurrences.push({
							familyId: StructuralInterpolation,
							nodePath: nodePath,
							pos: node.pos,
							actualSummary: 'ERaw interpolation debt (${classification.producer}, tracking=${classification.trackingId})',
							producer: classification.producer,
							rawClass: classification.classId,
							rawTrackingId: classification.trackingId,
							malformedReason: null,
							managedConflict: false,
							isInterpolationDebt: true
						});
					}

				default:
			}

			// Check ManagedOperation orthogonally so an ERaw carrying managedOperationKind
			// cannot hide a managed operation behind raw-authority classification.
			if (node.metadata != null
				&& node.metadata.managedOperationKind != null
				&& node.metadata.managedOperationKind.trim().length > 0) {
				switch (node.def) {
					case EReceiverEffect(_):
						// Already accounted as a persistent-vs-managed conflict on EReceiverEffect.
					default:
						increment(countsByFamily, SemanticFamilyId.ManagedOperation);
						occurrences.push({
							familyId: ManagedOperation,
							nodePath: nodePath,
							pos: node.pos,
							actualSummary: 'ManagedOperation(${node.metadata.managedOperationKind})',
							producer: "managed-representation-builder",
							rawClass: null,
							rawTrackingId: null,
							malformedReason: null,
							managedConflict: false,
							isInterpolationDebt: false
						});
				}
			}
		});

		return {
			occurrences: occurrences,
			countsByFamily: countsByFamily,
			countsByRawClass: countsByRawClass,
			countsByProducer: countsByProducer,
			authoredResultCount: authoredResultCount
		};
	}

	/** Semantic equality used by `AnalysisManager` cached-versus-fresh differential checks. */
	public static function inventoriesEqual(left:SemanticFamilyInventory, right:SemanticFamilyInventory):Bool {
		if (left == right)
			return true;
		if (left == null || right == null)
			return false;
		if (left.authoredResultCount != right.authoredResultCount)
			return false;
		if (left.occurrences.length != right.occurrences.length)
			return false;
		if (!intMapsEqual(left.countsByFamily, right.countsByFamily))
			return false;
		if (!intMapsEqual(left.countsByRawClass, right.countsByRawClass))
			return false;
		if (!intMapsEqual(left.countsByProducer, right.countsByProducer))
			return false;

		for (index in 0...left.occurrences.length) {
			var a = left.occurrences[index];
			var b = right.occurrences[index];
			if (a.familyId != b.familyId
				|| a.nodePath != b.nodePath
				|| a.actualSummary != b.actualSummary
				|| a.producer != b.producer
				|| a.rawClass != b.rawClass
				|| a.rawTrackingId != b.rawTrackingId
				|| a.malformedReason != b.malformedReason
				|| a.managedConflict != b.managedConflict
				|| a.isInterpolationDebt != b.isInterpolationDebt)
				return false;
		}
		return true;
	}

	/**
	 * Evaluate phase legality at one bounded checkpoint without throwing.
	 *
	 * Reads the cached `SemanticFamilyInventory` through `passContext.analyses` so
	 * unchanged AST revisions avoid recomputation and `-D reflaxe_elixir_validate_analysis_cache`
	 * verifies cached reads against forced recomputation.
	 */
	public static function evaluateBoundary(passContext:PassContext, checkpoint:LegalityCheckpoint, ?options:LegalityValidationOptions,
			forceRecompute:Bool = false):LegalityReport {
		if (passContext == null)
			throw "PhaseLegalityValidator requires a request-local PassContext";

		var contracts = options != null && options.contracts != null ? options.contracts : SemanticLegality.defaultContracts();
		SemanticLegality.assertValidContracts(contracts);

		var inventory = passContext.analyses.get(INVENTORY_ANALYSIS, forceRecompute);
		var phase = checkpointPhase(checkpoint);
		var checkpointLabel = formatCheckpoint(checkpoint);
		var rejectUnclassifiedRaw = options != null && options.rejectUnclassifiedRaw == true;
		var hardViolations:Array<LegalityDiagnostic> = [];
		var debtReports:Array<LegalityDiagnostic> = [];

		for (occurrence in inventory.occurrences) {
			var contract = SemanticLegality.contractFor(occurrence.familyId, contracts);
			if (contract == null)
				continue;

			switch (occurrence.familyId) {
				case PersistentReceiverEffect:
					if (occurrence.malformedReason != null) {
						hardViolations.push({
							severity: Error,
							passId: passContext.passId,
							phase: phase,
							checkpoint: checkpointLabel,
							familyId: PersistentReceiverEffect,
							nodePath: occurrence.nodePath,
							pos: occurrence.pos,
							expectedLegality: "well-formed persistent EReceiverEffect payload",
							actualSummary: occurrence.actualSummary + " (" + occurrence.malformedReason + ")",
							producer: occurrence.producer,
							remediation: "Populate receiver, operation, resultShape, valueProjection, writeback, and representation at the builder before emitting EReceiverEffect."
						});
						continue;
					}

					if (occurrence.managedConflict) {
						hardViolations.push({
							severity: Error,
							passId: passContext.passId,
							phase: phase,
							checkpoint: checkpointLabel,
							familyId: PersistentReceiverEffect,
							nodePath: occurrence.nodePath,
							pos: occurrence.pos,
							expectedLegality: "persistent receiver representation only (managed receivers are illegal in EReceiverEffect)",
							actualSummary: occurrence.actualSummary,
							producer: occurrence.producer,
							remediation: "Route managed reference receivers through ManagedOperationLowering instead of persistent EReceiverEffect rebinding."
						});
						continue;
					}

					var afterOwner = isAfterOwner(checkpoint, contract.owner);
					var status = SemanticLegality.evaluatePhaseStatus(contract, phase, afterOwner);
					if (status == Illegal) {
						hardViolations.push({
							severity: Error,
							passId: passContext.passId,
							phase: phase,
							checkpoint: checkpointLabel,
							familyId: PersistentReceiverEffect,
							nodePath: occurrence.nodePath,
							pos: occurrence.pos,
							expectedLegality: 'illegal at $checkpointLabel (must be lowered by ${contract.owner} before ${SemanticLegality.PHASE_PRE_PRINTER})',
							actualSummary: occurrence.actualSummary,
							producer: occurrence.producer,
							remediation: 'Lower every EReceiverEffect inside ${contract.owner} and prevent later passes from reintroducing it; never teach ElixirASTPrinter to print it.'
						});
					}

				case ManagedOperation:
					var afterOwner = isAfterOwner(checkpoint, contract.owner);
					var status = SemanticLegality.evaluatePhaseStatus(contract, phase, afterOwner);
					if (status == Illegal) {
						hardViolations.push({
							severity: Error,
							passId: passContext.passId,
							phase: phase,
							checkpoint: checkpointLabel,
							familyId: ManagedOperation,
							nodePath: occurrence.nodePath,
							pos: occurrence.pos,
							expectedLegality: 'illegal at $checkpointLabel (legal only in ${contract.firstPhase}..${contract.lastPhase} before ${contract.owner})',
							actualSummary: occurrence.actualSummary,
							producer: occurrence.producer,
							remediation: 'Consume managed-operation nodes inside ${contract.owner} before ${SemanticLegality.PHASE_PRE_PRINTER}.'
						});
					}

				case RawAuthorityFamily:
					if (occurrence.malformedReason != null || occurrence.rawClass == InvalidOrdinaryLowering) {
						hardViolations.push({
							severity: Error,
							passId: passContext.passId,
							phase: phase,
							checkpoint: checkpointLabel,
							familyId: RawAuthorityFamily,
							nodePath: occurrence.nodePath,
							pos: occurrence.pos,
							expectedLegality: "explicit valid RawAuthority (ExplicitUserInjection or ValidatedExternalSource) for compiler raw boundaries",
							actualSummary: occurrence.actualSummary + (occurrence.malformedReason != null ? " (" + occurrence.malformedReason + ")" : ""),
							producer: occurrence.producer,
							remediation: "Construct structural ElixirAST nodes for ordinary lowering, or attach a valid ExplicitUserInjection / ValidatedExternalSource producer authority."
						});
					} else if (occurrence.rawClass == MigrationDebt) {
						debtReports.push({
							severity: ReportOnly,
							passId: passContext.passId,
							phase: phase,
							checkpoint: checkpointLabel,
							familyId: RawAuthorityFamily,
							nodePath: occurrence.nodePath,
							pos: occurrence.pos,
							expectedLegality: "report-only migration debt until owning structural node replaces ERaw",
							actualSummary: occurrence.actualSummary,
							producer: occurrence.producer,
							remediation: 'Migrate producer "${occurrence.producer}" to structural ElixirAST under ${occurrence.rawTrackingId}.'
						});
					} else if (occurrence.rawClass == UnclassifiedLegacy) {
						var diagnostic:LegalityDiagnostic = {
							severity: rejectUnclassifiedRaw ? Error : ReportOnly,
							passId: passContext.passId,
							phase: phase,
							checkpoint: checkpointLabel,
							familyId: RawAuthorityFamily,
							nodePath: occurrence.nodePath,
							pos: occurrence.pos,
							expectedLegality: rejectUnclassifiedRaw ? "every ERaw must declare explicit producer RawAuthority" : "report-only unclassified legacy ERaw debt",
							actualSummary: occurrence.actualSummary,
							producer: occurrence.producer,
							remediation: "Attach explicit RawAuthority metadata via makeRawAST(...) at the producer or replace with structural ElixirAST."
						};
						if (rejectUnclassifiedRaw)
							hardViolations.push(diagnostic);
						else
							debtReports.push(diagnostic);
					}

				case StructuralInterpolation:
					debtReports.push({
						severity: ReportOnly,
						passId: passContext.passId,
						phase: phase,
						checkpoint: checkpointLabel,
						familyId: StructuralInterpolation,
						nodePath: occurrence.nodePath,
						pos: occurrence.pos,
						expectedLegality: "report-only interpolation debt until structural interpolation node lands",
						actualSummary: occurrence.actualSummary,
						producer: occurrence.producer,
						remediation: "Replace stringInterpolationPass ERaw output with structural interpolation under haxe.elixir.codex-75i.2."
					});

				case AuthoredResultContract:
					// Result diagnostics come directly from FunctionResultInvariant below.
			}
		}

		// Reuse FunctionResultInvariant without duplicating any tail-expression rules.
		if (options != null && options.functionResultStates != null) {
			var resultContract = SemanticLegality.contractFor(AuthoredResultContract, contracts);
			for (state in options.functionResultStates) {
				if (state.problem != null && state.degradedAt != null) {
					hardViolations.push({
						severity: Error,
						passId: state.degradedAt,
						phase: phase,
						checkpoint: checkpointLabel,
						familyId: AuthoredResultContract,
						nodePath: 'function[${state.signature}]',
						pos: state.node != null ? state.node.pos : null,
						expectedLegality: "authored non-Void function must retain a value-producing tail expression",
						actualSummary: '${state.signature}: ${state.problem}',
						producer: resultContract != null ? resultContract.owner : SemanticLegality.OWNER_FUNCTION_RESULT,
						remediation: 'Preserve the authored value carrier inside pass "${state.degradedAt}" instead of dropping or nilling its tail.'
					});
				}
			}
		}

		return {
			checkpoint: checkpointLabel,
			phase: phase,
			passId: passContext.passId,
			inventory: inventory,
			hardViolations: hardViolations,
			debtReports: debtReports
		};
	}

	/** Validate one bounded checkpoint and fail closed on the first hard violation. */
	public static function validateBoundary(passContext:PassContext, checkpoint:LegalityCheckpoint, ?options:LegalityValidationOptions,
			forceRecompute:Bool = false):LegalityReport {
		var report = evaluateBoundary(passContext, checkpoint, options, forceRecompute);
		if (report.hardViolations.length > 0) {
			var first = report.hardViolations[0];
			passContext.addDiagnostic(formatDiagnostic(first));
			failClosed(first, options != null && options.reportViaCompilerError == true);
		}
		return report;
	}

	/**
	 * Fast, zero-allocation pre-printer legality check for normal builds.
	 *
	 * Walks the final tree directly without allocating path strings or maps when
	 * no fail-closed boundary is violated. If any violation is detected, invokes
	 * `validateBoundary(passContext, PrePrinter)` to produce the full actionable
	 * diagnostic with node path, source position, producer, and remediation.
	 */
	public static function assertPrePrinterLegal(passContext:PassContext, reportViaCompilerError:Bool = false):Void {
		if (passContext == null || passContext.ast == null)
			return;
		if (!hasPrePrinterHardViolation(passContext.ast))
			return;
		validateBoundary(passContext, PrePrinter, {reportViaCompilerError: reportViaCompilerError});
	}

	/**
	 * Fast, zero-allocation post-owner check enforcing that zero `EReceiverEffect`
	 * markers survive immediately after `ReceiverEffectLowering` in every build.
	 */
	public static function assertNoReceiverEffects(passContext:PassContext, reportViaCompilerError:Bool = false):Void {
		if (passContext == null || passContext.ast == null)
			return;
		if (!hasAnyReceiverEffect(passContext.ast))
			return;
		validateBoundary(passContext, AfterOwner(SemanticLegality.OWNER_RECEIVER_EFFECT, "bootstrap"), {
			reportViaCompilerError: reportViaCompilerError
		});
	}

	/**
	 * Fail-closed lowering precondition enforced directly by `ReceiverEffectLoweringTransforms`
	 * in every build (including default builds without `-D reflaxe_elixir_validate_legality`).
	 *
	 * Performs a zero-allocation fast scan on clean trees and only computes full
	 * node-path diagnostics when a malformed or `Managed` `EReceiverEffect` is found,
	 * preventing persistent receiver lowering from silently erasing or rebinding it.
	 */
	public static function assertReceiverEffectsLegal(ast:ElixirAST, passId:String, phase:String, reportViaCompilerError:Bool = false):Void {
		if (ast == null || !hasIllegalReceiverEffect(ast))
			return;
		var ctx = new PassContext("<receiver-effect-lowering>", ast);
		ctx.beginPass(passId, phase, reflaxe.elixir.ast.PassApplicability.PassScope.Core);
		validateBoundary(ctx, BeforeOwner(passId, phase), {reportViaCompilerError: reportViaCompilerError});
	}

	/** Defensive single-node check for direct callers of `lowerReceiverEffect`. */
	public static function assertReceiverEffectNodeLegal(effect:Null<ReceiverEffectData>, source:Null<ElixirAST>, passId:String, phase:String,
			reportViaCompilerError:Bool = false):Void {
		var meta = source != null ? source.metadata : null;
		var effectProducer = receiverEffectProducer(effect);
		var malformed = SemanticLegality.checkReceiverEffectPayload(effect);
		if (malformed != null) {
			failClosed({
				severity: Error,
				passId: passId,
				phase: phase,
				checkpoint: 'before-owner:$passId',
				familyId: PersistentReceiverEffect,
				nodePath: source != null ? nodePathSegment(source) : "EReceiverEffect(<null>)",
				pos: source != null ? source.pos : null,
				expectedLegality: "well-formed persistent EReceiverEffect payload",
				actualSummary: summarizeReceiverEffect(effect, meta) + " (" + malformed + ")",
				producer: effectProducer,
				remediation: "Populate receiver, operation, resultShape, valueProjection, writeback, and representation at the builder before emitting EReceiverEffect."
			}, reportViaCompilerError);
			return;
		}
		if (SemanticLegality.isManagedReceiverConflict(effect, meta)) {
			failClosed({
				severity: Error,
				passId: passId,
				phase: phase,
				checkpoint: 'before-owner:$passId',
				familyId: PersistentReceiverEffect,
				nodePath: source != null ? nodePathSegment(source) : "EReceiverEffect(<managed>)",
				pos: source != null ? source.pos : null,
				expectedLegality: "persistent receiver representation only (managed receivers are illegal in EReceiverEffect)",
				actualSummary: summarizeReceiverEffect(effect, meta),
				producer: effectProducer,
				remediation: "Route managed reference receivers through ManagedOperationLowering instead of persistent EReceiverEffect rebinding."
			}, reportViaCompilerError);
		}
	}

	/** Format one legality diagnostic with every required attribution field. */
	public static function formatDiagnostic(diagnostic:LegalityDiagnostic):String {
		var posText = formatPosition(diagnostic.pos);
		return 'Reflaxe.Elixir phase legality ${diagnostic.severity} '
			+ '[family=${diagnostic.familyId} pass=${diagnostic.passId} phase=${diagnostic.phase} checkpoint=${diagnostic.checkpoint}]: '
			+ 'path=${diagnostic.nodePath} pos=$posText '
			+ 'expected="${diagnostic.expectedLegality}" '
			+ 'actual="${diagnostic.actualSummary}" '
			+ 'producer=${diagnostic.producer}. '
			+ 'Remediation: ${diagnostic.remediation}';
	}

	/** Format a deterministic single-line summary for raw-authority and family inventory reports. */
	public static function formatInventorySummary(moduleName:String, report:LegalityReport):String {
		var familyCounts = formatSortedCounts(report.inventory.countsByFamily);
		var rawCounts = formatSortedCounts(report.inventory.countsByRawClass);
		var producerCounts = formatSortedCounts(report.inventory.countsByProducer);
		return '[PhaseLegality] module=$moduleName checkpoint=${report.checkpoint} phase=${report.phase} pass=${report.passId} '
			+ 'hard_violations=${report.hardViolations.length} debt_reports=${report.debtReports.length} '
			+ 'families={$familyCounts} raw_classes={$rawCounts} producers={$producerCounts}';
	}

	/** Append a deterministic inventory line to `reportPath` on sys targets. */
	public static function appendInventoryReport(reportPath:String, moduleName:String, report:LegalityReport):Void {
		#if sys
		if (reportPath == null || reportPath.trim().length == 0)
			return;
		var line = formatInventorySummary(moduleName, report) + "\n";
		var handle = sys.io.File.append(reportPath, false);
		handle.writeString(line);
		handle.close();
		#end
	}

	/** Format a deterministic single-line receiver-effect producer/consumer trace record. */
	public static function formatReceiverEffectTrace(moduleName:String, checkpoint:String, phase:String, passId:String, ast:ElixirAST):String {
		var count = 0;
		var producers = new Map<String, Int>();
		var paths:Array<String> = [];
		visitWithPath(ast, "", function(node:ElixirAST, nodePath:String):Void {
			switch (node.def) {
				case EReceiverEffect(effect):
					count++;
					increment(producers, receiverEffectProducer(effect));
					paths.push(nodePath);
				default:
			}
		});
		var producerSummary = formatSortedCounts(producers);
		return '[ReceiverEffectTrace] module=$moduleName checkpoint=$checkpoint phase=$phase pass=$passId '
			+ 'count=$count producers={$producerSummary} paths=[${paths.join(",")}]';
	}

	/** Count all `EReceiverEffect` markers currently present in `node`. */
	public static function countReceiverEffects(node:ElixirAST):Int {
		if (node == null || node.def == null)
			return 0;
		var count = 0;
		function visit(current:ElixirAST):Void {
			if (current == null || current.def == null)
				return;
			switch (current.def) {
				case EReceiverEffect(_):
					count++;
				default:
			}
			ElixirASTTransformer.iterateAST(current, child -> visit(child));
		}
		visit(node);
		return count;
	}

	/** Append a deterministic receiver-effect per-module summary line to `reportPath` on sys targets. */
	public static function appendReceiverEffectSummary(reportPath:String, moduleName:String, builderCount:Int, afterOwnerCount:Int, registryPasses:Int,
			maxPostOwnerCount:Int):Void {
		#if sys
		if (reportPath == null || reportPath.trim().length == 0)
			return;
		var line = '[ReceiverEffectSummary] module=$moduleName builder_count=$builderCount after_owner_count=$afterOwnerCount '
			+ 'registry_passes=$registryPasses max_post_owner_count=$maxPostOwnerCount\n';
		var handle = sys.io.File.append(reportPath, false);
		handle.writeString(line);
		handle.close();
		#end
	}

	/** Append a deterministic receiver-effect trace line to `reportPath` on sys targets. */
	public static function appendReceiverEffectTrace(reportPath:String, moduleName:String, checkpoint:String, phase:String, passId:String, ast:ElixirAST):Void {
		#if sys
		if (reportPath == null || reportPath.trim().length == 0)
			return;
		var line = formatReceiverEffectTrace(moduleName, checkpoint, phase, passId, ast) + "\n";
		var handle = sys.io.File.append(reportPath, false);
		handle.writeString(line);
		handle.close();
		#end
	}

	static function receiverEffectProducer(effect:Null<ReceiverEffectData>):String {
		return effect != null
			&& effect.producer != null
			&& effect.producer.trim().length > 0 ? effect.producer : "ElixirASTBuilder.receiverEffect";
	}

	static function hasAnyReceiverEffect(node:ElixirAST):Bool {
		if (node == null || node.def == null)
			return false;
		var found = false;
		function check(current:ElixirAST):Void {
			if (found || current == null || current.def == null)
				return;
			switch (current.def) {
				case EReceiverEffect(_):
					found = true;
					return;
				default:
			}
			ElixirASTTransformer.iterateAST(current, child -> check(child));
		}
		check(node);
		return found;
	}

	static function hasIllegalReceiverEffect(node:ElixirAST):Bool {
		if (node == null || node.def == null)
			return false;

		var found = false;
		function check(current:ElixirAST):Void {
			if (found || current == null || current.def == null)
				return;

			switch (current.def) {
				case EReceiverEffect(effect):
					if (SemanticLegality.checkReceiverEffectPayload(effect) != null
						|| SemanticLegality.isManagedReceiverConflict(effect, current.metadata)) {
						found = true;
						return;
					}
				default:
			}

			ElixirASTTransformer.iterateAST(current, child -> check(child));
		}

		check(node);
		return found;
	}

	static function hasPrePrinterHardViolation(node:ElixirAST):Bool {
		if (node == null || node.def == null)
			return false;

		var found = false;
		function check(current:ElixirAST):Void {
			if (found || current == null || current.def == null)
				return;

			if (current.metadata != null
				&& current.metadata.managedOperationKind != null
				&& current.metadata.managedOperationKind.trim().length > 0) {
				found = true;
				return;
			}

			switch (current.def) {
				case EReceiverEffect(_):
					found = true;
					return;
				case ERaw(_):
					if (current.metadata != null && current.metadata.rawAuthority != null) {
						var classification = SemanticLegality.classifyRawAuthority(current.metadata.rawAuthority);
						if (classification.classId == InvalidOrdinaryLowering || classification.contractError != null) {
							found = true;
							return;
						}
					}
				default:
			}

			ElixirASTTransformer.iterateAST(current, child -> check(child));
		}

		check(node);
		return found;
	}

	static function visitWithPath(node:ElixirAST, path:String, visitor:(ElixirAST, String) -> Void):Void {
		if (node == null || node.def == null)
			return;

		var segment = nodePathSegment(node);
		var nextPath = path.length == 0 ? segment : path + "/" + segment;
		visitor(node, nextPath);

		var childIndex = 0;
		ElixirASTTransformer.iterateAST(node, child -> {
			visitWithPath(child, nextPath + "[" + childIndex + "]", visitor);
			childIndex++;
		});
	}

	static function nodePathSegment(node:ElixirAST):String {
		return switch (node.def) {
			case EModule(name, _, _): 'EModule($name)';
			case EDefmodule(name, _): 'EDefmodule($name)';
			case EDef(name, args, _, _): 'EDef($name/${args != null ? args.length : 0})';
			case EDefp(name, args, _, _): 'EDefp($name/${args != null ? args.length : 0})';
			case EDefmacro(name, args, _, _): 'EDefmacro($name/${args != null ? args.length : 0})';
			case EDefmacrop(name, args, _, _): 'EDefmacrop($name/${args != null ? args.length : 0})';
			case EReceiverEffect(effect):
				var receiverName = effect != null
					&& effect.receiver != null
					&& effect.receiver.name != null ? effect.receiver.name : "<missing>";
				'EReceiverEffect($receiverName)';
			case ERaw(_): "ERaw";
			case EBlock(_): "EBlock";
			case EDo(_): "EDo";
			case EIf(_, _, _): "EIf";
			case ECase(_, _): "ECase";
			case ECond(_): "ECond";
			case EFn(_): "EFn";
			default: Type.enumConstructor(node.def);
		};
	}

	static function summarizeReceiverEffect(effect:Null<ReceiverEffectData>, meta:Null<reflaxe.elixir.ast.ElixirAST.ElixirMetadata>):String {
		if (effect == null)
			return "EReceiverEffect(null)";
		var receiverName = effect.receiver != null && effect.receiver.name != null ? effect.receiver.name : "<missing>";
		var rep:String = effect.representation != null ? effect.representation : "<missing>";
		var managedTag = meta != null && meta.managedOperationKind != null ? ' managedOp=${meta.managedOperationKind}' : "";
		var writeback = effect.writeback != null ? Std.string(effect.writeback) : "<missing>";
		return 'EReceiverEffect(receiver=$receiverName representation=$rep writeback=$writeback$managedTag)';
	}

	static function summarizeRawAuthority(classification:SemanticLegality.RawAuthorityClassification):String {
		var tracking = classification.trackingId != null ? ' ref=${classification.trackingId}' : "";
		return 'ERaw(class=${classification.classId} producer=${classification.producer}$tracking)';
	}

	static function checkpointPhase(checkpoint:LegalityCheckpoint):String {
		return switch (checkpoint) {
			case BuilderOutput: SemanticLegality.PHASE_BUILDER;
			case BeforeOwner(_, phase) | AfterOwner(_, phase) | PhaseBoundary(phase): phase;
			case PrePrinter: SemanticLegality.PHASE_PRE_PRINTER;
		};
	}

	static function formatCheckpoint(checkpoint:LegalityCheckpoint):String {
		return switch (checkpoint) {
			case BuilderOutput: "builder-output";
			case BeforeOwner(ownerId, _): 'before-owner:$ownerId';
			case AfterOwner(ownerId, _): 'after-owner:$ownerId';
			case PhaseBoundary(phase): 'phase-boundary:$phase';
			case PrePrinter: "pre-printer";
		};
	}

	static function isAfterOwner(checkpoint:LegalityCheckpoint, ownerId:String):Bool {
		return switch (checkpoint) {
			case AfterOwner(checkpointOwner, _): checkpointOwner == ownerId;
			case PrePrinter: true;
			default: false;
		};
	}

	static function formatPosition(pos:Null<Position>):String {
		if (pos == null)
			return "<unknown>";
		#if macro
		var info = haxe.macro.Context.getPosInfos(pos);
		return '${info.file}:${info.min}-${info.max}';
		#else
		return Std.string(pos);
		#end
	}

	static function failClosed(diagnostic:LegalityDiagnostic, reportViaCompilerError:Bool):Void {
		var message = formatDiagnostic(diagnostic);
		#if macro
		if (reportViaCompilerError) {
			haxe.macro.Context.error(message, diagnostic.pos != null ? diagnostic.pos : haxe.macro.Context.currentPos());
			return;
		}
		#end
		throw message;
	}

	static function increment(counts:Map<String, Int>, key:String):Void {
		counts.set(key, counts.exists(key) ? counts.get(key) + 1 : 1);
	}

	static function intMapsEqual(left:Map<String, Int>, right:Map<String, Int>):Bool {
		var leftKeys = [for (k in left.keys()) k];
		var rightKeys = [for (k in right.keys()) k];
		if (leftKeys.length != rightKeys.length)
			return false;
		for (k in leftKeys)
			if (!right.exists(k) || left.get(k) != right.get(k))
				return false;
		return true;
	}

	static function formatSortedCounts(counts:Map<String, Int>):String {
		var keys = [for (k in counts.keys()) k];
		keys.sort(Reflect.compare);
		var parts = [for (k in keys) '$k=${counts.get(k)}'];
		return parts.join(",");
	}
}
#end
