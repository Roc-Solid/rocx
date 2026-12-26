# Spike: a phone app's Roc from the air, in a WebAssembly interpreter (2026-12-26)

What came of it is D-267: the phones run every app this way. The spike's code isn't kept; what replaced
it is `native/module`, `native/bridge` and `native/core/src/machine.rs`.

Question: how much slower is an app whose Roc is downloaded and interpreted (the stores forbid
downloaded machine code), and how big is the download? The app is js-framework-benchmark's keyed
table, `--opt=speed`, 1,000 rows; medians in ms, the engine's work alone (no views, no layout).

| | create 1,000 | update every 10th | swap | select a row | geomean of 8 |
|---|---|---|---|---|---|
| native | 2.8 | 0.25 | 0.22 | 0.002 | 1x |
| native engine, Roc in wasmi | 8.8 | 0.93 | 0.75 | 0.004 | 2.7x |
| native engine, Roc in Cranelift (JIT) | 3.4 | 0.32 | 0.26 | 0.003 | 1.2x |
| native engine, Roc in Pulley | 25 | 3.0 | 2.5 | 0.007 | 6.8x |
| the browser's app.wasm whole, in wasmi | 91 | 3.2 | 2.5 | 0.054 | 17x |
| the same, in Cranelift (JIT) | 4.3 | 0.40 | 0.36 | 0.003 | 1.5x |

On the Android 16 emulator (this Mac's processor): native 4.0 / 0.34 / 0.28 / 0.004, with wasmi
10.2 / 1.04 / 0.82 / 0.007, 2.3x. No phone in the hand, and nothing on iOS, was measured. Native and both
machines sent byte for byte the same batches (38 MB, `DIGEST=1`).

- **Sizes.** Roc alone: 185 KB, 46 KB with brotli. The whole app.wasm with every engine feature:
  847 KB, 228 KB with brotli. wasmi adds 2.2 MB to the Android binary (0.7 MB gzipped).
- **Most of an interpreted app's time is the engine**, not the app's Roc (about 16%), so the engine
  stays native and only Roc is interpreted.
- **`--opt=size` is up to 9 times slower here** interpreted than `--opt=speed`, and bigger.
- **guard.c's `setjmp` saves the signal mask, a system call each time.** `_setjmp` (in the spike)
  makes rows 24% faster in the native build too on the Mac, 12% on Android. guard.c has it since: the
  server's preemption jumps to the guard only once its signal's handler has returned, the mask put back.
- JavaScriptCore without its JIT ran the whole app.wasm about 25 to 80 times slower than native.
  wasm3 (28ecb9a) refuses the module.

## The whole app: production APKs on the emulator

Two release APKs of each app, the same but for the Roc: compiled into libapp.so, or a wasm module
in the APK that wasmi runs. Android 16 emulator on this Mac's processor; `examples/board` against its
production server, and the 1,000-row table with real views. Medians of 5 (board) and 4 (table)
pairs of runs, 4 rounds each, in alternating order and only while the machine was quiet. "Tap" is the
handler, the flush, layout and views on the main thread. Both had `_setjmp`.

| ms | native | Roc in wasmi | |
|---|---|---|---|
| board: cold start, first frame | 36 | 46 | 1.28x |
| board: cold start, main thread's CPU | 35 | 47 | 1.35x |
| board: open a card, first time | 10.3 | 12.5 | 1.21x |
| board: open a card, again | 13.4 | 13.5 | 1.01x |
| board: open a board | 2.8 | 3.0 | 1.09x |
| board: back to the boards | 3.7 | 4.3 | 1.16x |
| table: create 1,000 rows | 78 | 86 | 1.11x |
| table: update every 10th | 8.9 | 9.7 | 1.09x |
| table: swap | 35 | 37 | 1.06x |
| table: select a row | 28.1 | 28.9 | 1.03x |
| table: clear | 7.1 | 7.3 | 1.03x |
| board: memory (PSS), MB | 41 | 49 | 1.21x |

The table's cold start is too noisy to tell apart (first frame 25 and 23 ms).

| | board | table |
|---|---|---|
| APK, native / wasmi | 5.70 / 8.61 MB | 4.48 / 7.21 MB |
| the same, gzipped | 3.27 / 3.93 MB | 2.74 / 3.56 MB |
| an update's download (the wasm; with brotli) | 1,577 KB; 283 KB | 192 KB; 48 KB |
