package reflaxe.elixir.ast.transformers;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;
import reflaxe.elixir.ast.ElixirASTTransformer;
import reflaxe.elixir.ast.ElixirASTHelpers;

/**
 * InlineExpansionTransforms: Fixes for Haxe's inline expansion patterns
 * 
 * WHY THIS CLASS EXISTS:
 * Haxe's inline expansion mechanism creates semantic mismatches with Elixir's expression model.
 * When Haxe inlines functions (especially standard library functions marked `extern inline`),
 * it transforms the code to ensure correct evaluation order. This creates patterns that are
 * valid in Haxe but generate invalid Elixir code.
 * 
 * WHAT THIS CLASS DOES:
 * Provides transformation passes that detect and fix inline expansion patterns:
 * - Split method calls: When assignments are separated from their values
 * - Evaluation order issues: When Haxe's safety transformations create invalid Elixir
 * - Block implicit returns: When Haxe relies on block return values that Elixir doesn't support
 * 
 * HOW IT WORKS:
 * Each transformation pass:
 * 1. Detects specific inline expansion patterns in the AST
 * 2. Analyzes the semantic intent of the original code
 * 3. Transforms to idiomatic Elixir that preserves semantics
 * 
 * SOLUTION IMPLEMENTED (September 2025):
 * - Fixed indentation in lambda bodies (EFn case in ElixirASTPrinter)
 * - Improved pattern detection to check all variables in assignment chains
 * - Fixed variable replacement logic to correctly embed assignment chains in method calls
 * - Successfully combines patterns like: index = i = i + 1; s.cca(index) → index = s.cca(i = i + 1)
 * 
 * REMAINING ISSUE:
 * - Assignments embedded in binary operations (e.g., expr1 ||| index = call() &&& expr2)
 *   generate invalid Elixir because assignments cannot appear inside arithmetic expressions.
 *   Solution requires extracting assignments before the expression that uses them.
 * 
 * ARCHITECTURE BENEFITS:
 * - Single Responsibility: Only handles inline expansion issues
 * - Testability: Each pattern can be tested in isolation
 * - Maintainability: New patterns can be added without affecting others
 * - Debuggability: XRay traces show exactly what's being transformed
 * 
 * @see https://github.com/HaxeFoundation/haxe/wiki/Inline-Functions
 * @see docs/03-compiler-development/INLINE_EXPANSION_PATTERNS.md
 */
class InlineExpansionTransforms {
	/**
	 * Inline Method Call Combiner Pass
	 * 
	 * THE PROBLEM:
	 * When Haxe inlines a method like `s.charCodeAt(index = i = i + 1)`, it must ensure
	 * the assignments happen before the method call. Haxe generates:
	 * 
	 *   TBlock([
	 *     TBinop(OpAssign, c, TBinop(OpAssign, index, TBinop(OpAssign, i, TBinop(OpAdd, i, 1)))),
	 *     TCall(TField(s, "cca"), [TLocal(index)])
	 *   ])
	 * 
	 * This becomes Elixir AST:
	 *   EBlock([
	 *     EMatch(PVar("c"), EBinary(Match, EVar("index"), EBinary(Match, EVar("i"), EBinary(Add, EVar("i"), EInteger(1))))),
	 *     ECall(EField(EVar("s"), "cca"), [EVar("index")])
	 *   ])
	 * 
	 * Which generates invalid Elixir:
	 *   c = index = i = i + 1
	 *   s.cca(index)           # Standalone expression - syntax error!
	 * 
	 * THE SOLUTION:
	 * Combine the split expressions into valid Elixir:
	 *   c = s.cca(index = i = i + 1)
	 * 
	 * This preserves:
	 * - Evaluation order (assignments happen first)
	 * - Side effects (i is incremented)
	 * - Return value (c gets the method result)
	 * 
	 * PATTERN DETECTION:
	 * We look for EBlock with exactly 2 expressions where:
	 * 1. First is an assignment chain ending with a variable
	 * 2. Second is a method call using that variable
	 * 3. The call is the intended value for the first assignment
	 * 
	 * REAL-WORLD EXAMPLES:
	 * - String.charCodeAt with index increment
	 * - Array access with position update
	 * - Iterator next() with counter advance
	 * 
	 * @param ast The AST to transform
	 * @return Transformed AST with combined inline expansions
	 */
	public static function inlineMethodCallCombinerPass(ast:ElixirAST):ElixirAST {
		#if debug_inline_combiner
		#end

		return ElixirASTTransformer.transformNode(ast, function(node:ElixirAST):ElixirAST {
			#if debug_inline_combiner_verbose
			// Log every node type we visit
			switch (node.def) {
				case EBlock(exprs):
				case EIf(_, _, _):
				case ELambda(_, body):
				default:
			}
			#end

			switch (node.def) {
				case EBlock([first, second]):
					#if debug_inline_combiner
					#end

					// Check if this matches the inline expansion split pattern
					if (isInlineExpansionSplit(first, second)) {
						#if debug_inline_combiner
						#end
						return combineInlineExpansion(first, second);
					}

				// Also check blocks with more than 2 expressions where
				// consecutive expressions might need combining
				case EBlock(exprs) if (exprs.length > 2):
					#if debug_inline_combiner
					#end

					var modified = false;
					var newExprs = [];
					var i = 0;
					while (i < exprs.length) {
						if (i < exprs.length - 1) {
							var first = exprs[i];
							var second = exprs[i + 1];

							#if debug_inline_combiner
							#end

							if (isInlineExpansionSplit(first, second)) {
								#if debug_inline_combiner
								#end
								var combined = combineInlineExpansion(first, second);
								newExprs.push(combined);
								modified = true;
								i += 2; // Skip both expressions since we combined them
							} else {
								newExprs.push(first);
								i++;
							}
						} else {
							newExprs.push(exprs[i]);
							i++;
						}
					}

					if (modified) {
						#if debug_inline_combiner
						#end
						return ElixirASTHelpers.make(EBlock(newExprs));
					}

				default:
					// Not a block or single expression block, continue traversal
			}
			return node;
		});
	}

