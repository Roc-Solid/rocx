# A `--opt=dev` archive for arm64mac puts its read-only data 4 bytes off, and a long string literal crashes the program

**Status: fixed in the fork since `rocx-fixes-7`** (D-157, fork branch `fix-macho-const-alignment`).
A bug in Roc (its dev backend's Mach-O object writer), not in rocx, reported upstream as
roc-lang/roc#13568 (open, no fix there yet). It was on the pin before (rocx-fixes-5, 2dd60e319d), the
nightly (890d6c8) and the old pin (4674b5973d); upstream's main (f79ae91d2f) has the same code.

## In one sentence

When the dev backend writes an object file for arm64mac (a platform target with
`output: Archive`, linked by Apple's linker), it puts the read-only data where the code ends,
which is a multiple of 4 but often not of 8, so every long string literal lands 4 bytes past a
multiple of 8; Roc's refcounting then looks for a literal's count in the wrong word, and the first
literal the program lets go of makes it write to a read-only page: SIGBUS.

## Like you're five

Each long word the program knows is printed on a card, and just in front of each card is a little
box that says how many people are using it (for printed cards it says "nobody counts me"). To find
a card's box, Roc walks to the card, steps back to the nearest line on the floor, and takes one more
step. The compiler laid the cards down half a step off the lines. So Roc steps back too far, lands
on the end of the card before, reads its letters as a number of people, and tries to cross one
out. The cards are printed in ink, so it can't, and the program stops.

## What goes wrong

`App.roc`, on a platform (`platform/main.roc`) whose one target is
`arm64mac: { inputs: [app], output: Archive }`, linked with `host.c` by `cc`:

```roc
main! = || {
	first = "Twenty-four bytes long: "
	second = "and a second literal, as long as you like"
	first.count_utf8_bytes() + second.count_utf8_bytes() + 1
}
```

`Shorter.roc` is the same without the `+ 1`: a few instructions less code, and nothing else.

    ROC=…/roc ./repro.sh

    App     --opt=dev   -> crashed: SIGBUS (exit 138)
                              the object: __text 0x24c bytes, __const at 0x24c
                              the program: the literals at 0x100038014, 0x100038034, 4 past a multiple of 8
    App     --opt=speed -> 66
    Shorter --opt=dev   -> 65
                              the object: __text 0x200 bytes, __const at 0x200
                              the program: the literals at 0x100038008, 0x100038028
    Shorter --opt=speed -> 65

The same with the nightly and the old pin. Under lldb:

    stop reason = EXC_BAD_ACCESS (code=2, address=0x100038028)
    frame #0: roc_builtins_decref_data_ptr + 36      ldaddal x9, x9, [x8]
    frame #1: roc__rc_decref_…                       (App's code, letting go of `second`)
    x0 = 0x100038034                                 second's bytes
    x8 = 0x100038028                                 where decref looked for second's count
    0x100038028: 0x00000000203a676e                  "ng: " (first's last 4 bytes), then half of second's count

It was met on a branch of the phone host (native/mac, gap 12 of native/README.md): 8 of
web/test/app's small apps (picks, nested, props, raw, wrapped, echo, effects, pending), built
`--opt=dev` for arm64mac and run on the Mac in the native host, crashed this way.

## Why

Three things meet:

1. A string literal of 24 bytes or more (a shorter one lives inside the `Str` itself) is read from
   the program's read-only data: a word holding its refcount, 0 for "static, never counted", then
   its bytes. `StaticStringData.build` (src/backend/dev/StaticStringData.zig:145-155) aligns each
   such backing to 8 within the section.
2. Roc's refcounting finds a value's count from its data pointer by clearing the pointer's low three
   bits (where a recursive tag union may keep its tag) and stepping back one word:
   `decrefDataPtr` and `increfDataPtr` in src/builtins/utils.zig (lines 433-444 and 487-489). That's
   right only when the data starts at a multiple of 8.
3. The dev backend's Mach-O writer lays its sections out back to back
   (src/backend/dev/object/macho.zig, `write`): `__const`, the read-only data, gets the address
   `text_size` (line 559), and its symbols (line 724) and local relocations (line 942) count from
   there, though its header asks for 16-byte alignment (line 562). arm64 code is 4-byte
   instructions, so the code's size is 4 past a multiple of 8 about half the time. Apple's linker
   keeps a section's address modulo its alignment as the object has it: App's object says 0x24c,
   so its `__const` starts at 0x10003800c in the program, and every backing is 4 bytes off.

In App, `second`'s bytes are at 0x100038034 and its count at 0x10003802c. Decref rounds down to
0x100038030, steps back to 0x100038028, and reads `first`'s last four bytes with half of the real
count: not 0, so it takes it for a live count and decrements it with an atomic add, on a read-only
page. Whether a literal crashes depends on the four bytes before its count word: padding (zeros)
passes, text crashes. That's why `first` is 24 bytes, a multiple of 8: it ends in text.

Why only `--opt=dev`: an `--opt=speed` object comes from LLVM, which places its sections where
their alignment says, and an optimized build drops the retains and releases of literals altogether
(src/lir/immortal_locals.zig). Why only archives for macOS: the dev backend's ELF objects
(arm64musl, the phone's) give no section an address, only an alignment
(src/backend/dev/object/elf.zig:612), and a `--opt=dev` executable on macOS is linked by Roc itself
(src/cli/fast_dev_link.zig), from `imageObject` (macho.zig:751) rather than `write`'s bytes; the
Echo platform and rocx's servers are built that way and haven't shown it. Of rocx's platforms only
web/platform has an archive target for macOS, arm64mac, for native/mac. x64mac archives come from
the same writer; not run here.

## The fix

In `MachOWriter` (macho.zig), one `Layout` says where each section starts: `__const` at `text_size`
rounded up to its alignment (16), with zero bytes between the two sections in the file so offsets
still mirror addresses; the debug sections after it as before; `__bss` at the end of the debug data,
rounded up too. Symbol values, the segment's `vmsize`, local relocations and `imageObject` read the
same layout. ELF and COFF had no such gap. The fork's test builds an object whose code is 12 bytes
and checks that `__const` and `__bss` start at a multiple of their alignment. With it, App prints 66:
`__const` at 0x250, the literals at …008 and …028.

## Meanwhile (on a compiler without the fix)

Build the Mac's archive with `--opt=speed`: native/android/build.sh's Mac run does (`--opt`, speed by
default). A dev build whose code happens to end on a multiple of 8 runs, which is why only some of
the apps crashed.
