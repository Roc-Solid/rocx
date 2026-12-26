# A constant in an unboxed platform Model has no instance under `--specialize=yes`

**Status: fixed upstream**, by the same fix as `weak-value-constant-instance`'s (its PR #14711): on
nightly-2026-12-26-fe36e5c and on the pin (43b7454e91, D-274), as on the pin before (a37fb3d879,
D-262), a debug build of that one too. Upstream's nightly-2026-12-24-34a1cb1 crashes on `app.roc`, `app_direct.roc`, `app_value.roc` and
`app_helper.roc` with `--specialize=no` (SIGSEGV). What follows is of rocx-fixes-5 (2dd60e319d,
2026-11-29), where it showed only with a debug build of the compiler; a release build built without
a word. rocx's own platforms box the app's model (the server's context), and there this didn't
happen.

## In one sentence

When an app's `main` is a record of functions that a platform requirement types, and the platform
passes the Model from `init` to `read` unboxed, a polymorphic constant (`empty = []`) the app reads
into that Model has no instance Monotype can find under `--specialize=yes`: a debug compiler stops at
"a read of polymorphic constant root N names no instance", and a release compiler carries on past a
state its own checks call impossible.

## Like you're five

A shop makes one copy of a toy for each box size, and writes the size on each copy's tag. When the
shop owner passes a toy straight from one shelf to another without putting it in a box, nobody
writes the size down, so when the helper later looks for the right copy, there is no tag to match.
The careful helper (a debug compiler) stops and says so; the hurried one (a release compiler) grabs
whatever is there.

## What goes wrong

`platform/main.roc` requires `main : { init : {} -> model, read : model -> U64 }` and calls
`(main.read)((main.init)({}))`, the Model unboxed (its `targets:` build an archive, so no host is
needed). `app.roc`:

```roc
app [main] { pf: platform "platform/main.roc" }

empty = []

main = {
    init: |{}| { seen: empty },
    read: |model| model.seen.len(),
}
```

`app_direct.roc` keeps the Model in a constant (`start = { seen: empty }`), `app_value.roc` adds a
`U64` field, and `app_helper.roc`, whose `init` is a top-level function, is the control.

    ROC=<a debug build of the fork> ./repro.sh

    Roc compiler version debug-2dd60e31
    app.roc         --specialize=yes exit 134 invariant violated: a read of polymorphic constant root 0 names no instance
    app.roc         --specialize=no  exit 0   0 errors and 0 warnings
    app_direct.roc  --specialize=yes exit 134 invariant violated: a read of polymorphic constant root 1 names no instance
    app_direct.roc  --specialize=no  exit 0   0 errors and 0 warnings
    app_value.roc   --specialize=yes exit 134 invariant violated: a read of polymorphic constant root 0 names no instance
    app_value.roc   --specialize=no  exit 0   0 errors and 0 warnings
    app_helper.roc  --specialize=yes exit 0   0 errors and 0 warnings
    app_helper.roc  --specialize=no  exit 0   0 errors and 0 warnings

With the pin's release compiler every build exits 0, and the specialized archive is much smaller
than the boxy one (6.8 KB against 97 KB for app.roc). Whether it computes the right thing isn't
checked here: running it needs a host.

## Why (as far as known)

Found while fixing `weak-value-constant-instance` (an app value a platform types never gets its
constant's instance in Boxy): that fix decides such a value's literal requirements where they are
reached, which Boxy and the boxed case follow, but Monotype's specialization still looks up the
constant's instance at the edge where the Model's function reads it, and with the Model unboxed
across the host boundary no edge names the root (monotype/lower.zig, `restoredConstantInstance`).

## Meanwhile

Box the Model at the platform's boundary (`Box(Model)`), as rocx's server platform does with its
context. `weak-value-constant-instance`'s platform does, with the same app: its specialized build
passes on the same debug compiler.