	/**
	 * extractLiteralValueInlineAssignmentsPass
	 *
	 * WHAT
	 * - Hoists inline assignments embedded in literal value positions (map/keyword/struct values and
	 *   struct update base) into a preceding block, preserving evaluation order and Elixir syntax rules.
	 *
	 * WHY
	 * - Elixir does not allow assignment statements inside literal constructors. Haxe inline expansion
	 *   commonly emits EBlock([... assignments ... , value]) in these positions (ex: Presence meta maps).
	 *   We must extract assignments before constructing the literal.
	 *
	 * HOW
	 * - For EMap/EKeywordList/EStructUpdate nodes, inspect each value (and base for struct update).
	 *   If the value is an EBlock with one or more assignment statements followed by a final expression,
	 *   hoist the assignments into a prefix list and replace the value with the final expression.
	 *   If any hoists occur for the node, wrap the node itself as EBlock(prefix ++ [cleanedNode]).
	 *   This keeps scope and evaluation order correct at the expression site.
	 */
	public static function extractLiteralValueInlineAssignmentsPass(ast:ElixirAST):ElixirAST {
		function splitBlockAssignments(e:ElixirAST):{prefix:Array<ElixirAST>, value:ElixirAST} {
			return switch (e.def) {
				case EBlock(stmts) if (stmts != null && stmts.length > 0):
					var prefix:Array<ElixirAST> = [];
					// Hoist all leading statements except the final expression
					for (i in 0...stmts.length - 1)
						prefix.push(stmts[i]);
					var v = stmts[stmts.length - 1];
					{prefix: prefix, value: v};
				default:
					{prefix: [], value: e};
			}
		}

		return ElixirASTTransformer.transformNode(ast, function(n:ElixirAST):ElixirAST {
			switch (n.def) {
				case EMap(pairs):
					var hoisted:Array<ElixirAST> = [];
					var newPairs = [];
					for (p in pairs) {
						var s = splitBlockAssignments(p.value);
						if (s.prefix.length > 0)
							for (x in s.prefix)
								hoisted.push(x);
						newPairs.push({key: p.key, value: s.value});
					}
					if (hoisted.length > 0) {
						return ElixirASTHelpers.make(EBlock(hoisted.concat([ElixirASTHelpers.make(EMap(newPairs))])));
					} else {
						return n;
					}
				case EKeywordList(pairs):
					var hoisted2:Array<ElixirAST> = [];
					var newPairs2 = [];
					for (p in pairs) {
						var s2 = splitBlockAssignments(p.value);
						if (s2.prefix.length > 0)
							for (x in s2.prefix)
								hoisted2.push(x);
						newPairs2.push({key: p.key, value: s2.value});
					}
					if (hoisted2.length > 0) {
						return ElixirASTHelpers.make(EBlock(hoisted2.concat([ElixirASTHelpers.make(EKeywordList(newPairs2))])));
					} else {
						return n;
					}
				case EStructUpdate(base, fields):
					var hoisted3:Array<ElixirAST> = [];
					var sb = splitBlockAssignments(base);
					if (sb.prefix.length > 0)
						for (x in sb.prefix)
							hoisted3.push(x);
					var newFields = [];
					for (f in fields) {
						var sf = splitBlockAssignments(f.value);
						if (sf.prefix.length > 0)
							for (x in sf.prefix)
								hoisted3.push(x);
						newFields.push({key: f.key, value: sf.value});
					}
					if (hoisted3.length > 0) {
						return ElixirASTHelpers.make(EBlock(hoisted3.concat([ElixirASTHelpers.make(EStructUpdate(sb.value, newFields))])));
					} else {
						return n;
					}
				default:
					return n;
			}
		});
	}

