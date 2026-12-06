// Differential fixture r25_control_flow_value_pos_assign (haxe.elixir.codex-sd6w).
// Covers control-flow expressions that assign outer locals while nested inside
// call arguments, binary/unary operands, container literals, assignments, and
// value-position `try` expressions (including evaluation order and short-circuit).
// Reference: haxe --interp. Run: scripts/test-differential.sh --fixture r25_control_flow_value_pos_assign
enum Opt {
	Some(v:Int);
	None;
}

class Main {
	static function run(name:String, f:Void->Dynamic) {
		try {
			Sys.println(name + "=" + Std.string(f()));
		} catch (e:Dynamic) {
			Sys.println(name + " THREW:" + Std.string(e));
		}
	}

	static function wrap(s:String):String
		return "[" + s + "]";

	static function pair(a:Dynamic, b:Dynamic):String
		return Std.string(a) + ":" + Std.string(b);

	static function triple(a:Dynamic, b:Dynamic, c:Dynamic):String
		return Std.string(a) + ":" + Std.string(b) + ":" + Std.string(c);

	static function mkOpt(flag:Bool, n:Int):Opt
		return flag ? Some(n) : None;

	static function maybeThrow(fail:Bool, x:Int):String {
		if (fail)
			throw "boom:" + x;
		return "ok:" + x;
	}

	static function callArgIf(c:Bool):String {
		var v = 1;
		var out = wrap(if (c) {
			v = 2;
			"a";
		} else "b");
		return out + "/" + v;
	}

	static function callArgStmtOnly(c:Bool):String {
		var v = 1;
		wrap(if (c) {
			v = 2;
			"a";
		} else "b");
		return "v=" + v;
	}

	static function callArgOrderBefore(c:Bool):String {
		var v = 1;
		var out = pair(v, if (c) {
			v = 2;
			"a";
		} else "b");
		return out + "/" + v;
	}

	static function callArgOrderAfter(c:Bool):String {
		var v = 1;
		var out = pair(if (c) {
			v = 2;
			"a";
		} else "b", v);
		return out + "/" + v;
	}

	static function callArgTwoControlFlows(c1:Bool, c2:Bool):String {
		var v = 1;
		var out = triple(if (c1) {
			v = v + 10;
			"A" + v;
		} else "a", v, if (c2) {
			v = v * 2;
			"B" + v;
		} else "b");
		return out + "/" + v;
	}

	static function callArgSwitch(flag:Bool):String {
		var v = 1;
		var out = wrap(switch mkOpt(flag, 7) {
			case Some(n):
				v = n + 1;
				"s" + n;
			case None:
				"n";
		});
		return out + "/" + v;
	}

	static function binopSwitch(flag:Bool):String {
		var v = 1;
		var r = 1 + switch mkOpt(flag, 10) {
			case Some(n):
				v = n - 1;
				n;
			case None:
				20;
		};
		return r + "/" + v;
	}

	static function binopOrderBefore(c:Bool):String {
		var v = 1;
		var r = v + if (c) {
			v = 5;
			10;
		} else 20;
		return r + "/" + v;
	}

	static function binopOrderAfter(c:Bool):String {
		var v = 1;
		var r = (if (c) {
			v = 5;
			10;
		} else 20) + v;
		return r + "/" + v;
	}

	static function shortCircuitAnd(first:Bool, second:Bool):String {
		var v = 1;
		var ok = first && (if (second) {
			v = 9;
			true;
		} else false);
		return ok + "/" + v;
	}

	static function shortCircuitOr(first:Bool, second:Bool):String {
		var v = 1;
		var ok = first || (if (second) {
			v = 9;
			true;
		} else false);
		return ok + "/" + v;
	}

	static function valueTryBasic(fail:Bool):String {
		var v = 1;
		var r = try {
			var s = maybeThrow(fail, 3);
			v = 2;
			s;
		} catch (e:String) {
			v = 9;
			"err:" + e;
		};
		return r + "/" + v;
	}

