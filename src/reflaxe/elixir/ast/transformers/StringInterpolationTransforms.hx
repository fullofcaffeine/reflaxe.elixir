package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EInterpolationPart;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;

/**
 * StringInterpolationTransforms
 *
 * WHAT
 * - Owns compiler-managed string interpolation lowering (`StringInterpolation` pass):
 *   converts eligible `EBinary(StringConcat, ...)` chains into structural
 *   `EInterpolatedString(parts)` nodes (`Literal(text)` / `Expr(expr)`).
 *
 * WHY
 * - Keeps compiler-owned interpolation structural through the transformation pipeline
 *   so analyzers, rewriters, and hygiene passes can inspect and rewrite embedded
 *   expressions directly while `ElixirASTPrinter` owns quoting and escaping.
 * - Extracted from `ElixirASTTransformer.hx` as a focused stateless semantic owner
 *   without altering pass ID, order, applicability scope, or generated output.
 *
 * HOW
 * - Flattens nested `StringConcat` / `EString` / `EInterpolatedString` chains,
 *   coalescing adjacent literal segments before escaping.
 * - Preserves `StringConcat` unchanged when any non-string operand introduces a
 *   binding scope (`EBlock`, `EDo`, `EFn`, `EMatch`, `ECase`, `EFor`, `EWith`,
 *   `ETry`, `EReceiverEffect`).
 * - Normalizes embedded expressions (list index access, redundant `.to_string()`,
 *   `inspect(Map.get(obj, :field))`, `StringTools` native rewrites, and multi-statement
 *   call-argument IIFE sanitization).
 *
 * EXAMPLES
 * - Covered by `tools/TestStructuralInterpolation.hx`, `tools/TestStdlibWarningTransforms.hx`,
 *   and snapshot tests under `test/snapshot/**`.
 */
class StringInterpolationTransforms {
	public static function pass(ast:ElixirAST):ElixirAST {
		return transform(ast);
	}

	// Keep binding-introducing operands as explicit StringConcat so enclosing scope passes
	// see their exact block/case/match structure without flattening across boundaries.
	static function containsBindingScope(node:ElixirAST):Bool {
		if (node == null)
			return false;
		switch (node.def) {
			case EBlock(_), EDo(_), EFn(_), EMatch(_, _), EBinary(Match, _, _), ECase(_, _), EFor(_, _, _, _, _), EWith(_, _, _), ETry(_, _, _, _, _),
				EReceiverEffect(_):
				return true;
			default:
		}
		var found = false;
		ElixirASTTransformer.iterateAST(node, child -> {
			if (!found)
				found = containsBindingScope(child);
		});
		return found;
	}

	static function simplifyInterpolationExpr(e:ElixirAST):ElixirAST {
		return switch (e.def) {
			case ECall(null, "inspect", [inner]):
				switch (inner.def) {
					case ERemoteCall({def: EVar("Map")}, "get", args) if (args != null && args.length == 2):
						switch (args[1].def) {
							case EAtom(field): makeASTWithMeta(EField(args[0], field), e.metadata, e.pos);
							default: e;
						}
					default: e;
				}
			default:
				e;
		};
	}

	// Sanitize inline expression for interpolation: ensure no raw multi-statement
	// blocks appear in function arguments (e.g., Enum.join(<block>, ",")).
	static function sanitizeForInterpolation(n:ElixirAST):ElixirAST {
		return ElixirASTTransformer.transformNode(n, function(x:ElixirAST):ElixirAST {
			return switch (x.def) {
				case ECall(t, name, args):
					var argsChanged = false;
					var newArgs = [];
					for (a in args)
						switch (a.def) {
							case EBlock(sts) if (sts != null && sts.length > 1):
								argsChanged = true;
								newArgs.push(makeAST(ECall(makeAST(EFn([{args: [], guard: null, body: a}])), "", [])));
							default:
								newArgs.push(a);
						}
					argsChanged ? makeASTWithMeta(ECall(t, name, newArgs), x.metadata, x.pos) : x;
				case ERemoteCall(mod, fname, rargs):
					var remoteArgsChanged = false;
					var newRArgs = [];
					for (argItem in rargs)
						switch (argItem.def) {
							case EBlock(blockStmts) if (blockStmts != null && blockStmts.length > 1):
								remoteArgsChanged = true;
								newRArgs.push(makeAST(ECall(makeAST(EFn([{args: [], guard: null, body: argItem}])), "", [])));
							default:
								newRArgs.push(argItem);
						}
					remoteArgsChanged ? makeASTWithMeta(ERemoteCall(mod, fname, newRArgs), x.metadata, x.pos) : x;
				default:
					x;
			};
		});
	}