	/**
	 * Checks if two expressions match the inline expansion split pattern
	 * 
	 * PATTERN REQUIREMENTS:
	 * 1. First expression must be an assignment chain (can be nested) with MULTIPLE assignments
	 *    OR an assignment with arithmetic operations
	 * 2. Second expression must be a method call or field access
	 * 3. The call/access must use ANY variable from the assignment chain
	 * 4. The assignment MUST be part of a chain or arithmetic pattern, not a simple assignment
	 * 
	 * EXAMPLES THAT MATCH:
	 *   first:  c = index = i = i + 1
	 *   second: s.cca(index)
	 *   → Matches because 'index' is used and there's a chain with arithmetic
	 * 
	 *   first:  result = pos = pos + 1
	 *   second: array[pos]
	 *   → Matches because 'pos' is used and there's a chain with arithmetic
	 * 
	 * EXAMPLES THAT DON'T MATCH:
	 *   first:  editing_badge = if(condition, "value1", "value2")
	 *   second: push("..." <> editing_badge <> "...")
	 *   → Doesn't match because it's a simple assignment (not a chain)
	 * 
	 *   first:  c = 5
	 *   second: s.cca(c)
	 *   → Doesn't match because it's a simple assignment
	 * 
	 *   first:  c = d = 10
	 *   second: print("hello")
	 *   → Doesn't match because print doesn't use 'c' or 'd'
	 * 
	 * @param first The first expression (potential assignment chain)
	 * @param second The second expression (potential method call)
	 * @return True if this is a split inline expansion
	 */
	static function isInlineExpansionSplit(first:ElixirAST, second:ElixirAST):Bool {
		// Check if this is actually an assignment chain with multiple assignments
		// or involves arithmetic operations that need special handling
		if (!isComplexAssignmentChain(first)) {
			#if debug_inline_combiner
			#end
			return false;
		}
		// Extract ALL variables from the assignment chain
		var assignedVars = extractAllAssignedVars(first);

		#if debug_inline_combiner
		if (assignedVars.length > 0) {}
		#end

		if (assignedVars.length == 0)
			return false;

		// Check if second is a method call that uses ANY of these variables
		return switch (second.def) {
			case ECall(target, methodName, args):
				// Note: target can be null for local function calls
				// Check if any of the assigned variables are used in the call
				var uses = false;
				for (varName in assignedVars) {
					if (usesVariable(args, varName)) {
						uses = true;
						#if debug_inline_combiner
						#end
						break;
					}
				}
				#if debug_inline_combiner
				if (!uses && methodName != null) {}
				#end
				uses;
			case EField(target, fieldName):
				// Handle field access that might be a method call (e.g., s.cca)
				#if debug_inline_combiner
				#end
				false;
			default:
				#if debug_inline_combiner
				#end
				false;
		};
	}

	/**
	 * Checks if an expression is a complex assignment chain that needs special handling
	 * 
	 * WHAT QUALIFIES AS COMPLEX:
	 * - Multiple chained assignments: a = b = c + 1
	 * - Assignments with arithmetic: i = i + 1
	 * - Nested assignment chains
	 * 
	 * WHAT DOESN'T QUALIFY:
	 * - Simple assignments: a = value
	 * - Ternary/if assignments: a = if(cond, val1, val2)
	 * - Function call assignments: a = func()
	 * 
	 * @param expr The expression to check
	 * @return True if this is a complex assignment chain needing inline expansion
	 */
	static function isComplexAssignmentChain(expr:ElixirAST):Bool {
		return switch (expr.def) {
			case EMatch(_, right):
				// Check if the right side is another assignment or arithmetic
				switch (right.def) {
					case EBinary(Match, _, _): true; // Chained assignment
					case EBinary(Add | Subtract | Multiply | Divide, _, _): true; // Arithmetic
					default: false;
				}
			case EBinary(Match, _, right):
				// Binary match - check if right is complex
				switch (right.def) {
					case EBinary(Match, _, _): true; // Chained assignment
					case EBinary(Add | Subtract | Multiply | Divide, _, _): true; // Arithmetic
					default: false;
				}
			default:
				false;
		};
	}

	/**
	 * Extracts ALL assigned variables from an assignment chain
	 * 
	 * ALGORITHM:
	 * Collects all variables that appear on the left side of assignments
	 * in the chain. For `c = index = i = i + 1`, returns ["c", "index", "i"]
	 * 
	 * @param expr The expression to analyze
	 * @return Array of all assigned variable names in the chain
	 */
	static function extractAllAssignedVars(expr:ElixirAST):Array<String> {
		var vars = [];

		function collectVars(e:ElixirAST):Void {
			switch (e.def) {
				case EMatch(PVar(name), right):
					// Pattern match assignment: name = right
					vars.push(name);
					collectVars(right);

				case EBinary(Match, left, right):
					// Binary match operation: left = right
					switch (left.def) {
						case EVar(name):
							vars.push(name);
						default:
					}
					collectVars(right);

				case EBinary(Add | Subtract | Multiply | Divide, left, _):
					// Arithmetic operations: check left side for variables
					switch (left.def) {
						case EVar(name):
							vars.push(name);
						default:
							collectVars(left);
					}

				default:
					// Not an assignment
			}
		}

		collectVars(expr);
		return vars;
	}

	/**
	 * Extracts the last assigned variable from an assignment chain
	 * 
	 * ALGORITHM:
	 * Recursively traverses the assignment chain from left to right,
	 * finding the deepest assigned variable. This handles:
	 * - Simple assignments: c = 5 → "c"
	 * - Chained assignments: c = d = 5 → "d"
	 * - Arithmetic in assignments: c = i = i + 1 → "i" (from i + 1)
	 * 
	 * SPECIAL CASES:
	 * - Increment operations: i = i + 1 → returns "i"
	 * - Complex expressions: a = b = func() → returns "b"
	 * - Non-assignments: 5 + 3 → returns null
	 * 
	 * @param expr The expression to analyze
	 * @return The name of the last assigned variable, or null
	 */
	static function extractLastAssignedVar(expr:ElixirAST):Null<String> {
		return switch (expr.def) {
			case EMatch(PVar(name), right):
				// Pattern match assignment: name = right
				// Check if right side contains more assignments
				var rightVar = extractLastAssignedVar(right);
				rightVar != null ? rightVar : name;

			case EBinary(Match, left, right):
				// Binary match operation: left = right
				// First check right side for nested assignments
				var rightVar = extractLastAssignedVar(right);
				if (rightVar != null)
					return rightVar;

				// If no assignment in right, check if left is a variable
				switch (left.def) {
					case EVar(name): name;
					default: null;
				}

			case EBinary(Add | Subtract | Multiply | Divide, left, _):
				// Arithmetic operations: often contain the variable being updated
				// e.g., i + 1 where we want to extract 'i'
				switch (left.def) {
					case EVar(name): name;
					default: extractLastAssignedVar(left);
				}

			default:
				null;
		};
	}