	static function valueTryAlwaysThrow():String {
		var v = 1;
		var r = try {
			throw "always";
			"unreachable";
		} catch (e:String) {
			v = 7;
			"caught:" + e;
		};
		return r + "/" + v;
	}

	static function valueTryAlwaysThrowDirect():String {
		var v = 1;
		var r = try {
			throw "direct";
		} catch (e:String) {
			v = 7;
			"caught:" + e;
		};
		return r + "/" + v;
	}

	static function chainedAssign(c:Bool):String {
		var v = 1;
		var a = 0;
		var b = a = if (c) {
			v = 6;
			10;
		} else 20;
		return a + "," + b + "/" + v;
	}

	static function chainedAssignSameVar(c:Bool):String {
		var a = 1;
		var b = a = if (c) {
			a = 6;
			10;
		} else 20;
		return a + "," + b;
	}

	static function ifConditionControlFlow(a:Bool):Int {
		var v = 1;
		if ((if (a) {
			v = 2;
			true;
		} else false)) {
			v = v + 10;
		}
		return v;
	}

	static function switchSubjectControlFlow(a:Bool):Int {
		var v = 1;
		return switch (if (a) {
			v = 2;
			1;
		} else 0) {
			case 1: v + 100;
			default: v;
		};
	}

	static function shortCircuitLeftAssignReadOnRight(a:Bool):String {
		var v = 1;
		var ok = (if (a) {
			v = 5;
			true;
		} else false) && (v > 3);
		return ok + "/" + v;
	}

	static function shortCircuitNestedCallRhs(first:Bool, second:Bool):String {
		var v = 1;
		var ok = first && (wrap(if (second) {
			v = 9;
			"a";
		} else "b") == "[a]");
		return ok + "/" + v;
	}

	static function shortCircuitStmtOnly(first:Bool, second:Bool):Int {
		var v = 1;
		first && (if (second) {
			v = 9;
			true;
		} else false);

		return v;
	}
	static function nestedCallOrderSideEffect(c:Bool):String {
		var log:Array<String> = [];
		var v = 1;
		var out = pair({
			log.push("first:" + v);
			"F" + v;
		}, pair(if (c) {
			v = 2;
			log.push("second:" + v);
			"S";
		} else {
			log.push("else:" + v);
			"E";
		}, v));
		return out + "|" + log.join(",") + "/" + v;
	}

	static function outerInnerReturnReadAfter(c:Bool):String {
		var v = 1;
		return pair(wrap(if (c) {
			v = 2;
			"x";
		} else "y"), v);
	}

	static function blockExprInCallArg():String {
		var v = 1;
		var out = wrap({
			v = 5;
			"blk";
		});
		return out + "/" + v;
	}

	static function tripleSideAndNestedOrder(c:Bool):String {
		var x = 1;
		var y = 1;
		var log:Array<String> = [];
		var out = triple(x, {
			log.push("mid:" + x + ":" + y);
			x + 10;
		}, if (c) {
			x = 5;
			y = 3;
			log.push("then:" + x + ":" + y);
			"a";
		} else {
			log.push("else:" + x + ":" + y);
			"b";
		});
		return out + "|" + log.join(",") + "/" + x + "/" + y;
	}

	static function mapAndArrayIndexAssign(c:Bool):String {
		var v = 1;
		var m = [
			"k" => if (c) {
				v = 4;
				10;
			} else 20
		];
		var arr = [10, 20, 30];
		var el = arr[
			if (c) {
				v = v + 2;
				1;
			} else 0
		];
		return m.get("k") + ":" + el + "/" + v;
	}

	static function returnDeadAssignNoWarn(c:Bool):String {
		var v = 1;
		return wrap(if (c) {
			v = 2;
			"x";
		} else "y");
	}

