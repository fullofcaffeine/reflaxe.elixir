package tools;

#if macro
import haxe.macro.Context;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.FunctionResultContract;
import reflaxe.elixir.ast.ElixirAST.RawAuthority;
import reflaxe.elixir.ast.ElixirAST.RawResultRole;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirAST.makeRawAST;
import reflaxe.elixir.ast.ElixirASTPrinter;
import reflaxe.elixir.ast.SemanticLegality.RawAuthorityClass;
import reflaxe.elixir.ast.transformers.DropStandaloneLiteralOneTransforms;
import reflaxe.elixir.ast.transformers.EFnNumericSentinelCleanupTransforms;
import reflaxe.elixir.ast.transformers.GlobalNumericSentinelCleanupTransforms;
import reflaxe.elixir.ast.validation.FunctionResultInvariant;
import reflaxe.elixir.ast.validation.FunctionResultInvariant.ResultCompletion;

using StringTools;

/**
 * Focused contract tests for `FunctionResultInvariant` and printer-independent
 * numeric-sentinel handling (`haxe.elixir.codex-75i.10`).
 */
class TestFunctionResultInvariant {
	public static function run():Void {
		testNumericTailsPreservedAcrossBlocksDoClosuresAndBranches();
		testPrinterDoesNotDropDoTailsOrRewriteZeroMatch();
		testAbruptCompletionAndZeroIterationJoins();
		testSynthesizedContractsValueVoidUnchecked();
		testRawExpressionVersusStatementAuthority();
		testFirstDegradingPassAttributionAndRepair();
		Sys.println("FunctionResultInvariant contracts passed");
	}

	static function fail(message:String):Void {
		Context.error('[TestFunctionResultInvariant] ' + message, Context.currentPos());
	}

	static function assertTrue(cond:Bool, message:String):Void {
		if (!cond)
			fail(message);
	}

	static function assertEquals<T>(expected:T, actual:T, message:String):Void {
		if (expected != actual)
			fail('$message (expected=${Std.string(expected)}, actual=${Std.string(actual)})');
	}

	static function makeContractedDef(name:String, body:ElixirAST, contract:FunctionResultContract, mayBeNil:Bool = false):ElixirAST {
		var meta:ElixirMetadata = {
			functionResultContract: contract,
			functionResultMayBeNil: mayBeNil,
			functionResultContractId: 'Probe.$name/0'
		};
		return makeASTWithMeta(EDef(name, [], null, body), meta, Context.currentPos());
	}

