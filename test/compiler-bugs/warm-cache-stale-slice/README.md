# A module checked from the cache, and a list that moved under a loop

**Status: fixed in the fork since `rocx-fixes-8`** (D-179, fork branch `fix-warm-cache-stale-slice`).
A bug in Roc, not in rocx. Upstream's issue is roc-lang/roc#14887, open (#13712 before it, closed);
its main (c54e76d9e5, 2026-12-30) still has it.

## In one sentence

`roc check` refused a well-typed module when it reused that module's canonicalized cache entry (a
second program sharing the module byte for byte, or the same program after a module it imports
changed): "This in_hole call is on a value of type encoded, which never resolved to a concrete
type". A loop in the checker read a slice of the type store's constraint list while the work it
did appended to that list, and a module loaded from the cache starts that list with no room, so it
moved and the loop read freed memory. The bug is in Roc; branch `fix-warm-cache-stale-slice` fixes
it.

## Like you're five

You copy names off a list on a whiteboard, one at a time, but for each name you also add a line at
the bottom. When the board is full, a helper copies the whole list to a bigger board and wipes the
old one. You keep reading the old board, which is now smudged, and skip a name. A fresh board is
big enough that this never happens in a small class; a board brought from the cupboard (the cache)
has no spare room, so it does. Now you look at the current board each time you read a name.

## What goes wrong

`shared/` holds `Main.roc`, `Cell.roc` and `Lib.roc`; `a/` and `b/` each add a `Dep.roc`, which
`Lib` imports, and `b`'s has one function more. `repro.sh` makes the two programs and checks them:

```roc
show : a -> Lib where [a.encode : a, Lib.Hole -> Try(given, []), given.in_hole : given -> Lib]

view = |{ cell }| {
	shown =
		if cell.code {
			Lib.show(cell.text)
		} else if cell.utc {
			Lib.show(cell.text)
		} else {
			Lib.show(cell.text)
		}
	if cell.href.is_empty() shown else Lib.text("x")
}
```

- Each program alone passes, with or without a cache.
- Checked one after the other with one cache, the second is refused at `Cell.roc:14`, in either
  order. `rocx-fixes-7` (a6628342f1, the pin before D-179), the old pin 4674b5973d and the
  nightlies a520eed and 890d6c8 all do it; upstream's main (67e986d8bf) fails the fork's compiler
  test the same way.
- The same happens with one program: check it, add a function to `Lib` (or to `Dep`), check again.

This is how rocx met it on branch `trim-bool-attrs`: an app's server program and its browser
program import the same component (`examples/hello`'s copy of admin's `Cell.rocx`, or
`packages/admin`'s `Cell` in `examples/uptime`), and `server/platform`'s `Html.roc` is a byte copy
of `web/platform`'s, but their `Host.roc` differ. `rocx check` checks both with one cache, so
whichever came second failed. rocx is right to share the cache: the bug is in Roc.

## Why it happens

- `Cell`, `Lib` and the platform modules each have a cache entry for their canonicalized form,
  keyed by their own source alone, so the second program loads `Cell`'s from the first. Its
  checked entry doesn't match (`Lib`'s interface differs through `Dep`), so `Cell` is checked again
  from the loaded form.
- The uses of `show` after the first defer copying their requirement callables until the drain
  needs them (design.md, "Deferred requirement callables"). All three pass `cell.text`, so their
  `a.encode` relations wait on that field's type and reach the drain as one entry.
- `linkEntryUses` (`src/check/Check.zig`) links each use of that entry, looping over
  `sliceStaticDispatchConstraints(entry.constraints)`. Linking a use copies its requirements,
  which appends to the same constraint list.
- A freshly canonicalized module's type store starts with room for the module, so the list seldom
  moves inside that loop. One loaded from its cache entry starts with none and grows by doubling:
  here it moved while the entry's first use was linked, and the rest of the loop read freed memory
  (a debug build reads `0xbdbdbdbd` as the next callable). The last use wasn't linked there; its
  relation was processed with its callable still a placeholder, and the `in_hole` requirement on
  the copy linked in the middle of it was never resolved.

## The fix

`linkEntryUses` reads the entry's constraints with `iterStaticDispatchConstraints`, which reads the
list as it is at each step (the store's own comment says to use it when the loop may append). A
test in `src/compile/coordinator.zig` builds an app on the echo platform, adds a function to `Lib`,
builds again with the same cache, and compares the reports with an uncached build's.

It came with 35433dc6e4 (2026-10-05, "Defer copying a replayable use's requirement callables until
something reads them"). Upstream has no issue or PR for it.

## Checked

- **`repro.sh`:** with `rocx-fixes-7` (a6628342f1), the old pin 4674b5973d and the nightlies
  a520eed and 890d6c8, "a, then b: b" and "b, then a: a" exit 1 and the other four checks exit 0.
  With a release build of `fix-warm-cache-stale-slice` (rocx-fork-4abc379d9a, both fixes, the pin
  `rocx-fixes-8`) all six exit 0.
- **The compiler test** fails at the first commit of both branches (the warm build reports the
  missing method; the cold and the uncached builds have no errors) and passes at the second.
- **Suites (`zig build run-test-zig-module-compile run-test-zig-module-check`):** both pass on
  `fix-warm-cache-stale-slice`; on `fix-warm-cache-stale-slice-main`, 2759 of 2759 checker tests
  and 1287 of 1287 compile tests pass.
- **rocx, branch `trim-bool-attrs`, with rocx-fork-4abc379d9a** (its worktree's own `.tools`):
  - The reproduction that found it (`roc check` of `examples/hello`'s server program, then its
    browser program, one cache, and the other order): both pass.
  - `bin/rocx check` on the 13 tracked examples and the 11 package examples (`packages/*/example`;
    the branch has no `packages/admin/example`), one cache for all: every one passes cold, warm,
    and again with only the canonicalized entries kept. With rocx-fork-e4b6606719 (the replayed-use
    fix alone), `examples/hello` and `examples/uptime` fail, cold and warm: their browser program,
    checked after their server program, at `Cell.rocx`.
  - `templates/app`: `ROC=… node --test test/new.test.mjs test/install.test.mjs`, 12 of 12 pass
    (after `just server-host web-host` in that worktree).

Run it with `ROC=…/roc ./repro.sh` (`just compiler-bugs` runs it on the nightly and the fork).