	static function maybeBoomInt(shouldThrow:Bool):Int {
		if (shouldThrow)
			throw "boom-int";
		return 5;
	}

	static function singleExprFnBody(v:Int, c:Bool):String
		return pair(if (c) {
			v = 2;
			"a";
		} else "b", v);

	static function singleExprLambda(c:Bool):String {
		var fn = (v:Int) -> pair(if (c) {
			v = 9;
			"a";
		} else "b", v);
		return fn(1);
	}

	static function tailIfSingleExpr(outerCond:Bool, c:Bool):String {
		var v = 1;
		return if (outerCond) pair(if (c) {
			v = 2;
			"a";
		} else "b", v) else "none";
	}

	static function tailTrySingleExpr(c:Bool):String {
		var v = 1;
		return try pair(if (c) {
			v = 2;
			"a";
		} else "b", v) catch (e:String) "err:" + e;
	}

	static function tailCatchSingleExpr(c:Bool):String {
		var v = 1;
		return try {
			throw "boom";
			"ok";
		} catch (e:String)
			pair(if (c) {
				v = 2;
				"a";
			} else "b", v);
	}

	static function tailSwitchSingleExpr(flag:Bool, c:Bool):String {
		var v = 1;
		var r = switch (mkOpt(flag, 7)) {
			case Some(_): pair(if (c) {
					v = 2;
					"a";
				} else "b", v);
			case None: "none";
		};
		return r;
	}

	static function iifeBlockUnreadOuter(c:Bool):String {
		var v = 1;
		return wrap({
			var tmp = 0;
			pair(if (c) {
				v = 9;
				"a";
			} else "b", v + tmp);
		});
	}

	static function rhsInternalLiftTail(first:Bool, second:Bool):Bool {
		var v = 1;
		return first && (pair(if (second) {
			v = 9;
			"a";
		} else "b", v) == "a:9");
	}

	static function plainAssignRhsDead(first:Bool, shouldThrow:Bool):Bool {
		var v = 1;
		var ok = first && ((v = maybeBoomInt(shouldThrow)) > 0);
		return ok;
	}

	static function chainedInCallArg(c:Bool):String {
		var a = 1;
		var out = pair(a, a = if (c) {
			a = 6;
			10;
		} else 20);
		return out + "/" + a;
	}

	static function chainedInBinop(c:Bool):String {
		var a = 1;
		var r = a + (a = if (c) {
			a = 6;
			10;
		} else 20);
		return r + "/" + a;
	}

	static function switchSubjectShadowBinder(c:Bool, flag:Bool):String {
		var v = 100;
		return switch (if (c) {
			v = 200;
			mkOpt(flag, 7);
		} else None) {
			case Some(v): "binder:" + v;
			case None: "none";
		};
	}

	static function tailInterpolatedSubstring(c:Bool):String {
		var v = 1;
		var x = 42;
		return pair(if (c) {
			v = 2;
			"a";
		} else "b", "value=" + x);
	}

	static function valueTryOnlyBodyAssigns(fail:Bool):String {
		var v = 1;
		var r = try {
			var s = maybeThrow(fail, 4);
			v = 5;
			s;
		} catch (e:String) {
			"fallback:" + e;
		};
		return r + "/" + v;
	}

	static function valueTryHandlerShadowsOuter(fail:Bool):String {
		var e = "outer";
		var v = 1;
		var r = try {
			var s = maybeThrow(fail, 6);
			e = "updated";
			v = 2;
			s;
		} catch (e:String) {
			v = 8;
			"caught:" + e;
		};
		return r + "/" + e + "/" + v;
	}

	static function valueTryInCallArg(fail:Bool):String {
		var v = 1;
		var out = wrap(try {
			var s = maybeThrow(fail, 5);
			v = 4;
			s;
		} catch (e:String) {
			v = 8;
			"err:" + e;
		});
		return out + "/" + v;
	}

