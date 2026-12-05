Title: Compiler segfault in boxy_lowering: a stored closure that captures a nominal type whose variable only a function field mentions

`reader` has a where clause and returns a closure that captures `holder : Holder(a)`, where `a` appears only in a function field. Storing that closure in a top-level constant crashes the compiler.

## Repro

`Capture.roc`:

```roc
Holder(a) :: { name : Str, read : Str -> a }

Rules := {}.{
	parse : Rules, Str -> Str
	parse = |_, text| Str.concat(text, "!")
}

reader : Holder(a), rules -> (Str -> a) where [rules.parse : rules, Str -> a]
reader = |holder, rules| |text| if text == "" crash holder.name else rules.parse(text)

rules : Rules
rules = {}

read : Str -> Str
read = reader({ name: "holder", read: |text| text }, rules)

expect read("a") == "a!"
```

```
$ roc test Capture.roc
Segmentation fault (SIGSEGV) in the Roc compiler.

Work in progress on thread <n> (main), outermost first:
  post-check    boxy_lowering
```

Expected: the test passes, as it does with `--specialize=yes`.

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
