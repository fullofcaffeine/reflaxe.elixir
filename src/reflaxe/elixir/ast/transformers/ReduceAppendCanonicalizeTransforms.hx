package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.ElixirASTPrinter;

/**
	* ReduceAppendCanonicalizeTransforms
	*
	* WHAT
	* - Canonicalizes append patterns inside Enum.reduce/3 reducers to use the accumulator name directly
	*   and the binder for the element, removing fragile local aliasing.
	*
	* WHY
	* - Some pipelines produce bodies like:
	*     todo = entry
	*     todo_items = Enum.concat(todo_items, [render_todo_item(todo, assigns.editing_todo)])
	*     acc
	*   which triggers undefined variable errors (RHS uses `todo_items` before bind) and non-idiomatic forms.
	*   This pass rewrites such shapes to:
	*     acc = Enum.concat(acc, [render_todo_item(entry, assigns.editing_todo)])
	*     acc
	*
	* HOW
	* - Match ERemoteCall(_, "reduce", [list, init, fn]) with single-clause EFn having two args `(binder, acc)`.
	* - Inside the reducer body:
	*   1) Remember a local alias of the binder if present: `local = binder`, and only when
	*      `ReduceAccAliasUnifyTransforms.isFoldableBinderAlias` proves it keeps the binder's value.
	*   2) Rewrite any `alias = Enum.concat(alias, [expr])` to `acc = Enum.concat(acc, [expr'])` where expr' replaces
	*      occurrences of the local alias with the binder.
	*   3) Keep all other statements; ensure body still returns acc.

	*
	* EXAMPLES
	* - Covered by snapshot tests under `test/snapshot/**`.
 */
class ReduceAppendCanonicalizeTransforms {
	static function containsVar(ast:ElixirAST, name:String):Bool {
		var found = false;
		walkCurrentScope(ast, function(n:ElixirAST):Void {
			if (found)
				return;
			switch (n.def) {
				case EVar(v) if (v == name):
					found = true;
				default:
			}
		});
		return found;
	}

	static function containsSelfAppend(ast:ElixirAST, name:String):Bool {
		var found = false;
		walkCurrentScope(ast, function(n:ElixirAST):Void {
			if (found)
				return;
			switch (n.def) {
				case ERemoteCall(_, "concat", args) | ECall(_, "concat", args) if (args.length == 2 && containsVar(args[0], name)):
					found = true;
				case EBinary(Concat, left, _) if (containsVar(left, name)):
					found = true;
				default:
			}
		});
		return found;
	}

	/** Return true for an anonymous function, which owns its own binders and accumulator. */
	static function isNestedCallback(ast:ElixirAST):Bool {
		return switch (ast.def) {
			case EFn(_): true;
			default: false;
		};
	}

	/** Visit `ast` and its children parent first, like `ASTUtils.walk`, but not inside a nested anonymous function. */
	static function walkCurrentScope(ast:ElixirAST, visitor:ElixirAST->Void):Void {
		if (ast == null || ast.def == null || isNestedCallback(ast))
			return;
		visitor(ast);
		ElixirASTTransformer.iterateAST(ast, child -> walkCurrentScope(child, visitor));
	}

	static function patternBindsName(pattern:EPattern, name:String):Bool {
		if (pattern == null)
			return false;
		return switch (pattern) {
			case PVar(n): n == name;
			case PAlias(n, inner): n == name || patternBindsName(inner, name);
			case PTuple(items) | PList(items):
				var found = false;
				for (item in items) {
					if (patternBindsName(item, name)) {
						found = true;
						break;
					}
				}
				found;
			case PCons(h, t): patternBindsName(h, name) || patternBindsName(t, name);
			case PMap(pairs):
				var found = false;
				for (pair in pairs) {
					if (patternBindsName(pair.value, name)) {
						found = true;
						break;
					}
				}
				found;
			case PStruct(_, fields):
				var found = false;
				for (field in fields) {
					if (patternBindsName(field.value, name)) {
						found = true;
						break;
					}
				}
				found;
			default: false;
		};
	}

	static function bodyDirectlyBindsAcc(bodyStmts:Array<ElixirAST>, accName:String):Bool {
		var found = false;
		for (stmt in bodyStmts) {
			if (stmt == null || stmt.def == null)
				continue;
			walkCurrentScope(stmt, function(node:ElixirAST):Void {
				if (found || node == null || node.def == null)
					return;
				switch (node.def) {
					case EMatch(pat, _) if (patternBindsName(pat, accName)):
						found = true;
					case EBinary(Match, {def: EVar(lhs)}, _) if (lhs == accName):
						found = true;
					default:
				}
			});
			if (found)
				return true;
		}
		return false;
	}