	/**
	 * Checks if any argument in the list uses the specified variable
	 * 
	 * @param args List of arguments to check
	 * @param varName Variable name to search for
	 * @return True if any argument contains the variable
	 */
	static function usesVariable(args:Array<ElixirAST>, varName:String):Bool {
		for (arg in args) {
			if (containsVariable(arg, varName))
				return true;
		}
		return false;
	}

	/**
	 * Recursively checks if an expression contains a specific variable
	 * 
	 * TRAVERSAL STRATEGY:
	 * - Direct variable references: EVar("name")
	 * - Binary operations: Check both sides
	 * - Function calls: Check target and arguments
	 * - Collections: Check all elements
	 * - Pattern matches: Check the value side
	 * 
	 * @param expr Expression to search
	 * @param varName Variable name to find
	 * @return True if the variable appears anywhere in the expression
	 */
	static function containsVariable(expr:ElixirAST, varName:String):Bool {
		return switch (expr.def) {
			case EVar(name):
				name == varName;

			case EBinary(_, left, right): containsVariable(left, varName) || containsVariable(right, varName);

			case EMatch(_, value):
				containsVariable(value, varName);

			case ECall(target, _, args): (target != null && containsVariable(target, varName)) || usesVariable(args, varName);

			case EList(elements) | ETuple(elements):
				usesVariable(elements, varName);

			case EField(target, _):
				containsVariable(target, varName);

			case EMap(pairs):
				for (pair in pairs) {
					if (containsVariable(pair.key, varName) || containsVariable(pair.value, varName)) {
						return true;
					}
				}
				false;

			default:
				false;
		};
	}

	/**
	 * Combines the split inline expansion into a single valid expression
	 * 
	 * TRANSFORMATION STRATEGY:
	 * Given:
	 *   first:  c = index = i = i + 1
	 *   second: s.cca(index)
	 * 
	 * Steps:
	 * 1. Extract 'c' (the ultimate target of the assignment)
	 * 2. Extract 'index = i = i + 1' (the rest of the chain)
	 * 3. Replace 'index' in s.cca(index) with 'index = i = i + 1'
	 * 4. Create final: c = s.cca(index = i = i + 1)
	 * 
	 * This ensures:
	 * - 'i' is incremented before the method call
	 * - 'index' gets the new value of 'i'
	 * - The method uses the updated 'index'
	 * - 'c' receives the method's return value
	 * 
	 * @param first The assignment chain expression
	 * @param second The method call expression
	 * @return Combined expression that's valid in Elixir
	 */
	static function combineInlineExpansion(first:ElixirAST, second:ElixirAST):ElixirAST {
		// Extract the first variable from the assignment chain
		var firstVar = extractFirstVar(first);

		#if debug_inline_combiner
		#end

		if (firstVar == null) {
			// Safety fallback - shouldn't happen if isInlineExpansionSplit returned true
			return ElixirASTHelpers.make(EBlock([first, second]));
		}

		// Extract the rest of the assignment chain (everything after first var)
		var restOfChain = extractRestOfAssignmentChain(first);

		// The key insight: if the method call uses the first variable from the chain,
		// we should replace it with the rest of the chain
		var modifiedCall = embedAssignmentInCall(second, restOfChain, firstVar);

		// Create the final assignment: firstVar = modifiedCall
		var result = ElixirASTHelpers.make(EMatch(PVar(firstVar), modifiedCall));

		#if debug_inline_combiner
		#end

		return result;
	}

	/**
	 * Extracts the first variable from an assignment chain
	 * 
	 * This is the variable that should receive the final value.
	 * 
	 * Examples:
	 *   c = 5                    → "c"
	 *   c = index = 5            → "c"
	 *   c = index = i = i + 1    → "c"
	 * 
	 * @param expr The assignment chain
	 * @return The first variable name, or null
	 */
	static function extractFirstVar(expr:ElixirAST):Null<String> {
		return switch (expr.def) {
			case EMatch(PVar(name), _):
				name;
			case EBinary(Match, {def: EVar(name)}, _):
				name;
			default:
				null;
		};
	}

	/**
	 * Extracts everything after the first assignment in a chain
	 * 
	 * This is what needs to be embedded in the method call.
	 * 
	 * Examples:
	 *   c = 5                    → 5
	 *   c = index = 5            → index = 5
	 *   c = index = i = i + 1    → index = i = i + 1
	 * 
	 * @param expr The assignment chain
	 * @return The rest of the chain after the first variable
	 */
	static function extractRestOfAssignmentChain(expr:ElixirAST):ElixirAST {
		return switch (expr.def) {
			case EMatch(PVar(_), right):
				right;
			case EBinary(Match, _, right):
				right;
			default:
				expr;
		};
	}

