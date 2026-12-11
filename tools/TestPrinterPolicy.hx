package tools;

#if macro
import haxe.macro.Context;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirAST.makePersistentReceiverEffect;
import reflaxe.elixir.ast.ElixirASTPrinter;
import reflaxe.elixir.ast.PassApplicability;
import reflaxe.elixir.ast.PrintContext;
import reflaxe.elixir.ast.builders.ModuleBuilder;
import reflaxe.elixir.ast.transformers.IdiomaticEnumReplayTransforms;

using StringTools;

/**
 * Focused contract tests for printer semantic de-coupling, immutable `PrintContext`,
 * order/repeat determinism, printer legality, and `IdiomaticEnumReplayTransforms` ownership
 * (`haxe.elixir.codex-75i.11`).
 */
class TestPrinterPolicy {
	public static function run():Void {
		testDeterminismAcrossRepeatsAndModuleOrder();
		testNoPrintTimeSemanticInjectionOrHeuristics();
		testSourceMapContextIsolation();
		testPrinterLegalityRejectsUnresolvedMarkers();
		testIdiomaticEnumOwnership();
		testPassApplicabilityDetectsBareRepoCallers();
		Sys.println("Printer policy and determinism contracts passed");
	}

	static function fail(message:String):Void {
		Context.error('[TestPrinterPolicy] ' + message, Context.currentPos());
	}

	static function assertTrue(cond:Bool, message:String):Void {
		if (!cond)
			fail(message);
	}

	static function assertEquals<T>(expected:T, actual:T, message:String):Void {
		if (expected != actual)
			fail('$message (expected=${Std.string(expected)}, actual=${Std.string(actual)})');
	}

	static function testDeterminismAcrossRepeatsAndModuleOrder():Void {
		var webModule = makeAST(EModule("AcmeWeb.PageLive", [], [makeAST(EDef("render", [PVar("assigns")], null, makeAST(EStruct("User", []))))]));
		var helperModule = makeAST(EModule("SharedHelper", [], [
			makeAST(EDef("load", [PVar("id")], null, makeAST(ERemoteCall(makeAST(EVar("Repo")), "get", [makeAST(EVar("User")), makeAST(EVar("id"))]))))
		]));

		// Order 1: Web module first, then helper module.
		var web1 = ElixirASTPrinter.print(webModule);
		var helper1 = ElixirASTPrinter.print(helperModule);

		// Order 2: Helper module first, then Web module.
		var helper2 = ElixirASTPrinter.print(helperModule);
		var web2 = ElixirASTPrinter.print(webModule);

		// Order 3: Explicit PrintContext.EMPTY repeat.
		var helper3 = ElixirASTPrinter.printWithContext(helperModule, PrintContext.EMPTY, 0);
		var web3 = ElixirASTPrinter.printWithContext(webModule, PrintContext.EMPTY, 0);

		assertEquals(web1, web2, "web module printing is identical regardless of prior module order");
		assertEquals(web1, web3, "web module printing is identical across explicit PrintContext.EMPTY");
		assertEquals(helper1, helper2, "helper module printing is identical regardless of prior module order");
		assertEquals(helper1, helper3, "helper module printing is identical across explicit PrintContext.EMPTY");
	}

	static function testNoPrintTimeSemanticInjectionOrHeuristics():Void {
		// 1. Exception metadata alone must NOT inject defexception at print time;
		//    ModuleBuilder.buildDefexceptionNode emits the structural declaration upstream.
		var bareExceptionMod = makeASTWithMeta(EModule("BareErr", [], [makeAST(EDef("info", [], null, makeAST(EAtom("ok"))))]),
			{isException: true, instanceFields: ["code"]}, null);
		var barePrinted = ElixirASTPrinter.print(bareExceptionMod);
		assertTrue(barePrinted.indexOf("defexception") == -1, "printer does not inject defexception from metadata alone");

		var structuralDefexc = ModuleBuilder.buildDefexceptionNode({isException: true, instanceFields: ["code"]}, true);
		assertEquals("defexception [:message, :previous, :native, :stack, :code]", ElixirASTPrinter.print(structuralDefexc),
			"ModuleBuilder.buildDefexceptionNode emits structural paren-less defexception");

		// 2. Ecto.Query remote calls do NOT inject `require Ecto.Query` at print time.
		var ectoMod = makeAST(EModule("QueryProbe", [], [
			makeAST(EDef("run", [], null, makeAST(ERemoteCall(makeAST(EVar("Ecto.Query")), "from", [makeAST(ERaw("t in :users"))]))))
		]));
		var ectoPrinted = ElixirASTPrinter.print(ectoMod);
		assertTrue(ectoPrinted.indexOf("require Ecto.Query") == -1, "printer does not inject require Ecto.Query");
		assertTrue(ectoPrinted.indexOf("t in :users") != -1, "printer does not rewrite Ecto.Query.from table atoms");

		// 3. No print-time assign_multiple rename or while_loop static-counter hijack.
		var assignCall = makeAST(ECall(null, "assign_multiple", [makeAST(EVar("socket")), makeAST(EMap([]))]));
		assertEquals("assign_multiple(socket, %{})", ElixirASTPrinter.print(assignCall), "printer does not rename assign_multiple");

		var whileCall = makeAST(ECall(null, "while_loop", [makeAST(EVar("predicate")), makeAST(EVar("body"))]));
		assertEquals("while_loop(predicate, body)", ElixirASTPrinter.print(whileCall), "printer does not hijack while_loop calls");

		// 4. No print-time module/struct qualification heuristics, while explicit @:native nativeModule IS honored.
		var webStructMod = makeAST(EModule("AcmeWeb.View", [], [
			makeAST(EDef("make", [], null, makeAST(EStruct("User", [])))),
			makeAST(EDef("fetch", [], null, makeAST(ERemoteCall(makeAST(EVar("Repo")), "all", [makeAST(EVar("User"))])))),
			makeAST(EDef("native_call", [], null, makeASTWithMeta(ERemoteCall(makeAST(EVar("LocalAlias")), "render", []), {
				nativeModule: "LiveReact"
			}, null)))
		]));
		var webPrinted = ElixirASTPrinter.print(webStructMod);
		assertTrue(webPrinted.indexOf("%User{}") != -1
			&& webPrinted.indexOf("%Acme.User{}") == -1, "printer does not prefix EStruct with app name");
		assertTrue(webPrinted.indexOf("Repo.all(User)") != -1
			&& webPrinted.indexOf("Acme.Repo") == -1, "printer does not qualify bare Repo or schema args");
		assertTrue(webPrinted.indexOf("LiveReact.render()") != -1, "printer honors explicit typed nativeModule metadata");
	}

