class TestStruct {
	public var field:String;

	public function new() {
		this.field = "";
	}

	public function write(value:Dynamic):TestStruct {
		switch (Type.typeof(value)) {
			case TNull:
				this.field = this.field + "null";
			case TInt:
				this.field = this.field + Std.string(value);
			default:
				this.field = this.field + "other";
		}
		return this;
	}
}

class Main {
	static function main() {
		var test = new TestStruct();
		test = test.write(null);
	}
}
