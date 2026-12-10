package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.EInterpolationPart;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.SemanticLegality;

/**
 * InterpolateIIFEWrapTransforms
 *
 * WHAT
 * - Legalizes embedded expressions inside structural `EInterpolatedString` nodes by
 *   wrapping multi-statement blocks or match/assignment expressions in an IIFE
 *   `(fn -> ... end).()`, while leaving trivial variables, literals, field chains,
 *   and single-expression calls unwrapped.
 * - Retains text-level wrapping strictly for legacy `EString` / explicit raw-authority
 *   `ERaw` nodes that carry literal `#{...}`.
 *
 * WHY
 * - Elixir `#{...}` requires a single valid expression; multi-statement blocks or bare
 *   assignments inside `#{...}` must be legalized structurally in the AST pipeline
 *   rather than by scanning printed text in `ElixirASTPrinter`.
 *
 * HOW
 * - For `EInterpolatedString(parts)`, inspects each `Expr(expr)` structurally via
 *   `needsStructuralIifeWrap(expr)` and wraps only when required.
 * - For explicit raw-authority `ERaw` (or legacy `EString` with `#{`), preserves the
 *   bounded text wrapper.
 *
 * EXAMPLES
 * - Covered by `tools/TestStructuralInterpolation.hx` and `test/snapshot/**`.
 */
class InterpolateIIFEWrapTransforms {
	public static function pass(ast:ElixirAST):ElixirAST {
		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			return switch (n.def) {
				case EInterpolatedString(parts) if (parts != null):
					var changed = false;
					var updatedParts:Array<EInterpolationPart> = [];
					for (part in parts) {
						switch (part) {
							case Literal(_):
								updatedParts.push(part);
							case Expr(expr):
								if (expr != null && needsStructuralIifeWrap(expr)) {
									changed = true;
									var wrapped = makeASTWithMeta(ECall(makeAST(EFn([{args: [], guard: null, body: expr}]), expr.pos), "", []), expr.metadata,
										expr.pos);
									updatedParts.push(Expr(wrapped));
								} else {
									updatedParts.push(part);
								}
						}
					}
					changed ? makeASTWithMeta(EInterpolatedString(updatedParts), n.metadata, n.pos) : n;

				case EString(value) if (value != null && value.indexOf("#{") != -1):
					var updated = wrapAll(value);
					if (updated != value) makeASTWithMeta(EString(updated), n.metadata, n.pos) else n;

				case ERaw(code) if (code != null && code.indexOf("#{") != -1 && isAuthorizedRaw(n)):
					var updatedRaw = wrapAll(code);
					if (updatedRaw != code) makeASTWithMeta(ERaw(updatedRaw), n.metadata, n.pos) else n;

				default:
					n;
			}
		});
	}

	static function isAuthorizedRaw(node:ElixirAST):Bool {
		var info = node != null && node.metadata != null ? node.metadata.rawAuthority : null;
		return switch (SemanticLegality.classifyRawAuthority(info).classId) {
			case ExplicitUserInjection | ValidatedExternalSource | MigrationDebt: true;
			case InvalidOrdinaryLowering | UnclassifiedLegacy: false;
		};
	}

	static function isTrivialInterpolationOperand(node:ElixirAST, depth:Int = 0):Bool {
		if (node == null || node.def == null || depth > 4)
			return false;
		return switch (node.def) {
			case EVar(_): true;
			case EInteger(_) | EFloat(_) | EBoolean(_) | ENil | EString(_) | EStringLiteral(_) | EAtom(_): true;
			case EField(obj, _): isTrivialInterpolationOperand(obj, depth + 1);
			default: false;
		};
	}

	static function isIifeCall(node:ElixirAST):Bool {
		if (node == null || node.def == null)
			return false;
		return switch (node.def) {
			case ECall({def: EFn(_)}, "", []): true;
			default: false;
		};
	}

	/**
	 * Returns true when `expr` contains a multi-statement block or match/assignment
	 * that requires an IIFE wrapper to remain a single valid Elixir expression
	 * inside `#{...}`. Operates strictly on AST structure, never printed text.
	 */
	public static function needsStructuralIifeWrap(expr:ElixirAST):Bool {
		if (expr == null || expr.def == null || isTrivialInterpolationOperand(expr) || isIifeCall(expr))
			return false;
		return switch (expr.def) {
			case EBlock(stmts) | EDo(stmts): stmts != null && (stmts.length > 1
					|| (stmts.length == 1 && needsStructuralIifeWrap(stmts[0])));
			case EMatch(_, _) | EBinary(Match, _, _):
				true;
			case EParen(inner):
				needsStructuralIifeWrap(inner);
			default:
				false;
		};
	}

	static function wrapAll(src:String):String {
		var out = new StringBuf();
		var i = 0;
		while (i < src.length) {
			var open = src.indexOf("#{", i);
			if (open == -1) {
				out.add(src.substr(i));
				break;
			}
			out.add(src.substr(i, open - i));
			var k = open + 2;
			var depth = 1;
			while (k < src.length && depth > 0) {
				var ch = src.charAt(k);
				if (ch == '{')
					depth++;
				else if (ch == '}')
					depth--;
				k++;
			}
			var inner = src.substr(open + 2, (k - 1) - (open + 2));
			var trimmed = StringTools.trim(inner);
			// Heuristic: don't wrap trivial identifiers or simple dotted fields
			var isIdent = ~/^[A-Za-z_][A-Za-z0-9_]*$/;
			var isDotted = ~/^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$/;
			var trivial = isIdent.match(trimmed) || isDotted.match(trimmed);
			if (!trivial && !StringTools.startsWith(trimmed, '(fn ->')) {
				inner = '(fn -> ' + inner + ' end).()';
			}
			out.add("#{" + inner + "}");
			i = k;
		}
		return out.toString();
	}
}
#end
