package reflaxe.elixir.ast.validation;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.FunctionResultContract;
import reflaxe.elixir.ast.ElixirAST.RawResultRole;
import reflaxe.elixir.ast.SemanticLegality;
import reflaxe.elixir.ast.SemanticLegality.RawAuthorityClass;

using StringTools;

/**
 * Explicit completion and value-production outcome for an `ElixirAST` expression
 * evaluated in result position.
 *
 * - `NormalValue`: completes normally and produces a non-nil value (or a runtime
 *   value whose nilability is checked by Haxe types rather than a literal `nil`).
 * - `NormalNil`: completes normally with an explicit `nil` literal. Valid when
 *   the function contract allows nil (`mayBeNil == true`), invalid otherwise.
 * - `NormalUnit(reason)`: completes normally without producing a usable value
 *   (e.g., an empty block/do, an `if`/`unless` without `else` for a non-nullable
 *   return type, or a clause-less `case`/`cond`/`receive`).
 * - `Abrupt`: never completes normally because execution transfers abruptly via
 *   `raise`, `throw`, or `reraise` (or every branch of a control-flow join is
 *   abrupt). Satisfies a `Value` contract because control never falls off the end.
 * - `OpaqueRaw(authority, role, problem)`: an `ERaw` node whose value semantics
 *   are opaque to AST inspection. Valid only when non-empty, declared with
 *   `RawResultRole.Expression`, and backed by an authorized `RawAuthorityClass`.
 * - `Missing(reason)`: no target AST node or definition is present.
 */
enum ResultCompletion {
	NormalValue;
	NormalNil;
	NormalUnit(reason:String);
	Abrupt;
	OpaqueRaw(authority:RawAuthorityClass, role:RawResultRole, problem:Null<String>);
	Missing(reason:String);
}

typedef FunctionResultState = {
	var signature:String;
	var completion:ResultCompletion;
	var problem:Null<String>;
	var node:ElixirAST;
	var degradedAt:Null<String>;
}

/**
 * Validates non-Void function results at AST pass boundaries, independent of
 * printer formatting behavior.
 *
 * WHAT
 * - Checks authored and compiler-synthesized `EDef`/`EDefp` nodes carrying
 *   `FunctionResultContract.Value`; explicitly skips `Void` and `Unchecked`.
 * - Classifies each function body into an explicit completion lattice
 *   (`NormalValue`, `NormalNil`, `NormalUnit`, `Abrupt`, `OpaqueRaw`, `Missing`).
 * - Detects transitions from a valid result carrier to an invalid completion
 *   and attributes the degradation to the first responsible granular pass.
 *
 * WHY
 * - Cleanup passes can accidentally move a scalar return into statement-only
 *   context or remove its carrier. Elixir then returns `nil` (or the wrong prior
 *   expression) even though Haxe typed the function as non-Void.
 * - Result correctness belongs strictly to the AST pipeline: the printer never
 *   deletes numeric tails, so this validator never models printer workarounds.
 *
 * HOW
 * - `ElixirCompiler` attaches `FunctionResultContract` (`Value` or `Void`) to
 *   authored functions and compiler-synthesized definitions (`Unchecked` is
 *   available for definitions whose result is intentionally unchecked).
 * - `ElixirASTTransformer` captures the initial state, then validates each named
 *   pass transition when `-D reflaxe_elixir_validate_results` is enabled.
 * - `ERaw` nodes are validated against explicit producer `RawAuthority` and
 *   `RawResultRole` metadata rather than assuming every non-empty raw string is
 *   a valid value.
 *
 * LIMITS
 * - Definitions with `Void`, `Unchecked`, or no `functionResultContract` (such
 *   as pass-synthesized helpers and extern declarations) are skipped.
 * - Validation tracks degradation transitions: a function that starts invalid
 *   at builder output (for example, a target-replaced stdlib placeholder or an
 *   unattributed legacy `ERaw` tail) is not reported until a pass produces a
 *   valid result carrier and a later pass degrades it.
 * - Policy split with `PhaseLegalityValidator`: `PhaseLegalityValidator` treats
 *   `UnclassifiedLegacy` `ERaw` as report-only debt globally, whereas this
 *   validator refuses to treat an unattributed raw node as a valid `Value` tail
 *   when a pass introduces one in place of a previously valid result carrier.
 */
class FunctionResultInvariant {
	/** Capture the current result-completion state for every `Value`-contracted function. */
	public static function capture(ast:ElixirAST, moduleName:String):Map<String, FunctionResultState> {
		var states = new Map<String, FunctionResultState>();
		if (ast != null && ast.def != null)
			visitModuleLevel(ast, moduleName != null ? moduleName : "<module>", states);
		return states;
	}