	static function testSourceMapContextIsolation():Void {
		var pos = Context.currentPos();
		var expr = makeAST(EVar("value"), pos);
		var markerCalls = 0;
		var ctx = PrintContext.create(function(_) {
			markerCalls++;
			return "/*SM*/";
		});

		var withMarkers = ElixirASTPrinter.printWithContext(expr, ctx, 0);
		var withoutMarkers = ElixirASTPrinter.print(expr, 0);

		assertEquals("/*SM*/value", withMarkers, "PrintContext sourceMapMarkerEmitter applies to that render call");
		assertEquals("value", withoutMarkers, "default print does not inherit prior PrintContext sourceMapMarkerEmitter");
		assertEquals(1, markerCalls, "sourceMapMarkerEmitter invoked only for the PrintContext render");
	}

	static function testPrinterLegalityRejectsUnresolvedMarkers():Void {
		var pos = Context.currentPos();
		var unresolved = makePersistentReceiverEffect({varId: 1, name: "arr"}, makeAST(EVar("arr"), pos), UpdatedReceiver, ReceiverValue, Always,
			"TestPrinterPolicy", pos);

		var threw = false;
		try {
			ElixirASTPrinter.print(unresolved);
		} catch (e:Dynamic) {
			threw = Std.string(e).indexOf("EReceiverEffect") != -1;
		}
		assertTrue(threw, "printer fails closed when unresolved EReceiverEffect reaches print boundary");
	}

	static function testIdiomaticEnumOwnership():Void {
		var modRef = makeAST(ETuple([makeAST(EAtom("module_ref")), makeAST(EString("MyApp.Repo"))]));
		var transformedRef = IdiomaticEnumReplayTransforms.applyIdiomaticEnumTransformation(modRef);
		assertEquals("MyApp.Repo", ElixirASTPrinter.print(transformedRef), "module_ref unwraps module name to EVar");

		var someTuple = makeAST(ETuple([makeAST(EAtom("some")), makeAST(EInteger(42))]));
		var untouched = IdiomaticEnumReplayTransforms.applyIdiomaticEnumTransformation(someTuple);
		assertEquals("{:some, 42}", ElixirASTPrinter.print(untouched), "ordinary tagged tuple {:some, 42} stays untouched");
	}

	static function testPassApplicabilityDetectsBareRepoCallers():Void {
		// Non-@:schema modules calling bare Repo.* must enable PassScope.Ecto so
		// RepoQualification runs consistently in scoped and all-pass modes.
		var remoteRepoCaller = makeAST(EModule("Accounts", [], [
			makeAST(EDef("list", [], null, makeAST(ERemoteCall(makeAST(EVar("Repo")), "all", [makeAST(EVar("User"))]))))
		]));
		var remoteCaps = PassApplicability.analyze(remoteRepoCaller);
		assertTrue(remoteCaps.ecto, "PassApplicability enables ecto capability for ERemoteCall Repo.*");

		var callRepoCaller = makeAST(EModule("UserRepository", [], [
			makeAST(EDef("list", [], null, makeAST(ECall(makeAST(EVar("Repo")), "all", [makeAST(EVar("User"))]))))
		]));
		var callCaps = PassApplicability.analyze(callRepoCaller);
		assertTrue(callCaps.ecto, "PassApplicability enables ecto capability for ECall Repo.*");
	}
}
#end
