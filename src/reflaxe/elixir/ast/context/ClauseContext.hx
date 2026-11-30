package reflaxe.elixir.ast.context;

#if (macro || reflaxe_runtime)
import reflaxe.elixir.ast.ElixirAST;

/**
 * ClauseContext: Variable mapping and synthetic binding management for switch case bodies
 *
 * WHY: Manages the complex variable mapping requirements when compiling Haxe switch
 * statements to Elixir pattern matching. Handles both Haxe variables that need renaming
 * and synthetic Elixir variables that only exist in generated code.
 *
 * WHAT: Provides variable name resolution and synthetic binding generation for case clauses
 * - Maps Haxe TVar IDs to their Elixir names in pattern contexts
 * - Generates unique names for synthetic temporaries to avoid collisions
 * - Wraps clause bodies with necessary variable bindings
 * - Tracks which names are in use to prevent conflicts
 *
 * HOW: Maintains mappings consulted during AST building and transformation
 * - Created fresh for each switch case to ensure isolation
 * - Consulted when compiling TLocal references within case bodies
 * - Accumulates synthetic bindings that wrap the final clause body
 * - Ensures consistent naming throughout each clause
 *
 * ARCHITECTURE BENEFITS:
 * - Encapsulation: Variable mapping logic isolated from main builder
 * - Clarity: Clear responsibility for clause-specific variable handling
 * - Testability: Can test variable mapping independently
 * - Maintainability: Changes to mapping logic don't affect builder
 *
 * @see ElixirASTBuilder for usage in switch statement compilation
 * @see PatternBuilder for enum-pattern-related operations
 */
class ClauseContext {
	// Parent context for nested switches - allows lookups to fall through
	// This supports embedded switch expressions inside larger switch cases
	public var parent:Null<ClauseContext> = null;

	// Maps Haxe TVar.id to the canonical pattern variable name
	public var localToName:Map<Int, String> = new Map();

	// NEW: EnumBindingPlan for consistent enum parameter naming
	// Maps enum parameter index to {finalName: String, isUsed: Bool}
	public var enumBindingPlan:Map<Int, {finalName:String, isUsed:Bool}> = new Map();

	/** Exact typed receiver whose payload this clause pattern binds. */
	public var enumReceiver:Null<haxe.macro.Type.TypedExpr> = null;

	/** Find a payload binding only in the clause that destructured this receiver. */
	public function findEnumBinding(receiver:haxe.macro.Type.TypedExpr, constructor:String, index:Int):Null<{finalName:String, isUsed:Bool}> {
		if (sameEnumReceiver(enumReceiver, receiver) && patternExtractedParams.contains(constructor) && enumBindingPlan.exists(index))
			return enumBindingPlan.get(index);
		return parent == null ? null : parent.findEnumBinding(receiver, constructor, index);
	}

	/** Find a payload binding by receiver and slot index (used for `TArray` enum extractions). */
	public function findEnumBindingByIndex(receiver:haxe.macro.Type.TypedExpr, index:Int):Null<{finalName:String, isUsed:Bool}> {
		if (sameEnumReceiver(enumReceiver, receiver) && enumBindingPlan.exists(index))
			return enumBindingPlan.get(index);
		return parent == null ? null : parent.findEnumBindingByIndex(receiver, index);
	}