	static function testNumericTailsPreservedAcrossBlocksDoClosuresAndBranches():Void {
		var observe = makeAST(ECall(null, "observe", []));
		for (tail in [makeAST(EInteger(0)), makeAST(EInteger(1)), makeAST(EFloat(0.0))]) {
			var expectedText = ElixirASTPrinter.print(tail);

			// 1. EBlock and EDo: non-final sentinel dropped, final numeric value preserved.
			var blockWithSentinel = makeAST(EBlock([makeAST(EInteger(1)), observe, tail]));
			var doWithSentinel = makeAST(EDo([makeAST(EInteger(0)), observe, tail]));

			for (sequence in [blockWithSentinel, doWithSentinel]) {
				for (cleanup in [
					DropStandaloneLiteralOneTransforms.dropPass,
					GlobalNumericSentinelCleanupTransforms.cleanupPass
				]) {
					var cleaned = cleanup(sequence);
					switch (cleaned.def) {
						case EBlock(stmts) | EDo(stmts):
							assertEquals(2, stmts.length, "non-final numeric sentinel dropped while final numeric value preserved");
							assertEquals(ElixirASTPrinter.print(tail), ElixirASTPrinter.print(stmts[1]), "final numeric tail preserved");
						default:
							fail("cleanup changed sequence node kind");
					}
					var printed = ElixirASTPrinter.print(cleaned);
					assertTrue(printed.indexOf(expectedText) >= 0, "printer preserved numeric tail in cleaned sequence");
					var defNode = makeContractedDef("seq_result", cleaned, Value, false);
					var state = FunctionResultInvariant.capture(defNode, "Probe").get("Probe.seq_result/0");
					assertTrue(state != null && state.problem == null, "FunctionResultInvariant accepts numeric tail in EBlock/EDo");
					assertTrue(state.completion.match(NormalValue), "numeric tail classifies as NormalValue");
				}
			}

			// 2. EFn closures: non-final sentinel dropped, final numeric tail preserved.
			for (fnBody in [blockWithSentinel, doWithSentinel]) {
				var fnNode = makeAST(EFn([{args: [PVar("x")], guard: null, body: fnBody}]));
				for (cleanup in [
					DropStandaloneLiteralOneTransforms.dropPass,
					EFnNumericSentinelCleanupTransforms.cleanupPass,
					GlobalNumericSentinelCleanupTransforms.cleanupPass
				]) {
					var cleanedFn = cleanup(fnNode);
					switch (cleanedFn.def) {
						case EFn(clauses) if (clauses.length == 1):
							switch (clauses[0].body.def) {
								case EBlock(stmts) | EDo(stmts):
									assertEquals(2, stmts.length, "EFn cleanup drops non-final sentinel but preserves final numeric tail");
									assertEquals(expectedText, ElixirASTPrinter.print(stmts[1]), "EFn final numeric tail preserved");
								default:
									fail("EFn cleanup changed body kind");
							}
						default:
							fail("EFn cleanup changed EFn shape");
					}
				}
			}

			// 3. Branches and try/rescue returning numeric tails.
			var ifNode = makeAST(EIf(makeAST(EVar("flag")), makeAST(EDo([observe, tail])), tail));
			assertTrue(FunctionResultInvariant.classifyCompletion(ifNode, false).match(NormalValue), "if/else with numeric do-tail is NormalValue");

			var tryNode = makeAST(ETry(makeAST(EBlock([observe, tail])), [{pattern: PWildcard, body: tail}], [], null, null));
			assertTrue(FunctionResultInvariant.classifyCompletion(tryNode, false).match(NormalValue), "try/rescue with numeric tails is NormalValue");
		}
	}

	static function testPrinterDoesNotDropDoTailsOrRewriteZeroMatch():Void {
		var doZero = makeAST(EDo([makeAST(EInteger(0))]));
		assertTrue(ElixirASTPrinter.print(doZero).indexOf("0") >= 0, "printer preserves bare 0 in EDo");

		var doRawOne = makeAST(EDo([makeRawAST("1", ExplicitUserInjection("test"))]));
		assertTrue(ElixirASTPrinter.print(doRawOne).indexOf("1") >= 0, "printer preserves bare raw 1 in EDo");

		var zeroMatch = makeAST(EMatch(PLiteral(makeAST(EInteger(0))), makeAST(ECall(null, "probe", []))));
		assertEquals("0 = probe()", ElixirASTPrinter.print(zeroMatch).trim(), "printer does not rewrite 0 = call(...) in EMatch");

		var zeroBinMatch = makeAST(EBinary(Match, makeAST(EInteger(0)), makeAST(ECall(null, "probe", []))));
		assertEquals("0 = probe()", ElixirASTPrinter.print(zeroBinMatch).trim(), "printer does not rewrite 0 = call(...) in EBinary(Match)");
	}

