package reflaxe.elixir.ast;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST.ElixirMetadata;
import reflaxe.elixir.ast.ElixirAST.RawAuthority;
import reflaxe.elixir.ast.ElixirAST.RawAuthorityInfo;
import reflaxe.elixir.ast.ElixirAST.ReceiverEffectData;
import reflaxe.elixir.ast.ElixirAST.ReceiverRepresentation;
import reflaxe.elixir.ast.transformers.registry.PassInventory;

using StringTools;

/** Stable identifiers for the narrowly admitted semantic and authority families. */
enum abstract SemanticFamilyId(String) from String to String {
	var PersistentReceiverEffect = "persistent-receiver-effect";
	var ManagedOperation = "managed-operation";
	var RawAuthorityFamily = "raw-authority";
	var StructuralInterpolation = "structural-interpolation";
	var AuthoredResultContract = "authored-result-contract";
}

/** Disposition of a family once execution moves past its declared lowering owner. */
enum abstract PostOwnerDisposition(String) from String to String {
	var HardError = "hard-error";
	var ConditionallyLegal = "conditionally-legal";
	var ReportOnly = "report-only";
}

/** Effective phase legality verdict for one family at one pipeline checkpoint. */
enum abstract PhaseLegalityStatus(String) from String to String {
	var Legal = "legal";
	var ConditionallyLegal = "conditionally-legal";
	var ReportOnly = "report-only";
	var Illegal = "illegal";
}

/** Explicit raw-authority classification derived solely from producer metadata. */
enum abstract RawAuthorityClass(String) from String to String {
	var ExplicitUserInjection = "explicit-user-injection";
	var ValidatedExternalSource = "validated-external-source";
	var MigrationDebt = "migration-debt";
	var InvalidOrdinaryLowering = "invalid-ordinary-lowering";
	var UnclassifiedLegacy = "unclassified-legacy";
}

/** Declarative contract for one admitted semantic or raw-authority family. */
typedef SemanticFamilyContract = {
	final id:SemanticFamilyId;
	final title:String;
	final constructionDomain:String;
	final firstPhase:String;
	final lastPhase:String;
	final owner:String;
	final postOwnerDisposition:PostOwnerDisposition;
	final dynamicPredicateSummary:String;
}

/** Result of classifying one `ERaw` node from explicit producer metadata alone. */
typedef RawAuthorityClassification = {
	final classId:RawAuthorityClass;
	final producer:String;
	final trackingId:Null<String>;
	final contractError:Null<String>;
	final isInterpolationDebt:Bool;
}

/**
 * Lightweight, executable phase-legality contracts for admitted semantic families.
 *
 * WHAT
 * - Declares the small set of correctness-bearing semantic and raw-authority
 *   families that carry cross-phase compiler contracts: persistent receiver
 *   effects, managed operations, typed raw authority, interpolation debt, and
 *   authored non-Void result contracts.
 * - Shares the canonical phase order directly with `PassInventory.phaseOrder()`.
 * - Provides pure dynamic predicates for payload validity, persistent-versus-
 *   managed receiver conflicts, and producer-fact raw-authority classification.
 *
 * WHY
 * - Ordinary Elixir syntax nodes (`EBlock`, `ECall`, `EMap`, ...) do not need a
 *   dialect framework or 578 per-pass node allowlists. Only semantic markers and
 *   opaque raw boundaries can silently corrupt compilation if they escape their
 *   lowering owner or violate representation boundaries.
 * - Declaring one unique owner and legal phase range per family lets validators
 *   fail closed on established bugs while keeping unresolved migration debt
 *   attributed and report-only until its owner is ready.
 *
 * HOW
 * - `defaultContracts()` returns the validated repository matrix.
 * - `validateContracts()` enforces unique IDs, one-owner uniqueness, and valid
 *   non-reversed phase ranges.
 * - `classifyRawAuthority()` inspects only `metadata.rawAuthority`; it never
 *   reads raw target code strings, module names, file paths, or profiles.
 */
