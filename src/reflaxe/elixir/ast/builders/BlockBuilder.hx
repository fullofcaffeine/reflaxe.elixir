package reflaxe.elixir.ast.builders;

#if (macro || reflaxe_runtime)
import haxe.macro.Type;
import haxe.macro.Expr;
import haxe.macro.Context;
import haxe.macro.TypedExprTools;
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirAST.ElixirASTDef;
import reflaxe.elixir.ast.ElixirAST.makeAST;
import reflaxe.elixir.ast.ElixirAST.EPattern;
import reflaxe.elixir.ast.ElixirAST.EBinaryOp;
import reflaxe.elixir.CompilationContext;
import reflaxe.elixir.ast.optimizers.LoopOptimizer;
import reflaxe.elixir.ast.ElixirASTPatterns;
import reflaxe.elixir.ast.ReceiverReturnConventions;
import reflaxe.elixir.ast.ReceiverReturnConventions.ReceiverReturnConvention;
import reflaxe.elixir.ast.analyzers.VariableAnalyzer;
import reflaxe.elixir.ast.builders.ComprehensionBuilder;
import reflaxe.elixir.ast.ElixirASTBuilder;

/**
 * BlockBuilder: Handles block expression compilation and pattern detection
 * 
 * WHY: Centralizes massive block pattern detection logic from ElixirASTBuilder
 * - Extracts 1,285 lines of complex pattern matching logic
 * - Handles loop desugaring, array operations, comprehensions
 * - Manages null coalescing, inline expansions, list building
 * - Detects and transforms Map iterations, for loops, while loops
 * 
 * WHAT: Transforms Haxe TBlock expressions to idiomatic Elixir patterns
 * - Desugared for loop detection and transformation
 * - Map iteration pattern detection
 * - Array operation patterns (filter, map, etc.)
 * - Null coalescing patterns
 * - List building through concatenation
 * - Inline expansion patterns
 * - Complex statement combining
 * 
 * HOW: Multi-pass pattern detection with targeted transformations
 * - First pass: Detect high-priority patterns (Map iteration)
 * - Second pass: Loop desugaring patterns
 * - Third pass: Array operations and comprehensions
 * - Fourth pass: Null coalescing and inline patterns
 * - Final pass: General block construction
 * 
 * ARCHITECTURE BENEFITS:
 * - Single Responsibility: Focused solely on block patterns
 * - Open/Closed Principle: Can add new patterns without modifying core
 * - Testability: Block patterns can be tested independently
 * - Maintainability: 1,285 lines extracted to focused module
 * - Performance: Pattern detection optimized in one place
 * 
 * EDGE CASES:
 * - Empty blocks → EBlock([]) (generates no code, not 'nil')
 * - Single expression blocks → unwrap to expression
 * - Nested blocks → recursive pattern detection
 * - Infrastructure variables → skip generation (via empty blocks)
 * - Statement combining → merge related statements
 */
@:nullSafety(Off)
class BlockBuilder {
	/**
	 * Build block expression with comprehensive pattern detection
	 * 
	 * WHY: Blocks contain complex desugared patterns that need transformation
	 * WHAT: Detects and transforms various block patterns to idiomatic Elixir
	 * HOW: Multi-pass pattern detection with priority ordering
	 * 
	 * @param el Array of expressions in the block
	 * @param context Compilation context
	 * @return ElixirASTDef for the block or transformed pattern
	 */
	public static function build(el:Array<TypedExpr>, context:CompilationContext, ?targetMeta:ElixirMetadata):Null<ElixirASTDef> {
		return withScopedInitTracking(el, context, function() {
			#if debug_ast_builder
			for (i in 0...Math.ceil(Math.min(5, el.length))) {}
			#end

			// Empty block case
			// ARCHITECTURE: Empty blocks represent "no code" (e.g., eliminated infrastructure variables)
			// Return EBlock([]) which prints as empty string, NOT ENil which prints as 'nil'
			if (el.length == 0) {
				#if debug_ast_builder
				#end
				return EBlock([]);
			}

			// Single expression - just return it unwrapped while preserving producer authority.
			if (el.length == 1) {
				#if debug_ast_builder
				#end
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				var result = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(el[0], context);
				return result != null ? reflaxe.elixir.ast.ElixirAST.unwrapASTDef(result, targetMeta) : ENil;
			}

			var inlineAbstractValue = detectInlineAbstractValueBlock(el, context, targetMeta);
			if (inlineAbstractValue != null)
				return inlineAbstractValue;

			// ====================================================================
			// PATTERN DETECTION: Fresh array append loops
			// ====================================================================
			var freshArrayAppendMapBlock = rewriteFreshArrayAppendMapLoops(el, context);
			if (freshArrayAppendMapBlock != null)
				return freshArrayAppendMapBlock;

			// ====================================================================
			// PATTERN DETECTION: Safe array mutation loops
			// ====================================================================
			//
			// Haxe users sometimes write map-like loops in imperative form:
			//   var i = 0;
			//   while (i < values.length) {
			//     values[i] = transform(values[i], i);
			//     i++;
			//   }
			//
			// The Elixir target should not lower this to repeated indexed list updates.
			// When the counter is not observed later in this block and LoopBuilder can
			// prove the body is exactly one same-slot assignment plus one increment, emit
			// a single Enum.map/Enum.with_index rebinding instead.
			var arrayMutationMapBlock = rewriteArrayMutationMapLoops(el, context);
			if (arrayMutationMapBlock != null)
				return arrayMutationMapBlock;

			// ====================================================================
			// PATTERN DETECTION: Map Literal Builder Blocks
			// ====================================================================
			//
			// Haxe desugars Map literals to a temp + repeated `set` calls:
			//   var g = new Map();
			//   g.set(k1, v1);
			//   g.set(k2, v2);
			//   g;
			//
			// For the Elixir target, emitting this shape and relying on later rebinding
			// is fragile (and can break when infra vars are eliminated too early).
			// Prefer compiling directly to an Elixir map literal `%{k1 => v1, k2 => v2}`.
			var mapLiteral = detectMapLiteralBuilder(el, context);
			if (mapLiteral != null) {
				return mapLiteral;
			}

			// ====================================================================
			// PATTERN DETECTION PHASE 4: Null Coalescing
			// ====================================================================
			if (el.length == 2) {
				#if debug_null_coalescing
				#end

				var nullCoalescingResult = detectNullCoalescingPattern(el, context);
				if (nullCoalescingResult != null) {
					#if debug_null_coalescing
					#end
					return nullCoalescingResult;
				}
			}

			// ====================================================================
			// PATTERN DETECTION PHASE 5: List Building
			// ====================================================================
			if (isListBuildingPattern(el)) {
				#if debug_array_comprehension
				#end
				return buildListComprehension(el, context);
			}

			// NEW: Multi‑segment list building (outer list‑of‑lists)
			// Detect repeated "temp = []" segments followed by concatenations and construct
			// a list of lists deterministically instead of leaking the mutable temp.
			var multi = detectMultiSegmentListOfLists(el);
			if (multi != null) {
				// Only apply when the last expression is an array literal of the same temp variable (e.g., [v, v, v])
				var last = el[el.length - 1];
				var tempInLast:Null<String> = null;
				switch (last.expr) {
					case TArrayDecl(items) if (items.length > 0):
						var same = true;
						var nameRef:String = null;
						for (it in items)
							switch (it.expr) {
								case TLocal(v):
									if (nameRef == null) nameRef = v.name; else if (nameRef != v.name) same = false;
								default: same = false;
							}
						if (same)
							tempInLast = nameRef;
					default:
				}
				if (tempInLast == null) {
					// Do not transform this block; keep default path
				} else {
					// Build full block: prefix statements + synthesized list-of-lists
					var build = context.getExpressionBuilder();
					var prefixBuilt:Array<ElixirAST> = [];
					for (p in multi.prefix) {
						var pb = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(p, context);
						if (pb != null)
							prefixBuilt.push(pb);
					}
					// Build [[...], [...], ...]
					var outer:Array<ElixirAST> = [];
					for (seg in multi.segments) {
						var inner:Array<ElixirAST> = [];
						for (v in seg) {
							switch (v.expr) {
								case TBlock(nested) if (ComprehensionBuilder.looksLikeListBuildingBlock(nested)):
									var strictVals = ComprehensionBuilder.extractListElements(nested);
									if (strictVals != null && strictVals.length > 0)
										for (sv in strictVals)
											inner.push(build(sv));
									else {
										var looseVals = ComprehensionBuilder.extractListElementsLoose(nested, context);
										if (looseVals != null && looseVals.length > 0)
											inner.push({def: EList(looseVals), metadata: {}, pos: null});
										else
											inner.push(build(v));
									}
								default:
									inner.push(build(v));
							}
						}
						outer.push({def: EList(inner), metadata: {}, pos: null});
					}
					prefixBuilt.push({def: EList(outer), metadata: {}, pos: null});
					return EBlock(prefixBuilt);
				}
			}

			// ====================================================================
			// PATTERN DETECTION PHASE 6: Embedded Array Comprehensions
			// ====================================================================
			// NEW: Scan for comprehension sub-sequences within larger blocks
			// Pattern: doubled = n = 1; [] ++ [expr]; n = 2; ...; []
			if (el.length >= 3) {
				#if debug_array_comprehension
				#end

				var result = detectAndReplaceEmbeddedComprehensions(el, context);
				if (result != null) {
					#if debug_array_comprehension
					#end
					return result;
				}
			}

			// ====================================================================
			// DEFAULT: Build Regular Block
			// ====================================================================
			// Before falling back, attempt a lenient extraction of list-building
			// statements to avoid emitting invalid bare concatenations.
			if (el.length >= 2) {
				var loose = ComprehensionBuilder.extractListElementsLoose(el, context);
				if (loose != null && loose.length > 0) {
					#if debug_array_comprehension
					#end
					return EList(loose);
				}
			}

			return buildRegularBlock(el, context, targetMeta);
		});
	}