	static function testAbruptCompletionAndZeroIterationJoins():Void {
		var raiseNode = makeAST(ERaise(makeAST(EAtom("runtime_error")), null));
		var throwNode = makeAST(EThrow(makeAST(EString("boom"))));
		var reraiseNode = makeAST(ECall(null, "reraise", [makeAST(EVar("e")), makeAST(EVar("__STACKTRACE__"))]));

		// Direct abrupt completions satisfy non-nullable Value contracts.
		for (abrupt in [raiseNode, throwNode, reraiseNode]) {
			var completion = FunctionResultInvariant.classifyCompletion(abrupt, false);
			assertTrue(completion.match(Abrupt), "raise/throw/reraise classifies as Abrupt");
			assertEquals(null, FunctionResultInvariant.problemForCompletion(completion, false), "Abrupt satisfies non-nullable Value contract");
		}

		// Abrupt statement before dead tail still classifies as Abrupt (including match-bound abrupt).
		var deadNilAfterRaise = makeAST(EBlock([raiseNode, makeAST(ENil)]));
		assertTrue(FunctionResultInvariant.classifyCompletion(deadNilAfterRaise, false).match(Abrupt), "guaranteed abrupt before dead nil is Abrupt");
		var deadNilAfterMatchRaise = makeAST(EBlock([makeAST(EMatch(PWildcard, raiseNode)), makeAST(ENil)]));
		assertTrue(FunctionResultInvariant.classifyCompletion(deadNilAfterMatchRaise, false).match(Abrupt),
			"match-bound guaranteed abrupt before dead nil is Abrupt");

		// Join of Abrupt + NormalValue yields NormalValue; join of Abrupt + Abrupt yields Abrupt.
		var abruptOrValue = makeAST(EIf(makeAST(EVar("ok")), makeAST(EInteger(0)), raiseNode));
		assertTrue(FunctionResultInvariant.classifyCompletion(abruptOrValue, false).match(NormalValue), "Abrupt joined with NormalValue is NormalValue");

		var allAbrupt = makeAST(ECase(makeAST(EVar("x")), [
			{pattern: PLiteral(makeAST(EAtom("a"))), body: raiseNode},
			{pattern: PWildcard, body: throwNode}
		]));
		assertTrue(FunctionResultInvariant.classifyCompletion(allAbrupt, false).match(Abrupt), "all-Abrupt case join is Abrupt");

		// If without else: NormalUnit when non-nullable, NormalNil when nullable.
		var ifNoElse = makeAST(EIf(makeAST(EVar("flag")), makeAST(EInteger(1)), null));
		assertTrue(FunctionResultInvariant.classifyCompletion(ifNoElse, false).match(NormalUnit(_)), "non-nullable if without else is NormalUnit");
		assertTrue(FunctionResultInvariant.problemForCompletion(FunctionResultInvariant.classifyCompletion(ifNoElse, false), false) != null,
			"non-nullable if without else reports problem");
		assertTrue(FunctionResultInvariant.classifyCompletion(ifNoElse, true).match(NormalNil), "nullable if without else is NormalNil");
		assertEquals(null, FunctionResultInvariant.problemForCompletion(FunctionResultInvariant.classifyCompletion(ifNoElse, true), true),
			"nullable if without else is valid");

		// Zero-iteration comprehension (`for ... do ... end`) always evaluates to a list (NormalValue).
		var forLoop = makeAST(EFor([{pattern: PVar("x"), expr: makeAST(EList([]))}], [], makeAST(EVar("x")), null, false));
		assertTrue(FunctionResultInvariant.classifyCompletion(forLoop, false).match(NormalValue), "zero-iteration EFor evaluates to NormalValue");

		// Try with else + after: after is ignored, else + rescue produce the result.
		var tryElse = makeAST(ETry(makeAST(ECall(null, "work", [])), [{pattern: PWildcard, body: raiseNode}], [], makeAST(ENil), makeAST(EInteger(1))));
		assertTrue(FunctionResultInvariant.classifyCompletion(tryElse, false).match(NormalValue), "try/rescue/else ignores after nil");
	}

	static function testSynthesizedContractsValueVoidUnchecked():Void {
		var emptyBody = makeAST(EBlock([]));
		var moduleAst = makeAST(EModule("SynthProbe", [], [
			makeContractedDef("synth_value", emptyBody, Value, false),
			makeContractedDef("synth_void", emptyBody, Void, false),
			makeContractedDef("synth_unchecked", emptyBody, Unchecked, false)
		]));

		var states = FunctionResultInvariant.capture(moduleAst, "SynthProbe");
		assertTrue(states.exists("Probe.synth_value/0"), "Value contract is captured");
		assertTrue(states.get("Probe.synth_value/0").problem != null, "empty Value contract reports problem");
		assertTrue(!states.exists("Probe.synth_void/0"), "Void contract is skipped");
		assertTrue(!states.exists("Probe.synth_unchecked/0"), "Unchecked contract is skipped");
	}