	static function valueTryInBinop(fail:Bool):String {
		var v = 1;
		var r = v + (try {
			maybeThrow(fail, 2);
			v = 10;
			100;
		} catch (e:String) {
			v = 20;
			200;
		});
		return r + "/" + v;
	}

	static function listAndUnary(c:Bool):String {
		var v = 1;
		var xs = [
			if (c) {
				v = 3;
				10;
			} else 20,
			v
		];
		var neg = !(if (c) {
			v = 4;
			true;
		} else false);
		return xs.join(",") + "|" + neg + "/" + v;
	}

	static function nestedSwitchInCallArgWithBinderShadow(flag:Bool):String {
		var v = 100;
		var out = pair(v, switch mkOpt(flag, 7) {
			case Some(v):
				"binder:" + v;
			case None:
				v = 200;
				"none";
		});
		return out + "/" + v;
	}

	static function returnDirectCallArg(c:Bool):String {
		var v = 1;
		var out = wrap(if (c) {
			v = 2;
			"x";
		} else "y");
		return out + ":" + v;
	}

	static function returnExprItselfWithSideEffect(c:Bool):String {
		var v = 1;
		return pair(if (c) {
			v = 2;
			"x";
		} else "y", v);
	}

	static function loopWithCallArgAssign(flags:Array<Bool>):String {
		var count = 0;
		var parts:Array<String> = [];
		for (f in flags) {
			parts.push(wrap(if (f) {
				count++;
				"T" + count;
			} else "F"));
		}
		return parts.join(",") + "/" + count;
	}

	static function shortCircuitInnerLiftInCallArg(first:Bool, second:Bool):String {
		var v = 1;
		return pair(1, first && (pair(if (second) {
			v = 9;
			1;
		} else 2, v) == "1:9"));
	}

	static function shortCircuitRhsAssignInCallArg(first:Bool, shouldThrow:Bool):String {
		var v = 1;
		return pair(1, first && ((v = maybeBoomInt(shouldThrow)) > 0));
	}

	static function chained3SiblingReadsOuter(c:Bool):String {
		var a = 1;
		var b = 1;
		var out = pair(b = a = if (c) {
			a = 6;
			10;
		} else 20, b);
		return out + "/" + a + "/" + b;
	}

	static function chained3TailDeadInner(c:Bool):String {
		var a = 1;
		var b = 1;
		return pair(b = a = if (c) {
			a = 6;
			10;
		} else 20, b);
	}

	static function chained3TopLevelAllLive(c:Bool):String {
		var v = 1;
		var a = 0;
		var b = 0;
		var d = b = a = if (c) {
			v = 6;
			10;
		} else 20;
		return a + "," + b + "," + d + "/" + v;
	}

	static function chainedInCallArgTail(c:Bool):String {
		var a = 1;
		return pair(a, a = if (c) {
			a = 6;
			10;
		} else 20);
	}

	static function chainedInBinopTail(c:Bool):Int {
		var a = 1;
		return a + (a = if (c) {
			a = 6;
			10;
		} else 20);
	}

	static function chainedInCallArgReturnOut(c:Bool):String {
		var a = 1;
		var out = pair(a, a = if (c) {
			a = 6;
			10;
		} else 20);
		return out;
	}

	static function shortCircuitDeadLHSAssign(first:Bool, shouldThrow:Bool, second:Bool):Bool {
		var v = 1;
		return first && (((v = maybeBoomInt(shouldThrow)) > 0) && second);
	}

	static function shortCircuitListAssignDead(first:Bool, shouldThrow:Bool):Bool {
		var v = 1;
		return first && ([v = maybeBoomInt(shouldThrow)][0] > 0);
	}

	static function subexprBeforeCaseShadowBinder(c:Bool, flag:Bool):String {
		var v = 100;
		var a = wrap(if (c) {
			v = 200;
			"x";
		} else "y");
		var b = switch (mkOpt(flag, 7)) {
			case Some(v): "binder:" + v;
			case None: "none";
		};
		return a + ":" + b;
	}