	/**
	 * Embeds an assignment chain into a method call's arguments
	 * 
	 * REPLACEMENT STRATEGY:
	 * Replaces the firstVar (from the original assignment chain) with the restOfChain
	 * in the method call arguments.
	 * 
	 * Example:
	 *   Original: index = i = i + 1; s.cca(index)
	 *   call: s.cca(index)
	 *   assignmentChain: i = i + 1 (the rest after "index =")
	 *   firstVar: "index"
	 *   
	 * We replace "index" in the call with "i = i + 1"
	 * to produce: s.cca(i = i + 1)
	 * 
	 * Then the outer assignment is added: index = s.cca(i = i + 1)
	 * 
	 * @param call The method call to modify
	 * @param assignmentChain The assignment chain to embed (rest of chain after first var)
	 * @param firstVar The variable from the original chain that should be replaced
	 * @return Modified method call with embedded assignments
	 */
	static function embedAssignmentInCall(call:ElixirAST, assignmentChain:ElixirAST, firstVar:String):ElixirAST {
		return switch (call.def) {
			case ECall(target, methodName, args):
				#if debug_inline_combiner
				#end

				// Replace the firstVar argument with the assignment chain
				var modified = false;
				var newArgs = args.map(function(arg) {
					return switch (arg.def) {
						case EVar(name):
							// Replace if this is the first variable from the original chain
							if (name == firstVar) {
								#if debug_inline_combiner
								#end
								modified = true;
								assignmentChain;
							} else {
								arg;
							}
						default:
							arg;
					};
				});

				if (modified) {
					ElixirASTHelpers.make(ECall(target, methodName, newArgs));
				} else {
					// No modification needed - return original call
					call;
				}
			default:
				call;
		};
	}

	/**
	 * Extracts the first variable from an assignment chain
	 * 
	 * For "index = i = i + 1", returns "index"
	 * For "i = i + 1", returns "i"
	 * For non-assignment expressions, returns null
	 * 
	 * @param expr The assignment chain or expression
	 * @return The first variable being assigned, or null if not an assignment
	 */
	static function extractFirstVarFromChain(expr:ElixirAST):Null<String> {
		return switch (expr.def) {
			case EMatch(PVar(name), _):
				// Pattern match assignment: name = ...
				name;
			case EBinary(Match, {def: EVar(name)}, _):
				// Binary match: name = ...
				name;
			default:
				// Not an assignment chain - no variable to extract
				null;
		};
	}

	/**
	 * Tuple Constructor Inline Assignment Extraction Pass
	 * 
	 * THE PROBLEM:
	 * When Haxe inlines functions with optional parameters (like String.substr(pos, ?len)),
	 * it generates inline if-else expressions for the optional parameter handling.
	 * When these are used in tuple constructors, we get invalid syntax:
	 * 
	 *   {:set_priority, len = nil
	 *   if (len == nil) do
	 *     String.slice(str, 13..-1)
	 *   else
	 *     String.slice(str, 13, len)
	 *   end}
	 * 
	 * This is invalid because:
	 * 1. Variable assignments cannot appear directly in tuple constructors
	 * 2. The if-else block becomes orphaned from the assignment
	 * 
	 * THE SOLUTION:
	 * Extract inline assignments from tuple constructors and hoist them before the tuple:
	 * 
	 *   value = if (len == nil) do
	 *     String.slice(str, 13..-1)
	 *   else
	 *     String.slice(str, 13, len)
	 *   end
	 *   {:set_priority, value}
	 * 
	 * HELPER STATEMENTS:
	 * A tuple element can also be a block of helper statements followed by a value.
	 * `Negative(batch.values.indexOf(wanted))` builds
	 * `{:negative, [receiver = batch.values, <find index in receiver>]}`.
	 * The helper statements move in front of the tuple and the value stays in it:
	 * 
	 *   receiver = batch.values
	 *   {:negative, <find index in receiver>}
	 * 
	 * No statement is dropped, also when tuples are nested. Regression fixture:
	 * `regression/tuple_value_with_hoisted_receiver`.
	 * 
	 * EVALUATION ORDER:
	 * Haxe evaluates arguments from left to right. A statement that moves in front
	 * of the tuple would run before the earlier elements. So each earlier element
	 * that is not a variable or a literal is first bound to a temporary, in order:
	 * 
	 *   P(tick("first"), list("second").indexOf(2))
	 * 
	 *   tuple_elem_1 = tick("first")
	 *   receiver = list("second")
	 *   {:p, tuple_elem_1, <find index in receiver>}
	 * 
	 * Regression fixture: `regression/tuple_argument_order`.
	 * 
	 * PATTERN DETECTION:
	 * We look for ETuple nodes containing:
	 * - Inline variable assignments (len = nil)
	 * - Inline if-else expressions that use those variables
	 * - Blocks of helper statements followed by a value
	 * 
	 * REAL-WORLD EXAMPLES:
	 * - String.substr with optional length parameter
	 * - Array slice operations with optional end index
	 * - Any function with optional parameters that's inlined in a tuple
	 * 
	 * @param ast The AST to transform
	 * @return Transformed AST with extracted inline assignments
	 */
	public static function extractTupleInlineAssignmentsPass(ast:ElixirAST):ElixirAST {
		#if debug_inline_tuple_extraction
		#end
		return extractTuplesWithScope(ast, null);
	}