	/**
	 * Records every live Elixir binder name from this clause (or its ancestors)
	 * that `body` reads through an enclosing enum extraction (`TEnumParameter` or
	 * enum-indexed `TArray`, excluding extractions on `currentReceiver`) or
	 * through an outer `TLocal` redirected by `patternBindings` / `localToName`.
	 *
	 * Why: an inner `case` arm may freely reuse an outer binder name that was
	 * already copied into a local before the inner switch (such as `m = reason`
	 * in `nested_same_result_enum_switch`), but must never shadow an enclosing
	 * clause binder that `body` still reads directly (haxe.elixir.codex-e1do).
	 */
	public function collectReadBinderNames(body:haxe.macro.Type.TypedExpr, currentReceiver:Null<haxe.macro.Type.TypedExpr>,
			substitute:haxe.macro.Type.TypedExpr -> haxe.macro.Type.TypedExpr, declaredInBody:Map<Int, Bool>, into:Map<String, Bool>):Void {
		if (body == null)
			return;
		var resolvedCurrent = currentReceiver == null ? null : substitute(currentReceiver);
		function isEnumLikeType(t:haxe.macro.Type):Bool {
			return switch (t) {
				case TEnum(_, _): true;
				case TAbstract(ref, _):
					switch (ref.get().type) {
						case TEnum(_, _): true;
						default: false;
					}
				default: false;
			};
		}
		function addLiveBinding(binding:Null<{finalName:String, isUsed:Bool}>):Void {
			if (binding == null || binding.finalName == null || binding.finalName.length == 0 || binding.finalName == "_")
				return;
			if (binding.isUsed || binding.finalName.charAt(0) != "_")
				into.set(binding.finalName, true);
		}
		function unwrapIndex(expr:haxe.macro.Type.TypedExpr, depth:Int):Null<Int> {
			var cur = expr;
			var subSteps = depth;
			while (cur != null) {
				if (subSteps < 16) {
					var next = substitute(cur);
					if (next != cur) {
						cur = next;
						subSteps++;
						continue;
					}
				}
				switch (cur.expr) {
					case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
						cur = inner;
					case TConst(TInt(index)):
						return index;
					default:
						return null;
				}
			}
			return null;
		}
		function walk(expr:haxe.macro.Type.TypedExpr, subDepth:Int):Void {
			if (expr == null)
				return;
			var resolved = subDepth < 16 ? substitute(expr) : expr;
			var nextSubDepth = resolved == expr ? subDepth : subDepth + 1;
			switch (resolved.expr) {
				case TEnumParameter(subject, ef, index):
					var resolvedSubject = nextSubDepth < 16 ? substitute(subject) : subject;
					if (resolvedCurrent != null && sameEnumReceiver(resolvedCurrent, resolvedSubject))
						return;
					addLiveBinding(findEnumBinding(resolvedSubject, ef.name, index));
				case TArray(subject, indexExpr) if (subject != null && isEnumLikeType(subject.t)):
					var slot = unwrapIndex(indexExpr, nextSubDepth);
					if (slot != null) {
						var resolvedSubject = nextSubDepth < 16 ? substitute(subject) : subject;
						if (resolvedCurrent != null && sameEnumReceiver(resolvedCurrent, resolvedSubject))
							return;
						addLiveBinding(findEnumBindingByIndex(resolvedSubject, slot));
					}
				case TLocal(local) if (declaredInBody == null || !declaredInBody.exists(local.id)):
					var mapped = lookupVariable(local.id);
					if (mapped != null && mapped.length > 0 && mapped != "_")
						into.set(mapped, true);
				default:
			}
			haxe.macro.TypedExprTools.iter(resolved, function(child:haxe.macro.Type.TypedExpr):Void {
				walk(child, nextSubDepth);
			});
		}
		walk(body, 0);
	}

	/** Compare identity-bearing locals and nested payload paths, never variable spelling. */
	public static function sameEnumReceiver(left:Null<haxe.macro.Type.TypedExpr>, right:Null<haxe.macro.Type.TypedExpr>):Bool {
		if (left == null || right == null)
			return false;
		// Substitutions retain the original expression object for an evaluated
		// scrutinee. Reuse that occurrence even when it is a call; never equate
		// separate calls merely because their callee and arguments look alike.
		if (left == right)
			return true;
		switch (left.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
				return sameEnumReceiver(inner, right);
			default:
		}
		switch (right.expr) {
			case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
				return sameEnumReceiver(left, inner);
			default:
		}
		return switch ([left.expr, right.expr]) {
			case [TLocal(a), TLocal(b)]: a.id == b.id;
			case [TEnumParameter(a, af, ai), TEnumParameter(b, bf, bi)]: af == bf && ai == bi && sameEnumReceiver(a, b);
			default: false;
		};
	}

	// CRITICAL: Store enum type for TEnumIndex optimization recovery
	// When Haxe optimizes enum switches to integer indices, we need the original enum type
	// to map indices back to constructor names and parameters
	public var enumType:Null<haxe.macro.Type.EnumType> = null;

	// TASK 4.5 FIX: Track which enum parameters were extracted by the pattern itself
	// This prevents TEnumParameter from trying to re-extract already-extracted values
	// Example: case {:some, action} extracts "action", so TEnumParameter shouldn't extract it again
	public var patternExtractedParams:Array<String> = [];

