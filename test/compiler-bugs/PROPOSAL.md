# What rocx would ask of Roc, beyond its bugs

The folders beside this file are bugs. This file holds the rest: changes to the compiler that rocx
would like and that are not bugs, each written so the maintainer can open it upstream as it is.
Each says what happens now, what is asked, why, and how it was measured.

They all come from one piece of work: cutting an app's browser wasm by page (D-226), so that a
page downloads the code it uses and a big app's first load stays small. Measured on 2026-12-05 with the
pin of then, `rocx-fixes-10` (db6341ee4a: upstream's main at 3e495cfc8e, with the fork's fixes). None has
been run with a nightly of upstream's yet.

## 1. A specialized build's time and memory grow faster than the program

**Now.** `proposal/gen-app.py` writes a Roc Solid app of N pages, each with components of its own
and a few shared ones. Its browser wasm, built `--target=wasm32 --opt=size`:

| pages | specialized (`--specialize=yes`) | boxy (`--specialize=no`) |
|---|---|---|
| 10 | 7 s, 0.7 GB at its peak | 5 s, 0.5 GB |
| 50 | 49 s, 7.5 GB | 15 s, 1.6 GB |
| 200 | 461 s | 65 s |
| 500 | not built: over 27 GB, see below | 316 s, about 4 GB |

The 10 and 50 rows are `proposal/measure.sh`'s: the compiler alone, its time and its peak resident
memory, on an arm64 Mac with 32 GB. The 200 and 500 rows are from the runs that first showed it,
which built the same app with one `Box` added in its generated root (below, "Not asked") and
didn't record memory at 200. Specialized, three tries at 500 pages never finished: the system
killed two (after 634 s at 8.9 GB resident, and after 851 s at 10.9 GB), and the third was stopped
after ten minutes with the machine's swap nearly full; stopping it gave 27 GB back.

Boxy's time and memory grow about as the app does. From 10 pages to 50, specialized takes seven
times the time and eleven times the memory; from 50 to 200, nine times the time for four times the
pages.

**Asked.** That a specialized build's time and memory grow about linearly with the program, as
boxy's do. Short of that: where the time goes, and a build that says it is out of memory instead
of being killed without a word.

**Where it goes**, at 50 pages:

- Without the optimizer (`--opt=dev --specialize=yes`) the same build takes 7 s and 3.7 GB. So
  about 42 of the 49 seconds, and half the memory, belong to the optimized path.
- A sample of the compiler for 25 s in the middle of the `--opt=size` build (macOS's `sample`):
  58% of it is in LLVM's passes while the module is emitted, most under the inliner's pipeline,
  with dead store elimination the largest single pass (16% of all samples); 38% is in the
  compiler's own code, which the binary has no names for.
- What the optimizer is given is big: unoptimized, the specialized wasm is 16 MB, which it brings
  to 2.3 MB.

So the first thing that grows faster than the app is how much specialized code the optimizer is
handed, and what it costs there: several of those passes cost more than linearly in a function's
size, and specialization makes large functions (the docs site's largest is 130 KB). The 3.7 GB
before the optimizer is the compiler's own. Not checked: which of the compiler's passes the 38%
is, and whether fewer or smaller specializations would do.

**Why.** Specialized is the faster program (rocx ships it to browsers for that), and an app has to
stay buildable as it grows. Today a large app's only build is boxy.

**To see it.** `just web-host`, then `test/compiler-bugs/proposal/measure.sh` (10 and 50 pages, a
minute and a half; `measure.sh 200` for the next row, on a machine with memory to spare). The
generator writes a Roc Solid app, so this needs rocx. A program that shows it on no platform of
rocx's isn't written yet; an issue upstream wants one.

## 2. Every procedure has its place in the source, in the debug information

**Now.** Built `--debug --specialize=yes`, 1,892 of the 5,665 Roc procedures in the wasm of this
repository's docs site have no file and no line in the DWARF (`DW_AT_decl_file`,
`DW_AT_decl_line`). The closures that are each page's entry are among them. In a boxy build each
page's entry has its line.

**Asked.** Each procedure, a closure too, carries the file and line it was written at, in both
lowerings.

**Why.** A tool that attributes code to source reads it: sizes by module, a profile, and the
splitter, which has to find each page's entry. Reading the line worked on a boxy build; on a
specialized one it took another procedure for one page's entry, and that page didn't hydrate. rocx
now finds the pages another way (the list its generated root holds them in ends with an item
that names a string of rocx's own), which serves the splitter and nothing else.

## 3. The final wasm link can keep its relocations

**Now.** For wasm32 the compiler links with `wasm-ld --no-entry --gc-sections --import-undefined
--strip-all`, then runs Binaryen's optimizer over the module (`src/cli/linker.zig`). A tool that
cuts the module needs to know exactly which code and data refer to which, and the linked module no
longer says.

rocx gets it this way: a copy of the platform whose wasm32 output is `Archive` makes the compiler
write the app's object instead of linking it, and rocx links that itself with the compiler's own
arguments and `--emit-relocs`. So every release of rocx carries a linker (Zig's binary, for its
`wasm-ld`: a third more to download), and rocx a copy of the compiler's link line, with a test
that fails when the two drift (`test/link.test.mjs`).

**Asked.** A flag of `roc build` that passes `--emit-relocs` to the link, and leaves the
optimizer's pass out with it (Binaryen doesn't keep relocations in step with the code it
rewrites). By reading, about twenty lines across `cli_args.zig`, `main.zig` and `linker.zig`; not
written. With it, the linker in rocx's releases and the copied link line could both go.

**Why.** Any tool after the link that moves code or data needs the exact graph: a splitter, a
tree-shaker for data, a size report that says who keeps what.

## 4. `--keep-temp` keeps a wasm32 build's directory (a bug, here until it has a folder)

`roc build --target=wasm32 --keep-temp` deletes its scratch directory all the same, and names
none: `rocBuildWasmLlvm` (`src/cli/main.zig`) never calls `reportKeptTempDir`, as the native
build does. It wants a folder of its own beside this file, with a repro and an `ISSUE.md`; the
fix is a line.

## Not asked: closures that can be cut out of a specialized build

Written down so it isn't proposed again. A specialized build couldn't be cut by page: 3% of the
docs site's code belonged to one page alone, since the functions that call an app's closures call
every one of them directly. A request for closures kept out of line seemed to be needed.

It isn't. Roc already has the boundary: inside the specialized lowering, every function a `Box`
holds is an erased callable, a pointer called indirectly, and so is every function those reach by
type (`design.md`, "Erased Callable Requirements"). One `Box` around each page's entry in the
module rocx generates makes all of `Html`'s closures erased, and the rest of the program stays
specialized. On the docs site (72 pages, brotli): one wasm of 648 KB becomes a first load of 251
to 399 KB, 262 at the median, with every page rendering byte for byte as before. In
js-framework-benchmark's keyed table, a build behind the box is within 1% of one without it on
every operation, and holds 0.1 to 0.2 MB more (D-226's costs; boxy rendered 1.3 to 1.4 times
slower in a rough timing). Nobody writes `Box` in an app.