class SemanticLegality {
	public static inline final PHASE_BUILDER = "builder";
	public static inline final PHASE_PRE_PRINTER = "pre-printer";
	public static inline final OWNER_RECEIVER_EFFECT = "ReceiverEffectLowering";
	public static inline final OWNER_MANAGED_OPERATION = "ManagedOperationLowering";
	public static inline final OWNER_RAW_AUTHORITY = "ExplicitRawAuthorityBoundary";
	public static inline final OWNER_STRING_INTERPOLATION = "StringInterpolationPass";
	public static inline final OWNER_FUNCTION_RESULT = "FunctionResultInvariant";
	public static inline final PRODUCER_STRING_INTERPOLATION = "ElixirASTTransformer.stringInterpolationPass";

	/** Canonical end-to-end phase order from builder output through pre-printer. */
	public static function canonicalPhaseOrder():Array<String> {
		var order = [PHASE_BUILDER];
		for (phase in PassInventory.phaseOrder())
			order.push(phase);
		order.push(PHASE_PRE_PRINTER);
		return order;
	}

	/** Return the zero-based position of `phase` in `phaseOrder`, or `-1` if unknown. */
	public static function phaseIndex(phase:String, ?phaseOrder:Array<String>):Int {
		if (phase == null || phase.length == 0)
			return -1;
		var order = phaseOrder != null ? phaseOrder : canonicalPhaseOrder();
		return order.indexOf(phase);
	}

	/** Return the validated default semantic-family legality contracts. */
	public static function defaultContracts():Array<SemanticFamilyContract> {
		var contracts:Array<SemanticFamilyContract> = [
			{
				id: PersistentReceiverEffect,
				title: "Persistent receiver effect",
				constructionDomain: "builder",
				firstPhase: PHASE_BUILDER,
				lastPhase: "bootstrap",
				owner: OWNER_RECEIVER_EFFECT,
				postOwnerDisposition: HardError,
				dynamicPredicateSummary: "requires complete receiver/operation payload, explicit persistent representation (never managed), and zero surviving or reintroduced markers after ReceiverEffectLowering in bootstrap"
			},
			{
				id: ManagedOperation,
				title: "Managed reference operation",
				constructionDomain: "managed-representation-builder",
				firstPhase: PHASE_BUILDER,
				lastPhase: "core-lowering",
				owner: OWNER_MANAGED_OPERATION,
				postOwnerDisposition: HardError,
				dynamicPredicateSummary: "must never enter persistent receiver-rebind lowering or survive past ManagedOperationLowering"
			},
			{
				id: RawAuthorityFamily,
				title: "Typed raw target authority",
				constructionDomain: "explicit-user-injection-or-external-boundary",
				firstPhase: PHASE_BUILDER,
				lastPhase: PHASE_PRE_PRINTER,
				owner: OWNER_RAW_AUTHORITY,
				postOwnerDisposition: ConditionallyLegal,
				dynamicPredicateSummary: "ExplicitUserInjection and ValidatedExternalSource are legal; MigrationDebt and unclassified legacy ERaw are report-only; InvalidOrdinaryLowering fails closed"
			},
			{
				id: StructuralInterpolation,
				title: "Structural interpolation debt",
				constructionDomain: "guards-interpolation",
				firstPhase: "guards-interpolation",
				lastPhase: PHASE_PRE_PRINTER,
				owner: OWNER_STRING_INTERPOLATION,
				postOwnerDisposition: ReportOnly,
				dynamicPredicateSummary: "tracks stringInterpolationPass ERaw migration debt report-only until structural interpolation replaces it"
			},
			{
				id: AuthoredResultContract,
				title: "Authored non-Void result contract",
				constructionDomain: "authored-definition-metadata",
				firstPhase: PHASE_BUILDER,
				lastPhase: PHASE_PRE_PRINTER,
				owner: OWNER_FUNCTION_RESULT,
				postOwnerDisposition: HardError,
				dynamicPredicateSummary: "delegates authored non-Void tail verification to FunctionResultInvariant without duplicating result rules"
			}
		];
		assertValidContracts(contracts);
		return contracts;
	}

	/** Return the contract for `id`, or `null` if `id` is not admitted. */
	public static function contractFor(id:SemanticFamilyId, ?contracts:Array<SemanticFamilyContract>):Null<SemanticFamilyContract> {
		var list = contracts != null ? contracts : defaultContracts();
		for (contract in list)
			if (contract.id == id)
				return contract;
		return null;
	}