	/**
	 * Rewrite block-scoped fresh-array projection loops as one Enum.map assignment.
	 *
	 * WHAT
	 * - Recognizes adjacent `var output = []; for (item in input) output.push(project(item));`.
	 * - Consumes both source statements and emits `output = Enum.map(input, fn item -> project(item) end)`.
	 *
	 * WHY
	 * - Freshness is a property of the accumulator declaration, not the loop node. Keeping the
	 *   rewrite at block scope prevents a non-empty or previously observed accumulator from being
	 *   mistaken for a map.
	 * - The generic reducer remains responsible for every shape that the typed proof rejects.
	 *
	 * HOW
	 * - LoopBuilder validates the iterator, append count, accumulator isolation, control flow, and
	 *   receiver effects. This scanner only supplies the adjacent declaration/loop pair and rebuilds
	 *   the surrounding block without changing unrelated statements.
	 * - If the accumulator is the block's final typed value, the binding and tail collapse to the
	 *   map expression. That value-only form is safe under an inherited name-only remap because the
	 *   temporary binding is eliminated and both the append receiver and tail were proven by TVar.id.
	 * - A non-tail binding under such a remap remains ambiguous, so it falls back instead of
	 *   capturing an outer reducer accumulator.
	 */
	static function rewriteFreshArrayAppendMapLoops(el:Array<TypedExpr>, context:CompilationContext):Null<ElixirASTDef> {
		if (el == null || el.length < 2 || context == null || context.compiler == null)
			return null;

		var expressions:Array<ElixirAST> = [];
		var changed = false;
		var index = 0;

		while (index < el.length) {
			if (index + 1 < el.length) {
				var accumulatorInfo:Null<{accumulator:TVar, init:TypedExpr}> = switch (unwrapTypedExpr(el[index]).expr) {
					case TVar(accumulator, init) if (init != null):
						{accumulator: accumulator, init: init};
					default:
						null;
				};
				if (accumulatorInfo != null) {
					var returnsAccumulator = index + 3 == el.length && isLocalReferenceTo(el[index + 2], accumulatorInfo.accumulator);
					var inheritedNameRemap = context.tempVarRenameMap != null
						&& context.tempVarRenameMap.exists(accumulatorInfo.accumulator.name)
						&& !context.tempVarRenameMap.exists(Std.string(accumulatorInfo.accumulator.id));
					var mapped = inheritedNameRemap
						&& !returnsAccumulator ? null : LoopBuilder.tryBuildFreshArrayAppendMapLoop(accumulatorInfo.accumulator, accumulatorInfo.init,
							unwrapTypedExpr(el[index + 1]), context, name -> VariableAnalyzer.toElixirVarName(name));
					if (mapped != null) {
						if (returnsAccumulator) {
							var mappedValue = switch (mapped.def) {
								case EMatch(_, value): value;
								default: null;
							};
							if (mappedValue == null)
								return null;
							expressions.push(mappedValue);
							index += 3;
						} else {
							expressions.push(mapped);
							index += 2;
						}
						changed = true;
						continue;
					}
				}
			}

			var compiled = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(el[index], context);
			if (compiled != null)
				expressions.push(compiled);
			index++;
		}

		if (!changed)
			return null;
		if (expressions.length == 0)
			return ENil;
		if (expressions.length == 1)
			return expressions[0].def;
		return EBlock(expressions);
	}