	/** Compare post-pass result states against `previous`, preserving first-degrading pass attribution. */
	public static function validateTransition(ast:ElixirAST, moduleName:String, phaseName:String,
			previous:Map<String, FunctionResultState>):Map<String, FunctionResultState> {
		var current = capture(ast, moduleName);
		if (previous != null) {
			for (contractId => state in current) {
				var prior = previous.get(contractId);
				if (state.problem == null) {
					state.degradedAt = null;
				} else if (prior != null) {
					state.degradedAt = prior.problem == null ? phaseName : prior.degradedAt;
				}
			}
		}
		return current;
	}

	/** Report any function whose result contract degraded during the pipeline and was not repaired. */
	public static function assertNoDegradedResults(states:Map<String, FunctionResultState>):Void {
		if (states == null)
			return;
		for (state in states) {
			if (state.problem != null && state.degradedAt != null)
				report(state, state.degradedAt);
		}
	}

	/** Classify one expression in result position into the explicit completion lattice. */
	public static function classifyCompletion(node:ElixirAST, mayBeNil:Bool):ResultCompletion {
		if (node == null || node.def == null)
			return Missing("the function body has no target expression");

		return switch (node.def) {
			case EBlock(statements):
				classifySequence(statements, mayBeNil, "block");

			case EDo(statements):
				classifySequence(statements, mayBeNil, "do block");

			case EParen(inner):
				classifyCompletion(inner, mayBeNil);

			case ENil:
				NormalNil;

			case ERaise(_, _) | EThrow(_):
				Abrupt;

			case ECall(null, "reraise", args) if (args != null && args.length == 2):
				Abrupt;

			case ECall(null, "raise", args) if (args != null && (args.length == 1 || args.length == 2)):
				Abrupt;

			case ECall(null, "throw", args) if (args != null && args.length == 1):
				Abrupt;

			case EIf(_, thenBranch, elseBranch):
				var thenCompletion = classifyCompletion(thenBranch, mayBeNil);
				var thenProblem = problemForCompletion(thenCompletion, mayBeNil);
				if (thenProblem != null) {
					NormalUnit("the if true branch has no valid result: " + thenProblem);
				} else if (elseBranch == null) {
					mayBeNil ? NormalNil : NormalUnit("the final if expression has no else result");
				} else {
					var elseCompletion = classifyCompletion(elseBranch, mayBeNil);
					var elseProblem = problemForCompletion(elseCompletion, mayBeNil);
					if (elseProblem != null) {
						NormalUnit("the if false branch has no valid result: " + elseProblem);
					} else {
						joinValidCompletions([thenCompletion, elseCompletion]);
					}
				}

			case EUnless(_, unlessBody, elseBranch):
				var bodyCompletion = classifyCompletion(unlessBody, mayBeNil);
				var bodyProblem = problemForCompletion(bodyCompletion, mayBeNil);
				if (bodyProblem != null) {
					NormalUnit("the unless body has no valid result: " + bodyProblem);
				} else if (elseBranch == null) {
					mayBeNil ? NormalNil : NormalUnit("the final unless expression has no else result");
				} else {
					var elseCompletion = classifyCompletion(elseBranch, mayBeNil);
					var elseProblem = problemForCompletion(elseCompletion, mayBeNil);
					if (elseProblem != null) {
						NormalUnit("the unless else branch has no valid result: " + elseProblem);
					} else {
						joinValidCompletions([bodyCompletion, elseCompletion]);
					}
				}

			case ECase(_, clauses):
				classifyBranchJoin(clauses != null ? [for (clause in clauses) clause.body] : [], mayBeNil, "case");

			case ECond(clauses):
				classifyBranchJoin(clauses != null ? [for (clause in clauses) clause.body] : [], mayBeNil, "cond");

			case EWith(_, doBlock, elseBlock):
				var doCompletion = classifyCompletion(doBlock, mayBeNil);
				var doProblem = problemForCompletion(doCompletion, mayBeNil);
				if (doProblem != null) {
					NormalUnit("the with success branch has no valid result: " + doProblem);
				} else if (elseBlock != null) {
					var elseCompletion = classifyCompletion(elseBlock, mayBeNil);
					var elseProblem = problemForCompletion(elseCompletion, mayBeNil);
					if (elseProblem != null) {
						NormalUnit("the with else branch has no valid result: " + elseProblem);
					} else {
						joinValidCompletions([doCompletion, elseCompletion]);
					}
				} else {
					doCompletion;
				}

			case ETry(tryBody, rescueClauses, catchClauses, _, elseBlock):
				var tryCompletion = classifyCompletion(tryBody, elseBlock != null ? true : mayBeNil);
				var tryProblem = elseBlock != null ? switch (tryCompletion) {
					case Missing(reason): reason;
					default: null;
				} : problemForCompletion(tryCompletion, mayBeNil);
				if (tryProblem != null) {
					NormalUnit("the try body has no valid result: " + tryProblem);
				} else {
					var branchBodies:Array<ElixirAST> = [];
					if (rescueClauses != null)
						for (clause in rescueClauses)
							branchBodies.push(clause.body);
					if (catchClauses != null)
						for (clause in catchClauses)
							branchBodies.push(clause.body);
					if (elseBlock != null)
						branchBodies.push(elseBlock);
					if (branchBodies.length == 0) {
						tryCompletion;
					} else {
						var branchCompletion = classifyBranchJoin(branchBodies, mayBeNil, "try branch", true);
						var branchProblem = problemForCompletion(branchCompletion, mayBeNil);
						if (branchProblem != null) {
							NormalUnit(branchProblem);
						} else {
							joinValidCompletions(elseBlock != null ? [branchCompletion] : [tryCompletion, branchCompletion]);
						}
					}
				}

			case EReceive(clauses, afterClause):
				var branchBodies = clauses != null ? [for (clause in clauses) clause.body] : [];
				if (afterClause != null)
					branchBodies.push(afterClause.body);
				classifyBranchJoin(branchBodies, mayBeNil, "receive");

			case EMatch(_, rhs):
				classifyCompletion(rhs, mayBeNil);

			case EBinary(Match, _, rhs):
				classifyCompletion(rhs, mayBeNil);

			case ERaw(code):
				classifyRawCompletion(node, code);

			default:
				NormalValue;
		};
	}