	/**
	 * Validate structural consistency and one-owner uniqueness for a contract set.
	 *
	 * Returns deterministic error messages; an empty array means the matrix is valid.
	 */
	public static function validateContracts(contracts:Array<SemanticFamilyContract>, ?phaseOrder:Array<String>):Array<String> {
		var errors:Array<String> = [];
		if (contracts == null || contracts.length == 0) {
			errors.push("Semantic legality contract table must declare at least one admitted family");
			return errors;
		}

		var order = phaseOrder != null ? phaseOrder : canonicalPhaseOrder();
		var seenIds = new Map<String, Bool>();
		var ownerToFamily = new Map<String, String>();

		for (index in 0...contracts.length) {
			var contract = contracts[index];
			if (contract == null) {
				errors.push('Semantic legality contract at index $index is null');
				continue;
			}
			var idStr:String = contract.id;
			if (idStr == null || idStr.trim().length == 0) {
				errors.push('Semantic legality contract at index $index has an empty family ID');
			} else if (seenIds.exists(idStr)) {
				errors.push('Duplicate semantic family ID: $idStr');
			} else {
				seenIds.set(idStr, true);
			}

			if (contract.constructionDomain == null || contract.constructionDomain.trim().length == 0)
				errors.push('Semantic family $idStr must declare a non-empty construction domain');

			if (contract.owner == null || contract.owner.trim().length == 0) {
				errors.push('Semantic family $idStr must declare exactly one owner');
			} else if (ownerToFamily.exists(contract.owner)) {
				errors.push('Semantic family owner ${contract.owner} is shared by ${ownerToFamily.get(contract.owner)} and $idStr');
			} else {
				ownerToFamily.set(contract.owner, idStr);
			}

			var firstIdx = phaseIndex(contract.firstPhase, order);
			var lastIdx = phaseIndex(contract.lastPhase, order);
			if (firstIdx < 0)
				errors.push('Semantic family $idStr references unknown firstPhase "${contract.firstPhase}"');
			if (lastIdx < 0)
				errors.push('Semantic family $idStr references unknown lastPhase "${contract.lastPhase}"');
			if (firstIdx >= 0 && lastIdx >= 0 && firstIdx > lastIdx)
				errors.push('Semantic family $idStr has reversed phase range ${contract.firstPhase}..${contract.lastPhase}');
		}

		return errors;
	}

	/** Fail closed when a semantic legality contract table violates its invariants. */
	public static function assertValidContracts(contracts:Array<SemanticFamilyContract>, ?phaseOrder:Array<String>):Void {
		var errors = validateContracts(contracts, phaseOrder);
		if (errors.length > 0)
			throw "Invalid semantic legality contracts: " + errors.join("; ");
	}

	/**
	 * Evaluate phase legality for one admitted family at `phase`.
	 *
	 * Unknown phases fail closed as `Illegal`. When `afterOwner` is true, or once
	 * `phase` is past `contract.lastPhase`, the family's `postOwnerDisposition`
	 * decides whether surviving nodes are illegal, conditionally legal, or
	 * report-only debt.
	 */
	public static function evaluatePhaseStatus(contract:SemanticFamilyContract, phase:String, afterOwner:Bool, ?phaseOrder:Array<String>):PhaseLegalityStatus {
		var order = phaseOrder != null ? phaseOrder : canonicalPhaseOrder();
		var currentIdx = phaseIndex(phase, order);
		var firstIdx = phaseIndex(contract.firstPhase, order);
		var lastIdx = phaseIndex(contract.lastPhase, order);
		if (currentIdx < 0 || firstIdx < 0 || lastIdx < 0)
			return Illegal;
		if (currentIdx < firstIdx)
			return Illegal;
		if (afterOwner || currentIdx > lastIdx) {
			return switch (contract.postOwnerDisposition) {
				case HardError: Illegal;
				case ConditionallyLegal: ConditionallyLegal;
				case ReportOnly: ReportOnly;
			};
		}
		return contract.postOwnerDisposition == ReportOnly ? ReportOnly : Legal;
	}

