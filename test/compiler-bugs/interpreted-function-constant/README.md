# A constant holding a function, evaluated by the interpreter

**Status: fixed in the fork since `rocx-fixes-9`** (965bbb31f7, D-200), with the compiler built as
wasm (`zig build build-wasm-compiler`) that shows it. A bug in Roc, not in rocx. Upstream has no
issue or PR for it. The fix stays in the fork, and the maintainer reports the bug upstream.

## In one sentence

A compiler whose compile-time evaluation runs in Roc's interpreter (one with no native code
generator for its own host, such as the Roc compiler built for wasm32) stopped at "a function
value reached a program that stores none" when a `.boxy` program's constant has to be evaluated
and its value is a function.

## Like you're five

Two cooks can make the same soup: one at the stove, one following the recipe card by hand. When
the soup comes with a ladle, the stove cook is handed the drawer the ladles go in; the cook
following the card was never handed it, and stops, holding the ladle. Now both get the drawer.

## What goes wrong

```roc
Chosen := [].{
	chosen = if 1.I64 + 1 == 2 { |x| x + 1.I64 } else { |x| x }
}
```

- A native `roc check` passes: a Mac or Linux compiler runs compile-time evaluation as native code.
- The compiler built as wasm (run with `node test/compiler-bugs/wasm-roc.mjs`) traps: "ConstStore
  writer invariant violated: a function value reached a program that stores none".
- rocx met it in the playground spike (spike/playground/README.md): web/platform has constants like
  it, so the browser build of any app stopped here.

## Why it happens

Compile-time evaluation stores each constant's value through a const store writer. Under `.boxy`
a value can hold a function, which the writer stores through the program's Boxy function table
(`Writer.setBoxyFunctions`). The native path (`evalDevProgramRoots`) gives the writer that table;
the interpreter's (`evalInterpreterProgramRoots`) gave it only the stored-callable resolver.

## The fix

`evalInterpreterProgramRoots` gives its writer the lowered program's Boxy function table, as the
native path does. The fork's test: `zig build run-test-build-wasm` checks Chosen.roc with the
compiler built as wasm, run in bytebox.
