package tools;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Type;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirASTPrinter;
import reflaxe.elixir.ast.analyzers.RangeIterationAnalyzer;
import reflaxe.elixir.ast.builders.LoopBuilder;
import reflaxe.elixir.ast.loop_ir.LoopIR;

/**
 * Focused contract tests for the closed builder-local `LoopIR` plan
 * (`haxe.elixir.codex-75i.12`):
 * - plan construction & explicit `NoMatch` reasons on typed Haxe expressions;
 * - `RangeIterationAnalyzer.findIncrement` on real Haxe increment shapes;
 * - `LoopPlanValidator` completeness and no-placeholder enforcement;
 * - `LoopBuilder.emitFromPlan` emitting strictly from the plan with no
 *   `originalExpr` or `buildExpr` access.
 */
class TestLoopIR {
	public static function run():Void {
		testFindIncrementCases();
		testRangeForPlanConstruction();
		testNoMatchReasons();
		testValidatorCompletenessAndPlaceholders();
		testEmitFromPlanWithoutOriginalExpr();
		Sys.println("LoopIR closed-plan contracts passed");
	}

	static function fail(message:String):Void {
		Context.error('[TestLoopIR] ' + message, Context.currentPos());
	}

	static function assertTrue(cond:Bool, message:String):Void {
		if (!cond)
			fail(message);
	}

	static function assertEquals<T>(expected:T, actual:T, message:String):Void {
		if (expected != actual)
			fail('$message (expected=${Std.string(expected)}, actual=${Std.string(actual)})');
	}

	static function assertNoMatch(expected:LoopNoMatchReason, actual:LoopPlanResult, message:String):Void {
		switch (actual) {
			case NoMatch(reason) if (Std.string(expected) == Std.string(reason)):
			case _:
				fail('$message (expected=NoMatch(${Std.string(expected)}), actual=${Std.string(actual)})');
		}
	}

	static function dummyBuildExpr(e:TypedExpr):ElixirAST {
		return switch (e.expr) {
			case TConst(TInt(n)):
				makeAST(EInteger(n));
			case TConst(TString(s)):
				makeAST(EString(s));
			case TLocal(v):
				makeAST(EVar(v.name));
			case TBlock(exprs) if (exprs.length == 0):
				makeAST(EAtom("ok"));
			case TBlock(exprs):
				makeAST(EBlock([for (child in exprs) dummyBuildExpr(child)]));
			case TBinop(OpAdd, a, b):
				makeAST(EBinary(Add, dummyBuildExpr(a), dummyBuildExpr(b)));
			case _:
				makeAST(EAtom("expr"));
		};
	}

	static function makeVar(id:Int, name:String):TVar {
		var intType = Context.typeof(macro 0);
		return {
			id: id,
			name: name,
			t: intType,
			capture: false,
			extra: null,
			meta: null,
			isStatic: false
		};
	}

	static function makeTypedInt(n:Int):TypedExpr {
		return {
			expr: TConst(TInt(n)),
			pos: Context.currentPos(),
			t: Context.typeof(macro 0)
		};
	}

	static function makeTypedLocal(v:TVar):TypedExpr {
		return {
			expr: TLocal(v),
			pos: Context.currentPos(),
			t: v.t
		};
	}

