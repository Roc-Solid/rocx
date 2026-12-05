Title: Compiler segfault in boxy_lowering on a use of a function whose where clause asks one type for two methods of one name

`both`'s where clause asks `a` for two formats' `read` methods, which no type can have. That is a type error, and with no use of `both` it is reported as one. With a use at a type that has one of the two, the compiler crashes.

## Repro

`TwoFormats.roc`:

```roc
TwoFormats := [T].{
	Left := [L].{
		a.Readable : where [a.read : Left -> a]
	}

	Right := [R].{
		a.Readable : where [a.read : Right -> a]
	}

	both : {} -> a where [a.Left.Readable, a.Right.Readable]
	both = |{}| crash "never called"

	read : TwoFormats.Left -> TwoFormats
	read = |_| T

	thing : TwoFormats
	thing = TwoFormats.both({})
}
```

```
$ roc check TwoFormats.roc
Segmentation fault (SIGSEGV) in the Roc compiler.

Work in progress on thread <n> (main), outermost first:
  post-check    boxy_lowering
```

Expected: the type error reported ("requires its type to have two different, incompatible read methods"), not a crash.

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
