# A stored constant, read on a 32-bit compiler

**Status: fixed in the fork since `rocx-fixes-9`** (965bbb31f7, D-200), with the compiler built as
wasm (`zig build build-wasm-compiler`) that shows it. A bug in Roc, not in rocx. Upstream has no
issue or PR for it; upstream has no compiler built for a 32-bit host to meet it with. The fix
stays in the fork, and the maintainer reports the bug upstream.

## In one sentence

A compiler running on a 32-bit host (the Roc compiler built for wasm32, as the docs' playground
runs it in a browser) stored a constant wrong when the constant is written from its expression
and reads another constant that holds a pointer (`both = [greeting, greeting]`, `greeting` a long
string): it read the other constant's stored image, which is always at the 64-bit layout, as a
live value at its own 32-bit width.

## Like you're five

You copy a recipe from a card written for big plates onto a card for small plates, reading it as
if it were already written for small plates: every amount after the first is read off the wrong
line. On a big-plate kitchen (a 64-bit host) the two cards are the same, so nobody noticed. Now
the copy is made card to card, line for line, without pretending either is the other.

## What goes wrong

```roc
StoredRead := [].{
	greeting = "a string longer than a small string, held in an allocation of its own"

	both = [greeting, greeting]

	checked = if both == [greeting, greeting] { both.len() } else { crash "both was stored wrong" }
}
```

- A native `roc check` passes.
- The compiler built as wasm (run with `node test/compiler-bugs/wasm-roc.mjs`) reports a
  compile-time crash: "both was stored wrong". Built with safety checks
  (`-Doptimize=ReleaseSafe`), it stops earlier: "index out of bounds: index 138, len 24".
- rocx met it in the playground spike (spike/playground/README.md): the browser build of any app
  stopped here, in web/platform's constants.

## Why it happens

A constant that reads another (`both` reads `greeting`) is written by the checked-value writer:
`ValueFormImage.copyStored` copies the stored constant's image into the new one. It relocated the
image into memory and walked it with `NativeRootExport.imagePart`, which reads its source as a
live value: `RocStr`, `RocList` and pointers at the host's `usize`. A stored image is always at the
64-bit layout (`ImageGraph.word` is 8). On a 64-bit host the two agree; on a 32-bit one, every
field after the first pointer is read at the wrong offset.

## The fix

`NativeRootExport.copyImagePart` copies a stored image into an image graph without reading it as a
live value: the source and the graph are at one layout, so each part's bytes are copied as they
are, and the plan is followed only to the pointer words (strings, lists, boxes), whose targets are
reserved in the graph and pointed at, and each byte range the image took from a file is recorded.
`copyStored` uses it when `usize` isn't 64 bits, so a native compiler keeps its path and its
output. The fork's tests: `zig build run-test-build-wasm` checks StoredRead.roc with the compiler
built as wasm, run in bytebox, and a native unit test checks the copy is the image, byte for byte.