	static function makeTypedBlock(exprs:Array<TypedExpr>):TypedExpr {
		return {
			expr: TBlock(exprs),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
	}

	static function makeInterval(start:Int, end:Int):TypedExpr {
		return {
			expr: TBinop(OpInterval, makeTypedInt(start), makeTypedInt(end)),
			pos: Context.currentPos(),
			t: Context.typeof(macro 0...1)
		};
	}

	static function extractWhileBody(expr:Expr):TypedExpr {
		var typed = Context.typeExpr(expr);
		function findWhile(e:TypedExpr):Null<TypedExpr> {
			if (e == null)
				return null;
			return switch (e.expr) {
				case TWhile(_, body, _):
					body;
				case TBlock(exprs):
					for (child in exprs) {
						var found = findWhile(child);
						if (found != null)
							return found;
					}
					null;
				case _:
					null;
			};
		}
		var body = findWhile(typed);
		if (body == null)
			fail("expected TWhile inside typed fixture");
		return body;
	}

	static function extractWhileExpr(expr:Expr):TypedExpr {
		var typed = Context.typeExpr(expr);
		function findWhile(e:TypedExpr):Null<TypedExpr> {
			if (e == null)
				return null;
			return switch (e.expr) {
				case TWhile(_, _, _):
					e;
				case TBlock(exprs):
					for (child in exprs) {
						var found = findWhile(child);
						if (found != null)
							return found;
					}
					null;
				case _:
					null;
			};
		}
		var whileNode = findWhile(typed);
		if (whileNode == null)
			fail("expected TWhile inside typed fixture");
		return whileNode;
	}

	static function testFindIncrementCases():Void {
		var postIncBody = extractWhileBody(macro {
			var i = 0;
			while (i < 5) {
				i++;
			}
		});
		var postInc = RangeIterationAnalyzer.findIncrement(postIncBody, "i");
		assertTrue(postInc != null && postInc.step == 1, "findIncrement detects postfix i++");

		var preIncBody = extractWhileBody(macro {
			var i = 0;
			while (i < 5) {
				++i;
			}
		});
		var preInc = RangeIterationAnalyzer.findIncrement(preIncBody, "i");
		assertTrue(preInc != null && preInc.step == 1, "findIncrement detects prefix ++i");

		var addAssignBody = extractWhileBody(macro {
			var i = 0;
			while (i < 10) {
				i += 2;
			}
		});
		var addAssign = RangeIterationAnalyzer.findIncrement(addAssignBody, "i");
		assertTrue(addAssign != null && addAssign.step == 2, "findIncrement detects i += 2");

		var addExplicitBody = extractWhileBody(macro {
			var i = 0;
			while (i < 10) {
				i = i + 3;
			}
		});
		var addExplicit = RangeIterationAnalyzer.findIncrement(addExplicitBody, "i");
		assertTrue(addExplicit != null && addExplicit.step == 3, "findIncrement detects i = i + 3");

		var addCommutedBody = extractWhileBody(macro {
			var i = 0;
			while (i < 10) {
				i = 4 + i;
			}
		});
		var addCommuted = RangeIterationAnalyzer.findIncrement(addCommutedBody, "i");
		assertTrue(addCommuted != null && addCommuted.step == 4, "findIncrement detects i = 4 + i");

		var zeroStepBody = extractWhileBody(macro {
			var i = 0;
			while (i < 10) {
				i += 0;
			}
		});
		assertTrue(RangeIterationAnalyzer.findIncrement(zeroStepBody, "i") == null, "findIncrement rejects zero step i += 0");

		var wrongVarBody = extractWhileBody(macro {
			var i = 0;
			var j = 0;
			while (i < 10) {
				j++;
			}
		});
		assertTrue(RangeIterationAnalyzer.findIncrement(wrongVarBody, "i") == null, "findIncrement ignores increments of other variables");

		var nestedClosureBody = extractWhileBody(macro {
			var i = 0;
			while (i < 10) {
				var fn = function() {
					i++;
				};
				fn();
			}
		});
		assertTrue(RangeIterationAnalyzer.findIncrement(nestedClosureBody, "i") == null, "findIncrement ignores increments inside nested closures");

		var conditionalIncBody = extractWhileBody(macro {
			var i = 0;
			var flag = true;
			while (i < 10) {
				if (flag) {
					i += 2;
				}
			}
		});
		assertTrue(RangeIterationAnalyzer.findIncrement(conditionalIncBody, "i") == null, "findIncrement ignores conditional-only increments");

		var shadowedWhile = extractWhileExpr(macro {
			var i = 0;
			while (i < 10) {
				{
					var i = 0;
					i++;
				}
			}
		});
		assertNoMatch(MissingLoopIncrement("i"), LoopBuilder.analyzeLoop(shadowedWhile, dummyBuildExpr),
			"analyzeWhileLoop ignores shadowed inner local increments via TVar.id");
	}

	static function testRangeForPlanConstruction():Void {
		var iVar = makeVar(101, "itemIndex");
		var body = makeTypedBlock([makeTypedLocal(iVar)]);
		var forExpr:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 5), body),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};

		var result = LoopBuilder.analyzeLoop(forExpr, dummyBuildExpr, s -> "item_index");
		switch (result) {
			case Matched(RangeFor(plan)):
				assertEquals(1, plan.step, "RangeFor default step is 1");
				assertEquals(false, plan.isInclusive, "Haxe ... interval is exclusive");
				assertEquals("itemIndex", plan.element.varName, "element varName preserved");
				assertEquals(EnumEach, plan.strategy, "simple range loop defaults to EnumEach");
				assertEquals(false, plan.effects.modifiesAccumulator, "no outer accumulator mutation");
				assertEquals(false, plan.effects.hasComplexControl, "no complex control flow");
				assertEquals(Valid, LoopPlanValidator.validate(RangeFor(plan)), "matched RangeFor plan passes validator");
			case other:
				fail('expected Matched(RangeFor), got ${Std.string(other)}');
		}

		// Nested range loop with inner break must NOT be misclassified as outer break
		var innerVar = makeVar(102, "j");
		var innerFor:TypedExpr = {
			expr: TFor(innerVar, makeInterval(0, 3), {
				expr: TBreak,
				pos: Context.currentPos(),
				t: Context.typeof(macro {})
			}),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		var outerFor:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 4), makeTypedBlock([innerFor])),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		switch (LoopBuilder.analyzeLoop(outerFor, dummyBuildExpr)) {
			case Matched(RangeFor(plan)):
				assertTrue(plan.effects.hasNestedLoops, "nested loop recorded in BodyEffects");
			case other:
				fail('expected Matched(RangeFor) for outer loop with inner-only break, got ${Std.string(other)}');
		}
	}

	static function testNoMatchReasons():Void {
		// 1. Non-loop expression
		var nonLoop = Context.typeExpr(macro 1 + 2);
		assertNoMatch(NotALoop, LoopBuilder.analyzeLoop(nonLoop, dummyBuildExpr), "non-loop returns NotALoop");

		// 2. Collection iterator (non-range TFor)
		var itemVar = makeVar(201, "item");
		var collFor:TypedExpr = {
			expr: TFor(itemVar, Context.typeExpr(macro [1, 2, 3]), makeTypedBlock([makeTypedLocal(itemVar)])),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		assertNoMatch(NonRangeIterator, LoopBuilder.analyzeLoop(collFor, dummyBuildExpr), "non-range TFor returns NonRangeIterator");

		// 3. Early exits: break, continue, return
		var iVar = makeVar(202, "i");
		var breakFor:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 5), {
				expr: TBreak,
				pos: Context.currentPos(),
				t: Context.typeof(macro {})
			}),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		assertNoMatch(UnsupportedEarlyExit("break"), LoopBuilder.analyzeLoop(breakFor, dummyBuildExpr), "break returns UnsupportedEarlyExit");

		var continueFor:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 5), {
				expr: TContinue,
				pos: Context.currentPos(),
				t: Context.typeof(macro {})
			}),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		assertNoMatch(UnsupportedEarlyExit("continue"), LoopBuilder.analyzeLoop(continueFor, dummyBuildExpr), "continue returns UnsupportedEarlyExit");

		var returnFor:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 5), {
				expr: TReturn(makeTypedInt(1)),
				pos: Context.currentPos(),
				t: Context.typeof(macro {})
			}),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		assertNoMatch(UnsupportedEarlyExit("return"), LoopBuilder.analyzeLoop(returnFor, dummyBuildExpr), "return returns UnsupportedEarlyExit");

		// 4. Outer accumulator mutation
		var sumVar = makeVar(203, "sum");
		var accBody:TypedExpr = {
			expr: TBinop(OpAssignOp(OpAdd), makeTypedLocal(sumVar), makeTypedLocal(iVar)),
			pos: Context.currentPos(),
			t: sumVar.t
		};
		var accFor:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 5), accBody),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		assertNoMatch(UnsupportedAccumulator("sum"), LoopBuilder.analyzeLoop(accFor, dummyBuildExpr),
			"outer accumulator mutation returns UnsupportedAccumulator");

		// 4b. Outer persistent array mutation (arr.push(i) and arr[0] = 1)
		var arrPushOuter = Context.typeExpr(macro {
			var arr:Array<Int> = [];
			arr.push(1);
		});
		var pushCallExpr:TypedExpr = switch (arrPushOuter.expr) {
			case TBlock([_, callExpr]):
				callExpr;
			case _:
				fail("expected arr.push call");
				arrPushOuter;
		};
		var pushFor:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 5), pushCallExpr),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		assertNoMatch(UnsupportedAccumulator("arr"), LoopBuilder.analyzeLoop(pushFor, dummyBuildExpr),
			"outer arr.push mutation returns UnsupportedAccumulator");

		var arrIndexOuter = Context.typeExpr(macro {
			var arr:Array<Int> = [0, 0];
			arr[0] = 1;
		});
		var indexAssignExpr:TypedExpr = switch (arrIndexOuter.expr) {
			case TBlock([_, assignExpr]):
				assignExpr;
			case _:
				fail("expected arr[0] = 1 assignment");
				arrIndexOuter;
		};
		var indexFor:TypedExpr = {
			expr: TFor(iVar, makeInterval(0, 5), indexAssignExpr),
			pos: Context.currentPos(),
			t: Context.typeof(macro {})
		};
		assertNoMatch(UnsupportedAccumulator("arr"), LoopBuilder.analyzeLoop(indexFor, dummyBuildExpr),
			"outer arr[0] = 1 mutation returns UnsupportedAccumulator");

		// 5. While loops: missing condition, missing increment, unknown start, do-while
		var flagWhile = extractWhileExpr(macro {
			var running = true;
			while (running) {
				running = false;
			}
		});
		assertNoMatch(MissingWhileRangeCondition, LoopBuilder.analyzeLoop(flagWhile, dummyBuildExpr),
			"non-range while condition returns MissingWhileRangeCondition");

		var noIncWhile = extractWhileExpr(macro {
			var i = 0;
			while (i < 5) {
				var x = i;
			}
		});
		assertNoMatch(MissingLoopIncrement("i"), LoopBuilder.analyzeLoop(noIncWhile, dummyBuildExpr), "while without increment returns MissingLoopIncrement");

		var incWhile = extractWhileExpr(macro {
			var i = 5;
			while (i < 10) {
				i++;
			}
		});
		assertNoMatch(UnknownRangeStart("i"), LoopBuilder.analyzeLoop(incWhile, dummyBuildExpr),
			"standalone while with increment returns UnknownRangeStart instead of fabricating start=0");

		var doWhile = extractWhileExpr(macro {
			var i = 0;
			do {
				i++;
			} while (i < 5);
		});
		assertNoMatch(UnsupportedLoopForm("do-while"), LoopBuilder.analyzeLoop(doWhile, dummyBuildExpr), "do-while returns UnsupportedLoopForm");
	}

	static function testValidatorCompletenessAndPlaceholders():Void {
		var cleanEffects:BodyEffects = {
			hasSideEffects: true,
			producesValue: false,
			modifiesAccumulator: false,
			hasNestedLoops: false,
			hasComplexControl: false
		};

		// Placeholder ENil in start is rejected
		var nilStartPlan:LoopPlan = RangeFor({
			start: makeAST(ENil),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		});
		assertTrue(LoopPlanValidator.validate(nilStartPlan) != Valid, "validator rejects ENil placeholder in RangeFor.start");

		// Placeholder ENil in collection is rejected
		var nilCollPlan:LoopPlan = CollectionFor({
			collection: makeAST(ENil),
			element: {varName: "x", pattern: PVar("x")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		});
		assertTrue(LoopPlanValidator.validate(nilCollPlan) != Valid, "validator rejects ENil placeholder in CollectionFor.collection");

		// Placeholder ENil in while condition is rejected
		var nilCondPlan:LoopPlan = While({
			condition: makeAST(ENil),
			body: makeAST(EAtom("ok")),
			normalWhile: true,
			effects: cleanEffects
		});
		assertTrue(LoopPlanValidator.validate(nilCondPlan) != Valid, "validator rejects ENil placeholder in While.condition");

		// Zero step is rejected
		var zeroStepPlan:LoopPlan = RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 0,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		});
		assertTrue(LoopPlanValidator.validate(zeroStepPlan) != Valid, "validator rejects step == 0");

		// EnumMap without yield is rejected
		var missingYieldPlan:LoopPlan = RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumMap
		});
		assertTrue(LoopPlanValidator.validate(missingYieldPlan) != Valid, "validator rejects EnumMap without yield");

		// Comprehension without filters is rejected
		var missingFilterPlan:LoopPlan = RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: {expr: makeAST(EVar("i")), isConditional: false, targetAccumulator: null},
			effects: cleanEffects,
			strategy: Comprehension
		});
		assertTrue(LoopPlanValidator.validate(missingFilterPlan) != Valid, "validator rejects Comprehension without filters");

		// Unmodeled accumulator mutation is rejected
		var accPlan:LoopPlan = RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: {
				hasSideEffects: false,
				producesValue: false,
				modifiesAccumulator: true,
				hasNestedLoops: false,
				hasComplexControl: false
			},
			strategy: EnumEach
		});
		assertTrue(LoopPlanValidator.validate(accPlan) != Valid, "validator rejects unmodeled accumulator mutation");

		// Negative step with exclusive end bound is rejected
		var negExclusivePlan:LoopPlan = RangeFor({
			start: makeAST(EInteger(5)),
			end: makeAST(EInteger(0)),
			step: -1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		});
		assertTrue(LoopPlanValidator.validate(negExclusivePlan) != Valid, "validator rejects negative step with exclusive end");

		// Filters on EnumEach / EnumMap / ForGenerator are rejected (never silently dropped)
		var eachWithFilters:LoopPlan = RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [{condition: makeAST(EAtom("true")), scope: PreIteration}],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		});
		assertTrue(LoopPlanValidator.validate(eachWithFilters) != Valid, "validator rejects filters on EnumEach");

		var eachWithYield:LoopPlan = RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: {expr: makeAST(EVar("i")), isConditional: false, targetAccumulator: null},
			effects: cleanEffects,
			strategy: EnumEach
		});
		assertTrue(LoopPlanValidator.validate(eachWithYield) != Valid, "validator rejects yield on EnumEach");

		var mapWithTargetAcc:LoopPlan = CollectionFor({
			collection: makeAST(EVar("items")),
			element: {varName: "x", pattern: PVar("x")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: {expr: makeAST(EVar("x")), isConditional: false, targetAccumulator: "acc"},
			effects: cleanEffects,
			strategy: EnumMap
		});
		assertTrue(LoopPlanValidator.validate(mapWithTargetAcc) != Valid, "validator rejects targetAccumulator on EnumMap");

		var compWithPostFilter:LoopPlan = CollectionFor({
			collection: makeAST(EVar("items")),
			element: {varName: "x", pattern: PVar("x")},
			body: makeAST(EAtom("ok")),
			filters: [{condition: makeAST(EAtom("true")), scope: PostIteration}],
			yield: {expr: makeAST(EVar("x")), isConditional: true, targetAccumulator: null},
			effects: cleanEffects,
			strategy: Comprehension
		});
		assertTrue(LoopPlanValidator.validate(compWithPostFilter) != Valid, "validator rejects PostIteration filter on Comprehension");
	}

	static function testEmitFromPlanWithoutOriginalExpr():Void {
		var cleanEffects:BodyEffects = {
			hasSideEffects: false,
			producesValue: true,
			modifiesAccumulator: false,
			hasNestedLoops: false,
			hasComplexControl: false
		};

		// 1. RangeFor + EnumEach (exclusive 0...5 -> Elixir inclusive 0..4//1)
		var eachAst = LoopBuilder.emitFromPlan(RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(ERemoteCall(makeAST(EVar("IO")), "inspect", [makeAST(EVar("i"))])),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		}));
		var eachPrinted = ElixirASTPrinter.print(eachAst);
		assertTrue(eachPrinted.indexOf("Enum.each(0..4//1") != -1 && eachPrinted.indexOf("IO.inspect(i)") != -1,
			'RangeFor EnumEach adjusts exclusive end bound (0...5 -> 0..4//1): $eachPrinted');

		// 1b. Zero-iteration exclusive 0...0 -> 0..-1//1 (empty range in Elixir)
		var emptyRangeAst = LoopBuilder.emitFromPlan(RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(0)),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		}));
		var emptyRangePrinted = ElixirASTPrinter.print(emptyRangeAst);
		assertTrue(emptyRangePrinted.indexOf("Enum.each(0..-1//1") != -1,
			'Zero-iteration exclusive range 0...0 emits empty Elixir range 0..-1//1: $emptyRangePrinted');

		// 1c. Inclusive range 0..5 keeps upper bound 5
		var inclusiveRangeAst = LoopBuilder.emitFromPlan(RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EInteger(5)),
			step: 1,
			isInclusive: true,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		}));
		var inclusiveRangePrinted = ElixirASTPrinter.print(inclusiveRangeAst);
		assertTrue(inclusiveRangePrinted.indexOf("Enum.each(0..5//1") != -1, 'Inclusive range 0..5 preserves upper bound: $inclusiveRangePrinted');

		// 1d. Dynamic exclusive end 0...n -> 0..(n - 1)//1
		var dynamicRangeAst = LoopBuilder.emitFromPlan(RangeFor({
			start: makeAST(EInteger(0)),
			end: makeAST(EVar("n")),
			step: 1,
			isInclusive: false,
			element: {varName: "i", pattern: PVar("i")},
			body: makeAST(EAtom("ok")),
			filters: [],
			yield: null,
			effects: cleanEffects,
			strategy: EnumEach
		}));
		var dynamicRangePrinted = ElixirASTPrinter.print(dynamicRangeAst);
		assertTrue(dynamicRangePrinted.indexOf("0..n - 1//1") != -1 || dynamicRangePrinted.indexOf("0..(n - 1)//1") != -1,
			'Dynamic exclusive range 0...n subtracts 1 from upper bound: $dynamicRangePrinted');

		// 2. CollectionFor + EnumMap
		var mapAst = LoopBuilder.emitFromPlan(CollectionFor({
			collection: makeAST(EVar("items")),
			element: {varName: "item", pattern: PVar("item")},
			body: makeAST(EAtom("unused_body")),
			filters: [],
			yield: {
				expr: makeAST(EBinary(Multiply, makeAST(EVar("item")), makeAST(EInteger(2)))),
				isConditional: false,
				targetAccumulator: null
			},
			effects: cleanEffects,
			strategy: EnumMap
		}));
		var mapPrinted = ElixirASTPrinter.print(mapAst);
		assertTrue(mapPrinted.indexOf("Enum.map(items") != -1 && mapPrinted.indexOf("item * 2") != -1,
			'CollectionFor EnumMap emits yield directly from plan: $mapPrinted');

		// 3. CollectionFor + Comprehension
		var compAst = LoopBuilder.emitFromPlan(CollectionFor({
			collection: makeAST(EVar("items")),
			element: {varName: "x", pattern: PVar("x")},
			body: makeAST(EAtom("unused_body")),
			filters: [
				{
					condition: makeAST(EBinary(Greater, makeAST(EVar("x")), makeAST(EInteger(0)))),
					scope: PreIteration
				}
			],
			yield: {
				expr: makeAST(EVar("x")),
				isConditional: true,
				targetAccumulator: null
			},
			effects: cleanEffects,
			strategy: Comprehension
		}));
		var compPrinted = ElixirASTPrinter.print(compAst);
		assertTrue(compPrinted.indexOf("for x <- items, x > 0") != -1, 'CollectionFor Comprehension emits directly from plan: $compPrinted');

		// 4. While plan
		var whileAst = LoopBuilder.emitFromPlan(While({
			condition: makeAST(EBinary(Less, makeAST(EVar("i")), makeAST(EInteger(3)))),
			body: makeAST(EAtom("step")),
			normalWhile: true,
			effects: cleanEffects
		}));
		var whilePrinted = ElixirASTPrinter.print(whileAst);
		assertTrue(whilePrinted.indexOf("Enum.reduce_while") != -1
			&& whilePrinted.indexOf("i < 3") != -1
			&& whilePrinted.indexOf("_acc") != -1,
			'While plan emits directly from plan with unused _acc binder: $whilePrinted');

		// 5. Invalid plan fails closed at emitFromPlan
		var threw = false;
		try {
			LoopBuilder.emitFromPlan(RangeFor({
				start: makeAST(ENil),
				end: makeAST(EInteger(5)),
				step: 1,
				isInclusive: false,
				element: {varName: "i", pattern: PVar("i")},
				body: makeAST(EAtom("ok")),
				filters: [],
				yield: null,
				effects: cleanEffects,
				strategy: EnumEach
			}));
		} catch (_:haxe.Exception) {
			threw = true;
		}
		assertTrue(threw, "emitFromPlan fails closed on unvalidated placeholder plan");
	}
}
#end
