package tools;

#if macro
import haxe.macro.Context;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EInterpolationPart;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTPrinter;
import reflaxe.elixir.ast.ElixirASTShallowEquality;
import reflaxe.elixir.ast.ElixirASTStructuralDigest;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.SemanticLegality.SemanticFamilyId;
import reflaxe.elixir.ast.analyzers.OptimizedVarUseAnalyzer;
import reflaxe.elixir.ast.analyzers.VariableUsageCollector;
import reflaxe.elixir.ast.PassContext;
import reflaxe.elixir.ast.transformers.ClosureUnusedAssignmentDiscardTransforms;
import reflaxe.elixir.ast.transformers.EFnArgCleanupTransforms;
import reflaxe.elixir.ast.transformers.InlineUnderscoreTempUsedOnceTransforms;
import reflaxe.elixir.ast.transformers.InterpolateIIFEWrapTransforms;
import reflaxe.elixir.ast.transformers.ScopedVarRewriter;
import reflaxe.elixir.ast.transformers.StringInterpolationTransforms;
import reflaxe.elixir.ast.transformers.UnusedDefpPrune;
import reflaxe.elixir.ast.validation.PhaseLegalityValidator;
import sys.io.File;

using StringTools;

/**
 * Focused contract tests for structural string interpolation (`EInterpolatedString`,
 * `haxe.elixir.codex-75i.2`).
 */
class TestStructuralInterpolation {
	public static function run():Void {
		testFlatteningLiteralMergingAndZeroRawDebt();
		testPrinterEscapingAndIifeBoundaries();
		testAnalyzersRewritersAndUnusedDefpPrune();
		testEqualityDigestAndMetadataPreservation();
		testExtractedOwnershipBoundaries();
		Sys.println("Structural interpolation contracts passed");
	}

	static function fail(message:String):Void {
		Context.error('[TestStructuralInterpolation] ' + message, Context.currentPos());
	}

	static function assertTrue(cond:Bool, message:String):Void {
		if (!cond)
			fail(message);
	}

	static function assertEquals<T>(expected:T, actual:T, message:String):Void {
		if (expected != actual)
			fail('$message (expected=${Std.string(expected)}, actual=${Std.string(actual)})');
	}

	static function testFlatteningLiteralMergingAndZeroRawDebt():Void {
		var pos = Context.currentPos();
		// Adjacent literal parts across StringConcat (`"a#" + "{" + name`) must merge before escaping
		// so literal `#{` never turns into live Elixir interpolation.
		var concat = makeAST(EBinary(StringConcat, makeAST(EBinary(StringConcat, makeAST(EString("a#"), pos), makeAST(EString("{"), pos)), pos),
			makeAST(EVar("name"), pos)),
			pos);
		var result = StringInterpolationTransforms.pass(concat);
		switch (result.def) {
			case EInterpolatedString([Literal("a#{"), Expr({def: EVar("name")})]):
			default:
				fail('Expected flattened EInterpolatedString([Literal("a#{"), Expr(EVar("name"))]), got: ' + Std.string(result.def));
		}
		assertEquals('"a\\#{#{name}"', ElixirASTPrinter.print(result), "literal #{ stays escaped next to live interpolation");

		// PhaseLegalityValidator must see zero StructuralInterpolation ERaw debt.
		var moduleAst = makeAST(EModule("InterpSample", [], [makeAST(EDef("greet", [PVar("name")], null, result), pos)]), pos);
		var ctx = new PassContext("InterpSample", moduleAst);
		var report = PhaseLegalityValidator.evaluateBoundary(ctx, PrePrinter);
		var debtCount = report.inventory.countsByFamily.exists(SemanticFamilyId.StructuralInterpolation) ? report.inventory.countsByFamily.get(SemanticFamilyId.StructuralInterpolation) : 0;
		assertEquals(0, debtCount, "structural interpolation produces zero ERaw interpolation debt");
	}

