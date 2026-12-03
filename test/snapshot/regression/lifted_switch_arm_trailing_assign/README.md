# Lifted Switch Arm and Value-Block Trailing Assignment

When a Haxe block updates outer caller variables alongside local declarations or nested control flow, `ReceiverEffectLoweringTransforms.lowerBlockExpression` decides whether to leave the block flat or lift it into a caller-exporting IIFE (`{outer, _reflaxe_call_value_N} = (fn -> ... end).()`).

## What Was Broken

1. `lowerBlockExpression` lifted statement-position blocks (`finalUse == Discarded`, such as `switch` arms) into caller-exporting IIFEs even though statement blocks already execute in the enclosing clause scope.
2. When `exportCallerReassignments` did lift a value-position block, `callerVisibleReassignmentNames` skipped the final statement (dropping outer variables updated only in the last statement) and `exportCallerReassignments` placed the final assignment directly inside `ETuple` (where left-to-right tuple evaluation read the stale outer binding and `InlineExpansionTransforms` stripped the assignment into `tuple_elem_N`).
3. Lifting a block containing a function-level early return (`metadata.fromReturn == true`) into an IIFE broke the early return and crashed tuple destructuring.

## What This Covers

- Statement-position `switch` arm with a nested `switch` and trailing compound assignment (`+=`) stays flat and preserves the final update.
- Statement-position `switch` arm with an arm-local `var` and trailing assignment to a new outer variable (`code = tmp + 10`).
- Arm-local `var` shadowing an outer variable followed by a trailing outer update (`va5`).
- Inner `switch` updating one outer variable followed by a trailing update to another.
- Trailing reassignment of an arm-local variable (must not overwrite an outer variable of the same name).
- Value-position blocks with block-local `var` plus trailing compound assignment (`+=`) or trailing new outer assignment (`code = tmp * 2`).
