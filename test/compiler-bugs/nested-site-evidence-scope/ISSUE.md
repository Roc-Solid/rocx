Title: --opt=speed: an omitted closure default of a record built in a local function segfaults in monotype, or builds a wrong program

A record leaves out a field whose default is a closure, inside a local function that captures a variable of its enclosing function. With `--opt=speed` the compiler segfaults (`Bad.roc`), or builds a program that computes the wrong thing (`Number.roc`).

## Repro

`Bad.roc`:

```roc
Opts := { suffix : (() -> Str) ?? (|| "!") }

shout = |s| {
	wrap = |_| {
		opts = Opts.{}
		Str.concat(s, (opts.suffix)())
	}
	wrap({})
}

expect shout("a") == "a!"
```

`Number.roc`:

```roc
Opts := { f : (U8 -> U8) ?? (|n| n + 1) }

add = |s| {
	wrap = |_| {
		opts = Opts.{}
		Str.concat(s, (opts.f)(4).to_str())
	}
	wrap({})
}

expect add("a") == "a5"
```

```
$ roc test --opt=speed Bad.roc
Segmentation fault (SIGSEGV) in the Roc compiler.

Work in progress on thread <n> (main), outermost first:
  post-check    monotype
  post-check    monotype
```

```
$ roc test --opt=speed Number.roc
Roc application crashed with this message:

	invalid numeric literal

── ✗ fail ────────────────────────────────────────────────────── Number.roc:11:1

expect add("a") == "a5"
^^^^^^^^^^^^^^^^^^^^^^^

Ran 1 tests in <time>.:
…
```

Expected: both tests pass, as they do with `--opt=dev`.

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
