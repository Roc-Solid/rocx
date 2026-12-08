# Roc compiler bugs rocx has met

Each folder is one bug: the smallest program that shows it, a `repro.sh` that runs it (`ROC=…/roc
./repro.sh` picks the compiler), and a README that says it in one sentence, then like you're five,
then what goes wrong, why, and the fix. One that upstream has no issue or pull request for has an
`ISSUE.md` too: a short report for the maintainer to open there (its first line the title), with a
one-file repro where there is one, the compiler it was run with and what that compiler printed. `just compiler-bugs [tag]` runs every repro with the fork
rocx builds with and with a nightly of upstream's (the newest, or the one named), and says which of
the fork's fixes upstream has.

rocx builds with a fork of Roc (`~/roc-fork`, private; the compiler binary is published per pin,
D-069). Each fix there is a branch of two commits: a test that fails, then the fix.

What rocx would like of the compiler that is not a bug (a build that scales, debug information, a
linker flag) is in [PROPOSAL.md](PROPOSAL.md), each written to be opened upstream; `proposal/` holds
what measures it.

## Where each one stands

The compilers: upstream's nightly-2026-11-18-a520eed (the nightly rocx pinned until D-115); the fork
at an old pin, 4674b5973d (`rocx-fixes-2`); upstream's main at 3e495cfc8e (2026-12-01, after Roc 0.1,
with the one-commit fix it needs to build, 0a605344a8); and `rocx-fixes-10` (db6341ee4a, the pin
since D-220), the fork's fixes on that main, each two commits: `rocx-fixes-9` (4b0100cba0 of D-194,
then 965bbb31f7 of D-200) and two more. An arrow in the pin's column is what an earlier pin still
did, then what the pin does: `rocx-fixes-7` (a6628342f1, the pin of D-157) for the rows fixed in
rocx-fixes-8, `rocx-fixes-9` for those fixed in rocx-fixes-10.