	static function testPrinterEscapingAndIifeBoundaries():Void {
		// Escaping of quotes, backslashes, control characters, and literal #{.
		var escaped = makeAST(EInterpolatedString([
			Literal('quote " slash \\ nl\ncr\rtab\tmarker #{raw} '),
			Expr(makeAST(EVar("val")))
		]));
		assertEquals('"quote \\" slash \\\\ nl\\ncr\\rtab\\tmarker \\#{raw} #{val}"', ElixirASTPrinter.print(escaped),
			"printer escapes special characters and literal #{ only in Literal parts");

		// Unmerged adjacent Literal parts must coalesce before escaping so `Literal("a#") + Literal("{b")`
		// can never emit a live `#{` interpolation marker.
		var unmergedLiterals = makeAST(EInterpolatedString([Literal("a#"), Literal("{b"), Expr(makeAST(EVar("x")))]));
		assertEquals('"a\\#{b#{x}"', ElixirASTPrinter.print(unmergedLiterals), "printer coalesces adjacent Literal parts before escaping #{");

		// Trivial field chain stays unwrapped; InterpolateIIFEWrapTransforms wraps structural
		// multi-statement/assignment expressions while leaving calls with string args like "a = b" unwrapped.
		var fieldExpr = makeAST(EField(makeAST(EVar("account")), "name"));
		var simple = makeAST(EInterpolatedString([Literal("Account: "), Expr(fieldExpr)]));
		assertEquals('"Account: #{account.name}"', ElixirASTPrinter.print(InterpolateIIFEWrapTransforms.pass(simple)),
			"trivial field chain is not wrapped in an IIFE");

		var callWithEqStr = makeAST(EInterpolatedString([Literal("r="), Expr(makeAST(ECall(null, "fmt", [makeAST(EString("a = b"))])))]));
		var printedCall = ElixirASTPrinter.print(InterpolateIIFEWrapTransforms.pass(callWithEqStr));
		assertEquals('"r=#{fmt("a = b")}"', printedCall, "structural IIFE wrap does not trigger on string literals containing ' = '");

		var multiStmt = makeAST(EBlock([makeAST(EMatch(PVar("x"), makeAST(EInteger(1)))), makeAST(EVar("x"))]));
		var wrapped = InterpolateIIFEWrapTransforms.pass(makeAST(EInterpolatedString([Literal("v="), Expr(multiStmt)])));
		var printedWrapped = ElixirASTPrinter.print(wrapped);
		assertTrue(printedWrapped.indexOf("#{(fn ->") != -1 && printedWrapped.indexOf("end).()}") != -1,
			"InterpolateIIFEWrapTransforms wraps multi-statement interpolation expression structurally");
	}

	static function testAnalyzersRewritersAndUnusedDefpPrune():Void {
		var interp = makeAST(EInterpolatedString([
			Literal("secret_var "),
			Expr(makeAST(EVar("used_var"))),
			Literal(" "),
			Expr(makeAST(ECall(null, "helper_fn", [makeAST(EVar("arg_var"))])))
		]));

		// OptimizedVarUseAnalyzer (both build and buildExact) visits Expr parts and ignores Literal text.
		var block = makeAST(EBlock([interp]));
		var usageIndex = OptimizedVarUseAnalyzer.build([interp]);
		var exactIndex = OptimizedVarUseAnalyzer.buildExact([interp]);
		assertTrue(OptimizedVarUseAnalyzer.usedLater(usageIndex, 0, "used_var"), "OptimizedVarUseAnalyzer.build finds EVar in EInterpolatedString");
		assertTrue(OptimizedVarUseAnalyzer.usedLater(usageIndex, 0, "arg_var"), "OptimizedVarUseAnalyzer.build finds nested call arg in EInterpolatedString");
		assertTrue(!OptimizedVarUseAnalyzer.usedLater(usageIndex, 0, "secret_var"),
			"OptimizedVarUseAnalyzer.build ignores Literal text in EInterpolatedString");
		assertTrue(OptimizedVarUseAnalyzer.usedLater(exactIndex, 0, "used_var"), "OptimizedVarUseAnalyzer.buildExact finds EVar in EInterpolatedString");
		assertTrue(!OptimizedVarUseAnalyzer.usedLater(exactIndex, 0, "secret_var"),
			"OptimizedVarUseAnalyzer.buildExact ignores Literal text in EInterpolatedString");

		// VariableUsageCollector visits Expr parts and ignores Literal text.
		var refs = VariableUsageCollector.referencedInFunctionScope(block);
		assertTrue(refs.exists("used_var") && refs.exists("arg_var"), "VariableUsageCollector finds vars inside EInterpolatedString Expr parts");
		assertTrue(!refs.exists("secret_var"), "VariableUsageCollector ignores identifiers inside Literal parts");

		// ScopedVarRewriter rewrites Expr parts and never touches Literal text.
		var replacements = ["used_var" => "renamed_var", "secret_var" => "MUST_NOT_CHANGE"];
		var rewritten = ScopedVarRewriter.rewrite(interp, replacements);
		assertEquals('"secret_var #{renamed_var} #{helper_fn(arg_var)}"', ElixirASTPrinter.print(rewritten),
			"ScopedVarRewriter rewrites Expr parts without mutating Literal text");

		// UnusedDefpPrune retains a defp whose only call site is inside EInterpolatedString.
		var modWithDefp = makeAST(EModule("PruneProbe", [], [
			makeAST(EDefp("helper_fn", [PVar("x")], null, makeAST(EVar("x")))),
			makeAST(EDef("run", [PVar("used_var"), PVar("arg_var")], null, interp))
		]));
		var pruned = UnusedDefpPrune.prunePass(modWithDefp);
		switch (pruned.def) {
			case EModule(_, _, body):
				assertEquals(2, body.length, "UnusedDefpPrune retains defp called only inside EInterpolatedString");
			default:
				fail("UnusedDefpPrune changed EModule shape");
		}

		// Hand-written use-walkers must see variable references inside EInterpolatedString:
		// 1. ClosureUnusedAssignmentDiscardTransforms must NOT discard a binding only used in EInterpolatedString.
		var closureUseAst = makeAST(EFn([
			{
				args: [PVar("x")],
				guard: null,
				body: makeAST(EBlock([
					makeAST(EMatch(PVar("msg"), makeAST(EVar("x")))),
					makeAST(EInterpolatedString([Literal("v="), Expr(makeAST(EVar("msg")))]))
				]))
			}
		]));
		var closureAfter = ClosureUnusedAssignmentDiscardTransforms.discardPass(closureUseAst);
		assertTrue(ElixirASTPrinter.print(closureAfter).indexOf("msg = x") != -1,
			"ClosureUnusedAssignmentDiscardTransforms retains binding used inside EInterpolatedString");

		// 2. EFnArgCleanupTransforms must NOT underscore a closure parameter only used in EInterpolatedString.
		var fnArgUseAst = makeAST(EFn([
			{
				args: [PVar("label")],
				guard: null,
				body: makeAST(EInterpolatedString([Literal("L:"), Expr(makeAST(EVar("label")))]))
			}
		]));
		var fnArgAfter = EFnArgCleanupTransforms.cleanupPass(fnArgUseAst);
		assertTrue(ElixirASTPrinter.print(fnArgAfter).indexOf("fn label ->") != -1,
			"EFnArgCleanupTransforms preserves closure param used inside EInterpolatedString");

		// 3. InlineUnderscoreTempUsedOnceTransforms sees a single use inside EInterpolatedString.
		var inlineProbe = makeAST(EBlock([
			makeAST(EMatch(PVar("_tmp"), makeAST(EVar("src")))),
			makeAST(EInterpolatedString([Literal("t="), Expr(makeAST(EVar("_tmp")))]))
		]));
		var inlineAfter = InlineUnderscoreTempUsedOnceTransforms.pass(inlineProbe);
		assertEquals('"t=#{src}"', ElixirASTPrinter.print(inlineAfter),
			"InlineUnderscoreTempUsedOnceTransforms sees and inlines _tmp used inside EInterpolatedString");
	}

