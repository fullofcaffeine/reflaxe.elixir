package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;

using StringTools;

/**
 * DropStandaloneLiteralOneTransforms
 *
 * WHAT
 * - Removes non-final standalone numeric literals (1, 0, 0.0) that appear as unused
 *   statements in EBlock, EDo, and EFn clause bodies, while preserving trailing numeric
 *   expressions in value position.
 *
 * WHY
 * - Some lowerings introduce bare non-final numeric literals to keep shapes; they are
 *   unused in Elixir and trigger warnings-as-errors, while a final 0/1/0.0 is a real result.
 *
 * HOW
 * - In EBlock([...]), EDo([...]), and EFn clause bodies (EBlock/EDo), filter out
 *   EInteger(1|0), EFloat(0.0), and ERaw("1"|"0") only when `!isLast`.
 *
 * EXAMPLES
 * - Covered by snapshot tests under `test/snapshot/**` and `tools/TestFunctionResultInvariant.hx`.
 */
class DropStandaloneLiteralOneTransforms {
	public static function dropPass(ast:ElixirAST):ElixirAST {
		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			return switch (n.def) {
				case EBlock(stmts):
					var out:Array<ElixirAST> = [];
					for (i in 0...stmts.length) {
						var s = stmts[i];
						var isLast = (i == stmts.length - 1);
						switch (s.def) {
							case EInteger(v) if ((v == 1 || v == 0) && !isLast):
								// drop only when not last
							case EFloat(f) if (f == 0.0 && !isLast):
								// drop only when not last
							case ERaw(code) if ((code.trim() == "1" || code.trim() == "0") && !isLast):
								// drop ERaw numeric sentinels only when not last
							default:
								out.push(s);
						}
					}
					makeASTWithMeta(EBlock(out), n.metadata, n.pos);
				case EDo(stmts):
					var out2:Array<ElixirAST> = [];
					for (i in 0...stmts.length) {
						var s = stmts[i];
						var isLast = (i == stmts.length - 1);
						switch (s.def) {
							case EInteger(v) if ((v == 1 || v == 0) && !isLast):
							case EFloat(f) if (f == 0.0 && !isLast):
							case ERaw(code) if ((code.trim() == "1" || code.trim() == "0") && !isLast):
							default:
								out2.push(s);
						}
					}
					makeASTWithMeta(EDo(out2), n.metadata, n.pos);
				case EFn(clauses):
					var newClauses = [];
					for (cl in clauses) {
						var b = cl.body;
						switch (b.def) {
							case EBlock(stmts3):
								var out3:Array<ElixirAST> = [];
								for (i in 0...stmts3.length) {
									var s = stmts3[i];
									var isLast = (i == stmts3.length - 1);
									switch (s.def) {
										case EInteger(v3) if ((v3 == 1 || v3 == 0) && !isLast):
										case EFloat(f3) if (f3 == 0.0 && !isLast):
										case ERaw(code3) if ((code3.trim() == "1" || code3.trim() == "0") && !isLast):
										default: out3.push(s);
									}
								}
								newClauses.push({args: cl.args, guard: cl.guard, body: makeASTWithMeta(EBlock(out3), b.metadata, b.pos)});
							case EDo(doStmts):
								var fnDoOut:Array<ElixirAST> = [];
								for (i in 0...doStmts.length) {
									var fnDoStmt = doStmts[i];
									var isLastFnDoStmt = (i == doStmts.length - 1);
									switch (fnDoStmt.def) {
										case EInteger(intVal) if ((intVal == 1 || intVal == 0) && !isLastFnDoStmt):
										case EFloat(floatVal) if (floatVal == 0.0 && !isLastFnDoStmt):
										case ERaw(rawCode) if ((rawCode.trim() == "1" || rawCode.trim() == "0") && !isLastFnDoStmt):
										default: fnDoOut.push(fnDoStmt);
									}
								}
								newClauses.push({args: cl.args, guard: cl.guard, body: makeASTWithMeta(EDo(fnDoOut), b.metadata, b.pos)});
							default:
								newClauses.push(cl);
						}
					}
					makeASTWithMeta(EFn(newClauses), n.metadata, n.pos);
				// Do NOT rewrite numeric literals inside EIf/ECase branches – they are legitimate values
				default:
					n;
			}
		});
	}
}
#end