	static function transform(node:ElixirAST):ElixirAST {
		if (node == null)
			return null;

		switch (node.def) {
			case EBinary(StringConcat, _, _):
				var parts:Array<{isString:Bool, value:Null<String>, expr:Null<ElixirAST>}> = [];

				function pushLiteral(text:String):Void {
					if (text == null)
						return;
					var last = parts.length > 0 ? parts[parts.length - 1] : null;
					if (last != null && last.isString)
						last.value += text;
					else
						parts.push({isString: true, value: text, expr: null});
				}

				function collectParts(expr:ElixirAST):Void {
					switch (expr.def) {
						case EBinary(StringConcat, l, r):
							collectParts(l);
							collectParts(r);
						case EString(s) | EStringLiteral(s):
							// Join neighbouring literal text first. Escaping each piece alone
							// would let `"a#" + "{" + v` meet as a live `#{` in the output.
							pushLiteral(s);
						case EInterpolatedString(innerParts) if (innerParts != null):
							for (innerPart in innerParts) {
								switch (innerPart) {
									case Literal(text): pushLiteral(text);
									case Expr(innerExpr): parts.push({isString: false, value: null, expr: innerExpr});
								}
							}
						default:
							parts.push({isString: false, value: null, expr: expr});
					}
				}

				collectParts(node);
				for (part in parts) {
					if (!part.isString && containsBindingScope(part.expr))
						return node;
				}

				var hasNonString = false;
				for (part in parts) {
					if (!part.isString) {
						hasNonString = true;
						break;
					}
				}

				if (hasNonString && parts.length > 1) {
					var structuralParts:Array<EInterpolationPart> = [];

					function appendLiteral(text:String):Void {
						if (text == null || text.length == 0)
							return;
						var lastIdx = structuralParts.length - 1;
						if (lastIdx >= 0) {
							switch (structuralParts[lastIdx]) {
								case Literal(prev):
									structuralParts[lastIdx] = Literal(prev + text);
									return;
								default:
							}
						}
						structuralParts.push(Literal(text));
					}

					for (i in 0...parts.length) {
						var part = parts[i];
						if (part.isString) {
							appendLiteral(part.value);
						} else {
							var transformedExpr = transform(part.expr);
							transformedExpr = reflaxe.elixir.ast.transformers.ListIndexAccessToEnumAtTransforms.transformPass(transformedExpr);

							// Strip unnecessary .to_string() calls since Elixir auto-converts in interpolation
							var exprToInterpolate = switch (transformedExpr.def) {
								case ECall(target, "to_string", []) if (target != null):
									target;
								default:
									transformedExpr;
							};

							exprToInterpolate = simplifyInterpolationExpr(exprToInterpolate);
							exprToInterpolate = reflaxe.elixir.ast.transformers.StringToolsNativeRewrite.rewriteRuntimeCalls(exprToInterpolate);
							var sanitizedExpr = sanitizeForInterpolation(exprToInterpolate);
							structuralParts.push(Expr(sanitizedExpr));
						}
					}

					return makeASTWithMeta(EInterpolatedString(structuralParts), node.metadata, node.pos);
				}

			default:
		}

		return switch (node.def) {
			case EModule(name, attributes, body):
				makeASTWithMeta(EModule(name, attributes, body.map(transform)), node.metadata, node.pos);

			case EDefmodule(name, doBlock):
				makeASTWithMeta(EDefmodule(name, transform(doBlock)), node.metadata, node.pos);

			case EDef(name, args, guards, body):
				makeASTWithMeta(EDef(name, args, guards, transform(body)), node.metadata, node.pos);

			case EDefp(name, args, guards, body):
				makeASTWithMeta(EDefp(name, args, guards, transform(body)), node.metadata, node.pos);

			case EBlock(expressions):
				makeASTWithMeta(EBlock(expressions.map(transform)), node.metadata, node.pos);

			case EBinary(op, left, right) if (op != StringConcat):
				makeASTWithMeta(EBinary(op, transform(left), transform(right)), node.metadata, node.pos);

			case EInterpolatedString(parts) if (parts != null):
				var transformedParts:Array<EInterpolationPart> = [];
				for (part in parts) {
					switch (part) {
						case Literal(_): transformedParts.push(part);
						case Expr(partExpr): transformedParts.push(Expr(transform(partExpr)));
					}
				}
				makeASTWithMeta(EInterpolatedString(transformedParts), node.metadata, node.pos);

			case ECall(target, method, args):
				makeASTWithMeta(ECall(target != null ? transform(target) : null, method, args.map(transform)), node.metadata, node.pos);

			case ERemoteCall(module, func, args):
				makeASTWithMeta(ERemoteCall(transform(module), func, args.map(transform)), node.metadata, node.pos);

			case EMatch(pattern, expr):
				makeASTWithMeta(EMatch(pattern, transform(expr)), node.metadata, node.pos);

			case EIf(condition, thenExpr, elseExpr):
				makeASTWithMeta(EIf(transform(condition), transform(thenExpr), elseExpr != null ? transform(elseExpr) : null), node.metadata, node.pos);

			case EList(items):
				makeASTWithMeta(EList(items.map(transform)), node.metadata, node.pos);

			case ECase(expr, clauses):
				makeASTWithMeta(ECase(transform(expr), clauses.map(clause -> {
					{
						pattern: clause.pattern,
						guard: clause.guard != null ? transform(clause.guard) : null,
						body: transform(clause.body)
					};
				})), node.metadata, node.pos);

			case EParen(expr):
				makeASTWithMeta(EParen(transform(expr)), node.metadata, node.pos);

			default:
				node;
		};
	}
}
#end