	static function testRawExpressionVersusStatementAuthority():Void {
		// Authorized expression raw nodes pass.
		var userExpr = makeRawAST("1 + 1", ExplicitUserInjection("test.user"), null, null, null, Expression);
		var extExpr = makeRawAST("ok", ValidatedExternalSource("test.ext", "contract-1"), null, null, null, Expression);
		var debtExpr = makeRawAST(":ok", MigrationDebt("test.debt", "haxe.elixir.codex-75i.4"), null, null, null, Expression);
		for (expr in [userExpr, extExpr, debtExpr]) {
			var comp = FunctionResultInvariant.classifyCompletion(expr, false);
			assertTrue(comp.match(OpaqueRaw(_, Expression, null)), "authorized Expression ERaw is valid OpaqueRaw");
			assertEquals(null, FunctionResultInvariant.problemForCompletion(comp, false), "authorized Expression ERaw has no problem");
		}

		// Statement-only raw nodes fail closed in Value position even with valid authority.
		var stmtRaw = makeRawAST("Process.put(:k, :v)", MigrationDebt("ExceptionBuilder.stacktraceCapture", "haxe.elixir.codex-75i.4"), null, null, null,
			Statement);
		var stmtComp = FunctionResultInvariant.classifyCompletion(stmtRaw, false);
		assertTrue(stmtComp.match(OpaqueRaw(MigrationDebt, Statement, _)), "Statement ERaw classifies with Statement role");
		assertTrue(FunctionResultInvariant.problemForCompletion(stmtComp, false) != null, "Statement ERaw is rejected in Value tail");

		// Unattributed (UnclassifiedLegacy) raw fails closed.
		var legacyRaw = makeAST(ERaw("42"));
		var legacyComp = FunctionResultInvariant.classifyCompletion(legacyRaw, false);
		assertTrue(legacyComp.match(OpaqueRaw(UnclassifiedLegacy, Expression, _)), "unattributed ERaw classifies as UnclassifiedLegacy");
		assertTrue(FunctionResultInvariant.problemForCompletion(legacyComp, false) != null, "unattributed ERaw is rejected in Value tail");

		// InvalidOrdinaryLowering fails closed.
		var invalidRaw = makeRawAST("42", InvalidOrdinaryLowering("bad.pass", "raw lowering forbidden"));
		var invalidComp = FunctionResultInvariant.classifyCompletion(invalidRaw, false);
		assertTrue(invalidComp.match(OpaqueRaw(InvalidOrdinaryLowering, Expression, _)), "InvalidOrdinaryLowering classifies accurately");
		assertTrue(FunctionResultInvariant.problemForCompletion(invalidComp, false) != null, "InvalidOrdinaryLowering is rejected in Value tail");

		// Empty ERaw fails closed even with ExplicitUserInjection.
		var emptyRaw = makeRawAST("   ", ExplicitUserInjection("test.user"));
		assertTrue(FunctionResultInvariant.problemForCompletion(FunctionResultInvariant.classifyCompletion(emptyRaw, false), false) != null,
			"empty ERaw is rejected even with ExplicitUserInjection");
	}

	static function testFirstDegradingPassAttributionAndRepair():Void {
		var validModule = makeAST(EModule("AttrProbe", [], [makeContractedDef("compute", makeAST(EInteger(0)), Value, false)]));
		var degradedModule = makeAST(EModule("AttrProbe", [], [makeContractedDef("compute", makeAST(EBlock([])), Value, false)]));

		var s0 = FunctionResultInvariant.capture(validModule, "AttrProbe");
		var s1 = FunctionResultInvariant.validateTransition(degradedModule, "AttrProbe", "FirstBadPass", s0);
		var s2 = FunctionResultInvariant.validateTransition(degradedModule, "AttrProbe", "SecondPass", s1);
		assertEquals("FirstBadPass", s2.get("Probe.compute/0").degradedAt, "first degrading granular pass is preserved across later passes");

		// Repairing the result clears degradedAt.
		var s3 = FunctionResultInvariant.validateTransition(validModule, "AttrProbe", "RepairPass", s2);
		assertEquals(null, s3.get("Probe.compute/0").degradedAt, "repairing the result clears degradedAt");
		FunctionResultInvariant.assertNoDegradedResults(s3);
	}
}
#end
