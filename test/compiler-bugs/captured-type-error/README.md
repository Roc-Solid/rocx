# A type error captured by a nested closure crashes the compiler with a cache

Branch `fix-captured-type-error` in the fork, two commits on `rocx-fixes-9` (965bbb31f7):
10c4090856 (a failing test), 53864a5758 (the fix).

Status: **fixed**, in the fork at `rocx-fixes-10` (db6341ee4a, D-220) and upstream since (its issue
13706, closed; nightly-2026-12-24-34a1cb1 and the pin, a37fb3d879, report the error). The program
has a real type error; the fixed compiler only reports it.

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

`./repro.sh` on rocx-fixes-8 (4abc379d9a); rocx-fixes-9 (4b0100cba0, and 965bbb31f7, the pin) answers the same:

```
check --no-cache app.roc           exit 1   1 error and 0 warnings
check app.roc                      exit 139 Segmentation fault (SIGSEGV) (in post-check boxy_lowering)
test --no-cache Clock.roc          exit 1   1 passed Compilation failed with 1 error
test Clock.roc                     exit 139 Segmentation fault (SIGSEGV) (in post-check boxy_lowering)
test Reported.roc                  exit 1   1 passed Compilation failed with 1 error
```

On the pin, `rocx-fixes-10` (db6341ee4a), every run reports the error:

```
check --no-cache app.roc           exit 1   1 error and 0 warnings
check app.roc                      exit 1   1 error and 0 warnings
test --no-cache Clock.roc          exit 1   1 passed Compilation failed with 1 error
test Clock.roc                     exit 1   1 passed Compilation failed with 1 error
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
  rocx-fixes-9 (965bbb31f7 too, checked 2026-12-02) all crash the same way. Upstream main wasn't tried.

## Why it happens

The cache isn't the cause. `roc test` with a cache builds test units, which lower every function a
module defines, so they lower `go` though nothing calls it. Without a cache, only what the expects
reach is lowered. Call `go` from the expect and `--no-cache` crashes the same way.

What breaks is in the checker (Roc's `src/check/Check.zig`). Checking reports the mismatch, then
retires what it rejected: the statement `bad = …` becomes a runtime error, and so does the use of
`bad` inside `tick`. But the closure `tick` still lists `bad` among its captures. Two things then
read that list:

- Lowering builds `tick`'s captures, and converts `bad`'s type, which is an error.
- The table of nested functions (`NestedProcSite.runtime_captures`) passes a closure's captures up to
  every enclosing function that doesn't bind them. The retired statement no longer binds `bad`, so
  the lambda handed to `run` gets `bad` as a capture of its own. Building that lambda in `go` reaches
  the error type, and `boxy_lowering` stops (a debug compiler: "an erroneous checked type reached
  Boxy lowering"; a release one segfaults).

Without the outer closure, `go`'s own lambda is the function: nothing builds it as a value, so
nothing reads the capture. Without the inner closure there is no capture list at all.

Upstream: no issue matches. #13644 (a `dbg` of an undefined name crashes `boxy_lowering`) and
#13506 (a cached `roc check` crash in `boxy_lowering` that `--no-cache` avoids) look related.

## The fix

Making a closure reads every value it captures, so a closure that captures a name that binds nothing
is a use of an erroneous name. The checker now retires such a closure too: it becomes the runtime
error where it is made, so it has no captures left for lowering to read. A name bound from it
(`tick`) binds nothing in turn, so a closure capturing `tick` is retired as well, until none is
left. That is the rule the fork's `design.md` keeps for every rejection ("Every Rejection Is
Explicit Recovery"), and the fix adds it there.

`./repro.sh` with the fixed compiler:

```
check --no-cache app.roc           exit 1   1 error and 0 warnings
check app.roc                      exit 1   1 error and 0 warnings
test --no-cache Clock.roc          exit 1   1 passed Compilation failed with 1 error
test Clock.roc                     exit 1   1 passed Compilation failed with 1 error
test Reported.roc                  exit 1   1 passed Compilation failed with 1 error
```

The fork's test, `test/cli/closure_capturing_erroneous_value/`, runs `roc test` on the bug with
nothing calling `go` and with an expect calling it, in four modes each. Five of the eight runs
crash before the fix; all eight pass after it.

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
