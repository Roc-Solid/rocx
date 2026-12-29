# A specialized build crashes now and then when it has more than one worker

Status: **fixed in the pin** (bba6a66593, D-288; its failing test is the fork's 8783318e7d), and since
D-262. Upstream's issue is roc-lang/roc#14541. Its PR #15112 fixed one of the two memos, so `Jobs.roc`
passes on nightly-2026-12-28-23ebd0a too; the fork's test, with more types and constants, still
crashes there.

## In one sentence

A program built with `--specialize=yes` (every release build of a page) crashes the compiler
(SIGSEGV in `post-check monotype`) in some runs and not in others, when two of its functions use the
same method of the same type and two workers happen to meet over it.

## Like you're five

Several cooks share one notebook. The first writes "the sauce is in the blue bowl" the moment they
think of it, before the sauce is made. A second cook reads that and pours from the blue bowl. If the
first was quick there is sauce in it; if not, the bowl is empty and everything goes on the floor.
Now a cook writes down only what is ready for anybody to use.

## What goes wrong

`Jobs.roc` has 24 constants of one type, each leaving out the field with a default:

```roc
Job := { allowed : Set(List(Str)) ?? Set.from_list([["ls"]]), name : Str }

audit = Job.{ name: "audit" }
```

`./repro.sh` on the nightly:

```
--jobs=1: 10 of 10 right
--jobs=8: 0 of 10 right
```

A run that fails says:

```
Segmentation fault (SIGSEGV) in the Roc compiler.
```

and on the pin both lines are `10 of 10 right`. A compiler built for debugging says what is wrong:
"a recorded target substitution was consumed before its body committed".

## Why it happens

A worker writes one function after another, and hands each to a coordinator, which takes them into
the program in order. While it writes one, it remembers which method was picked for each use
(`site_evidence_memo` and `resolved_callable_vectors` in `src/postcheck/monotype/lower.zig`), so that
the next function with the same use needn't work it out again. What it remembered could hold types
that belong to the first function, and those can be read only once the coordinator has taken that
function in. Whether it had by then was a matter of timing.

## The fix

What a worker remembers from one function for the next is only what means the same in both. The rest
is worked out again. The compiler already had that rule, for the functions it lets a worker begin
early; the two memos didn't follow it.

## In rocx

Found by `just examples-release` in the move to this pin: `examples/plate`'s page crashed the
compiler in about one build of four. A record of options with a default for a `Set` or a `Dict` is
all it takes, and a build that fails one time in four is the kind of bug an app's CI meets first.

Run it with `ROC=…/roc ./repro.sh` (`just compiler-bugs` runs it on a nightly and the fork).