	static function isLocalReferenceTo(expr:TypedExpr, local:TVar):Bool {
		if (expr == null || local == null)
			return false;
		return switch (unwrapTypedExpr(expr).expr) {
			case TLocal(candidate): candidate.id == local.id;
			default: false;
		};
	}

	static function rewriteArrayMutationMapLoops(el:Array<TypedExpr>, context:CompilationContext):Null<ElixirASTDef> {
		if (el == null || el.length < 2 || context == null || context.compiler == null)
			return null;

		var expressions:Array<ElixirAST> = [];
		var changed = false;
		var index = 0;

		while (index < el.length) {
			if (index + 1 < el.length) {
				var counterInfo:Null<{counter:TVar, init:TypedExpr}> = switch (unwrapTypedExpr(el[index]).expr) {
					case TVar(counter, init) if (init != null):
						{counter: counter, init: init};
					default:
						null;
				};

				if (counterInfo != null) {
					var next = unwrapTypedExpr(el[index + 1]);
					switch (next.expr) {
						case TWhile(_, _, _):
							if (!typedExprsUseLocal(el.slice(index + 2), counterInfo.counter)) {
								var mapped = LoopBuilder.tryBuildArrayMutationMapLoop(counterInfo.counter, counterInfo.init, next, context,
									name -> VariableAnalyzer.toElixirVarName(name));
								if (mapped != null) {
									expressions.push(mapped);
									changed = true;
									index += 2;
									continue;
								}
							}
						default:
					}
				}
			}

			var compiled = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(el[index], context);
			if (compiled != null)
				expressions.push(compiled);
			index++;
		}

		if (!changed)
			return null;
		if (expressions.length == 0)
			return ENil;
		if (expressions.length == 1)
			return expressions[0].def;
		return EBlock(expressions);
	}

	static function typedExprsUseLocal(expressions:Array<TypedExpr>, local:TVar, includeClosures:Bool = false):Bool {
		if (expressions == null || local == null)
			return false;

		var found = false;
		function walk(expr:TypedExpr):Void {
			if (found || expr == null)
				return;
			switch (unwrapTypedExpr(expr).expr) {
				case TLocal(v) if (v.id == local.id):
					found = true;
				case TFunction(_) if (!includeClosures):
					return;
				default:
					TypedExprTools.iter(expr, walk);
			}
		}
		for (expr in expressions)
			walk(expr);
		return found;
	}

	static function unwrapTypedExpr(expr:TypedExpr):TypedExpr {
		return switch (expr.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
				unwrapTypedExpr(inner);
			default:
				expr;
		};
	}

	/**
	 * Detect null coalescing pattern
	 */
	static function detectNullCoalescingPattern(el:Array<TypedExpr>, context:CompilationContext):Null<ElixirASTDef> {
		// Pattern: TVar followed by TBinop(OpNullCoal) using that var
		switch ([el[0].expr, el[1].expr]) {
			case [TVar(tmpVar, init), TBinop(OpNullCoal, {expr: TLocal(v)}, defaultExpr)] if (v.id == tmpVar.id && init != null):
				// This is the null coalescing pattern
				if (context.compiler != null) {
					// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
					// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
					var initAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(init, context);
					var defaultAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(defaultExpr, context);
					var tmpVarName = VariableAnalyzer.toElixirVarName(tmpVar.name);

					// Generate: if (tmp = init) != nil, do: tmp, else: default
					var ifExpr = makeAST(EIf(makeAST(EBinary(EBinaryOp.NotEqual, makeAST(EMatch(PVar(tmpVarName), initAst)), makeAST(ENil))),
						makeAST(EVar(tmpVarName)), defaultAst));

					// Mark as inline for null coalescing
					if (ifExpr.metadata == null)
						ifExpr.metadata = {};
					ifExpr.metadata.keepInlineInAssignment = true;

					return ifExpr.def;
				}
			case _:
				// Not the null coalescing pattern
		}
		return null;
	}

	/**
	 * Check if block is building a list through concatenations
	 *
	 * WHY: Detects both legacy and new unrolled comprehension patterns
	 * WHAT: Checks for TWO patterns:
	 *       1. Legacy: g = []; g ++ [val1]; g ++ [val2]; ...; g
	 *       2. New: result = n = 1; [] ++ [n * 2]; n = 2; ...; []
	 * HOW: Pattern detection based on first and last statements
	 */
	static function isListBuildingPattern(el:Array<TypedExpr>):Bool {
		if (el.length < 3)
			return false;

		#if debug_ast_builder
		#end

		// Check if first statement is TVar with TBlock initialization (unrolled comprehension)
		var hasVarWithBlock = switch (el[0].expr) {
			case TVar(v, init) if (init != null):
				#if debug_ast_builder
				#end
				switch (init.expr) {
					case TBlock(stmts):
						#if debug_ast_builder
						#end
						true;
					default: false;
				}
			default: false;
		};

		// Pattern 1: Legacy unrolled comprehension (g = []; g ++ [val]; g)
		var isLegacyPattern = switch (el[0].expr) {
			case TVar(_, init) if (init != null):
				switch (init.expr) {
					case TArrayDecl([]): true;
					default: false;
				}
			default: false;
		};

		if (isLegacyPattern) {
			// Check for concatenation pattern
			var hasConcatenations = false;
			for (i in 1...el.length - 1) {
				switch (el[i].expr) {
					case TBinop(OpAdd, _, _):
						hasConcatenations = true;
					case _:
				}
			}
			return hasConcatenations;
		}

		// Pattern 2: New chained assignment pattern (doubled = n = 1; [] ++ [expr]; n = 2; ...)
		var hasChainedAssignment = switch (el[0].expr) {
			case TBinop(OpAssign, {expr: TLocal(_)}, {expr: TBinop(OpAssign, {expr: TLocal(_)}, _)}):
				true;
			default: false;
		};

		#if debug_ast_builder
		#end

		if (hasChainedAssignment) {
			#if debug_ast_builder
			#end

			// Check last statement is empty array
			var lastIdx = el.length - 1;
			var endsWithEmptyArray = switch (el[lastIdx].expr) {
				case TArrayDecl([]): true;
				default: false;
			};

			#if debug_array_comprehension
			#end

			if (endsWithEmptyArray) {
				// Check middle statements have bare concatenations
				for (i in 1...lastIdx) {
					switch (el[i].expr) {
						case TBinop(OpAdd, {expr: TArrayDecl([])}, {expr: TArrayDecl(_)}):
							#if debug_array_comprehension
							#end
							return true; // Found bare concatenation - this is the pattern!
						case _:
					}
				}
				#if debug_array_comprehension
				#end
			}
		}

		return false;
	}