	/**
	 * Elixir names of the outer variables that any arm of this clause's switch
	 * assigns.
	 *
	 * When one arm assigns an outer variable, the generated `case` returns that
	 * variable from every arm, so each arm reads it even when its Haxe code does
	 * not. A pattern binder must not take one of these names. SwitchBuilder fills
	 * the set once for each switch and reads it when it names payload binders.
	 */
	public var switchAssignedNames:Map<String, Bool> = new Map();

	/**
	 * Elixir names of the Haxe locals that are in scope where this clause's
	 * switch stands: function arguments, earlier `var`s of the enclosing blocks,
	 * outer pattern binders, loop and catch variables.
	 *
	 * Later passes can move code into a clause, for example the statements after
	 * a switch when another arm returns early. That code may read any of these
	 * variables, so a binder name that the compiler chooses must not be one of
	 * them. SwitchBuilder fills the set once for each switch
	 * (`collectLocalNamesInScope`) and reads it when it names payload binders.
	 */
	public var switchScopeNames:Map<String, Bool> = new Map();

	/**
	 * Infrastructure temp name → binder name mapping for this clause.
	 *
	 * Haxe lowers some enum-index switches by extracting constructor payload into
	 * infrastructure temporaries like `_g`, `_g1`, etc. When we compile those cases
	 * to idiomatic Elixir tuple patterns, those temps may no longer be emitted, but
	 * body references can still remain. This per-clause map lets late repairs rewrite
	 * the temp references deterministically to the correct pattern binders.
	 */
	public var infraTempVarToBinderName:Map<String, String> = new Map();

	// Synthetic bindings for variables that only exist in Elixir
	public var syntheticBindings:Array<{name:String, init:ElixirAST}> = [];

	// Variables already in scope to avoid collisions
	public var localsInScope:Map<String, Bool> = new Map();

	// Track which names have been used
	private var usedNames:Map<String, Bool> = new Map();

	// Pattern bindings that override normal variable resolution
	// This maps TVar IDs to the actual names used in patterns (like "g" when pattern uses temp vars)
	private var patternBindings:Map<Int, String> = new Map();

	// Track which TVar IDs are satisfied by pattern extraction
	// When a pattern like {:ok, g} extracts a value, the corresponding TVar ID is satisfied
	// This prevents redundant assignments like g = elem(...) or content = g
	private var patternSatisfiedVarIds:Map<Int, Bool> = new Map();

	/**
	 * Primary binder variable for the current case clause (if any)
	 *
	 * WHAT
	 * - Records the most relevant variable bound by the case pattern to represent the
	 *   scrutinee value within the clause body (e.g., {:some, value} → "value").
	 *
	 * WHY
	 * - Inner case expressions produced by lowering sometimes incorrectly use the
	 *   outer result variable (e.g., "g") as their scrutinee inside the clause body
	 *   before that variable is assigned, causing undefined-variable errors.
	 *   Having the canonical binder available allows builders to repair such shapes
	 *   deterministically without name heuristics or app coupling.
	 *
	 * HOW
	 * - SwitchBuilder determines this binder from the concrete pattern shape
	 *   (prefer the first variable inside the tagged tuple’s payload; otherwise the
	 *   first bound variable in the pattern) and stores it here per-clause.
	 */
	public var primaryCaseBinder:Null<String> = null;

	public function new(?parentContext:ClauseContext, ?varMapping:Map<Int, String>, ?enumPlan:Map<Int, {finalName:String, isUsed:Bool}>) {
		this.parent = parentContext;

		// If we have a parent, inherit its locals in scope to avoid name collisions
		if (parentContext != null && parentContext.localsInScope != null) {
			// Copy parent's locals to our scope
			for (name => _ in parentContext.localsInScope) {
				this.localsInScope.set(name, true);
			}
		}

		if (varMapping != null)
			this.localToName = varMapping;
		if (enumPlan != null)
			this.enumBindingPlan = enumPlan;
	}

