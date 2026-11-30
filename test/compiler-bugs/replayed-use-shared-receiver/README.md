# A replayed use's requirement in an entry shared with another use

**Status: fixed in the fork since `rocx-fixes-8`** (D-179, fork branch
`fix-replayed-use-shared-receiver`). A bug in Roc, not in rocx. Upstream has no issue or PR for it
yet; its main (67e986d8bf, 2026-11-30) still has it.

## In one sentence

The checker refused a function whose where clause chains two methods (`a.encode` gives a value
whose own `out` method makes the result) when one body used it several times and two of the uses
passed the same value whose type wasn't known yet: "This out call is on a value of type encoded,
which never resolved to a concrete type". The bug is in Roc (its whole-use replay half-checked one
use's requirement), not in rocx; the fork's branch `fix-replayed-use-shared-receiver` fixes it.

## Like you're five

A teacher marks four worksheets that are all the same. She marks the second one carefully, then
copies its answers onto the later ones instead of working them out again. Two of the sheets are
stapled together. When she reaches the stapled pair, she copies the answers onto the first sheet,
but, since the pair is stapled, she also starts working the first sheet's sums by hand, and stops
halfway: "that one is a copied sheet, skip it". Its last answer stays blank, and she marks it
wrong. Now she never works a copied sheet by hand, stapled or not, and works the other sheet as
usual.

## What goes wrong

`Show.roc` (no platform):

```roc
Show := [].{
	Shown := [Shown(Str)].{
		out : Show.Shown -> Str
		out = |Shown(s)| s
	}

	Fmt := [Fmt].{
		encode_str : Show.Fmt, Str -> Try(Show.Shown, [])
		encode_str = |_, s| Ok(Shown("<${s}>"))
	}

	show : a -> Str where [a.encode : a, Show.Fmt -> Try(given, []), given.out : given -> Str]
	show = |value|
		match value.encode(Fmt) {
			Ok(given) => given.out()
		}

	view : { r : { a : Str, b : Str, c : Str } } -> Str
	view = |{ r }| {
		a = Show.show(r.a)
		b = Show.show(r.b)
		c1 = Show.show(r.c)
		c2 = Show.show(r.c)
		"${a} ${b} ${c1} ${c2}"
	}
}
```

`rocx-fixes-7` (a6628342f1, the pin before D-179), 4674b59, nightlies a520eed and 890d6c8, and
upstream's main (67e986d8bf, 2026-11-30) say this, where `rocx-fixes-8` has no errors:

```
── ✗ missing method ── Show.roc:28:8
This out call is on a value of type encoded, which never resolved to a
concrete type, so it has no out method.
c1 = Show.show(r.c)
```

- **Also failing:** `Imported.roc` (with `Lib.roc`): `show` in a module of its own, as the
  platform's `Html.hole` is to an app's page.
- **Controls that pass everywhere:** `NoSource.roc` (without `r.b`'s use) and `Flat.roc` (the
  record is the parameter itself, `|r|`).

The compiler is wrong here: every use is well typed (`Str` has `encode`, `Fmt` has `encode_str`,
`Shown` has `out`), and the program runs once the checker accepts it.

## Why it happens

Roc checks a constrained function's uses with whole-use replay (design.md, "Whole-use replay"): the
first use of `show` makes it replayable, the next one of a shape settles its requirements as the
source, and a later use of the same shape takes the source's settled types instead and skips its
own requirements.

1. `r.a`'s use makes `show` replayable, and `r.b`'s settles as the source (a `Str` argument).
2. `r.c`'s two uses both pass the field's type, which is still a variable when the uses copy
   `show`'s requirements. When it becomes `Str`, both uses' `encode` requirements are queued
   together, as one entry on that type.
3. The drain takes that entry's first requirement's use, `c1`, replays it from `r.b`'s, and,
   because the entry also holds `c2`'s requirement, processes it rather than skipping it
   (`beginDeferredEntryUse`, `src/check/Check.zig:55960` at the pin: `.process` for an entry not
   all the replayed use's own).
4. Processing the entry links `c1`'s deferred callables (fresh copies, a fresh `given` with its
   `out` requirement among them) and checks `c1`'s `encode` too: it picks `Str.encode`, whose own
   where clause adds a requirement `Fmt.encode_str`, a requirement of `c1`.
5. That new entry holds only `c1`'s requirements, and `c1` was replayed, so the drain skips it. The
   only thing that would have decided `encoded` never runs, and `out` is reported as called on a
   type that never resolved.

Whether it shows depends on the order requirements meet the drain, so unrelated edits flip it (a
hole fewer, a field renamed), and a module checked against cached imports can fail where a
`--no-cache` check passes. A where clause whose result is a concrete type (`a.encode : a, Fmt ->
Try(Shown, [])`, what rocx's master has) is checked fine: nothing waits on the skipped requirement.

## The fix

- Processing a queued entry leaves out the requirements of replayed uses
  (`relationsOfUnreplayedUses`); an entry with nothing else is skipped, as one holding only a
  replayed use's requirements already was.
- Linking an entry's uses passes over replayed ones (`linkEntryUses`): a replayed use's callables
  are never read.
- design.md's "Whole-use replay" says that a replayed use's requirements are skipped wherever they
  are queued.
- Tests: `src/check/test/replayed_use_shared_receiver_test.zig` (this shape, the imported one, and
  the control with no source), and `test/cli/ReplayedUseSharedReceiver.roc` on every backend.

## The other refusal is by design

Giving attributes a format of their own, beside `Html.Hole`, makes a value whose type isn't known
yet, shown in a hole and given to an attribute, need "two different, incompatible encode methods".
That one is right: a where clause gives one method name one signature per type variable, and
`a.encode : a, Hole -> …` and `a.encode : a, OtherFormat -> …` are two (the same rule as
[two-formats-one-where](../two-formats-one-where/), which upstream pins on purpose). One format
for both, with the chained `in_hole` and `fixed` methods, is the way through, and this fix is what
it needed.

## In rocx

The branch `trim-bool-attrs` (`name={value}` picks a boolean attribute or a text one by the value's
type, through `Html.Hole` and a chained `in_hole` / `fixed`) was refused in packages/admin's Cell,
Field and TablesList, examples/uptime's IncidentCard and the template app's account page. With
the fixed compiler (`rocx-fixes-8`, the pin since D-179) it checks, and it
lands with that pin (D-180).

Run it with `ROC=…/roc ./repro.sh` (`just compiler-bugs` runs it on the nightly and the fork).