	/**
	 * Check if variable is an infrastructure variable
	 * 
	 * WHY: Haxe generates _g, g, g1 etc. for desugared expressions
	 * WHAT: Identifies compiler-generated temporary variables
	 * HOW: Checks naming patterns
	 */
	static function isInfrastructureVar(name:String):Bool {
		return name == "g" || name == "_g" || ~/^g\d+$/.match(name) || ~/^_g\d+$/.match(name);
	}

	/**
	 * Build list comprehension from concatenation pattern
	 * 
	 * WHY: List building through concatenation should be comprehensions
	 * WHAT: Transforms g = []; g ++ [x]; patterns to for comprehensions
	 * HOW: Extracts elements and generates for x <- list, do: transform(x)
	 */
	static function buildListComprehension(el:Array<TypedExpr>, context:CompilationContext):ElixirASTDef {
		// Try to use ComprehensionBuilder if available
		var comprehension = ComprehensionBuilder.tryBuildArrayComprehensionFromBlock(el, context);
		if (comprehension != null) {
			return comprehension.def;
		}

		// Extract list elements manually
		var elements = ComprehensionBuilder.extractListElements(el);
		if (elements != null && elements.length > 0 && context.compiler != null) {
			// Build a simple list from the elements
			var listItems = [];
			for (elem in elements) {
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				var ast = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(elem, context);
				if (ast != null) {
					listItems.push(ast);
				}
			}

			if (listItems.length > 0) {
				return EList(listItems);
			}
		}

		// Fallback to regular block
		return buildRegularBlock(el, context);
	}

	/**
	 * Detect and replace embedded comprehension patterns within larger blocks
	 *
	 * WHY: Comprehensions may be embedded within blocks containing other statements
	 * WHAT: Scans for chained assignment comprehension patterns and replaces them
	 * HOW: Finds pattern start, extracts subsequence, builds comprehension, rebuilds block
	 */
	static function detectAndReplaceEmbeddedComprehensions(el:Array<TypedExpr>, context:CompilationContext):Null<ElixirASTDef> {
		var i = 0;
		var statements = [];

		while (i < el.length) {
			// Check if current position starts a comprehension pattern
			// Pattern: doubled = n = 1; [] ++ [expr]; n = 2; ...; []
			var patternStart = i;
			var isComprehensionStart = false;

			if (i < el.length) {
				switch (el[i].expr) {
					case TBinop(OpAssign, {expr: TLocal(_)}, {expr: TBinop(OpAssign, {expr: TLocal(_)}, _)}):
						// Found chained assignment - potential comprehension start
						isComprehensionStart = true;
					default:
				}
			}

			if (isComprehensionStart) {
				// Find the end of the comprehension pattern (empty array)
				var patternEnd = -1;
				for (j in (i + 1)...el.length) {
					switch (el[j].expr) {
						case TArrayDecl([]):
							// Check if this empty array ends the pattern
							// (must have bare concatenations between start and here)
							var hasBareConcat = false;
							for (k in (i + 1)...j) {
								switch (el[k].expr) {
									case TBinop(OpAdd, {expr: TArrayDecl([])}, {expr: TArrayDecl(_)}):
										hasBareConcat = true;
									default:
								}
							}
							if (hasBareConcat) {
								patternEnd = j;
								break;
							}
						default:
					}
				}

				if (patternEnd > patternStart) {
					// Extract the comprehension subsequence
					var comprehensionStmts = el.slice(patternStart, patternEnd + 1);

					#if debug_array_comprehension
					#end

					// Try to build comprehension from this subsequence
					var comprehension = ComprehensionBuilder.tryBuildArrayComprehensionFromBlock(comprehensionStmts, context);
					if (comprehension != null) {
						#if debug_array_comprehension
						#end

						// Add the comprehension as a statement
						statements.push(comprehension);

						// Skip past the comprehension pattern
						i = patternEnd + 1;
						continue;
					}
				}
			}

			// Not a comprehension - process normally
			var stmt = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(el[i], context);
			if (stmt != null) {
				statements.push(stmt);
			}
			i++;
		}

		// If we replaced any comprehensions, return the rebuilt block
		if (statements.length != el.length) {
			return EBlock(statements);
		}

		return null; // No comprehensions found
	}

	static function isNativeMapCtorClass(classType:ClassType):Bool {
		return classType != null
			&& classType.pack != null
			&& classType.pack.join(".") == "haxe.ds"
			&& (classType.name == "Map" || classType.name == "StringMap" || classType.name == "IntMap" || classType.name == "EnumValueMap");
	}