	/**
	 * Push pattern bindings from the pattern builder
	 * These bindings override normal variable resolution in the case body
	 *
	 * @param bindings Array of (varId, binderName) pairs where varId is the TVar.id
	 *                 and binderName is what was actually emitted in the pattern (e.g., "g")
	 */
	public function pushPatternBindings(bindings:Array<{varId:Int, binderName:String}>):Void {
		for (binding in bindings) {
			patternBindings.set(binding.varId, binding.binderName);
			#if debug_clause_context
			#end
		}
	}

	/**
	 * Clear pattern bindings when leaving the clause
	 */
	public function clearPatternBindings():Void {
		patternBindings.clear();
	}

	/**
	 * Mark TVar IDs as satisfied by pattern extraction
	 * This is used when enum patterns extract values directly
	 *
	 * @param varIds Map from parameter index to TVar ID that receives the extracted value
	 */
	public function markPatternSatisfiedVars(varIds:Map<Int, Int>):Void {
		for (index => varId in varIds) {
			patternSatisfiedVarIds.set(varId, true);
			#if debug_clause_context
			#end
		}
	}

	/**
	 * Check if a TVar ID is already satisfied by pattern extraction
	 *
	 * @param varId The TVar.id to check
	 * @return True if the pattern already extracts this variable, false otherwise
	 */
	public function isVarIdSatisfiedByPattern(varId:Int):Bool {
		if (patternSatisfiedVarIds.exists(varId)) {
			#if debug_clause_context
			#end
			return true;
		}
		// Check parent context for inherited satisfied vars
		if (parent != null) {
			return parent.isVarIdSatisfiedByPattern(varId);
		}
		return false;
	}

	/**
	 * Look up the name for a TVar ID, checking pattern bindings first
	 *
	 * @param varId The TVar.id to look up
	 * @return The name to use in the generated code, or null if not mapped
	 */
	public function lookupVariable(varId:Int):Null<String> {
		// Pattern bindings have highest priority - these are what the pattern actually bound
		if (patternBindings.exists(varId)) {
			return patternBindings.get(varId);
		}
		// Fall back to normal variable mappings
		if (localToName.exists(varId)) {
			return localToName.get(varId);
		}
		// Check parent context for inherited mappings (for variables from outer scopes)
		if (parent != null) {
			return parent.lookupVariable(varId);
		}
		return null;
	}

	/**
	 * Request a synthetic temporary variable
	 *
	 * @param name Preferred name for the variable
	 * @param buildInit Function to build the initialization expression
	 * @return ElixirAST reference to the variable
	 */
	public function needTemp(name:String, buildInit:() -> ElixirAST):ElixirAST {
		// Check if already created
		if (usedNames.exists(name)) {
			return {def: EVar(name), metadata: {}, pos: null};
		}

		// Handle name collisions with Haxe locals
		var actualName = name;
		if (localsInScope.exists(name)) {
			var counter = 1;
			while (localsInScope.exists('${name}_${counter}') || usedNames.exists('${name}_${counter}')) {
				counter++;
			}
			actualName = '${name}_${counter}';
		}

		// Register the binding
		syntheticBindings.push({name: actualName, init: buildInit()});
		usedNames.set(actualName, true);

		return {def: EVar(actualName), metadata: {}, pos: null};
	}

	/**
	 * Wrap a clause body with synthetic bindings if needed
	 */
	public function wrapBody(body:ElixirAST):ElixirAST {
		if (syntheticBindings.length == 0) {
			return body;
		}

		// Create a block with bindings followed by the body
		var statements:Array<ElixirAST> = [];
		for (binding in syntheticBindings) {
			// Skip self-assignments like g = g to avoid redundant code
			var isSelfAssignment = false;

			#if debug_clause_context
			#end

			switch (binding.init.def) {
				case EVar(initVarName):
					if (initVarName == binding.name) {
						isSelfAssignment = true;
						#if debug_clause_context
						#end
					} else {
						#if debug_clause_context
						#end
					}
				default:
					#if debug_clause_context
					#end
			}

			if (!isSelfAssignment) {
				// Create assignment: name = init
				statements.push({
					def: EBinary(Match, {def: EVar(binding.name), metadata: {}, pos: null}, binding.init),
					metadata: {},
					pos: null
				});
			}
		}
		statements.push(body);

		return {def: EBlock(statements), metadata: {}, pos: null};
	}
}
#end