	static function testEqualityDigestAndMetadataPreservation():Void {
		var pos = Context.currentPos();
		var meta:ElixirMetadata = {sourceExpr: Context.typeExpr(macro "x")};
		var varNode = makeASTWithMeta(EVar("x"), meta, pos);
		var concat = makeAST(EBinary(StringConcat, makeAST(EString("hi "), pos), varNode), pos);
		var result = StringInterpolationTransforms.pass(concat);

		switch (result.def) {
			case EInterpolatedString([Literal("hi "), Expr(child)]):
				assertEquals(meta, child.metadata, "embedded Expr preserves its metadata");
				assertEquals(pos, child.pos, "embedded Expr preserves its source position");
			default:
				fail("Expected EInterpolatedString with preserved Expr child");
		}

		// ECall/ERemoteCall sanitized inside stringInterpolationPass must preserve metadata & pos.
		var callMeta:ElixirMetadata = {sourceExpr: Context.typeExpr(macro "call")};
		var remoteCall = makeASTWithMeta(ERemoteCall(makeAST(EVar("Foo"), pos), "bar", [makeAST(EVar("x"), pos)]), callMeta, pos);
		var callConcat = makeAST(EBinary(StringConcat, makeAST(EString("r="), pos), remoteCall), pos);
		var callInterp = StringInterpolationTransforms.pass(callConcat);
		switch (callInterp.def) {
			case EInterpolatedString([Literal("r="), Expr(child)]):
				assertEquals(callMeta, child.metadata, "sanitized ERemoteCall inside EInterpolatedString preserves metadata");
				assertEquals(pos, child.pos, "sanitized ERemoteCall inside EInterpolatedString preserves pos");
			default:
				fail("Expected EInterpolatedString with preserved ERemoteCall child");
		}

		// Shallow equality & structural digest distinguish literal and expression changes.
		var copy = makeASTWithMeta(EInterpolatedString([Literal("hi "), Expr(varNode)]), result.metadata, result.pos);
		var diffLit = makeASTWithMeta(EInterpolatedString([Literal("bye "), Expr(varNode)]), result.metadata, result.pos);
		assertTrue(ElixirASTShallowEquality.sameNode(result, copy), "identical EInterpolatedString parts match shallow equality");
		assertTrue(!ElixirASTShallowEquality.sameNode(result, diffLit), "different Literal part fails shallow equality");
		assertEquals(ElixirASTStructuralDigest.digest(result), ElixirASTStructuralDigest.digest(copy), "identical EInterpolatedString has same digest");
		assertTrue(ElixirASTStructuralDigest.digest(result) != ElixirASTStructuralDigest.digest(diffLit), "different EInterpolatedString has different digest");
	}

	static function testExtractedOwnershipBoundaries():Void {
		// Dead-code / single-owner audit: StringInterpolationTransforms owns string interpolation,
		// and ElixirASTTransformer no longer retains the legacy alias or duplicate implementation.
		var transformerSource = File.getContent("src/reflaxe/elixir/ast/ElixirASTTransformer.hx");
		assertTrue(transformerSource.indexOf("alias_stringInterpolationPass") == -1,
			"ElixirASTTransformer must not retain alias_stringInterpolationPass after extraction");
		assertTrue(transformerSource.indexOf("function stringInterpolationPass(") == -1,
			"ElixirASTTransformer must not retain duplicate stringInterpolationPass implementation");
	}
}
#end