	static function main() {
		run("callArgIf_t", () -> callArgIf(true));
		run("callArgIf_f", () -> callArgIf(false));
		run("callArgStmtOnly_t", () -> callArgStmtOnly(true));
		run("callArgStmtOnly_f", () -> callArgStmtOnly(false));
		run("callArgOrderBefore_t", () -> callArgOrderBefore(true));
		run("callArgOrderBefore_f", () -> callArgOrderBefore(false));
		run("callArgOrderAfter_t", () -> callArgOrderAfter(true));
		run("callArgOrderAfter_f", () -> callArgOrderAfter(false));
		run("callArgTwoControlFlows_tt", () -> callArgTwoControlFlows(true, true));
		run("callArgTwoControlFlows_tf", () -> callArgTwoControlFlows(true, false));
		run("callArgTwoControlFlows_ft", () -> callArgTwoControlFlows(false, true));
		run("callArgSwitch_t", () -> callArgSwitch(true));
		run("callArgSwitch_f", () -> callArgSwitch(false));
		run("binopSwitch_t", () -> binopSwitch(true));
		run("binopSwitch_f", () -> binopSwitch(false));
		run("binopOrderBefore_t", () -> binopOrderBefore(true));
		run("binopOrderBefore_f", () -> binopOrderBefore(false));
		run("binopOrderAfter_t", () -> binopOrderAfter(true));
		run("binopOrderAfter_f", () -> binopOrderAfter(false));
		run("shortCircuitAnd_ff", () -> shortCircuitAnd(false, true));
		run("shortCircuitAnd_tt", () -> shortCircuitAnd(true, true));
		run("shortCircuitAnd_tf", () -> shortCircuitAnd(true, false));
		run("shortCircuitOr_tt", () -> shortCircuitOr(true, true));
		run("shortCircuitOr_ft", () -> shortCircuitOr(false, true));
		run("shortCircuitOr_ff", () -> shortCircuitOr(false, false));
		run("valueTryBasic_f", () -> valueTryBasic(false));
		run("valueTryBasic_t", () -> valueTryBasic(true));
		run("valueTryAlwaysThrow", () -> valueTryAlwaysThrow());
		run("valueTryAlwaysThrowDirect", () -> valueTryAlwaysThrowDirect());
		run("chainedAssign_t", () -> chainedAssign(true));
		run("chainedAssign_f", () -> chainedAssign(false));
		run("chainedAssignSameVar_t", () -> chainedAssignSameVar(true));
		run("chainedAssignSameVar_f", () -> chainedAssignSameVar(false));
		run("ifConditionControlFlow_t", () -> ifConditionControlFlow(true));
		run("ifConditionControlFlow_f", () -> ifConditionControlFlow(false));
		run("switchSubjectControlFlow_t", () -> switchSubjectControlFlow(true));
		run("switchSubjectControlFlow_f", () -> switchSubjectControlFlow(false));
		run("shortCircuitLeftAssignReadOnRight_t", () -> shortCircuitLeftAssignReadOnRight(true));
		run("shortCircuitLeftAssignReadOnRight_f", () -> shortCircuitLeftAssignReadOnRight(false));
		run("shortCircuitNestedCallRhs_ft", () -> shortCircuitNestedCallRhs(false, true));
		run("shortCircuitNestedCallRhs_tt", () -> shortCircuitNestedCallRhs(true, true));
		run("shortCircuitNestedCallRhs_tf", () -> shortCircuitNestedCallRhs(true, false));
		run("shortCircuitStmtOnly_ft", () -> shortCircuitStmtOnly(false, true));
		run("shortCircuitStmtOnly_tt", () -> shortCircuitStmtOnly(true, true));
		run("nestedCallOrderSideEffect_t", () -> nestedCallOrderSideEffect(true));
		run("nestedCallOrderSideEffect_f", () -> nestedCallOrderSideEffect(false));
		run("outerInnerReturnReadAfter_t", () -> outerInnerReturnReadAfter(true));
		run("outerInnerReturnReadAfter_f", () -> outerInnerReturnReadAfter(false));
		run("blockExprInCallArg", () -> blockExprInCallArg());
		run("tripleSideAndNestedOrder_t", () -> tripleSideAndNestedOrder(true));
		run("tripleSideAndNestedOrder_f", () -> tripleSideAndNestedOrder(false));
		run("mapAndArrayIndexAssign_t", () -> mapAndArrayIndexAssign(true));
		run("mapAndArrayIndexAssign_f", () -> mapAndArrayIndexAssign(false));
		run("returnDeadAssignNoWarn_t", () -> returnDeadAssignNoWarn(true));
		run("returnDeadAssignNoWarn_f", () -> returnDeadAssignNoWarn(false));
		run("singleExprFnBody_t", () -> singleExprFnBody(1, true));
		run("singleExprFnBody_f", () -> singleExprFnBody(1, false));
		run("singleExprLambda_t", () -> singleExprLambda(true));
		run("singleExprLambda_f", () -> singleExprLambda(false));
		run("tailIfSingleExpr_tt", () -> tailIfSingleExpr(true, true));
		run("tailIfSingleExpr_tf", () -> tailIfSingleExpr(true, false));
		run("tailIfSingleExpr_ft", () -> tailIfSingleExpr(false, true));
		run("tailTrySingleExpr_t", () -> tailTrySingleExpr(true));
		run("tailTrySingleExpr_f", () -> tailTrySingleExpr(false));
		run("tailCatchSingleExpr_t", () -> tailCatchSingleExpr(true));
		run("tailCatchSingleExpr_f", () -> tailCatchSingleExpr(false));
		run("tailSwitchSingleExpr_tt", () -> tailSwitchSingleExpr(true, true));
		run("tailSwitchSingleExpr_tf", () -> tailSwitchSingleExpr(true, false));
		run("tailSwitchSingleExpr_ft", () -> tailSwitchSingleExpr(false, true));
		run("iifeBlockUnreadOuter_t", () -> iifeBlockUnreadOuter(true));
		run("iifeBlockUnreadOuter_f", () -> iifeBlockUnreadOuter(false));
		run("rhsInternalLiftTail_ft", () -> rhsInternalLiftTail(false, true));
		run("rhsInternalLiftTail_tt", () -> rhsInternalLiftTail(true, true));
		run("rhsInternalLiftTail_tf", () -> rhsInternalLiftTail(true, false));
		run("plainAssignRhsDead_ft", () -> plainAssignRhsDead(false, true));
		run("plainAssignRhsDead_tf", () -> plainAssignRhsDead(true, false));
		run("chainedInCallArg_t", () -> chainedInCallArg(true));
		run("chainedInCallArg_f", () -> chainedInCallArg(false));
		run("chainedInBinop_t", () -> chainedInBinop(true));
		run("chainedInBinop_f", () -> chainedInBinop(false));
		run("switchSubjectShadowBinder_tt", () -> switchSubjectShadowBinder(true, true));
		run("switchSubjectShadowBinder_tf", () -> switchSubjectShadowBinder(true, false));
		run("switchSubjectShadowBinder_ft", () -> switchSubjectShadowBinder(false, true));
		run("tailInterpolatedSubstring_t", () -> tailInterpolatedSubstring(true));
		run("tailInterpolatedSubstring_f", () -> tailInterpolatedSubstring(false));
		run("valueTryOnlyBodyAssigns_f", () -> valueTryOnlyBodyAssigns(false));
		run("valueTryOnlyBodyAssigns_t", () -> valueTryOnlyBodyAssigns(true));
		run("valueTryHandlerShadowsOuter_f", () -> valueTryHandlerShadowsOuter(false));
		run("valueTryHandlerShadowsOuter_t", () -> valueTryHandlerShadowsOuter(true));
		run("valueTryInCallArg_f", () -> valueTryInCallArg(false));
		run("valueTryInCallArg_t", () -> valueTryInCallArg(true));
		run("valueTryInBinop_f", () -> valueTryInBinop(false));
		run("valueTryInBinop_t", () -> valueTryInBinop(true));
		run("listAndUnary_t", () -> listAndUnary(true));
		run("listAndUnary_f", () -> listAndUnary(false));
		run("nestedSwitchInCallArgWithBinderShadow_t", () -> nestedSwitchInCallArgWithBinderShadow(true));
		run("nestedSwitchInCallArgWithBinderShadow_f", () -> nestedSwitchInCallArgWithBinderShadow(false));
		run("returnDirectCallArg_t", () -> returnDirectCallArg(true));
		run("returnDirectCallArg_f", () -> returnDirectCallArg(false));
		run("returnExprItselfWithSideEffect_t", () -> returnExprItselfWithSideEffect(true));
		run("returnExprItselfWithSideEffect_f", () -> returnExprItselfWithSideEffect(false));
		run("loopWithCallArgAssign", () -> loopWithCallArgAssign([true, false, true]));
		run("shortCircuitInnerLiftInCallArg_ft", () -> shortCircuitInnerLiftInCallArg(false, true));
		run("shortCircuitInnerLiftInCallArg_tt", () -> shortCircuitInnerLiftInCallArg(true, true));
		run("shortCircuitInnerLiftInCallArg_tf", () -> shortCircuitInnerLiftInCallArg(true, false));
		run("shortCircuitRhsAssignInCallArg_ft", () -> shortCircuitRhsAssignInCallArg(false, true));
		run("shortCircuitRhsAssignInCallArg_tf", () -> shortCircuitRhsAssignInCallArg(true, false));
		run("chained3SiblingReadsOuter_t", () -> chained3SiblingReadsOuter(true));
		run("chained3SiblingReadsOuter_f", () -> chained3SiblingReadsOuter(false));
		run("chained3TailDeadInner_t", () -> chained3TailDeadInner(true));
		run("chained3TailDeadInner_f", () -> chained3TailDeadInner(false));
		run("chained3TopLevelAllLive_t", () -> chained3TopLevelAllLive(true));
		run("chained3TopLevelAllLive_f", () -> chained3TopLevelAllLive(false));
		run("chainedInCallArgTail_t", () -> chainedInCallArgTail(true));
		run("chainedInCallArgTail_f", () -> chainedInCallArgTail(false));
		run("chainedInBinopTail_t", () -> chainedInBinopTail(true));
		run("chainedInBinopTail_f", () -> chainedInBinopTail(false));
		run("chainedInCallArgReturnOut_t", () -> chainedInCallArgReturnOut(true));
		run("chainedInCallArgReturnOut_f", () -> chainedInCallArgReturnOut(false));
		run("shortCircuitDeadLHSAssign_ftf", () -> shortCircuitDeadLHSAssign(false, true, false));
		run("shortCircuitDeadLHSAssign_tft", () -> shortCircuitDeadLHSAssign(true, false, true));
		run("shortCircuitDeadLHSAssign_tff", () -> shortCircuitDeadLHSAssign(true, false, false));
		run("shortCircuitListAssignDead_ft", () -> shortCircuitListAssignDead(false, true));
		run("shortCircuitListAssignDead_tf", () -> shortCircuitListAssignDead(true, false));
		run("subexprBeforeCaseShadowBinder_tt", () -> subexprBeforeCaseShadowBinder(true, true));
		run("subexprBeforeCaseShadowBinder_tf", () -> subexprBeforeCaseShadowBinder(true, false));
		run("subexprBeforeCaseShadowBinder_ft", () -> subexprBeforeCaseShadowBinder(false, true));
	}
}
