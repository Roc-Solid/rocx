# A mistake in a field's default crashes the compiler

Status: **fixed in the pin** (0b0b3a5d2c, D-291; its failing tests are the fork's 718e73b232), and
since D-262. Upstream's issue roc-lang/roc#14294, open; nightly-2026-12-30-86c7792 has the bug.

## In one sentence

A program with a mistake in the default of a record's field (`size : U8 ?? …`), or with a type
nobody declared in such a field, crashes the compiler (SIGSEGV in `boxy_lowering`) instead of being
told about the mistake.

## Like you're five

A form has a box that says "if you leave this empty, we write 4". Somebody wrote a nonsense word
where the 4 goes. The checker sees it and circles it in red, but the clerk who fills in the empty
boxes doesn't look for red circles: they read the nonsense word and faint. Now the clerk skips what
is circled, and the red circle is what you get back.

## What goes wrong

`Default.roc`'s default has a type error (`n + {}`), and `Undeclared.roc`'s field names a type that
isn't there:

```roc
Page := { items : List(Undeclared) ?? [], count : U64 }
```

`Sibling.roc` has a right field with a default beside the wrong one, which the fix of D-274 missed on
upstream's main of 2026-12-28:

```roc
X := { a : Undeclared ?? 1, b : U64 ?? 2 }
```

`./repro.sh` on the nightly, for each:

```
Segmentation fault (SIGSEGV) in the Roc compiler.
exit 139
```

and on the pin:

```
== roc --no-cache Default.roc
── ✗ missing method ─────────────────────────────────────────── Default.roc:3:13
── ✗ type mismatch ───────────────────────────────────────────── Default.roc:4:3
── ✗ type mismatch ───────────────────────────────────────────── Default.roc:4:7
── 3 errors and 0 warnings ───────────────────────────────────────── Default.roc
exit 1
== roc --no-cache Undeclared.roc
── ✗ undeclared type ─────────────────────────────────────── Undeclared.roc:1:24
── 1 error and 0 warnings ─────────────────────────────────────── Undeclared.roc
exit 1
== roc --no-cache Sibling.roc
── ✗ undeclared type ────────────────────────────────────────── Sibling.roc:1:12
── 1 error and 0 warnings ────────────────────────────────────────── Sibling.roc
exit 1
```

## Why it happens

The compiler writes one procedure for each default a module declares (`seedUnitWorkers` in
`src/postcheck/boxy/lower.zig`), whether or not something uses it. It did so for a default the
checker had rejected too, and that one has an error for its type, which nothing can be written for.
Rejected functions were left out already; rejected defaults weren't.

A mistake in one field's type also drops the whole record from the types a module publishes, so a
right field beside it had nothing to be written from either (`Sibling.roc`).

## The fix

A rejected default is left out as well, and so is one beside it. Nothing misses it: the checker has already replaced what
would have used it with the report.

## In rocx

Found by the move to this pin, while rocx's own code still had errors to fix: `rocx check` showed a
crash where the mistake was. rocx's records of options have a default for most fields, so an app's
author meets it soon.

Run it with `ROC=…/roc ./repro.sh` (`just compiler-bugs` runs it on a nightly and the fork).