	static function collectScopeTupleTempNames(node:ElixirAST, out:Map<String, Bool>):Void {
		if (node == null || node.def == null)
			return;
		function recordName(name:Null<String>):Void {
			if (name != null && StringTools.startsWith(name, "tuple_elem_"))
				out.set(name, true);
		}
		function walkPattern(pattern:Null<ElixirAST.EPattern>):Void {
			if (pattern == null)
				return;
			switch (pattern) {
				case PVar(name):
					recordName(name);
				case PAlias(name, inner):
					recordName(name);
					walkPattern(inner);
				default:
					reflaxe.elixir.ast.ElixirPatternChildren.forEachImmediate(pattern, _ -> {}, walkPattern);
			}
		}
		reflaxe.elixir.ast.ASTUtils.walk(node, function(inner:ElixirAST):Void {
			switch (inner.def) {
				case EVar(name):
					recordName(name);
				case EMatch(pattern, _):
					walkPattern(pattern);
				case EDef(_, args, _, _) | EDefp(_, args, _, _) | EDefmacro(_, args, _, _) | EDefmacrop(_, args, _, _):
					if (args != null)
						for (arg in args)
							walkPattern(arg);
				case EFn(clauses):
					for (clause in clauses)
						if (clause.args != null)
							for (arg in clause.args)
								walkPattern(arg);
				case ECase(_, clauses) | EReceive(clauses, _):
					for (clause in clauses)
						walkPattern(clause.pattern);
				case EWith(clauses, _, _):
					for (clause in clauses)
						walkPattern(clause.pattern);
				case ETry(_, rescueClauses, catchClauses, _, _):
					for (clause in rescueClauses) {
						recordName(clause.varName);
						walkPattern(clause.pattern);
					}
					for (clause in catchClauses)
						walkPattern(clause.pattern);
				case EFor(generators, _, _, _, _):
					for (generator in generators)
						walkPattern(generator.pattern);
				default:
			}
		});
	}

	static function extractTuplesWithScope(node:ElixirAST, enclosingTempNames:Null<Map<String, Bool>>):ElixirAST {
		if (node == null || node.def == null)
			return node;
		switch (node.def) {
			case EDef(_, _, _, _) | EDefp(_, _, _, _) | EDefmacro(_, _, _, _) | EDefmacrop(_, _, _, _):
				var fnNames = new Map<String, Bool>();
				collectScopeTupleTempNames(node, fnNames);
				return ElixirASTTransformer.transformAST(node, child -> extractTuplesWithScope(child, fnNames));
			default:
		}
		var currentTempNames = enclosingTempNames;
		if (currentTempNames == null) {
			switch (node.def) {
				case EModule(_, _, _) | EDefmodule(_, _):
					return ElixirASTTransformer.transformAST(node, child -> extractTuplesWithScope(child, null));
				default:
					currentTempNames = new Map<String, Bool>();
					collectScopeTupleTempNames(node, currentTempNames);
			}
		}
		var rebuilt = ElixirASTTransformer.transformAST(node, child -> extractTuplesWithScope(child, currentTempNames));
		return rewriteTupleNode(rebuilt, currentTempNames);
	}

