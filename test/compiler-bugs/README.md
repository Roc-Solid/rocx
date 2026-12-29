# Roc compiler bugs rocx has met

Each folder is one bug: the smallest program that shows it, a `repro.sh` that runs it (`ROC=…/roc
./repro.sh` picks the compiler), and a README that says it in one sentence, then like you're five,
then what goes wrong, why, and the fix. One that upstream has no issue or pull request for has an
`ISSUE.md` too: a short report for the maintainer to open there (its first line the title), with a
one-file repro where there is one, the compiler it was run with and what that compiler printed. `just compiler-bugs [tag]` runs every repro with the fork
rocx builds with and with a nightly of upstream's (the newest, or the one named), and says which of
the fork's fixes upstream has.

rocx builds with a fork of Roc (`~/roc-fork`, private; the compiler binary is published per pin,
D-069). Each fix there is two commits: a test that fails, then the fix.

What rocx would like of the compiler that is not a bug (a build that scales, debug information, a
linker flag) is in [PROPOSAL.md](PROPOSAL.md), each written to be opened upstream; `proposal/` holds
what measures it.

## Where each one stands

The compilers: 43b7454e91 (on upstream's main of 2026-12-26), the pin from D-274 to D-288;
upstream's nightly-2026-12-28-23ebd0a; and the pin, bba6a66593 (D-288), the fork's fixes on
upstream's main of 2026-12-28 (23ebd0ab79), each a commit with a failing test and one with the fix.
Run on 2026-12-29. What older compilers did is in this file's history.

| Bug | In short | the last pin | nightly-2026-12-28 | the pin |
|---|---|---|---|---|
| [rigid-others-row](rigid-others-row/) | `?` on a `[…, ..others]` error refused in a function whose result ends in the same `..others`; upstream takes it now, but in a lambda without an annotation | ✓ | ✗ | ✓ |
| [mistake-in-field-default](mistake-in-field-default/) | a mistake in a `??` field's default, or an undeclared type in its field or in one beside it, crashes `boxy_lowering` instead of being reported (upstream's #14294) | reported | crash | reported |
| [evidence-across-workers](evidence-across-workers/) | a build with `--specialize=yes` and more than one worker crashes in some runs, when two functions use one type's method (upstream's #14541) | ✓ | ✓ here: below | ✓ |
| [warm-cache-stale-slice](warm-cache-stale-slice/) | a module reused from the canonicalized cache (a second program sharing it, or after a module it imports changed) is refused ("never resolved to a concrete type") where a cold check passes: a checker loop read a constraint list that moved | ✓ | ✓, by chance: below | ✓ |
| [inline-expect-location](inline-expect-location/) | a failed inline `expect` tells the platform only "expect failed", not where it is or what it checks (upstream's #11840) | ✓ | ✗ | ✓ |
| [stored-image-32-bit-host](stored-image-32-bit-host/) | on a 32-bit compiler (the compiler built as wasm), a constant reading another that holds a pointer is stored wrong (a crash with safety checks) | ✓ | – | ✓ |
| [interpreted-function-constant](interpreted-function-constant/) | where compile-time evaluation is interpreted (the compiler built as wasm), an evaluated constant holding a function stops the compiler | ✓ | – | ✓ |
| [rigid-row-rematch](rigid-row-rematch/) | **open:** handing on a rigid row's error by hand (`Err(e) => Err(e)`) is refused; `?` works | ✗ | ✗ | ✗ |
| [recursive-group-numeral](recursive-group-numeral/) | a number one function hands another in its recursive group crashes the program as it runs (upstream's #14340) | ✓ | ✓ | ✓ |
| [descriptor-slot-reused](descriptor-slot-reused/) | a release build of a server (`--specialize=no`, `--opt=speed` or `size`) reads the wrong bytes as a type's description after a call: SIGSEGV (upstream's #14071) | ✓ | ✓ | ✓ |
| [weak-value-constant-instance](weak-value-constant-instance/) | a constant read in a value the platform types (an app's `program`) is never given its instance: a crash (#13549) | ✓ | ✓ | ✓ |
| [unboxed-model-constant-specialize](unboxed-model-constant-specialize/) | a constant read into a Model the platform passes unboxed has no instance: with `--specialize=yes` a debug compiler stopped, and since upstream's #13549 a build with `--specialize=no` crashes | ✓ | ✓ | ✓ |
| [where-helper-two-callers](where-helper-two-callers/) | two functions with one where clause building the same closure (Actor's `method` and `urgent`) crash the type checker | ✓ | ✓ | ✓ |
| [effectful-closure-dec-default](effectful-closure-dec-default/) | a closure checked against `() => T` makes a number it captured a `Dec` | ✓ | ✓ | ✓ |
| [nested-lambda-literal-default](nested-lambda-literal-default/) | a number a local closure passes to a captured function becomes a `Dec` | ✓ | ✓ | ✓ |
| [replayed-use-shared-receiver](replayed-use-shared-receiver/) | a where clause chaining two methods (`a.encode`, then the result's `out`) is refused when two of a body's uses pass the same value of a type not yet known | ✓ | ✓ | ✓ |
| [two-formats-one-where](two-formats-one-where/) | a where clause asking one type for two formats crashes the compiler instead of being reported (it is a type error) | reported | reported | reported |
| [captured-type-error](captured-type-error/) | a value with a type error, captured by a closure inside a closure handed to a function, crashes `boxy_lowering` with a cache instead of being reported (it is a type error; `--no-cache` reports it) | reported | reported | reported |
| [endpoint-capture-boxy](endpoint-capture-boxy/) | a stored closure capturing a nominal type over a function-only variable crashes `boxy_lowering` | ✓ | ✓ | ✓ |
| [nested-site-evidence-scope](nested-site-evidence-scope/) | a closure default left out of a record built in a generalized local function is lowered in the wrong scope: a crash, **or a wrong program** (`--specialize=yes`) | ✓ | ✓ | ✓ |
| [constant-in-monomorphic-local](constant-in-monomorphic-local/) | a constant read in a local function over its enclosing function's type variable never reaches the function: `boxy_lowering` crashes (upstream PR #13549) | ✓ | ✓ | ✓ |
| [constant-forwarded-field-kinds](constant-forwarded-field-kinds/) | such a constant read inside a generic function: Monotype finds no instance under `--specialize=yes` (#13549) | ✓ | ✓ | ✓ |
| [recursive-constant-codec](recursive-constant-codec/) | a constant in a recursive group takes on a function's JSON codec requirement, which no read can give it: a crash (#13549) | ✓ | ✓ | ✓ |
| [recursive-constant-field-kind](recursive-constant-field-kind/) | an unannotated constant in a recursive group: its record field's slot is built from the field's kind, not its type: a crash (#13549) | ✓ | ✓ | ✓ |
| [recursive-constant-literal](recursive-constant-literal/) | a constant in a recursive group makes its number literal's type generic: a crash in both strategies (#13549; the nightly refused it) | ✓ | ✓ | ✓ |
| [recursive-constant-generic-member](recursive-constant-generic-member/) | a constant and an unannotated function in one recursive group fail at run time (#13549, and the fork's nested-literal fix) | ✓ | ✓ | ✓ |
| [huge-frame-opt-speed](huge-frame-opt-speed/) | specialized stack frames grow with the page (`./repro.sh`'s largest frame) | 10,112 B | 9,968 B | 9,968 B |
| [literal-misaligned-arm64mac-dev](literal-misaligned-arm64mac-dev/) | a `--opt=dev` archive for arm64mac put its read-only data 4 bytes off when its code's size isn't a multiple of 8, and letting go of a long string literal wrote to a read-only page (SIGBUS); upstream's #13568, fixed in rocx-fixes-7 | ✓ | ✓ | ✓ |
| [json-to-str-try-nominal](json-to-str-try-nominal/) | writing a record holding a nominal type to JSON crashes the compiler | ✓ | ✓ | ✓ |
| [list-map-reuse-opt-speed](list-map-reuse-opt-speed/) | `List.map` writes past its items under `--opt=speed` | ✓ | ✓ | ✓ |

✗ is a wrong answer (a type error that shouldn't be, or a wrong result); crash is the compiler or
the built program crashing; reported is a program with a mistake, told so. – is not measured (it
shows only with a compiler built as wasm, which the fork alone builds). **open** is a bug the pin
still has: one, `rigid-row-rematch`.

- **The fork's fixes (8).** The first seven rows, and one with no folder here: on a Mac, a
  compiler built as wasm with `-Doptimize=ReleaseSmall` stopped with `UnsupportedSection` (a unit
  test in the fork's `src/backend/dev/UnitImage.zig` has it).
  - Of `evidence-across-workers` upstream fixed one of the two memos (its PR #15112), and the program
    here passes with it. The fork's test, with more types and constants, still crashes there.
  - Of `rigid-others-row` upstream fixed the larger part (its PR #14873): a `?` straight in the
    annotated function. `Transaction.roc`, whose `?` is in a lambda without an annotation, still
    needs the fork's.
  - `warm-cache-stale-slice` is still in upstream's code: the checker reads a list that has moved,
    and whether that shows depends on where memory is. The repro here no longer hits it there. The
    fork's test does, without a cache (a `where` clause of about nine chained requirements, called
    60 times on one record field), as the comment on upstream's issue does.
- **Fixed upstream since the last pin (1).** `recursive-group-numeral`. The fork no longer carries a
  fix for it.
- **Fixed upstream before that (21).** From `descriptor-slot-reused` down. The repros of all 22
  stay here, so that `just compiler-bugs` says if one comes back.
- **Changed by upstream's design.** A constant in a recursive group has one type there, where the
  fork made it generic. So `Shapes.roc` (in `constant-forwarded-field-kinds`,
  `recursive-constant-codec` and `recursive-constant-field-kind`) and `SelfRec.roc` (in
  `recursive-constant-generic-member`), which use one at two types, are refused with a type
  mismatch at the second. One place in rocx leaned on it (`Push.deliver`, D-262).

What upstream has been told (roc-lang/roc, looked up on 2026-12-29): `recursive-group-numeral` is its
issue 14340, `mistake-in-field-default` its 14294 and `evidence-across-workers` its 14541 (all three
other reporters'), `inline-expect-location` its 11840 and `warm-cache-stale-slice` its 14887 (before
it 13712, closed as no longer reproducing), all open. `rigid-others-row` is its 14009, closed with
the part its PR #14873 left still there. `descriptor-slot-reused` (14071),
`weak-value-constant-instance` (13688) and `captured-type-error` (13706) are closed as fixed. `rigid-row-rematch` alone fails there with no issue: its `ISSUE.md` is
ready to open. The other bugs' `ISSUE.md`s are of bugs upstream has fixed since.

Retired on 2026-11-30, as fixed on both upstream's main (nightly-2026-11-27-f79ae91, the pin's base)
and the pin: `lambda-solve-specialize-wasm` (specializing crashed when a function's closure was
reached from two binding groups; rocx's fallback to a boxy browser build went with it),
`try-json-codec` (the builtin `Try` had no JSON codec), `middleware-skipped-opt-speed` (a chain of
three effectful closures skipped its last step under `--opt=speed`) and
`two-guarded-routes-opt-speed` (two routes sharing a capturing middleware crashed a server at
start). Their repros and READMEs are in git at 32ebb26.

## Running them

    just compiler-bugs                                # every repro, with the fork and upstream's newest nightly
    just compiler-bugs nightly-2026-12-28-23ebd0a     # with that nightly (the Justfile's roc_nightly: not downloaded again)
    ROC=…/roc test/compiler-bugs/<bug>/repro.sh

The server repros (`*-opt-speed`) build apps on `server/platform`, so its host must be built (`just
server-host`, which `just compiler-bugs` runs first) for the compiler's glue. This checkout's platform serves the pin
and upstream's main, whose glue is the same.

`stored-image-32-bit-host` and `interpreted-function-constant` show their bugs only with the
compiler built as wasm (the fork's `zig build build-wasm-compiler`, a 32-bit host whose compile-time
evaluation is interpreted), which `test/compiler-bugs/wasm-roc.mjs` runs in Node: `ROC_WASM=…/roc_build_wasm.wasm`
runs that part of the repro, and without it the repro checks natively only. Their table rows read
D-200's record of them, from the playground spike (spike/playground); no
nightly is built as wasm, so `compare.mjs` doesn't compare them. The fork tests both with that build
run in bytebox (`zig build run-test-build-wasm`).

`literal-misaligned-arm64mac-dev` links what it builds with the system's `cc`, so it needs macOS on
Apple silicon with Xcode's command line tools; elsewhere it says it was skipped.
