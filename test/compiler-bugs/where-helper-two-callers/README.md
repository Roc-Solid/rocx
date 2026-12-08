# Two callers of one where-constrained builder crash the type checker

Status: **open**, in upstream's nightly-2026-12-04-d94aa74 and in the pin, `rocx-fixes-10`
(db6341ee4a). Not yet reported upstream, and no fix in the fork.

## In one sentence

In `Actor.roc`'s shape (D-237, D-239), two functions of a type's block, `method` and `urgent`, each
with the same where clause, both building a method whose closure calls `turn!` (also constrained by
it), crash `roc check` (SIGSEGV, while type-checking the module), with or without a cache.

## Like you're five

Two children each ask the same teacher the same question at the same moment. The teacher should
answer both; instead she falls over.

## What goes wrong

`Actor.roc` here is the platform's module cut down until any smaller version either stops crashing
or stops checking clean once `urgent` calls `method`: a kind (`kind.Kind(key, state)`), a key
(`key.Keyed`), `Me` with an `after!`, `Method` with a `tell_after!`, and `method` and `urgent`
both calling `made`, which builds the method's closure over `turn!`. `ActorTimers.roc` stands in
for the platform's module. `./repro.sh` checks it (a crash), then the same module with `urgent`
calling `method` (no errors).

Writing the closure in `method` and in `urgent` each, without `made`, crashes the same way. With
only one of them (before D-239 added `urgent`), it checks.

## The workaround

`urgent` calls `method` and takes its turn, in the urgent lane:

```roc
urgent = |name, step!| {
	Actor.Method.({ run!, .. }) = Actor.method(name, step!)
	Actor.Method.({ name, lane: Urgent, run! })
}
```

## The fix

Not found yet: the crash is in the checker, and needs a debug compiler's stack to place.