	static function rewriteTupleNode(node:ElixirAST, enclosingTempNames:Null<Map<String, Bool>>):ElixirAST {
		if (node == null || node.def == null)
			return node;
		switch (node.def) {
			case ETuple(elements):
				#if debug_inline_tuple_extraction
				#end

				// Check if any element contains inline assignments that need extraction
				var needsExtraction = false;
				var extractedAssignments:Array<ElixirAST> = [];
				var newElements:Array<ElixirAST> = [];

				// Names of temporaries already used in the enclosing function or inner
				// tuples, so a newly introduced temporary never overwrites a live local.
				var usedTempNames = new Map<String, Bool>();
				if (enclosingTempNames != null)
					for (k in enclosingTempNames.keys())
						usedTempNames.set(k, true);
				collectScopeTupleTempNames(node, usedTempNames);
				function freshTempName(position:Int):String {
					var name = 'tuple_elem_$position';
					var attempt = 1;
					while (usedTempNames.exists(name)) {
						name = 'tuple_elem_${position}_$attempt';
						attempt++;
					}
					usedTempNames.set(name, true);
					if (enclosingTempNames != null)
						enclosingTempNames.set(name, true);
					return name;
				}

				// Elements still inside the tuple that are not plain values. Haxe
				// evaluates arguments from left to right. Statements that move in front
				// of the tuple would run before these elements, so each of them is first
				// bound to a temporary, in order.
				var keptInTuple:Array<Int> = [];
				function bindKeptElements():Void {
					for (position in keptInTuple) {
						var tempName = freshTempName(position);
						extractedAssignments.push(ElixirASTHelpers.make(EMatch(PVar(tempName), newElements[position])));
						newElements[position] = ElixirASTHelpers.make(EVar(tempName));
					}
					keptInTuple = [];
				}

				function freezeOverlappingVars(assignedNames:Map<String, Bool>):Void {
					if (assignedNames == null)
						return;
					for (position in 0...newElements.length) {
						switch (newElements[position].def) {
							case EVar(existingName) if (assignedNames.exists(existingName)):
								var tempName = freshTempName(position);
								extractedAssignments.push(ElixirASTHelpers.make(EMatch(PVar(tempName), newElements[position])));
								newElements[position] = ElixirASTHelpers.make(EVar(tempName));
							default:
						}
					}
				}

				function emitExtractedElement(expr:ElixirAST, position:Int):Void {
					var unwrapped = unwrapParens(expr);
					var directTarget = directAssignmentTarget(unwrapped);
					if (directTarget != null) {
						var assigned = new Map<String, Bool>();
						collectDirectAssignedNames(unwrapped, assigned);
						bindKeptElements();
						freezeOverlappingVars(assigned);
						extractedAssignments.push(unwrapped);
						newElements.push(ElixirASTHelpers.make(EVar(directTarget)));
						return;
					}
					var assigned = new Map<String, Bool>();
					collectDirectAssignedNames(expr, assigned);
					bindKeptElements();
					freezeOverlappingVars(assigned);
					var tempVar = freshTempName(position);
					var extractedExpr = extractInlineExpression(expr);
					var assignment = ElixirASTHelpers.make(EMatch(PVar(tempVar), extractedExpr));
					extractedAssignments.push(assignment);
					newElements.push(ElixirASTHelpers.make(EVar(tempVar)));
				}

				for (i in 0...elements.length) {
					var element = elements[i];

					#if debug_inline_tuple_extraction_verbose
					#end

					// Special check for EBlock patterns that come from inline expansion
					// These have the pattern: EBlock([EMatch(PVar(len), ENil), EIf(...)])
					var isProblematicBlock = switch (element.def) {
						case EBlock(exprs) if (exprs.length >= 2):
							#if debug_inline_tuple_extraction
							if (exprs.length > 1) {}
							#end

							// Check if first is an assignment to nil (from optional parameter)
							var hasNilAssignment = switch (exprs[0].def) {
								case EMatch(PVar(name), {def: ENil}):
									#if debug_inline_tuple_extraction
									#end
									true;
								default: false;
							};
							// Check if second is an if statement
							var hasIfStatement = exprs.length > 1 && switch (exprs[1].def) {
								case EIf(_, _, _):
									#if debug_inline_tuple_extraction
									#end
									true;
								default: false;
							};

							var result = hasNilAssignment && hasIfStatement;
							#if debug_inline_tuple_extraction
							if (result) {}
							#end
							result;
						default:
							false;
					};

					// A block of helper statements followed by a value, such as
					// `[receiver = batch.values, Enum.find_index(receiver, ...)]`. Move the
					// helper statements in front of the tuple, in their order, and keep the
					// value in the tuple. Every statement must survive: the value uses the
					// names that the statements bind.
					var helperBlock:Null<Array<ElixirAST>> = switch (element.def) {
						case EBlock(exprs) if (!isProblematicBlock && exprs.length >= 2 && containsInlineAssignment(element)): exprs;
						default: null;
					};

					if (helperBlock != null) {
						var assigned = new Map<String, Bool>();
						for (index in 0...helperBlock.length - 1)
							collectDirectAssignedNames(helperBlock[index], assigned);
						bindKeptElements();
						freezeOverlappingVars(assigned);
						for (index in 0...helperBlock.length - 1)
							extractedAssignments.push(helperBlock[index]);
						var value = helperBlock[helperBlock.length - 1];
						if (containsInlineAssignment(value)) {
							emitExtractedElement(value, i);
						} else {
							newElements.push(value);
							if (!isPlainValue(value))
								keptInTuple.push(i);
						}
						needsExtraction = true;
					} else if (isProblematicBlock || containsInlineAssignment(element)) {
						#if debug_inline_tuple_extraction
						#end
						emitExtractedElement(element, i);
						needsExtraction = true;
					} else {
						// Keep element as-is
						newElements.push(element);
						if (!isPlainValue(element))
							keptInTuple.push(i);
					}
				}

				if (needsExtraction) {
					#if debug_inline_tuple_extraction
					#end

					// Create a block with assignments followed by the tuple
					var newTuple = ElixirASTHelpers.make(ETuple(newElements));
					var blockExprs = extractedAssignments.copy();
					blockExprs.push(newTuple);

					return ElixirASTHelpers.make(EBlock(blockExprs));
				}

			default:
				// Not a tuple, continue traversal
		}
		return node;
	}

	/**
	 * True for a variable or a literal: a value that has no effect and reads the
	 * same whether it is evaluated before or after other statements.
	 */
	static function isPlainValue(expr:ElixirAST):Bool {
		return switch (expr.def) {
			case EVar(_) | EAtom(_) | EString(_) | EStringLiteral(_) | EInteger(_) | EFloat(_) | EBoolean(_) | ENil: true;
			default: false;
		};
	}

