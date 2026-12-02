# A type error captured by a nested closure crashes the compiler with a cache

Status: **open**, in Roc. The program has a real type error; the compiler should only report it.
No fix yet.

## In one sentence

When a value whose type is an error (`5.I64 + from`, with `from : U64`) is captured by a closure
inside a closure handed to another function, checking reports the mismatch, but with a cache the
compiler then crashes in `boxy_lowering` (SIGSEGV, fault address `0x101010101010101`) instead of
stopping at the report.

## Like you're five

You write "3 apples plus 2 pears" on a note. The teacher circles it in red: you can't add those.
Then the note goes into a sealed envelope inside another envelope, and a helper who opens envelopes
later doesn't see the red circle. They try to work out the answer, and fall over.

## What goes wrong

`Clock.roc`:

```roc
Clock := [].{
	run : (U64 -> U64) -> U64
	run = |apply| apply(3)

	go : {} -> U64
	go = |{}| Clock.run(|from| {
		bad = 5.I64 + from
		tick = || bad
		tick()
	})
}

expect 1 == 1
```

`./repro.sh` on rocx-fixes-8 (4abc379d9a); rocx-fixes-9 (4b0100cba0, the pin since D-194) answers the same:

```
check --no-cache app.roc           exit 1   1 error and 0 warnings
check app.roc                      exit 139 Segmentation fault (SIGSEGV) (in post-check boxy_lowering)
test --no-cache Clock.roc          exit 1   1 passed Compilation failed with 1 error
test Clock.roc                     exit 139 Segmentation fault (SIGSEGV) (in post-check boxy_lowering)
test Reported.roc                  exit 1   1 passed Compilation failed with 1 error
```

- `--no-cache` reports the type error every time. Only the cached path crashes, even with a fresh,
  empty cache.
- `roc test Clock.roc` crashes because test units lower every function a module defines.
- `roc check app.roc` crashes though nothing calls `Clock.go`: the app imports `Clock` and calls
  into another module (`Other.twice`). If the app calls nothing from another module, the error is
  reported.
- All of these are needed: the outer closure passed to a function (`run`), and the inner closure
  capturing the badly typed value. Without the inner closure (`Reported.roc`, which returns `bad`
  instead) the error is reported. So it is too with the inner closure and no outer one, and with
  `bad : I64` annotated and `bad = from`.
- The nightlies a520eed (2026-11-18) and 890d6c8 (2026-11-26), the old pin 4674b5973d, rocx-fixes-8 and
  rocx-fixes-9 all crash the same way. Upstream main wasn't tried.

## Why it happens

Not traced. A guess: the cached path lowers modules the checker rejected, and a nested closure's
capture whose type is an error isn't skipped there, as `--no-cache` skips it. This is like
[two-formats-one-where](../two-formats-one-where/), where an erroneous annotation reached
`boxy_lowering`.

Upstream: no issue matches. #13644 (a `dbg` of an undefined name crashes `boxy_lowering`) and
#13506 (a cached `roc check` crash in `boxy_lowering` that `--no-cache` avoids) look related.

## In rocx

Found when `Time.now_millis!` returned I64 and `examples/quiz`'s `Ui/Countdown.rocx` still added
it to a U64 inside an effect, in a `tick!` closure that `set_interval!` keeps:

```roc
deadline = Time.now_millis!({}) + from    # from : U64
tick! = || {
	after = deadline - U64.min(deadline, Time.now_millis!({}))
	...
}
```

`rocx check examples/quiz` crashed for both programs instead of showing the mismatch. Fixing the
type error makes the crash go away, so no workaround stays in the code.

Run it with `ROC=…/roc ./repro.sh` (`just compiler-bugs` runs it on the nightly and the fork).
