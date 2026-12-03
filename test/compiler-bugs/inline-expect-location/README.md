# A failed inline expect doesn't tell the platform where it is

Fixed in the fork: branch `expect-location`, two commits on `rocx-fixes-9` (947fbf587d, a failing
test; 9536d1f506, the fix), in the pin since `rocx-fixes-10`. Upstream's issue roc-lang/roc#11840
asks for it; no PR upstream yet.

## In one sentence

When an `expect` inside a function body fails, the compiled program calls the platform's
`roc_expect_failed` with only the text "expect failed", so the platform can't say which `expect`
failed or what it checked.

## Like you're five

A smoke alarm rings, but every alarm in the house sounds the same and none says which room it is
in. You hear "something is wrong" and have to walk through every room to find the smoke.

## What goes wrong

`Notes.roc`, on Roc's built-in Echo platform (a file with no header, which prints what the host is
given):

```roc
main! = |_args| {
	count = 2
	expect count == 3
	echo!("after")
	Ok({})
}
```

`./repro.sh`:

```
rocx-fixes-9 (965bbb31f7):   expect failed
rocx-fixes-10 (the fix):     expect failed at Notes.roc:5:2: count == 3
```

A top-level `expect` is run by `roc test`, which reports its expression itself. An inline one runs
in the program, and the language reference says how its failure is reported is the platform's to
choose. rocx's server keeps each failure for the call it happened in, and `rocx test` reports them
per test (D-218), so before the fix a test with six false `expect`s printed "expect failed" six
times.

## Why it happens

The backends never see the source. Each of them (the dev backend, LLVM, wasm, and the interpreter)
emitted the call to `roc_expect_failed` with one fixed message, "expect failed": by the time code is
generated, nothing says where the `expect` came from.

## The fix

The message is written once, early, while the source is still there (`src/postcheck/common.zig`):
the module's file name (not its path, so no machine's paths end up in a program), the line and
column of `expect`, and the condition's source on one line, cut at 120 bytes. It travels with the
`expect` to the LIR statement (a `message` field), and each backend passes that `expect`'s own text,
a constant in the program. `roc test`'s reports don't change, and optimized builds still leave
inline `expect`s out.