	/**
	 * Checks if an expression contains an inline assignment pattern
	 * that would be invalid inside a tuple constructor
	 * 
	 * @param expr The expression to check
	 * @return True if it contains problematic inline assignments
	 */
	static function containsInlineAssignment(expr:ElixirAST):Bool {
		if (expr == null || expr.def == null)
			return false;
		var found = false;
		function scan(node:ElixirAST, inValueSubexpr:Bool):Void {
			if (found || node == null || node.def == null)
				return;
			switch (node.def) {
				case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _) | EDefmacro(_, _, _, _) | EDefmacrop(_, _, _, _):
					return;
				case EMatch(_, _) | EBinary(Match, _, _):
					found = true;
					return;
				case EBlock(stmts) | EDo(stmts):
					// Multi-statement blocks nested inside value-position operands (e.g.
					// `indexOf(...) + step(...)` or `to_form(params, block)`) are printed as
					// self-contained IIFEs `(fn -> ... end).()`; their internal bindings do
					// not escape into the enclosing tuple scope.
					if (inValueSubexpr && stmts.length >= 2)
						return;
					for (stmt in stmts)
						scan(stmt, false);
					return;
				case EParen(inner):
					scan(inner, inValueSubexpr);
					return;
				case EIf(cond, thenBranch, elseBranch) | EUnless(cond, thenBranch, elseBranch):
					scan(cond, true);
					scan(thenBranch, false);
					if (elseBranch != null)
						scan(elseBranch, false);
					return;
				case ECase(target, clauses):
					scan(target, true);
					for (clause in clauses) {
						if (clause.guard != null)
							scan(clause.guard, true);
						scan(clause.body, false);
					}
					return;
				case ECond(clauses):
					for (clause in clauses) {
						scan(clause.condition, true);
						scan(clause.body, false);
					}
					return;
				default:
			}
			ElixirASTTransformer.iterateAST(node, child -> scan(child, true));
		}
		scan(expr, false);
		return found;
	}

	static function unwrapParens(expr:ElixirAST):ElixirAST {
		var current = expr;
		while (current != null && current.def != null) {
			switch (current.def) {
				case EParen(inner):
					current = inner;
				default:
					return current;
			}
		}
		return current;
	}

	static function directAssignmentTarget(expr:ElixirAST):Null<String> {
		if (expr == null || expr.def == null)
			return null;
		return switch (expr.def) {
			case EMatch(PVar(name), _) if (name != null && name.length > 0 && name != "_"):
				name;
			case EBinary(Match, lhs, _):
				var unwrappedLhs = unwrapParens(lhs);
				switch (unwrappedLhs != null ? unwrappedLhs.def : null) {
					case EVar(name) if (name != null && name.length > 0 && name != "_"): name;
					default: null;
				}
			default:
				null;
		};
	}

	static function collectDirectAssignedNames(expr:ElixirAST, out:Map<String, Bool>):Void {
		if (expr == null || expr.def == null)
			return;
		function scan(node:ElixirAST, inValueSubexpr:Bool):Void {
			if (node == null || node.def == null)
				return;
			switch (node.def) {
				case EFn(_) | EDef(_, _, _, _) | EDefp(_, _, _, _) | EDefmacro(_, _, _, _) | EDefmacrop(_, _, _, _):
					return;
				case EMatch(pattern, rhs):
					scan(rhs, true);
					collectPatternBinders(pattern, out);
					return;
				case EBinary(Match, lhs, rhs):
					scan(rhs, true);
					var unwrappedLhs = unwrapParens(lhs);
					if (unwrappedLhs != null) {
						switch (unwrappedLhs.def) {
							case EVar(name) if (name != null && name.length > 0 && name != "_"):
								out.set(name, true);
							default:
						}
					}
					return;
				case EBlock(stmts) | EDo(stmts):
					if (inValueSubexpr && stmts.length >= 2)
						return;
					for (stmt in stmts)
						scan(stmt, false);
					return;
				case EParen(inner):
					scan(inner, inValueSubexpr);
					return;
				case EIf(cond, thenBranch, elseBranch) | EUnless(cond, thenBranch, elseBranch):
					scan(cond, true);
					scan(thenBranch, false);
					if (elseBranch != null)
						scan(elseBranch, false);
					return;
				case ECase(target, clauses):
					scan(target, true);
					for (clause in clauses) {
						if (clause.guard != null)
							scan(clause.guard, true);
						scan(clause.body, false);
					}
					return;
				case ECond(clauses):
					for (clause in clauses) {
						scan(clause.condition, true);
						scan(clause.body, false);
					}
					return;
				default:
			}
			ElixirASTTransformer.iterateAST(node, child -> scan(child, true));
		}
		scan(expr, false);
	}

	static function collectPatternBinders(pattern:Null<ElixirAST.EPattern>, out:Map<String, Bool>):Void {
		if (pattern == null)
			return;
		switch (pattern) {
			case PPin(_):
				return;
			case PVar(name) if (name != null && name.length > 0 && name != "_"):
				out.set(name, true);
			case PAlias(name, inner):
				if (name != null && name.length > 0 && name != "_")
					out.set(name, true);
				collectPatternBinders(inner, out);
			default:
				reflaxe.elixir.ast.ElixirPatternChildren.forEachImmediate(pattern, _ -> {}, child -> collectPatternBinders(child, out));
		}
	}

	/**
	 * Extracts the actual expression from inline assignment patterns
	 * 
	 * For patterns like "len = nil\nif (len == nil) do...", 
	 * this extracts the complete if-else expression
	 * 
	 * @param expr The expression containing inline assignments
	 * @return The extracted expression preserving all assignments
	 */
	static function extractInlineExpression(expr:ElixirAST):ElixirAST {
		return switch (expr.def) {
			// For blocks from inline expansion, extract the conditional logic
			case EBlock(exprs) if (exprs.length >= 2):
				// Special pattern: [EMatch(PVar(len), ENil), EIf(...)]
				// This comes from inline expansion of optional parameters
				var isOptionalParamPattern = switch (exprs[0].def) {
					case EMatch(PVar(_), {def: ENil}): true;
					default: false;
				};

				if (isOptionalParamPattern && exprs.length == 2) {
					// CRITICAL FIX: Keep the entire block including the assignment
					// The "len = nil" assignment is necessary for the if condition to work
					// We need to preserve the semantic meaning of the optional parameter
					expr; // Return the whole block, not just exprs[1]
				} else {
					// Keep every other block whole. Its last expression can use the names
					// that its earlier statements bind, so no statement may be dropped.
					expr;
				}

			default:
				expr;
		};
	}
}
#end