	/** Validate the required fields of an `EReceiverEffect` payload. */
	public static function checkReceiverEffectPayload(effect:Null<ReceiverEffectData>):Null<String> {
		if (effect == null)
			return "EReceiverEffect payload is null";
		if (effect.receiver == null)
			return "EReceiverEffect is missing receiver l-value";
		if (effect.operation == null || effect.operation.def == null)
			return "EReceiverEffect is missing its structural operation";
		if (effect.resultShape == null)
			return "EReceiverEffect is missing resultShape";
		if (effect.valueProjection == null)
			return "EReceiverEffect is missing valueProjection";
		if (effect.writeback == null)
			return "EReceiverEffect is missing writeback policy";
		if (effect.representation == null)
			return "EReceiverEffect is missing explicit receiver representation";
		if (effect.writeback != Never && (effect.receiver.name == null || effect.receiver.name.trim().length == 0))
			return "EReceiverEffect with writeback requires a non-empty receiver name";
		return null;
	}

	/**
	 * Pure dynamic predicate: true when a persistent receiver effect targets a
	 * managed reference carrier, which is an impossible representation conflict.
	 */
	public static function isManagedReceiverConflict(effect:Null<ReceiverEffectData>, meta:Null<ElixirMetadata>):Bool {
		if (effect != null && effect.representation == Managed)
			return true;
		if (meta != null && meta.managedOperationKind != null && meta.managedOperationKind.trim().length > 0)
			return true;
		return false;
	}

	/**
	 * Classify an `ERaw` node strictly from explicit producer metadata.
	 *
	 * Never inspects `ERaw.code`, module names, file paths, profiles, or output shapes.
	 */
	public static function classifyRawAuthority(info:Null<RawAuthorityInfo>):RawAuthorityClassification {
		if (info == null || info.authority == null) {
			return {
				classId: UnclassifiedLegacy,
				producer: "<unattributed>",
				trackingId: null,
				contractError: null,
				isInterpolationDebt: false
			};
		}

		return switch (info.authority) {
			case ExplicitUserInjection(producer):
				var hasProducer = producer != null && producer.trim().length > 0;
				{
					classId: ExplicitUserInjection,
					producer: hasProducer ? producer : "<missing-producer>",
					trackingId: null,
					contractError: hasProducer ? null : "ExplicitUserInjection authority is missing its producer name",
					isInterpolationDebt: false
				};

			case ValidatedExternalSource(producer, contract):
				var hasProducer = producer != null && producer.trim().length > 0;
				var hasContract = contract != null && contract.trim().length > 0;
				var err:Null<String> = null;
				if (!hasProducer)
					err = "ValidatedExternalSource authority is missing its producer name";
				else if (!hasContract)
					err = 'ValidatedExternalSource producer "$producer" is missing its validation contract';
				{
					classId: ValidatedExternalSource,
					producer: hasProducer ? producer : "<missing-producer>",
					trackingId: hasContract ? contract : null,
					contractError: err,
					isInterpolationDebt: false
				};

			case MigrationDebt(producer, trackingId):
				var hasProducer = producer != null && producer.trim().length > 0;
				var hasTracking = trackingId != null && trackingId.trim().length > 0;
				var err:Null<String> = null;
				if (!hasProducer)
					err = "MigrationDebt raw authority is missing its producer name";
				else if (!hasTracking)
					err = 'MigrationDebt producer "$producer" is missing its tracking ID';
				{
					classId: MigrationDebt,
					producer: hasProducer ? producer : "<missing-producer>",
					trackingId: hasTracking ? trackingId : null,
					contractError: err,
					isInterpolationDebt: hasProducer && producer == PRODUCER_STRING_INTERPOLATION};

			case InvalidOrdinaryLowering(producer, reason):
				var label = producer != null && producer.trim().length > 0 ? producer : "<unattributed>";
				var detail = reason != null && reason.trim().length > 0 ? reason : "unauthorized ordinary compiler-owned raw construction";
				{
					classId: InvalidOrdinaryLowering,
					producer: label,
					trackingId: null,
					contractError: detail,
					isInterpolationDebt: false
				};
		};
	}
}
#end
