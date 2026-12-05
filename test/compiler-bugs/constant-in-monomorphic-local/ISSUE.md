Title: Compiler segfault in boxy_lowering: a constant holding a function, read in a local function over its enclosing function's type variable

`holder` is a constant whose type is generic (`{ run : a -> a }`). Reading it inside a local function whose type mentions only the enclosing function's variable crashes the compiler.

## Repro

`Local.roc`:

```roc
holder = { run: |x| x }

outer = |other| {
	inner = |x| [other, (holder.run)(x)]
	inner(other)
}

expect outer("a") == ["a", "a"]
```

```
$ roc test Local.roc
Segmentation fault (SIGSEGV) in the Roc compiler.

Work in progress on thread <n> (main), outermost first:
  post-check    boxy_lowering
```

Expected: the test passes, as it does on nightly-2026-11-20-3b29392 (so this is a regression since then) and with `--specialize=yes`.

Compiler version:
Roc compiler version nightly-2026-12-04-d94aa74
