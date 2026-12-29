# A number one recursive function hands another crashes the program as it runs

Status: **fixed upstream** between nightly-2026-12-26-fe36e5c, which has the bug, and
nightly-2026-12-28-23ebd0a, and so in the pin (bba6a66593, D-288). The pins of D-262 and D-274 had the
fork's own fix, which "The fix" describes. Upstream's issue is roc-lang/roc#14340.

## In one sentence

When two functions without annotations call each other and one hands the other a number written in
its body, the compiler leaves the number's type undecided, and the program stops with "dispatch on
a value that can never exist".

## Like you're five

Two friends play a game together, and one says "add this many" and holds up some fingers. Each
thinks the other knows whether they're counting apples or centimetres. Nobody ever says, and when
it is time to add, they are stuck. The rule now: whoever holds up the fingers says what they count.

## What goes wrong

`Group.roc`:

```roc
wrap = |input| again(input, 0)

again = |input, extra| {
	_ = wrap
	_ = extra + extra
	input
}
```

`wrap(5.U64)` is `5`. `./repro.sh` on the nightly says, in each of its three modes:

```
── ✗ compile time crash ───────────────────────────────────────── Group.roc:1:29
    dispatch on a value that can never exist
```

It is the same with the functions in the other order, with the number in a closure inside `wrap`, and
with it in a closure a record holds.

## Why it happens

The checker types a group of functions that call each other together, and reads `wrap`'s call of
`again` at the type `again` is still being given. So `0` has the type of `extra`. When the group's
types are settled, a number whose type one of them shows is left for that function's callers to
decide, and `again`'s type shows `extra`. But `wrap` made the number, and `wrap`'s own type doesn't
show it: no call of `wrap` can say what it is, and at run time nothing did.

## The fix

Each function's numbers are judged by that function's own type (`releaseGroupMemberLiterals` in the
compiler's checker): one its type doesn't show gets its default there (`Dec`), as it would if the
function were alone. A number the function's own type does show stays its callers' to decide.

Run it with `ROC=…/roc ./repro.sh` (`just compiler-bugs` runs it on a nightly and the fork).