	/** Return a diagnostic message when `completion` fails a `Value` contract, or `null` when valid. */
	public static function problemForCompletion(completion:ResultCompletion, mayBeNil:Bool):Null<String> {
		return switch (completion) {
			case NormalValue | Abrupt:
				null;
			case NormalNil:
				mayBeNil ? null : "the target tail is nil although the source return type is non-nullable";
			case NormalUnit(reason) | Missing(reason):
				reason;
			case OpaqueRaw(_, _, problem):
				problem;
		};
	}

	static function visitModuleLevel(node:ElixirAST, moduleName:String, states:Map<String, FunctionResultState>):Void {
		if (node == null || node.def == null)
			return;

		switch (node.def) {
			case EModule(name, _, body):
				var owner = name != null && name.length > 0 ? name : moduleName;
				if (body != null)
					for (statement in body)
						visitModuleLevel(statement, owner, states);

			case EDefmodule(name, doBlock):
				visitModuleLevel(doBlock, name != null && name.length > 0 ? name : moduleName, states);

			case EBlock(statements) | EDo(statements):
				if (statements != null)
					for (statement in statements)
						visitModuleLevel(statement, moduleName, states);

			case EDef(name, args, _, body) | EDefp(name, args, _, body):
				captureFunction(node, moduleName, name, args != null ? args.length : 0, body, states);

			default:
		}
	}

	static function captureFunction(node:ElixirAST, moduleName:String, functionName:String, arity:Int, body:ElixirAST,
			states:Map<String, FunctionResultState>):Void {
		if (node.metadata == null)
			return;
		var contract = node.metadata.functionResultContract;
		if (contract != FunctionResultContract.Value)
			return;

		var signature = moduleName + "." + functionName + "/" + arity;
		var contractId = node.metadata.functionResultContractId != null ? node.metadata.functionResultContractId : signature;
		var mayBeNil = node.metadata.functionResultMayBeNil == true;
		var completion = classifyCompletion(body, mayBeNil);
		states.set(contractId, {
			signature: signature,
			completion: completion,
			problem: problemForCompletion(completion, mayBeNil),
			node: node,
			degradedAt: null
		});
	}

	static function report(state:FunctionResultState, phaseName:String):Void {
		var message = 'Reflaxe.Elixir result invariant failed after phase "'
			+ phaseName
			+ '" for '
			+ state.signature
			+ ': '
			+ state.problem
			+ '. The Haxe function has a non-Void return contract; the named phase must preserve its value carrier.';

		#if macro
		haxe.macro.Context.error(message, state.node.pos != null ? state.node.pos : haxe.macro.Context.currentPos());
		#else
		throw message;
		#end
	}

	static function classifySequence(statements:Array<ElixirAST>, mayBeNil:Bool, label:String):ResultCompletion {
		if (statements == null || statements.length == 0)
			return NormalUnit("the final " + label + " is empty");

		for (index in 0...statements.length - 1) {
			if (isGuaranteedAbrupt(statements[index]))
				return Abrupt;
		}
		return classifyCompletion(statements[statements.length - 1], mayBeNil);
	}

