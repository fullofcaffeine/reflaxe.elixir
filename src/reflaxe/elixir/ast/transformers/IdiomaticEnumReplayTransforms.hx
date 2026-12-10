package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.naming.ElixirAtom;

/**
 * IdiomaticEnumReplayTransforms
 *
 * WHAT
 * - Re-applies the idiomatic enum transformation to any tuple that still looks
 *   like an enum constructor (e.g., {:module_ref, "TodoApp.Repo"}).
 *
 * WHY
 * - Some pipelines (fast_boot/minimal passes) may emit raw tuples before the
 *   idiomatic conversion runs, leaving OTP child specs as tagged tuples that
 *   supervisors cannot understand. Replaying the conversion ensures final
 *   output matches OTP expectations (module refs, {mod, args}, {mod, config},
 *   or full specs) without touching generated .ex files.
 *
 * HOW
 * - Walk the AST; for every node, delegate to the shared
 *   applyIdiomaticEnumTransformation utility. It is a no-op for non‑enum
 *   tuples and already-converted shapes, but fixes lingering tagged tuples.
 *
 * EXAMPLES
 *   {:module_ref, "TodoApp.Repo"}       -> TodoApp.Repo
 *   {:module_with_args, "M", [a]}      -> {M, [a]}
 *   {:module_with_config, "M", kw}     -> {M, kw}
 *   {:full_spec, %{id: "M", ...}}      -> %{id: "M", ...}
 */
class IdiomaticEnumReplayTransforms {
	public static function pass(ast:ElixirAST):ElixirAST {
		inline function otpEnumTag(node:ElixirAST):Null<String> {
			return switch (node.def) {
				case ETuple(elements) if (elements.length > 0):
					switch (elements[0].def) {
						case EAtom(name): name;
						default: null;
					}
				default: null;
			};
		}

		inline function isOtpSpecTag(tag:String):Bool {
			return tag == "module_ref" || tag == "module_with_args" || tag == "module_with_config" || tag == "full_spec";
		}

		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			var tag = otpEnumTag(n);
			if (tag != null && isOtpSpecTag(tag)) {
				return applyIdiomaticEnumTransformation(n);
			}
			return n;
		});
	}

	/**
	 * Applies idiomatic Elixir transformations to OTP child spec enum constructor tuples.
	 *
	 * Owned here rather than in the pure AST definition module `ElixirAST.hx`.
	 */
	public static function applyIdiomaticEnumTransformation(node:ElixirAST):ElixirAST {
		var elements = switch (node.def) {
			case ETuple(els): els;
			default: return node;
		};

		if (elements.length == 0)
			return node;

		var tag = switch (elements[0].def) {
			case EAtom(name): name;
			default: return node;
		};

		var args = elements.slice(1);
		var argCount = args.length;
		var tagName:String = tag;

		// ChildSpecFormat.ModuleRef(module: String) -> MyApp.Repo (or keep string if not a module name)
		if (tagName == "module_ref" && argCount == 1) {
			var moduleArg = switch (args[0].def) {
				case EString(s) if (isModuleName(s)):
					makeAST(EVar(s), args[0].pos);
				default:
					args[0];
			};
			return makeASTWithMeta(moduleArg.def, node.metadata, node.pos);
		}

		// ChildSpecFormat.FullSpec(spec: ChildSpec) -> unwrap the spec map/struct
		if (tagName == "full_spec" && argCount == 1) {
			return makeASTWithMeta(args[0].def, node.metadata, node.pos);
		}

		// ChildSpecFormat.ModuleWithArgs(module: String, args: Array<Term>) -> {MyApp.Mod, args}
		if (tagName == "module_with_args" && argCount == 2) {
			var moduleArg = switch (args[0].def) {
				case EString(s) if (isModuleName(s)):
					makeAST(EVar(s), args[0].pos);
				default:
					args[0];
			};
			return makeASTWithMeta(ETuple([moduleArg, args[1]]), node.metadata, node.pos);
		}

		// ChildSpecFormat.ModuleWithConfig(module: String, config: [{key, value}]) -> {MyApp.Mod, [kw...]}
		if (tagName == "module_with_config" && argCount == 2) {
			var moduleArg = switch (args[0].def) {
				case EString(s) if (isModuleName(s)):
					makeAST(EVar(s), args[0].pos);
				default:
					args[0];
			};

			var configArg = switch (args[1].def) {
				case EKeywordList(_):
					args[1];

				case EList(elements):
					var keywordPairs:Array<EKeywordPair> = [];
					var isKeyValueConfig = true;

					for (elem in elements) {
						switch (elem.def) {
							case EMap(pairs):
								var keyName:String = null;
								var keyValue:ElixirAST = null;

								for (pair in pairs) {
									switch (pair.key.def) {
										case EAtom(atom) if (atom == "key"):
											switch (pair.value.def) {
												case EString(s): keyName = s;
												default: isKeyValueConfig = false;
											}
										case EAtom(atom) if (atom == "value"):
											keyValue = pair.value;
										default:
											isKeyValueConfig = false;
									}
								}

								if (keyName != null && keyValue != null) {
									var finalValue = if (keyName == "name") {
										switch (keyValue.def) {
											case EString(s) if (isModuleName(s)):
												makeAST(EVar(s), keyValue.pos);
											default:
												keyValue;
										}
									} else if (keyName == "keys") {
										switch (keyValue.def) {
											case EString(s) if (s == "unique" || s == "duplicate"):
												makeAST(EAtom(ElixirAtom.raw(s)), keyValue.pos);
											default:
												keyValue;
										}
									} else {
										keyValue;
									};
									keywordPairs.push({key: keyName, value: finalValue});
								} else {
									isKeyValueConfig = false;
								}

							default:
								isKeyValueConfig = false;
						}
					}

					if (isKeyValueConfig && keywordPairs.length > 0) {
						makeAST(EKeywordList(keywordPairs), args[1].pos);
					} else {
						args[1];
					}

				default:
					args[1];
			};

			return makeASTWithMeta(ETuple([moduleArg, configArg]), node.metadata, node.pos);
		}

		return node;
	}

	static function isModuleName(s:String):Bool {
		if (s.length == 0)
			return false;

		var firstChar = s.charAt(0);
		if (firstChar != firstChar.toUpperCase())
			return false;

		for (i in 0...s.length) {
			var char = s.charAt(i);
			if (!isAlphaNumeric(char) && char != "." && char != "_") {
				return false;
			}
		}

		return true;
	}

	static function isAlphaNumeric(char:String):Bool {
		var code = char.charCodeAt(0);
		return (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
	}
}
#end
