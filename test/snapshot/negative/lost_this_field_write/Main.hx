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
		#else
		var cursor = new Cursor("null");
		cursor.parseLiteral("null", WNull);
		#end
	}
}