	static function unwrapRepresentationExpr(expr:Null<TypedExpr>):Null<TypedExpr> {
		if (expr == null)
			return null;
		return switch (expr.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null):
				unwrapRepresentationExpr(inner);
			default:
				expr;
		};
	}

	static function detectInlineAbstractValueBlock(el:Array<TypedExpr>, context:CompilationContext, ?targetMeta:ElixirMetadata):Null<ElixirASTDef> {
		if (el == null || el.length != 3 || context == null)
			return null;

		var tempVar:Null<TVar> = null;
		switch (unwrapRepresentationExpr(el[0]).expr) {
			case TVar(v, init) if (isThisLikeTemp(v.name) && isNilInitializer(init)):
				tempVar = v;
			default:
				return null;
		}

		var assignedValue:Null<TypedExpr> = null;
		switch (unwrapRepresentationExpr(el[1]).expr) {
			case TBinop(OpAssign, lhs, value):
				switch (unwrapRepresentationExpr(lhs).expr) {
					case TLocal(v) if (v.id == tempVar.id):
						assignedValue = value;
					default:
						return null;
				}
			default:
				return null;
		}

		if (typedExprsUseLocal([assignedValue], tempVar, true))
			return null;

		switch (unwrapRepresentationExpr(el[2]).expr) {
			case TLocal(v) if (v.id == tempVar.id):
			default:
				return null;
		}

		var valueAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(assignedValue, context);
		return valueAst != null ? reflaxe.elixir.ast.ElixirAST.unwrapASTDef(valueAst, targetMeta) : null;
	}

	static function isThisLikeTemp(name:String):Bool {
		if (name == null)
			return false;
		if (name == "this")
			return true;
		if (!StringTools.startsWith(name, "this"))
			return false;
		var suffix = name.substr("this".length);
		if (suffix.length == 0)
			return true;
		for (i in 0...suffix.length) {
			var code = suffix.charCodeAt(i);
			if (code < "0".code || code > "9".code)
				return false;
		}
		return true;
	}

	static function isNilInitializer(init:Null<TypedExpr>):Bool {
		if (init == null)
			return true;
		return switch (init.expr) {
			case TConst(TNull): true;
			case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner):
				isNilInitializer(inner);
			default:
				false;
		}
	}

	static function copyNullVarIds(nullVarIds:Map<Int, Bool>):Map<Int, Bool> {
		var copied = new Map<Int, Bool>();
		for (id in nullVarIds.keys()) {
			copied.set(id, true);
		}
		return copied;
	}

	static function isKnownNullExpr(expr:TypedExpr, nullVarIds:Map<Int, Bool>):Bool {
		if (expr == null)
			return false;
		return switch (expr.expr) {
			case TConst(TNull):
				true;
			case TLocal(v):
				nullVarIds.exists(v.id);
			case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner):
				isKnownNullExpr(inner, nullVarIds);
			default:
				false;
		}
	}

	static function nullCheckInfo(expr:TypedExpr, nullVarIds:Map<Int, Bool>):Null<{varId:Int, nullBranchIsThen:Bool}> {
		if (expr == null)
			return null;
		return switch (expr.expr) {
			case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner):
				nullCheckInfo(inner, nullVarIds);
			case TBinop(op, left, right) if (op == OpEq || op == OpNotEq):
				var nullBranchIsThen = op == OpEq;
				switch [left.expr, right.expr] {
					case [TLocal(v), _] if (nullVarIds.exists(v.id) && isKnownNullExpr(right, nullVarIds)):
						{varId: v.id, nullBranchIsThen: nullBranchIsThen};
					case [_, TLocal(v)] if (nullVarIds.exists(v.id) && isKnownNullExpr(left, nullVarIds)):
						{varId: v.id, nullBranchIsThen: nullBranchIsThen};
					default:
						null;
				}
			default:
				null;
		}
	}

	static function isNullBackedNativeMapCtor(expr:TypedExpr, nullVarIds:Map<Int, Bool>):Bool {
		if (expr == null)
			return false;
		return switch (expr.expr) {
			case TNew(c, _, _):
				isNativeMapCtorClass(c.get());
			case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner):
				isNullBackedNativeMapCtor(inner, nullVarIds);
			case TIf(condition, thenExpr, elseExpr): var info = nullCheckInfo(condition,
					nullVarIds); info != null && (info.nullBranchIsThen ? isNullBackedNativeMapCtor(thenExpr,
					nullVarIds) : (elseExpr != null && isNullBackedNativeMapCtor(elseExpr, nullVarIds)));
			case TBlock(statements):
				var localNullVarIds = copyNullVarIds(nullVarIds);
				var sawNullBackedCtor = false;
				for (statement in statements) {
					switch (statement.expr) {
						case TVar(v, init):
							if (init == null || isKnownNullExpr(init, localNullVarIds)) {
								localNullVarIds.set(v.id, true);
							} else {
								localNullVarIds.remove(v.id);
							}
						case TBinop(OpAssign, {expr: TLocal(v)}, value):
							if (isKnownNullExpr(value, localNullVarIds)) {
								localNullVarIds.set(v.id, true);
							} else {
								localNullVarIds.remove(v.id);
							}
						default:
							if (isNullBackedNativeMapCtor(statement, localNullVarIds)) {
								sawNullBackedCtor = true;
							}
					}
				}
				sawNullBackedCtor;
			default:
				false;
		}
	}

	public static function isNativeMapConstructorExpression(expr:TypedExpr):Bool {
		return isNullBackedNativeMapCtor(expr, new Map<Int, Bool>());
	}

	/**
	 * Detect and compile Haxe's desugared Map-literal builder blocks into a literal `%{}`.
	 *
	 * Pattern (TypedExpr, simplified):
	 *   TVar(mapVar, TNew(Map, ...))
	 *   [zero or more TVar value temps]
	 *   TCall(TField(TLocal(mapVar), "set"), [keyExpr, valueExpr])
	 *   ...
	 *   TLocal(mapVar)
	 */
	static function detectMapLiteralBuilder(el:Array<TypedExpr>, context:CompilationContext):Null<ElixirASTDef> {
		if (el == null || el.length < 3)
			return null;

		// First statement must declare the map var.
		var mapVar:Null<TVar> = null;
		var mapInit:Null<TypedExpr> = null;
		switch (el[0].expr) {
			case TVar(v, init) if (init != null):
				mapVar = v;
				mapInit = init;
			default:
				return null;
		}

		// Must be a native-map constructor (`new Map()` / `new StringMap()` etc).
		// Haxe may inline Map's abstract constructor as a null-backed conversion block.
		if (!isNativeMapConstructorExpression(mapInit))
			return null;

		// Last statement must be returning the same var.
		var returnsMapVar = switch (el[el.length - 1].expr) {
			case TLocal(v) if (v.id == mapVar.id): true;
			default: false;
		}
		if (!returnsMapVar)
			return null;

		// Track simple value temps declared in the block and used as the value of a set call.
		var tempInits = new Map<Int, TypedExpr>(); // TVar.id -> init expr

		// Collect map.set calls.
		var pairs:Array<{key:TypedExpr, value:TypedExpr}> = [];
		for (i in 1...el.length - 1) {
			var stmt = el[i];
			switch (stmt.expr) {
				case TVar(v, init) if (init != null):
					// Keep temp initializers around for inline substitution when used once.
					tempInits.set(v.id, init);

				case TCall(target, args) if (args != null && args.length == 2):
					// Must be `mapVar.set(key, value)`.
					var isSetOnMapVar = false;
					switch (target.expr) {
						case TField(obj, FInstance(_, _, cf)):
							if (cf.get().name == "set") {
								switch (obj.expr) {
									case TLocal(v) if (v.id == mapVar.id): isSetOnMapVar = true;
									default:
								}
							}
						case TField(obj, FAnon(cf)):
							if (cf.get().name == "set") {
								switch (obj.expr) {
									case TLocal(v) if (v.id == mapVar.id): isSetOnMapVar = true;
									default:
								}
							}
						case TField(obj, FDynamic(name)):
							if (name == "set") {
								switch (obj.expr) {
									case TLocal(v) if (v.id == mapVar.id): isSetOnMapVar = true;
									default:
								}
							}
						default:
					}
					if (!isSetOnMapVar)
						return null;

					var keyExpr = args[0];
					var valueExpr = args[1];

					// Inline a simple `tmp` value when the set call uses it directly.
					switch (valueExpr.expr) {
						case TLocal(v) if (tempInits.exists(v.id)):
							valueExpr = tempInits.get(v.id);
						default:
					}

					pairs.push({key: keyExpr, value: valueExpr});

				default:
					// Unknown statement in the middle - not a pure map builder.
					return null;
			}
		}

		if (pairs.length == 0)
			return null;

		var buildExpression = context.getExpressionBuilder();
		var mapPairs:Array<reflaxe.elixir.ast.ElixirAST.EMapPair> = [];
		for (p in pairs) {
			var keyAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(p.key, context);
			var valueAst = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(p.value, context);
			if (keyAst == null || valueAst == null)
				return null;
			mapPairs.push({key: keyAst, value: valueAst});
		}

		return EMap(mapPairs);
	}

	/**
	 * Check for inline expansion patterns
	 */
	static function checkForInlineExpansion(el:Array<TypedExpr>, context:CompilationContext):Null<ElixirASTDef> {
		if (ElixirASTPatterns.isInlineExpansionBlock(el)) {
			return ElixirASTPatterns.transformInlineExpansion(el, // CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				function(e) return reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(e,
					context), function(name) return VariableAnalyzer.toElixirVarName(name));
		}
		return null;
	}

	/**
	 * Track infrastructure variables
	 */
	static function trackInfrastructureVars(el:Array<TypedExpr>, context:CompilationContext):Array<{name:String, had:Bool, value:Null<ElixirAST>}> {
		if (el == null)
			return [];

		// Track infrastructure variables for later use, but keep mappings scoped to this block.
		// Haxe often reuses infra names like `_g1` across nested blocks; using a single global
		// map without restoration can leak incorrect bounds into later codegen.
		var snapshots:Array<{name:String, had:Bool, value:Null<ElixirAST>}> = [];
		var captured = new Map<String, Bool>();

		for (expr in el) {
			switch (expr.expr) {
				// Haxe temps only: a program local such as `var g = [];` is not a loop bound.
				case TVar(v, init) if (init != null && reflaxe.elixir.ast.naming.HaxeTempLocals.isTemp(v)):
					if (!captured.exists(v.name)) {
						var had = context.infrastructureVarInitValues.exists(v.name);
						var value = had ? context.infrastructureVarInitValues.get(v.name) : null;
						snapshots.push({name: v.name, had: had, value: value});
						captured.set(v.name, true);
					}

					// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
					// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
					var initAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(init, context);
					context.infrastructureVarInitValues.set(v.name, initAST);

					#if debug_infrastructure_vars
					#end
				default:
					// Not an infrastructure variable declaration
			}
		}

		return snapshots;
	}

	static function shouldTrackLocalInitValueById(varName:String):Bool {
		if (varName == null)
			return false;

		// Always track classic infra vars (_g/_g1/...) because loop lowering needs their seeds.
		if (isInfrastructureVar(varName))
			return true;

		// Haxe 5 preview can emit temps with backticks preserved in the typed AST.
		// If stripping backticks yields an empty identifier, name-keyed tracking is useless and
		// we must rely on TVar.id-keyed init tracking to recover loop bounds safely.
		if (varName.indexOf("`") != -1) {
			var stripped = varName.split("`").join("");
			return StringTools.trim(stripped).length == 0;
		}

		return false;
	}

	static function isPersistentIteratorSeed(init:TypedExpr):Bool {
		if (init == null)
			return false;
		return switch (haxe.macro.TypeTools.follow(init.t)) {
			case TInst(classRef, _):
				var classType = classRef.get();
				if (classType == null)
					return false;
				var classPack = classType.pack != null ? classType.pack.join(".") : "";
				ReceiverReturnConventions.forMethod(classPack, classType.name, "next") == UpdatedReceiverAndValue;
			default:
				false;
		};
	}

	static function trackLocalInitValuesById(el:Array<TypedExpr>, context:CompilationContext):Array<{id:Int, had:Bool, value:Null<ElixirAST>}> {
		if (el == null)
			return [];
		if (context.localVarInitValuesById == null)
			context.localVarInitValuesById = new Map();

		var snapshots:Array<{id:Int, had:Bool, value:Null<ElixirAST>}> = [];
		var captured = new Map<Int, Bool>();

		for (expr in el) {
			switch (expr.expr) {
				case TVar(v, init) if (init != null && (shouldTrackLocalInitValueById(v.name) || isPersistentIteratorSeed(init))):
					#if debug_haxe5_loop_seeds
					if (v.name != null && v.name.indexOf("`") != -1) {
						trace('[haxe5-loop-seeds] trackLocalInitValuesById: name="${v.name}" id=${v.id} init='
							+ reflaxe.elixir.util.EnumReflection.enumConstructor(init.expr));
					}
					#end
					if (!captured.exists(v.id)) {
						var had = context.localVarInitValuesById.exists(v.id);
						var value = had ? context.localVarInitValuesById.get(v.id) : null;
						snapshots.push({id: v.id, had: had, value: value});
						captured.set(v.id, true);
					}

					var initAST = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(init, context);
					context.localVarInitValuesById.set(v.id, initAST);
				default:
			}
		}

		return snapshots;
	}

	static function restoreLocalInitValuesById(snapshots:Array<{id:Int, had:Bool, value:Null<ElixirAST>}>, context:CompilationContext):Void {
		if (snapshots == null || context == null || context.localVarInitValuesById == null)
			return;
		for (snapshot in snapshots) {
			if (snapshot.had) {
				context.localVarInitValuesById.set(snapshot.id, snapshot.value);
			} else {
				context.localVarInitValuesById.remove(snapshot.id);
			}
		}
	}

	static function restoreInfrastructureVars(snapshots:Array<{name:String, had:Bool, value:Null<ElixirAST>}>, context:CompilationContext):Void {
		if (snapshots == null)
			return;
		for (snapshot in snapshots) {
			if (snapshot.had) {
				context.infrastructureVarInitValues.set(snapshot.name, snapshot.value);
			} else {
				context.infrastructureVarInitValues.remove(snapshot.name);
			}
		}
	}

	/**
	 * Execute a compilation callback with block-scoped init tracking enabled.
	 *
	 * WHY
	 * - Some block compilation paths (e.g., special-case hoists in ElixirASTBuilder) build
	 *   statements manually and bypass BlockBuilder.buildRegularBlock.
	 * - Loop lowering relies on initializer tracking (`infrastructureVarInitValues` and
	 *   `localVarInitValuesById`) to recover desugared `for` loop bounds safely.
	 *
	 * WHAT
	 * - Temporarily populates init maps for the duration of `fn`, then restores prior values.
	 *
	 * HOW
	 * - Mirrors buildRegularBlock's tracking + restoration behavior without forcing callers
	 *   to route through BlockBuilder's full block compilation logic.
	 */
	public static function withScopedInitTracking<T>(el:Array<TypedExpr>, context:CompilationContext, fn:() -> T):T {
		if (context == null || fn == null)
			return fn();

		var infraSnapshots = trackInfrastructureVars(el, context);
		var localInitSnapshots = trackLocalInitValuesById(el, context);
		try {
			var result = fn();
			restoreInfrastructureVars(infraSnapshots, context);
			restoreLocalInitValuesById(localInitSnapshots, context);
			return result;
		} catch (e:Any) {
			restoreInfrastructureVars(infraSnapshots, context);
			restoreLocalInitValuesById(localInitSnapshots, context);
			throw e;
		}
	}

	/**
	 * Build regular block without special patterns
	 */
	static function buildRegularBlock(el:Array<TypedExpr>, context:CompilationContext, ?targetMeta:ElixirMetadata):ElixirASTDef {
		if (context.compiler == null) {
			return ENil;
		}

		var result:ElixirASTDef = ENil;
		var didSetResult = false;
		// Check for inline expansion patterns
		var inlineResult = checkForInlineExpansion(el, context);
		if (inlineResult != null) {
			result = inlineResult;
			didSetResult = true;
		} else {
			var expressions:Array<ElixirAST> = [];

			var index = 0;
			while (index < el.length) {
				var expr = el[index];
				if (index + 1 < el.length) {
					switch (unwrapTypedExpr(expr).expr) {
						case TVar(counter, initializer)
							if (initializer != null
								&& LoopBuilder.consumesArrayCounterSeed(counter, initializer, el[index + 1])
								&& !typedExprsUseLocal(el.slice(index + 2), counter, true)):
							index++;
							continue;
						default:
					}
				}
				if (index + 1 < el.length && isPersistentIteratorAliasForNextLoop(expr, el[index + 1])) {
					index++;
					continue;
				}
				var desugaredArrayAssign = AssignmentBuilder.tryBuildDesugaredArrayAssign(el, index, context);
				if (desugaredArrayAssign != null) {
					expressions.push(makeASTWithMeta(desugaredArrayAssign.def, {}, el[index + desugaredArrayAssign.consumed - 1].pos));
					index += desugaredArrayAssign.consumed;
					continue;
				}
				// CRITICAL FIX: Call ElixirASTBuilder.buildFromTypedExpr directly to preserve context
				// Using compiler.compileExpressionImpl creates a NEW context, losing ClauseContext registrations
				var compiled = reflaxe.elixir.ast.ElixirASTBuilder.buildFromTypedExpr(expr, context);
				if (compiled != null && compiled.def != null) {
					expressions.push(compiled);
				}
				index++;
			}

			// Check for combining TVar and TBinop patterns
			if (expressions.length >= 2) {
				var shouldAttemptCombining = expressions.length == 2 || switch ([expressions[0].def, expressions[1].def]) {
					case [EMatch(PVar(_), _), EIf(_, _, _)]: true;
					default: false;
				};
				if (shouldAttemptCombining) {
					var combined = attemptStatementCombining(expressions);
					if (combined != null) {
						result = combined;
						didSetResult = true;
					}
				}
			}

			if (!didSetResult) {
				// Handle empty blocks
				if (expressions.length == 0) {
					result = ENil;
				} else if (expressions.length == 1) {
					// An eliminated enum binding may leave only an explicit return.
					// Its marker belongs to the child, not the outer typed block;
					// extracting .def would turn a function exit into an ordinary value.
					var only = expressions[0];
					result = only.metadata != null
						&& only.metadata.fromReturn == true ? EBlock(expressions) : reflaxe.elixir.ast.ElixirAST.unwrapASTDef(only, targetMeta);
				} else {
					result = EBlock(expressions);
				}
			}
		}

		return result;
	}

	static function isPersistentIteratorAliasForNextLoop(expr:TypedExpr, nextExpr:TypedExpr):Bool {
		function unwrap(value:TypedExpr):TypedExpr {
			return switch (value.expr) {
				case TParenthesis(inner) | TMeta(_, inner): unwrap(inner);
				default: value;
			}
		}

		var aliasVar:Null<TVar> = null;
		switch (unwrap(expr).expr) {
			case TVar(v, init) if (init != null && isPersistentIteratorSeed(init)):
				aliasVar = v;
			default:
		}
		if (aliasVar == null)
			return false;

		var whileParts = switch (unwrap(nextExpr).expr) {
			case TWhile(condition, body, _): {condition: condition, body: body};
			default: return false;
		};

		var conditionUsesAlias = switch (unwrap(whileParts.condition).expr) {
			case TCall({expr: TField({expr: TLocal(receiver)}, FInstance(_, _, methodRef))}, [])
				if (receiver.id == aliasVar.id && methodRef.get().name == "hasNext"):
				true;
			default:
				false;
		};
		if (!conditionUsesAlias)
			return false;

		var statements = switch (unwrap(whileParts.body).expr) {
			case TBlock(items): items;
			default: return false;
		}
		if (statements.length == 0)
			return false;

		return switch (unwrap(statements[0]).expr) {
			case TVar(_, init) if (init != null):
				switch (unwrap(init).expr) {
					case TCall({expr: TField({expr: TLocal(receiver)}, FInstance(classRef, _, methodRef))}, [])
						if (receiver.id == aliasVar.id && methodRef.get().name == "next"):
						var classType = classRef.get();
						var classPack = classType.pack != null ? classType.pack.join(".") : "";
						ReceiverReturnConventions.forMethod(classPack, classType.name, "next") == UpdatedReceiverAndValue;
					default:
						false;
				}
			default:
				false;
		};
	}

	public static function collapseInlineAbstractValueAST(ast:Null<ElixirAST>):Null<ElixirAST> {
		if (ast == null || ast.def == null)
			return ast;
		return switch (ast.def) {
			case EBlock(expressions):
				var value = detectInlineAbstractValueAST(expressions);
				value != null ? value : ast;
			default:
				ast;
		}
	}

	static function detectInlineAbstractValueAST(expressions:Array<ElixirAST>):Null<ElixirAST> {
		if (expressions == null || expressions.length != 3)
			return null;

		var tempName = matchNilTempAssignment(expressions[0]);
		if (tempName == null)
			return null;

		var value = matchTempAssignment(expressions[1], tempName);
		if (value == null)
			return null;

		if (!isVar(expressions[2], tempName))
			return null;

		return value;
	}

	static function matchNilTempAssignment(ast:ElixirAST):Null<String> {
		if (ast == null || ast.def == null)
			return null;
		var matched = switch (ast.def) {
			case EMatch(PVar(name), {def: ENil}) if (isThisLikeTemp(name)):
				name;
			case EBinary(Match, {def: EVar(name)}, {def: ENil}) if (isThisLikeTemp(name)):
				name;
			default:
				null;
		}
		return matched;
	}

	static function matchTempAssignment(ast:ElixirAST, tempName:String):Null<ElixirAST> {
		if (ast == null || ast.def == null)
			return null;
		return switch (ast.def) {
			case EMatch(PVar(name), value) if (name == tempName):
				value;
			case EBinary(Match, {def: EVar(name)}, value) if (name == tempName):
				value;
			default:
				null;
		}
	}

	static function isVar(ast:ElixirAST, name:String):Bool {
		if (ast == null)
			return false;
		return switch (ast.def) {
			case EVar(varName): varName == name;
			default: false;
		}
	}

	/**
	 * Attempt to combine related statements
	 * 
	 * WHY: Some patterns generate separate statements that should be combined
	 * WHAT: Combines TVar + TBinop and similar patterns
	 * HOW: Pattern matches on statement sequences
	 */
	static function attemptStatementCombining(expressions:Array<ElixirAST>):Null<ElixirASTDef> {
		if (expressions.length < 2)
			return null;

		// Check for null coalescing pattern in AST form
		switch ([expressions[0].def, expressions[1].def]) {
			case [EMatch(PVar(varName), init), EIf(cond, thenBranch, elseBranch)]:
				// Check if this is the null coalescing pattern
				switch (cond.def) {
					case EBinary(EBinaryOp.NotEqual, matchExpr, nilExpr):
						switch ([matchExpr.def, nilExpr.def]) {
							case [EMatch(PVar(v), _), ENil] if (v == varName):
								// This is null coalescing, combine into inline if
								var ifExpr = makeAST(EIf(cond, thenBranch, elseBranch));
								if (ifExpr.metadata == null)
									ifExpr.metadata = {};
								ifExpr.metadata.keepInlineInAssignment = true;
								return ifExpr.def;
							default:
						}
					default:
				}
			default:
		}

		// Check for infrastructure variable + switch pattern
		// CRITICAL: This preserves `var _g = expr; switch(_g)` patterns from Haxe desugaring
		if (expressions.length == 2) {
			#if debug_ast_builder
			#end

			switch (expressions[0].def) {
				case EMatch(PVar(varName), init):
					#if debug_ast_builder
					#end

					// Check if varName is infrastructure variable (_g, _g1, g, g1, etc.)
					if (isInfrastructureVar(varName)) {
						#if debug_ast_builder
						#end
						// Keep both statements - infrastructure var is needed for switch
						return EBlock(expressions);
					}
				default:
					#if debug_ast_builder
					#end
			}
		}

		return null;
	}

	/**
	 * Detects repeated segments of the form:
	 *   v = [];
	 *   v = v ++ [x]; v = v ++ [y]; ...
	 *   v = [];
	 *   v = v ++ [a]; ...
	 * and constructs a list of lists: [[x,y,...],[a,...], ...]
	 * This repairs shapes where a mutable temp leaks into the final array literal
	 * (e.g., [v, v, v]) by materializing each segment's value.
	 */
	static function detectMultiSegmentListOfLists(el:Array<TypedExpr>):Null<{prefix:Array<TypedExpr>, segments:Array<Array<TypedExpr>>}> {
		if (el.length < 3)
			return null;

		// Track the candidate temp variable and collect segments
		var temp:String = null;
		var segments:Array<Array<TypedExpr>> = [];
		var current:Array<TypedExpr> = null;
		var prefix:Array<TypedExpr> = [];
		var inPattern = false;

		inline function pushSegment() {
			if (current != null && current.length > 0)
				segments.push(current);
			current = [];
		}

		// Scan statements for resets and concatenations
		for (stmt in el) {
			var s = switch (stmt.expr) {
				case TMeta({name: ":mergeBlock" | ":implicitReturn"}, e) | TParenthesis(e): e;
				default: stmt;
			};
			switch (s.expr) {
				case TVar(v, init) if (init != null && switch (init.expr) {
						case TArrayDecl([]): true;
						default: false;
					}):
					if (temp == null)
						temp = v.name;
					if (v.name == temp) {
						pushSegment();
						inPattern = true;
					}
				case TBinop(OpAssign, {expr: TLocal(v)}, {expr: TArrayDecl([])}):
					if (temp == null)
						temp = v.name;
					if (v.name == temp) {
						pushSegment();
						inPattern = true;
					}
				case TBinop(OpAssignOp(OpAdd), {expr: TLocal(v)}, {expr: TArrayDecl([value])}) if (temp != null && v.name == temp):
					if (current == null)
						current = [];
					current.push(value);
				case TBinop(OpAssign, {expr: TLocal(v)}, {expr: TBinop(OpAdd, _, {expr: TArrayDecl([value])})}) if (temp != null && v.name == temp):
					if (current == null)
						current = [];
					current.push(value);
				case TBinop(OpAssignOp(OpAdd), {expr: TLocal(v)}, {expr: TBlock(blockStmts)}) if (temp != null && v.name == temp):
					// Nested block appends a whole list; capture as a block value
					if (current == null)
						current = [];
					current.push({t: s.t, pos: s.pos, expr: TBlock(blockStmts)});
				case TBinop(OpAssign, {expr: TLocal(v)}, {expr: TBinop(OpAdd, _, {expr: TBlock(blockStmts)})}) if (temp != null && v.name == temp):
					if (current == null)
						current = [];
					current.push({t: s.t, pos: s.pos, expr: TBlock(blockStmts)});
				default:
					if (!inPattern)
						prefix.push(stmt);
			}
		}
		pushSegment();

		if (temp == null || segments.length == 0)
			return null;
		return {prefix: prefix, segments: segments};
	}
}
#end
