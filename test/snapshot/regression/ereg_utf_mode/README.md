# Compile EReg patterns in UTF mode

`EReg.new/2` compiles patterns with Elixir's Unicode (`u`) option
(`[:unicode, :ucp]`, matching Haxe Eval's UTF+UCP mode) so `.`, `\w+`,
`[^a]`, multiline `^`/`$`, and literal non-ASCII patterns always match whole
codepoints and never split a multi-byte UTF-8 character.

Without `u`, PCRE runs in byte mode and patterns like `.`, `\w`, `[^a]`, and
multiline `^` on `"ab\r\n中文\r\ncd"` can match a single byte inside a
multi-byte character and corrupt the string during `replace` or `map`.

`runtime.exs` builds the inputs in Elixir (CJK `"中文"`, combining accent
`e\u{0301}`, flag emoji `🇧🇷`, and `\r\n` multiline text) and compares results
against `interpreter.txt`, produced by:

```bash
haxe -cp . -main Main --interp > interpreter.txt
```

It also verifies directly on BEAM that:
- `EReg.map` for `^` and `$` with `"mg"` on `"ab\r\n中文\r\ncd"` matches line
  boundaries cleanly without splitting `"中"` (Haxe Eval's own `EReg.map`
  raises `Pcre2.Error(2)` on zero-length `mg` over non-ASCII text, so those
  two `map` assertions are checked directly in `runtime.exs`),
- passing `"u"` or `"gu"` explicitly does not double-compile `"uu"`, and
- invalid UTF-8 binaries fail closed with `ArgumentError`.

Run the snapshot with `make -C test test-regression__ereg_utf_mode` and the
native runtime check with
`scripts/test-runtime-smoke.sh --fixture test/snapshot/regression/ereg_utf_mode`.
