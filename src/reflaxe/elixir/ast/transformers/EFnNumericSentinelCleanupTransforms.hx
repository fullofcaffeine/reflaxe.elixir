package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;

/**
 * EFnNumericSentinelCleanupTransforms
 *
 * WHAT
 * - Remove non-final standalone numeric sentinel literals (0, 1, 0.0) from EFn clause bodies
 *   while preserving any final numeric expression in value-returning position.
 *
 * WHY
 * - Loop-lowering leaves non-final numeric sentinels inside anonymous function bodies.
 *   They cause unused-literal warnings, whereas a trailing 0/1/0.0 is the closure's return value.
 *
 * HOW
 * - For each anonymous function (EFn) clause body, filter non-final statements in EBlock/EDo
 *   and drop bare EInteger(0|1) and EFloat(0.0) only when `!isLast`.
 *
 * EXAMPLES
 * Haxe:
 *   arr.map(function(x) {
 *     doWork(x);
 *     return 1;
 *   });
 * Elixir (before):
 *   Enum.map(arr, fn x -> 0; do_work(x); 1 end)
 * Elixir (after):
 *   Enum.map(arr, fn x -> do_work(x); 1 end)
 */
class EFnNumericSentinelCleanupTransforms {
	public static function cleanupPass(ast:ElixirAST):ElixirAST {
		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			return switch (n.def) {
				case EFn(clauses):
					var newClauses = [];
					for (cl in clauses) {
						var body = cl.body;
						var newBody = switch (body.def) {
							case EBlock(stmts):
								var out = [];
								for (i in 0...stmts.length) {
									var s = stmts[i];
									var isLast = (i == stmts.length - 1);
									switch (s.def) {
										case EInteger(v) if ((v == 0 || v == 1) && !isLast):
										case EFloat(f) if (f == 0.0 && !isLast):
										default: out.push(s);
									}
								}
								makeASTWithMeta(EBlock(out), body.metadata, body.pos);
							case EDo(doStmts):
								var doOut = [];
								for (i in 0...doStmts.length) {
									var doStmt = doStmts[i];
									var isLastDoStmt = (i == doStmts.length - 1);
									switch (doStmt.def) {
										case EInteger(intVal) if ((intVal == 0 || intVal == 1) && !isLastDoStmt):
										case EFloat(floatVal) if (floatVal == 0.0 && !isLastDoStmt):
										default: doOut.push(doStmt);
									}
								}
								makeASTWithMeta(EDo(doOut), body.metadata, body.pos);
							default:
								body;
						};
						newClauses.push({args: cl.args, guard: cl.guard, body: newBody});
					}
					makeASTWithMeta(EFn(newClauses), n.metadata, n.pos);
				default:
					n;
			}
		});
	}
}
#end