	static function isEnumReduceCall(ast:ElixirAST):Bool {
		return ast != null && switch (ast.def) {
			case ERemoteCall(moduleRef, "reduce", _):
				switch (moduleRef.def) {
					case EVar("Enum"): true;
					default: false;
				}
			default:
				false;
		};
	}

	static function rewriteNestedReduceAccumulator(ast:ElixirAST, outerName:String, accName:String):Null<ElixirAST> {
		if (ast == null || outerName == null || accName == null)
			return null;

		function rewriteReduceCall(call:ElixirAST):Null<ElixirAST> {
			return switch (call.def) {
				case ERemoteCall(moduleRef, "reduce", args) if (args.length == 3):
					switch (args[1].def) {
						case EVar(name) if (name == outerName):
							// A nested reduce inside an outer reducer must start from the current
							// accumulator binding, not the stale variable from before the outer loop.
							makeASTWithMeta(ERemoteCall(moduleRef, "reduce", [args[0], makeAST(EVar(accName)), args[2]]), call.metadata, call.pos);
						default:
							null;
					}
				default:
					null;
			};
		}

		return switch (ast.def) {
			case EBinary(Match, {def: EVar(lhs)}, rhs) if (lhs == outerName):
				var rewritten = rewriteReduceCall(rhs);
				rewritten != null ? makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)), rewritten), ast.metadata, ast.pos) : null;
			case EMatch(PVar(lhs), rhs) if (lhs == outerName):
				var rewritten = rewriteReduceCall(rhs);
				rewritten != null ? makeASTWithMeta(EMatch(PVar(accName), rewritten), ast.metadata, ast.pos) : null;
			default:
				var rewritten = rewriteReduceCall(ast);
				rewritten != null ? makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)), rewritten), ast.metadata, ast.pos) : null;
		};
	}

	public static function transformPass(ast:ElixirAST):ElixirAST {
		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			return switch (n.def) {
				case ERemoteCall(modRef, "reduce", args) if (args.length == 3):
					var listExpr = args[0];
					var init = args[1];
					var fnNode = args[2];
					switch (fnNode.def) {
						case EFn(clauses) if (clauses.length == 1):
							var cl = clauses[0];
							if (cl.args.length < 2)
								return n;
							var binderName:Null<String> = switch (cl.args[0]) {
								case PVar(b): b;
								default: null;
							};
							var accName:Null<String> = switch (cl.args[1]) {
								case PVar(a): a;
								default: null;
							};
							if (binderName == null || accName == null)
								return n;
							#if debug_reduce_append_canon
							#end

							var bodyStmts:Array<ElixirAST> = switch (cl.body.def) {
								case EBlock(ss): ss;
								default: [cl.body];
							};
							var outerAccumulatorName:Null<String> = switch (init.def) {
								case EVar(name): name;
								default: null;
							};
							var elementAlias:Null<String> = null;
							// First pass: detect element alias `local = binder`
							for (s in bodyStmts)
								switch (s.def) {
									case EBinary(Match, left, right):
										var lhs:Null<String> = switch (left.def) {
											case EVar(n): n;
											default: null;
										};
										var rhsIsBinder = switch (right.def) {
											case EVar(n2) if (n2 == binderName): true;
											default: false;
										};
										if (lhs != null && rhsIsBinder) elementAlias = lhs;
									case EMatch(patX, rhsX):
										var lhs2:Null<String> = switch (patX) {
											case PVar(n3): n3;
											default: null;
										};
										var rhsIsBinder2 = switch (rhsX.def) {
											case EVar(n4) if (n4 == binderName): true;
											default: false;
										};
										if (lhs2 != null && rhsIsBinder2) elementAlias = lhs2;
									default:
								}
							// Reading the binder in place of the alias is only right when the alias
							// keeps the binder's value. `t = x`, `t = t + 100`, `acc ++ [t]` must
							// append `t`, not `x` (haxe.elixir.codex-3qab).
							if (elementAlias != null
								&& !ReduceAccAliasUnifyTransforms.isFoldableBinderAlias(cl.body, elementAlias, binderName))
								elementAlias = null;
							#if debug_reduce_append_canon
							#end
							// A self-append names the accumulator only when that name is the accumulator or a
							// free stale name of it. The element (`a = a ++ [1]` from `a.push(1)`) or a body
							// local is a list of its own and must keep its name (haxe.elixir.codex-g4xy).
							var declinedSelfAppend = false;
							function isAlias(name:String):Bool {
								var alias = name == accName || ReduceAccAliasUnifyTransforms.isAccumulatorAlias(cl.body, name, binderName);
								if (!alias)
									declinedSelfAppend = true;
								return alias;
							}
							// Second pass: rewrite alias concat to acc concat and substitute alias->binder in RHS list expr
							var newBody:Array<ElixirAST> = [];
							var didRewrite = false;
							for (stmt in bodyStmts) {
								var nestedReduceRewrite = rewriteNestedReduceAccumulator(stmt, outerAccumulatorName, accName);
								if (nestedReduceRewrite != null) {
									newBody.push(nestedReduceRewrite);
									didRewrite = true;
									continue;
								}
								if (isEnumReduceCall(stmt)) {
									// A nested reducer has its own accumulator variable. Do not rewrite
									// its body with the parent reducer's accumulator name.
									newBody.push(stmt);
									continue;
								}
								#if debug_reduce_append_canon
								// DEBUG: Sys.println('[ReduceAppendCanonicalize] stmt=' + ElixirASTPrinter.print(stmt, 0));
								#end
								var localRewrote = false;
								// Stay in this reducer's scope. A nested callback, such as the
								// `Enum.reduce_while` of an inner loop in the statement
								// `{acc} = Enum.reduce_while(keys, {acc}, fn k, {inner} -> ... end)`,
								// owns its own accumulator; renaming it to `accName` breaks that loop.
								var rewritten = ElixirASTTransformer.transformNodeUntil(stmt, function(node:ElixirAST):ElixirAST {
									return switch (node.def) {
										case EBinary(Match, left, rhs):
											#if debug_reduce_append_canon
											// DEBUG: Sys.println('[ReduceAppendCanonicalize] HIT EBinary(Match) ' + ElixirASTPrinter.print(node, 0));
											#end
											var lhs:Null<String> = switch (left.def) {
												case EVar(n): n;
												default: null;
											};
											if (lhs != null && containsSelfAppend(rhs, lhs) && isAlias(lhs)) {
												localRewrote = true;
												var rhs2 = ElixirASTTransformer.transformNodeUntil(rhs, function(t:ElixirAST):ElixirAST {
													return switch (t.def) {
														case EVar(v) if (v == lhs): makeASTWithMeta(EVar(accName), t.metadata, t.pos);
														case EVar(v2) if (elementAlias != null && v2 == elementAlias): makeASTWithMeta(EVar(binderName),
																t.metadata, t.pos);
														default: t;
													}
												}, isNestedCallback);
												makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)), rhs2), node.metadata, node.pos);
											} else switch (rhs.def) {
												case ERemoteCall(_, "concat", cargs) if (lhs != null && cargs.length == 2):
													var arg0IsLhs = switch (cargs[0].def) {
														case EVar(n2): (n2 == lhs) && isAlias(lhs);
														default: false;
													};
													if (arg0IsLhs) {
														localRewrote = true;
														var rhsList2 = (elementAlias == null) ? cargs[1] : ElixirASTTransformer.transformNodeUntil(cargs[1],
															function(x:ElixirAST):ElixirAST {
																return switch (x.def) {
																	case EVar(v) if (v == elementAlias): makeASTWithMeta(EVar(binderName), x.metadata, x.pos);
																	default: x;
																}
															}, isNestedCallback);
														makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)),
															makeAST(ERemoteCall(makeAST(EVar("Enum")), "concat", [makeAST(EVar(accName)), rhsList2]))),
															node.metadata, node.pos);
													} else node;
												case EBinary(Concat, lcat, rcat):
													var lhsIsCat = switch (lcat.def) {
														case EVar(nlc) if (lhs != null && nlc == lhs): isAlias(lhs);
														default: false;
													};
													if (lhsIsCat) {
														localRewrote = true;
														var list2 = (elementAlias == null) ? rcat : ElixirASTTransformer.transformNodeUntil(rcat,
															function(x2:ElixirAST):ElixirAST {
																return switch (x2.def) {
																	case EVar(vv) if (vv == elementAlias): makeASTWithMeta(EVar(binderName), x2.metadata,
																			x2.pos);
																	default: x2;
																}
															}, isNestedCallback);
														makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)),
															makeAST(ERemoteCall(makeAST(EVar("Enum")), "concat", [makeAST(EVar(accName)), list2]))),
															node.metadata, node.pos);
													} else node;
												case ECall(_, "concat", cargsC) if (lhs != null && cargsC.length == 2):
													var isSelfC = switch (cargsC[0].def) {
														case EVar(nc) if (nc == lhs): isAlias(lhs);
														default: false;
													};
													if (isSelfC) {
														localRewrote = true;
														var rhsL2 = (elementAlias == null) ? cargsC[1] : ElixirASTTransformer.transformNodeUntil(cargsC[1],
															function(z:ElixirAST):ElixirAST {
																return switch (z.def) {
																	case EVar(vz) if (vz == elementAlias): makeASTWithMeta(EVar(binderName), z.metadata, z.pos);
																	default: z;
																}
															}, isNestedCallback);
														makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)),
															makeAST(ERemoteCall(makeAST(EVar("Enum")), "concat", [makeAST(EVar(accName)), rhsL2]))),
															node.metadata, node.pos);
													} else node;
												default:
													node;
											}
										case EMatch(pat, rhs2):
											var lhs2:Null<String> = switch (pat) {
												case PVar(n): n;
												default: null;
											};
											if (lhs2 != null && containsSelfAppend(rhs2, lhs2) && isAlias(lhs2)) {
												localRewrote = true;
												var rhs2b = ElixirASTTransformer.transformNodeUntil(rhs2, function(t2:ElixirAST):ElixirAST {
													return switch (t2.def) {
														case EVar(vp) if (vp == lhs2): makeASTWithMeta(EVar(accName), t2.metadata, t2.pos);
														case EVar(vp2) if (elementAlias != null && vp2 == elementAlias): makeASTWithMeta(EVar(binderName),
																t2.metadata, t2.pos);
														default: t2;
													}
												}, isNestedCallback);
												makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)), rhs2b), node.metadata, node.pos);
											} else switch (rhs2.def) {
												case ERemoteCall(_, "concat", cargs2) if (lhs2 != null && cargs2.length == 2):
													var arg0IsLhs2 = switch (cargs2[0].def) {
														case EVar(n3): (n3 == lhs2) && isAlias(lhs2);
														default: false;
													};
													if (arg0IsLhs2) {
														localRewrote = true;
														var rhsListM2 = (elementAlias == null) ? cargs2[1] : ElixirASTTransformer.transformNodeUntil(cargs2[1],
															function(y:ElixirAST):ElixirAST {
															return switch (y.def) {
																case EVar(v2) if (v2 == elementAlias): makeASTWithMeta(EVar(binderName), y.metadata, y.pos);
																default: y;
															}
														}, isNestedCallback);
														makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)),
															makeAST(ERemoteCall(makeAST(EVar("Enum")), "concat", [makeAST(EVar(accName)), rhsListM2]))),
															node.metadata, node.pos);
													} else node;
												default:
													node;
											}
										default:
											node;
									}
								}, isNestedCallback);
								if (localRewrote)
									didRewrite = true;
								newBody.push(rewritten);
							}
							// Fallback: if no assignment statement was rewritten and the body does not
							// already rebind `accName` directly, only canonicalize a bare statement
							// `Enum.concat(target, list)` / `concat(target, list)` whose first operand
							// is the reducer's accumulator itself (never an unrelated list such as
							// `prefix.concat([x])` and never a bare `[x]` literal in a non-list
							// reducer). Preserve surrounding statements rather than rebuilding the whole body.
							var usedSpecificRewrite = didRewrite;
							if (!usedSpecificRewrite && !declinedSelfAppend && !bodyDirectlyBindsAcc(bodyStmts, accName)) {
								var returnsAcc = switch (bodyStmts.length > 0 ? bodyStmts[bodyStmts.length - 1].def : ENil) {
									case EVar(v) if (v == accName): true;
									default: false;
								};
								if (returnsAcc) {
									var rewrittenBareBody:Array<ElixirAST> = [];
									var rewroteBare = false;
									for (stmt2 in newBody) {
										var bareList:Null<ElixirAST> = switch (stmt2.def) {
											case ERemoteCall(_, "concat", argsX) | ECall(_, "concat", argsX) if (argsX.length == 2):
												switch (argsX[0].def) {
													case EVar(targetName) if (targetName == accName):
														argsX[1];
													default:
														null;
												}
											default:
												null;
										};
										if (bareList != null) {
											rewroteBare = true;
											var listPrime = (elementAlias == null) ? bareList : ElixirASTTransformer.transformNodeUntil(bareList,
												function(w:ElixirAST):ElixirAST {
													return switch (w.def) {
														case EVar(vw) if (vw == elementAlias): makeASTWithMeta(EVar(binderName), w.metadata, w.pos);
														default: w;
													}
												}, isNestedCallback);
											rewrittenBareBody.push(makeASTWithMeta(EBinary(Match, makeAST(EVar(accName)),
												makeAST(ERemoteCall(makeAST(EVar("Enum")), "concat", [makeAST(EVar(accName)), listPrime]))),
												stmt2.metadata, stmt2.pos));
										} else {
											rewrittenBareBody.push(stmt2);
										}
									}
									if (rewroteBare)
										newBody = rewrittenBareBody;
								}
							}

							var finalBody:ElixirAST = makeAST(EBlock(newBody));
							var newFn = makeAST(EFn([{args: cl.args, guard: cl.guard, body: finalBody}]));
							makeASTWithMeta(ERemoteCall(modRef, "reduce", [listExpr, init, newFn]), n.metadata, n.pos);
						default:
							n;
					}
				default:
					n;
			}
		});
	}
}
#end