| Bug | In short | nightly | 4674b59 (old pin) | upstream main | rocx-fixes-10 (pin) |
|---|---|---|---|---|---|
| [effectful-closure-dec-default](effectful-closure-dec-default/) | a closure checked against `() => T` makes a number it captured a `Dec` | ✗ | ✗ | ✗ | ✓ |
| [nested-lambda-literal-default](nested-lambda-literal-default/) | a number a local closure passes to a captured function becomes a `Dec` | ✗ | ✗ | ✗ | ✓ |
| [rigid-others-row](rigid-others-row/) | `?` on a `[…, ..others]` error refused in a function whose result ends in the same `..others` | ✗ | ✗ | ✗ | ✓ |
| [replayed-use-shared-receiver](replayed-use-shared-receiver/) | a where clause chaining two methods (`a.encode`, then the result's `out`) is refused when two of a body's uses pass the same value of a type not yet known; fixed in rocx-fixes-8 | ✗ | ✗ | ✗ | ✗ → ✓ |
| [warm-cache-stale-slice](warm-cache-stale-slice/) | a module reused from the canonicalized cache (a second program sharing it, or after a module it imports changed) is refused ("never resolved to a concrete type") where a cold check passes: a checker loop read a constraint list that moved; fixed in rocx-fixes-8 | ✗ | ✗ | ✗ | ✗ → ✓ |
| [two-formats-one-where](two-formats-one-where/) | a where clause asking one type for two formats crashes the compiler instead of being reported (it is a type error) | crash | crash | crash | reported |
| [endpoint-capture-boxy](endpoint-capture-boxy/) | a stored closure capturing a nominal type over a function-only variable crashes `boxy_lowering` | crash | crash | crash | ✓ |
| [nested-site-evidence-scope](nested-site-evidence-scope/) | a closure default left out of a record built in a generalized local function is lowered in the wrong scope: a crash, **or a wrong program** (`--specialize=yes`) | crash / wrong | crash / wrong | crash / wrong | ✓ |
| [constant-in-monomorphic-local](constant-in-monomorphic-local/) | a constant read in a local function over its enclosing function's type variable never reaches the function: `boxy_lowering` crashes (upstream PR #13549) | ✓ | ✓ | crash | ✓ |
| [recursive-constant-codec](recursive-constant-codec/) | a constant in a recursive group takes on a function's JSON codec requirement, which no read can give it: a crash (#13549) | ✓ | ✓ | crash | ✓ |
| [weak-value-constant-instance](weak-value-constant-instance/) | a constant read in a value the platform types (an app's `program`) is never given its instance: a crash (#13549) | ✓ | ✓ | crash | ✓ |
| [where-helper-two-callers](where-helper-two-callers/) | two functions with one where clause building the same closure (Actor's `method` and `urgent`) crash the type checker; worked around in `Actor.roc` | crash | | | crash |
| [recursive-constant-field-kind](recursive-constant-field-kind/) | an unannotated constant in a recursive group: its record field's slot is built from the field's kind, not its type: a crash (#13549) | ✓ | ✓ | crash | ✓ |
| [constant-forwarded-field-kinds](constant-forwarded-field-kinds/) | such a constant read inside a generic function: Monotype finds no instance under `--specialize=yes` (#13549) | ✓ | ✓ | crash | ✓ |
| [recursive-constant-literal](recursive-constant-literal/) | a constant in a recursive group makes its number literal's type generic: a crash in both strategies (#13549; the nightly refused it) | refused | refused | crash | ✓ |
| [recursive-constant-generic-member](recursive-constant-generic-member/) | a constant and an unannotated function in one recursive group fail at run time (#13549, and the fork's nested-literal fix); fixed in rocx-fixes-7 | ✓ | ✓ | crash | ✓ |
| [unboxed-model-constant-specialize](unboxed-model-constant-specialize/) | **open:** a constant read into a Model the platform passes unboxed has no instance under `--specialize=yes` (a debug compiler stops; a release one builds) | – | – | crash (`--specialize=no`) | debug stops |
| [rigid-row-rematch](rigid-row-rematch/) | **open:** handing on a rigid row's error by hand (`Err(e) => Err(e)`) is refused; `?` works | ✗ | ✗ | ✗ | ✗ |
| [captured-type-error](captured-type-error/) | a value with a type error, captured by a closure inside a closure handed to a function, crashes `boxy_lowering` with a cache instead of being reported (it is a type error; `--no-cache` reports it); fixed in rocx-fixes-10 | crash | crash | – | crash → reported |
| [inline-expect-location](inline-expect-location/) | a failed inline `expect` tells the platform only "expect failed", not where it is or what it checks (upstream's #11840); fixed in rocx-fixes-10 | ✗ | ✗ | ✗ | ✗ → ✓ |
| [literal-misaligned-arm64mac-dev](literal-misaligned-arm64mac-dev/) | a `--opt=dev` archive for arm64mac put its read-only data 4 bytes off when its code's size isn't a multiple of 8, and letting go of a long string literal wrote to a read-only page (SIGBUS); upstream's #13568, fixed in rocx-fixes-7 | crash | crash | crash | ✓ |
| [stored-image-32-bit-host](stored-image-32-bit-host/) | on a 32-bit compiler (the compiler built as wasm), a constant reading another that holds a pointer is stored wrong (a crash with safety checks); fixed in `rocx-fixes-9` (D-200) | – | – | – | crash |
| [interpreted-function-constant](interpreted-function-constant/) | where compile-time evaluation is interpreted (the compiler built as wasm), an evaluated constant holding a function stops the compiler; fixed in `rocx-fixes-9` (D-200) | – | – | – | crash |
| [huge-frame-opt-speed](huge-frame-opt-speed/) | specialized stack frames grow with the page (`./repro.sh`'s largest frame) | – | 41,744 B | **276,192 B** | 28,672 B |
| [json-to-str-try-nominal](json-to-str-try-nominal/) | writing a record holding a nominal type to JSON crashes the compiler | crash | ✓ | crash | ✓ |
| [list-map-reuse-opt-speed](list-map-reuse-opt-speed/) | `List.map` writes past its items under `--opt=speed` | crash | ✓ | crash | ✓ |

✗ is a wrong answer (a type error that shouldn't be, or a wrong result); crash is the compiler or
the built program crashing; wrong is a program built without a word that computes the wrong thing.
– is not measured (the bug shows only with a debug build of that compiler, or didn't exist yet).
**open** is a bug the pin still has: three, each with its workaround (if it needs one) in its README.
On the nightly, the `--opt=speed` server repros now crash while compiling (`lambda_solve`), before
they can show their own bug. On upstream's main their `--opt=dev` builds crash the compiler
(`boxy_lowering`); the table reads their `--opt=speed` builds.

So upstream's main still has every one of the nineteen the pin fixes, seven of which it brought
with PR #13549's polymorphic constants (the `constant-*`, `recursive-constant-*` and `weak-value-*`
folders): every fix of the fork is still needed there. Its slot-lifetime change (d48d0123aa) marks
only slots passed to a call, which is why its frames are about ten times the pin's
(huge-frame-opt-speed). The earlier bases are superseded: `rocx-fixes-3` (c69cdc3fdf, on the nightly
890d6c8), `rocx-fixes-4` (it with the first fixes), `rocx-fixes-5` (on main at bec95b9f4a) and
`rocx-fixes-6` (that rebased onto f79ae91d2f, never pinned).

### Upstream's main on 2026-12-04

`just compiler-bugs` with nightly-2026-12-04-d94aa74, upstream's main 123 commits after the pin's
base (the table above is of 3e495cfc8e). None of the fork's commits is there as it was written;
upstream fixed some its own way.

- **Fixed there too, so the next pin can drop the fork's fix (4):** `huge-frame-opt-speed`,
  `literal-misaligned-arm64mac-dev` (its #13568), `recursive-constant-literal`, and
  `list-map-reuse-opt-speed` (its `--opt=speed` build answers right; its `--opt=dev` build still
  crashes in `boxy_lowering`, another bug's doing). A nightly builds, so main no longer needs the
  one-commit build fix (`fix-main-frame-call`) either.
- **Changed there (4):** `constant-forwarded-field-kinds`, `recursive-constant-codec`,
  `recursive-constant-field-kind` and `recursive-constant-generic-member`. Their small repros
  pass, and the crash is gone. Their larger ones (`Shapes.roc`, `SelfRec.roc`) are now refused
  with a type mismatch at their second use of a constant: upstream keeps a recursive group's
  value members weak (the title of its 4d397bd5ac), so one used at two types is an error, where
  the fork makes it generic. Whether rocx's own code leans
  on that isn't known until it is built with upstream's compiler.
- **Still needs the fork (13):** `captured-type-error`, `constant-in-monomorphic-local`,
  `effectful-closure-dec-default`, `endpoint-capture-boxy`, `inline-expect-location`,
  `json-to-str-try-nominal`, `nested-lambda-literal-default`, `nested-site-evidence-scope`,
  `replayed-use-shared-receiver`, `rigid-others-row`, `two-formats-one-where`,
  `warm-cache-stale-slice` and `weak-value-constant-instance`: each fails on the nightly as its
  README says.
- **Open on both (2):** `rigid-row-rematch` and `unboxed-model-constant-specialize`.
- **Not compared (2):** `interpreted-function-constant` and `stored-image-32-bit-host` show only
  with a compiler built as wasm, which the fork alone builds.

What upstream has been told (roc-lang/roc, looked up on 2026-12-05): `captured-type-error` is
its issue 13706, `inline-expect-location` its issue 11840, `weak-value-constant-instance` its
issue 13688 (another reporter's; `unboxed-model-constant-specialize` is probably its
`--opt=speed` row), and `json-to-str-try-nominal` its draft pull request 13365. The other ten of
the fifteen that still fail there have neither, and each has an `ISSUE.md`, run with
nightly-2026-11-20-3b29392 and nightly-2026-12-04-d94aa74: `constant-in-monomorphic-local` (a
regression: the earlier nightly passes it), `effectful-closure-dec-default`,
`endpoint-capture-boxy`, `nested-lambda-literal-default`, `nested-site-evidence-scope`,
`replayed-use-shared-receiver`, `rigid-others-row`, `rigid-row-rematch`, `two-formats-one-where`
(its `TwoFormats.roc` is the crash in one file) and `warm-cache-stale-slice`.

Retired on 2026-11-30, as fixed on both upstream's main (nightly-2026-11-27-f79ae91, the pin's base)
and the pin: `lambda-solve-specialize-wasm` (specializing crashed when a function's closure was
reached from two binding groups; rocx's fallback to a boxy browser build went with it),
`try-json-codec` (the builtin `Try` had no JSON codec), `middleware-skipped-opt-speed` (a chain of
three effectful closures skipped its last step under `--opt=speed`) and
`two-guarded-routes-opt-speed` (two routes sharing a capturing middleware crashed a server at
start). Their repros and READMEs are in git at 32ebb26.

## Running them

    just compiler-bugs                                # every repro, with the fork and upstream's newest nightly
    just compiler-bugs nightly-2026-11-26-890d6c8     # with that nightly (the Justfile's roc_nightly: not downloaded again)
    ROC=…/roc test/compiler-bugs/<bug>/repro.sh

The server repros (`*-opt-speed`) build apps on `server/platform`, so its host must be built (`just
server-host`, which `just compiler-bugs` runs first) for the compiler's glue. This checkout's platform serves the pin
and upstream's main, whose glue is the same.

`stored-image-32-bit-host` and `interpreted-function-constant` show their bugs only with the
compiler built as wasm (the fork's `zig build build-wasm-compiler`, a 32-bit host whose compile-time
evaluation is interpreted), which `test/compiler-bugs/wasm-roc.mjs` runs in Node: `ROC_WASM=…/roc_build_wasm.wasm`
runs that part of the repro, and without it the repro checks natively only. Their table rows read
the pin's code (`rocx-fixes-8`) built as wasm, from the playground spike (spike/playground); no
nightly is built as wasm, so `compare.mjs` doesn't compare them. The fork tests both with that build
run in bytebox (`zig build run-test-build-wasm`).

`literal-misaligned-arm64mac-dev` links what it builds with the system's `cc`, so it needs macOS on
Apple silicon with Xcode's command line tools; elsewhere it says it was skipped.
