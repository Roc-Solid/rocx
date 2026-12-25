# Spike: Roc Solid's build in the browser

**Built since as the docs' playground (D-200):** site/routes/playground, on the pin's compiler
built as wasm. This folder stays as the spike's record and its scripts, which still run.

The question: can a docs page compile a component and run it with no server, the compiler itself
running in the browser? **Yes.** A Web Worker runs the Roc compiler as wasm, builds a page against
`web/platform` from memory, and the engine mounts what it made. The `.rocx` transpiler runs in a
page too. Both were checked in Chromium and Gecko, on 2026-12-02, on an Apple-silicon Mac that
other jobs were also using.

## What was measured

| | Chromium | Gecko | Node |
|---|---|---|---|
| A page's first build, in the browser | 1.0–1.1 s | 1.0 s | 1.3–1.4 s |
| Each build after that (an edit) | 0.73–0.77 s | 0.80–0.85 s | 0.80–0.85 s |
| Compiling the compiler's wasm (served locally) | 50 ms | 90–100 ms | 16 ms |
| The transpiler page, loaded and mounted | 32 ms | 21 ms | |
| Transpiling again after a keystroke | 4 ms | 2–5 ms | |

- **Every build is a whole build**, with no cache: web/platform's 27 modules and the Builtin
  module are checked and lowered every time. The native `roc` takes 0.28 s for the same build
  without a cache, and 0.04 s with one, so a cache of the platform's checked modules is the next
  big win.
- **The output is the native compiler's, byte for byte**: examples/hello's browser copy and this
  folder's app give the same `.wasm` from the compiler in wasm as from the pinned `roc`.
- **The compiler is 28.6 MB** of wasm (ReleaseSmall, stripped): 7.7 MB gzipped (what GitHub Pages
  sends), 5.4 MB with Brotli. A tab would load it only when opened; the browser keeps it.
- **It uses about 190 MB** of wasm memory, and runs on one thread (GitHub Pages can't send the
  headers wasm threads need, so that's the only choice anyway).
- A mistake gives the compiler's own report, at the line and column, and no program
  (`www/index.html`'s third build).

## How it works

```
 .rocx ──transpiler (Roc, in the page's wasm)──▶ .roc
 .roc + web/platform (in memory) ──compiler (wasm, in a worker)──▶ app.wasm ──engine.js mount──▶ preview
```

- **The compiler** is the fork's `roc build --target=wasm32 --opt=dev`, as `rocx dev` runs it,
  built for `wasm32-freestanding` (the fork's `src/build_wasm`, below). It reads its sources from a
  filesystem in memory, and links with the support code's and the host's images, which a native
  `roc` makes (they take `wasm-ld -r`) and the browser downloads beside it. Nothing needs LLVM
  or LLD: `--opt=dev` writes wasm with Roc's own code generator and links by composing images.
  Compile-time evaluation runs in Roc's interpreter, as on any host without a native code
  generator.
- **The transpiler** (`rocx-cli/Transpile.roc` and the five modules it imports) is Roc with no
  effects, so it compiles into any app. `transpiler/` is a Roc Solid app whose textarea of `.rocx`
  is transpiled on each keystroke by the page's own wasm (2.8 MB at `--opt=dev`).
- **The preview** is `Engine.load(bytes)` and `mount(container)`, as the platform tests mount an
  app: no server render, no router, no document around the page.

## What it took in the compiler

The spike made it on a local branch on `rocx-fixes-8`; it is on `rocx-fixes-9` (965bbb31f7,
D-200; and so in the pins since, D-220's and D-262's), each fix as a failing test and its fix, in three commits then:

1. **Copy a stored constant's image on a 32-bit compiler host.** A Roc bug: a value-form root that
   reads another constant walked that constant's stored image (always at the 64-bit layout) as a
   live value at the host's width. Right on a 64-bit host only; on wasm32 it read past the
   program's plans. `copyImagePart` copies the image as an image. Native builds keep their path;
   a native test checks the copy byte for byte.
2. **Store function values in constants the interpreter evaluates.** A Roc bug: the interpreter's
   compile-time path gave its writer no Boxy function table, which the native path does, so a
   `.boxy` constant holding a function stopped the build.
3. **`zig build build-wasm-compiler`**: `src/build_wasm`, the module's exports (add a file, set an
   image, build, read the output and the log), and what the CLI's build path needed to compile
   for freestanding: an embedder's filesystem and stdio in `CliCtx`, a link output in memory,
   `CliMainError` as `anyerror` there, and a few native-only calls behind `builtin.os.tag`.

Neither bug shows on the hosts rocx runs today (64-bit, with a native code generator), so
`test/compiler-bugs/` has no repro for them: a repro there runs natively.

## Found on the way

- An `<input>` whose `value` is fixed (`Html.attr("value", …)`, read once) and which has
  `on:input.value`: typing left the field at the fixed value, and the handler's signal didn't
  change, in both engines. With `value` as a hole (`Html.attr_of`, what `value={x!()}` gives) it
  worked. The fixed value wasn't the cause: the value was read in `main!`'s body, and the engine
  ran the app's root again when what it read there changed, making the signal anew. The root now
  runs once, as Solid's `render` runs its code (web/README.md, "Components run where they are
  rendered").
- The test driver's `browser.open("http://127.0.0.1:18431/")` left the tab on `about:blank`; the
  same page at `/index.html` opened. Not looked into.

## Before it's a docs tab

What the spike left, and what D-200 did with it:

1. One page for both halves: done. The page transpiles in the site's wasm and hands the Roc to a
   custom element (`<roc-playground>`), which compiles in its worker and runs the app in a frame.
2. A cache of web/platform's checked modules and of the Builtin module's unit: not yet (TODO.md).
3. Where the compiler's wasm comes from: published per pin beside the fork's native compilers,
   and built by `just setup` where the fork is.
4. Packages in the playground: not yet (TODO.md).
5. An editor better than a textarea: not yet (TODO.md); the page's look waits on a pick.

## Run it

```sh
# The compiler as wasm: `just setup` puts the pin's beside its roc (D-200).
W=$(dirname "$(readlink -f .tools/roc-active)")/roc_build_wasm.wasm

# The pages' files (the images, the sources, the transpiler's page), then the pages:
node spike/playground/prepare.mjs "$W"
node spike/playground/serve.mjs 18431 &
node spike/playground/browser.mjs http://127.0.0.1:18431/index.html
node spike/playground/transpiler.mjs http://127.0.0.1:18431/transpiler.html

# A build in Node, timed (here examples/hello's browser copy, after `rocx generate examples/hello
# --client examples/hello/build/client --dev`):
node spike/playground/harness.mjs "$W" \
	spike/playground/images examples/hello/build/client /tmp/hello.wasm 3
```

`-Doptimize=ReleaseSafe -Dstrip=false` makes a compiler that says what failed: a panic's message
is in the log, and a trap's stack has names.