	static function isGuaranteedAbrupt(node:ElixirAST):Bool {
		if (node == null || node.def == null)
			return false;
		return switch (node.def) {
			case ERaise(_, _) | EThrow(_):
				true;
			case ECall(null, "reraise", args) if (args != null && args.length == 2):
				true;
			case ECall(null, "raise", args) if (args != null && (args.length == 1 || args.length == 2)):
				true;
			case ECall(null, "throw", args) if (args != null && args.length == 1):
				true;
			case EParen(inner):
				isGuaranteedAbrupt(inner);
			case EMatch(_, rhs) | EBinary(Match, _, rhs):
				isGuaranteedAbrupt(rhs);
			case EBlock(statements) | EDo(statements) if (statements != null && statements.length > 0):
				var abrupt = false;
				for (statement in statements) {
					if (isGuaranteedAbrupt(statement)) {
						abrupt = true;
						break;
					}
				}
				abrupt;
			case EIf(_, thenBranch, elseBranch) if (elseBranch != null): isGuaranteedAbrupt(thenBranch) && isGuaranteedAbrupt(elseBranch);
			case EUnless(_, unlessBody, elseBranch) if (elseBranch != null): isGuaranteedAbrupt(unlessBody) && isGuaranteedAbrupt(elseBranch);
			case ECase(_, clauses) if (clauses != null && clauses.length > 0):
				var allAbrupt = true;
				for (clause in clauses) {
					if (!isGuaranteedAbrupt(clause.body)) {
						allAbrupt = false;
						break;
					}
				}
				allAbrupt;
			case ECond(clauses) if (clauses != null && clauses.length > 0):
				var allAbrupt = true;
				for (clause in clauses) {
					if (!isGuaranteedAbrupt(clause.body)) {
						allAbrupt = false;
						break;
					}
				}
				allAbrupt;
			default:
				false;
		};
	}

	static function classifyBranchJoin(bodies:Array<ElixirAST>, mayBeNil:Bool, label:String, allowEmpty:Bool = false):ResultCompletion {
		if (bodies == null || bodies.length == 0)
			return allowEmpty ? NormalValue : NormalUnit("the final " + label + " expression has no clauses");

		var outcomes:Array<ResultCompletion> = [];
		for (index in 0...bodies.length) {
			var outcome = classifyCompletion(bodies[index], mayBeNil);
			var problem = problemForCompletion(outcome, mayBeNil);
			if (problem != null)
				return NormalUnit(label + " branch " + (index + 1) + " has no valid result: " + problem);
			outcomes.push(outcome);
		}
		return joinValidCompletions(outcomes);
	}

	static function joinValidCompletions(outcomes:Array<ResultCompletion>):ResultCompletion {
		if (outcomes == null || outcomes.length == 0)
			return NormalValue;

		var sawNormalNil = false;
		var sawOpaqueRaw:Null<ResultCompletion> = null;
		var sawNormalValue = false;

		for (outcome in outcomes) {
			switch (outcome) {
				case Abrupt:
					// Guaranteed abrupt transfer does not weaken normal-completing sibling branches.
				case NormalNil:
					sawNormalNil = true;
				case OpaqueRaw(_, _, _):
					if (sawOpaqueRaw == null)
						sawOpaqueRaw = outcome;
				case NormalValue:
					sawNormalValue = true;
				case NormalUnit(_) | Missing(_):
					return outcome;
			}
		}

		if (sawNormalNil)
			return NormalNil;
		if (sawOpaqueRaw != null)
			return sawOpaqueRaw;
		if (sawNormalValue)
			return NormalValue;
		return Abrupt;
	}

	static function classifyRawCompletion(node:ElixirAST, code:Null<String>):ResultCompletion {
		var info = node.metadata != null ? node.metadata.rawAuthority : null;
		var classification = SemanticLegality.classifyRawAuthority(info);
		var role:RawResultRole = (info != null && info.resultRole != null) ? info.resultRole : RawResultRole.Expression;

		if (code == null || code.trim().length == 0)
			return OpaqueRaw(classification.classId, role, "the target tail is an empty raw expression");

		if (role == RawResultRole.Statement)
			return OpaqueRaw(classification.classId, role, "the target tail is a statement-only raw node (" + classification.producer + ")");

		return switch (classification.classId) {
			case ExplicitUserInjection | ValidatedExternalSource | MigrationDebt:
				if (classification.contractError != null) {
					OpaqueRaw(classification.classId, role, "the target tail has invalid raw authority: " + classification.contractError);
				} else {
					OpaqueRaw(classification.classId, role, null);
				}

			case InvalidOrdinaryLowering:
				OpaqueRaw(classification.classId, role,
					"the target tail is an unauthorized raw expression ("
					+ classification.producer
					+ "): "
					+ classification.contractError);

			case UnclassifiedLegacy:
				OpaqueRaw(classification.classId, role, "the target tail is an unattributed raw expression without explicit RawAuthority");
		};
	}
}
#end
