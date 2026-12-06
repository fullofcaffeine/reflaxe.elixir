enum WireValue {
	WNull;
	WBool(value:Bool);
}

enum ParseOutcome<T, E> {
	Ok(value:T);
	Err(errors:E);
}

class Node {
	public var next:Null<Node>;
	public var value:Int;

	public function new(value:Int, next:Null<Node>) {
		this.value = value;
		this.next = next;
	}

	#if same_class_field_read_case
	public function overwriteAndReturnNext():Null<Node> {
		this.value = 99;
		return this.next;
	}
	#end
}

class Cursor {
	var source:String;
	var index:Int;

	public function new(source:String) {
		this.source = source;
		this.index = 0;
	}

	#if void_method_case
	public function skipWhitespace():Void {
		while (index < source.length && source.charCodeAt(index) == 32) {
			index++;
		}
	}
	#elseif loop_returns_this_case
	public function skipSpaces():Cursor {
		while (index < source.length && source.charCodeAt(index) == 32) {
			index += 1;
		}
		return this;
	}
	#elseif closure_returns_this_case
	public function bumpViaClosure():Cursor {
		var bump = () -> {
			index += 1;
		};
		bump();
		return this;
	}
	#elseif early_null_branch_case
	public function maybeAdvance(flag:Bool):Null<Cursor> {
		if (flag) {
			index += 1;
			return null;
		}
		return this;
	}
	#elseif value_if_lost_branch_case
	public function selectAdvance(flag:Bool):Null<Cursor> {
		var result:Null<Cursor> = if (flag) {
			index += 1;
			null;
		} else {
			this;
		};
		return result;
	}
	#elseif stale_local_alias_case
	public function returnStaleAlias():Cursor {
		var before = this;
		index += 1;
		return before;
	}
	#elseif non_carrying_chain_case
	function parseRest():ParseOutcome<WireValue, Array<String>> {
		return Ok(WNull);
	}

	public function parseArray():ParseOutcome<WireValue, Array<String>> {
		index++;
		return parseRest();
	}
	#elseif hoisted_gthis_closure_case
	public function makeReader():Void->Int {
		this.index = 99;
		return () -> this.index;
	}
	#elseif loop_out_alias_case
	public function advanceLoopOut():Cursor {
		var out:Cursor = null;
		var i = 0;
		while (i < 3) {
			this.index += 1;
			out = this;
			i++;
		}
		return out;
	}
	#elseif while_cond_write_case
	public function scanLimit(limit:Int):Null<Cursor> {
		while (this.index++ < limit) {
			if (this.index == 2) {
				return this;
			}
		}
		return null;
	}
	#elseif user_alias_write_case
	public function bumpViaAlias():Cursor {
		var self = this;
		self.index += 1;
		return this;
	}
	#elseif closure_user_alias_case
	public function bumpViaClosureAlias():Cursor {
		var self:Cursor = null;
		self = this;
		var f = () -> {
			self.index += 1;
			return this;
		};
		return f();
	}
	#elseif pair_arg_order_case
	static function pair(a:Cursor, b:Int):{a:Cursor, b:Int} {
		return {a: a, b: b};
	}

	public function badOrder():{a:Cursor, b:Int} {
		return pair(this, this.index++);
	}
	#elseif super_fluent_override_valid_case
	#else
	public function parseLiteral(expected:String, value:WireValue):ParseOutcome<WireValue, Array<String>> {
		if (source.substr(index, expected.length) != expected) {
			return Err(["invalid JSON literal"]);
		}
		index += expected.length;
		return Ok(value);
	}
	#end
}

#if super_fluent_override_valid_case
class BaseCounter {
	public var x:Int = 0;

	public function new() {}

	public function inc():BaseCounter {
		this.x += 1;
		return this;
	}
}

class SubCounter extends BaseCounter {
	override public function inc():BaseCounter {
		this.x += 10;
		return super.inc();
	}
}
#end

class Main {
	static function main():Void {
		#if same_class_field_read_case
		var node = new Node(1, null);
		node.overwriteAndReturnNext();
		#elseif void_method_case
		var cursor = new Cursor("  null");
		cursor.skipWhitespace();
		#elseif loop_returns_this_case
		var cursor = new Cursor("  null");
		cursor.skipSpaces();
		#elseif closure_returns_this_case
		var cursor = new Cursor("null");
		cursor.bumpViaClosure();
		#elseif early_null_branch_case
		var cursor = new Cursor("null");
		cursor.maybeAdvance(true);
		#elseif value_if_lost_branch_case
		var cursor = new Cursor("null");
		cursor.selectAdvance(true);
		#elseif stale_local_alias_case
		var cursor = new Cursor("null");
		cursor.returnStaleAlias();
		#elseif non_carrying_chain_case
		var cursor = new Cursor("[]");
		cursor.parseArray();
		#elseif hoisted_gthis_closure_case
		var cursor = new Cursor("null");
		cursor.makeReader();
		#elseif loop_out_alias_case
		var cursor = new Cursor("null");
		cursor.advanceLoopOut();
		#elseif while_cond_write_case
		var cursor = new Cursor("null");
		cursor.scanLimit(5);
		#elseif user_alias_write_case
		var cursor = new Cursor("null");
		cursor.bumpViaAlias();
		#elseif closure_user_alias_case
		var cursor = new Cursor("null");
		cursor.bumpViaClosureAlias();
		#elseif pair_arg_order_case
		var cursor = new Cursor("null");
		cursor.badOrder();
		#elseif super_fluent_override_valid_case
		var sub = new SubCounter();
		sub.inc();
		#else
		var cursor = new Cursor("null");
		cursor.parseLiteral("null", WNull);
		#end
	}
}
