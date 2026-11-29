package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.makeASTWithMeta;
import reflaxe.elixir.ast.ElixirASTTransformer;

/**
	* LocalCamelToSnakeDeclTransforms
	*
	* WHAT
	* - Renames local variable declarations from camelCase to snake_case within a
	*   function, and rewrites body references accordingly. Covers EMatch patterns
	*   (PVar) and EBinary(Match, EVar, _).
	*
	* WHY
	* - Haxe code commonly uses camelCase locals (sortBy, updatedTodo, parsedResult).
	*   Elixir idioms and other passes expect snake_case. Normalizing declarations
	*   eliminates undefined references like sortBy when later code refers to sort_by.

	*
	* HOW
	* - Walk the ElixirAST with `ElixirASTTransformer.transformNode` and rewrite matching nodes.

	*
	* EXAMPLES
	* - Covered by snapshot tests under `test/snapshot/**`.
 */
class LocalCamelToSnakeDeclTransforms {
	public static function transformPass(ast:ElixirAST):ElixirAST {
		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			return switch (n.def) {
				case EDef(name, args, guards, body):
					var rename = collectLocalDeclRenames(body);
					var newBody = applyRenames(body, rename);
					newBody == body ? n : makeASTWithMeta(EDef(name, args, guards, newBody), n.metadata, n.pos);
				case EDefp(name, args, guards, body):
					var rename2 = collectLocalDeclRenames(body);
					var newBody2 = applyRenames(body, rename2);
					newBody2 == body ? n : makeASTWithMeta(EDefp(name, args, guards, newBody2), n.metadata, n.pos);
				default:
					n;
			}
		});
	}

	static function toSnake(s:String):String {
		if (s == null || s.length == 0)
			return s;
		var buf = new StringBuf();
		for (i in 0...s.length) {
			var c = s.substr(i, 1);
			var lower = c.toLowerCase();
			var upper = c.toUpperCase();
			if (c == upper && c != lower) {
				if (i != 0)
					buf.add("_");
				buf.add(lower);
			} else {
				buf.add(c);
			}
		}
		return buf.toString();
	}

	static function collectLocalDeclRenames(body:ElixirAST):Map<String, String> {
		var m = new Map<String, String>();
		function collectPattern(p:EPattern):Void {
			switch (p) {
				case PVar(n):
					var s = toSnake(n);
					if (s != n)
						m.set(n, s);
				case PTuple(es) | PList(es):
					for (e in es)
						collectPattern(e);
				case PCons(h, t):
					collectPattern(h);
					collectPattern(t);
				case PMap(kvs):
					for (kv in kvs)
						collectPattern(kv.value);
				case PStruct(_, fs):
					for (f in fs)
						collectPattern(f.value);
				case PPin(inner):
					collectPattern(inner);
				default:
			}
		}
		reflaxe.elixir.ast.ASTUtils.walk(body, function(x:ElixirAST) {
			if (x == null || x.def == null)
				return;
			switch (x.def) {
				case EMatch(p, _):
					collectPattern(p);
				case EBinary(Match, l, _):
					switch (l.def) {
						case EVar(n):
							var s = toSnake(n);
							if (s != n) m.set(n, s);
						default:
					}
				default:
			}
		});
		return m;
	}

	static function applyRenames(body:ElixirAST, renames:Map<String, String>):ElixirAST {
		if (renames == null || !renames.iterator().hasNext())
			return body;
		function rwPattern(p:EPattern):{pattern:EPattern, changed:Bool} {
			return switch (p) {
				case PVar(n) if (renames.exists(n)):
					{pattern: PVar(renames.get(n)), changed: true};
				case PTuple(es):
					var changed = false;
					var out = [
						for (e in es) {
							var r = rwPattern(e);
							if (r.changed) changed = true;
							r.pattern;
						}
					];
					{pattern: changed ? PTuple(out) : p, changed: changed};
				case PList(es):
					var changed = false;
					var out = [
						for (e in es) {
							var r = rwPattern(e);
							if (r.changed) changed = true;
							r.pattern;
						}
					];
					{pattern: changed ? PList(out) : p, changed: changed};
				case PCons(h, t):
					var rh = rwPattern(h);
					var rt = rwPattern(t);
					var changed = rh.changed || rt.changed;
					{pattern: changed ? PCons(rh.pattern, rt.pattern) : p, changed: changed};
				case PMap(kvs):
					var changed = false;
					var out = [
						for (kv in kvs) {
							var r = rwPattern(kv.value);
							if (r.changed) changed = true;
							{key: kv.key, value: r.pattern};
						}
					];
					{pattern: changed ? PMap(out) : p, changed: changed};
				case PStruct(m, fs):
					var changed = false;
					var out = [
						for (f in fs) {
							var r = rwPattern(f.value);
							if (r.changed) changed = true;
							{key: f.key, value: r.pattern};
						}
					];
					{pattern: changed ? PStruct(m, out) : p, changed: changed};
				case PPin(inner):
					var r = rwPattern(inner);
					{pattern: r.changed ? PPin(r.pattern) : p, changed: r.changed};
				default:
					{pattern: p, changed: false};
			}
		}
		return ElixirASTTransformer.transformNode(body, function(x:ElixirAST):ElixirAST {
			return switch (x.def) {
				case EMatch(p, rhs):
					var rewritten = rwPattern(p);
					rewritten.changed ? makeASTWithMeta(EMatch(rewritten.pattern, rhs), x.metadata, x.pos) : x;
				case EBinary(Match, l, rhs):
					switch (l.def) {
						case EVar(n) if (renames.exists(n)):
							var nl = makeASTWithMeta(EVar(renames.get(n)), l.metadata, l.pos);
							makeASTWithMeta(EBinary(Match, nl, rhs), x.metadata, x.pos);
						default:
							x;
					}
				case EVar(v) if (renames.exists(v)):
					makeASTWithMeta(EVar(renames.get(v)), x.metadata, x.pos);
				default:
					x;
			}
		});
	}
}
#end
