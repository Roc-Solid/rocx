# One runtime for every front end: what the spike showed (2026-11-29)

The maintainer asked for this spike: build all of `spike/one-engine/PLAN.md` at once, on a branch, to see the finished shape before deciding on the real merge. Five workstreams built it in parallel (core, browser, server, iOS, conformance). The integration merged them into `spike-one-runtime`, then ran a second round of fixes and measures. Nothing went to master and nothing was pushed. Each workstream's design, how to run it again, and its gaps are in `notes/<workstream>.md`.

**In short.** One Rust engine (`engine/`, the crate `rocx-engine`) now runs an app's pages everywhere:
- in the browser, as part of the app's wasm, with `web/engine.js` applying its changes to the page;
- on Android and iOS, under `rocx-native`'s renderer, each with a thin shell;
- on the server, in a server mode that writes the HTML.

`web/runtime.js` and the server's `signals.rs` are no longer used. The four examples and the docs site work on every target. Every browser suite passes. The server's output is byte for byte master's, and it renders a little faster. The cost is in the browser: each app downloads about 140 KB more with brotli (1.4x to 3.5x master's), and js-framework-benchmark is 10% slower. Making rows is now within 1 to 4% of runtime.js; clearing rows is 1.8x.

## The landing (2026-11-29, afternoon)

The maintainer then decided (MERGE.md beside this file): do the size work and fix clearing rows
first, land it all at once with no flag (runtime.js and signals.rs gone), keep the iOS shell as it
is, keep the rewritten tests, and leave a phone's focus after a navigation as it is. Master was
merged in (D-149 to D-157), three workstreams did the size work, the clearing fix and the docs
(D-158), and the integration merged them and made `one-runtime-landing`: master's head plus the
change as nine commits, with none of the spike's history. Since the spike's report below:

- **Download per app** (brotli, against master's runtime.js; `benchmarks/measure/download.mjs`):

  | App | master | the whole engine (the spike) | landed | |
  |---|---|---|---|---|
  | hello | 56.0 KB | 197.0 KB | 135.0 KB | 2.41x |
  | tasks | 182.4 KB | 320.3 KB | 287.7 KB | 1.58x |
  | board | 224.5 KB | 364.2 KB | 345.9 KB | 1.54x |
  | journal | 136.0 KB | 277.8 KB | 235.0 KB | 1.73x |
  | docs site | 368.3 KB | 504.0 KB | 493.5 KB | 1.34x |

  Each app's wasm is built with only the engine features its code uses and start.js shaken to what
  that wasm reaches (start.js 13.2 to 21.8 KB, where runtime.js and start.js were 30.3 to 41.1).
  The clearing work's sweep, idle callback and allocator add about 5 KB an app over the size work
  alone. opt-level z (16% smaller, about 10% slower) wasn't taken; it waits on the maintainer.
- **js-framework-benchmark** against runtime.js (`benchmarks/measure/jsbench.mjs`, two rounds of 10,
  load 1 to 3 for most of it):

  | | runtime.js | the engine before (the spike) | landed |
  |---|---|---|---|
  | CPU geomean | 26.9 ms | 1.10x | 24.7 (0.92x) |
  | create 1,000 / 10,000 | 33.1 / 357.9 | | 29.3 / 299.8 (0.88x, 0.84x) |
  | replace 1,000 / append 1,000 | 36.7 / 37.7 | 1.13x / | 32.6 / 34.9 (0.89x, 0.93x) |
  | partial update | 17.3 | | 22.1 (1.28x) |
  | select / swap / remove | 6.8 / 21.7 / 12.2 | | 6.2 / 16.8 / 11.8 (0.92x, 0.78x, 0.97x) |
  | clear 1,000 | 14.6 | 1.8x | 12.3 (0.84x) |
  | memory: ready / 1,000 rows / after 5 create-and-clear cycles | 1.1 / 4.6 / 1.9 MB | 3.1 after cycles | 0.8 / 2.8 / 1.0 MB |

  Partial update's mean is 3 of a round's 10 samples at about 42 ms, where the rest take 15
  (runtime.js 17): something lands inside those under the runner's 16x slowdown (the idle sweep, a
  GC, memory growing), not yet found (TODO.md). The clear workstream's own run had swap 1.09x and
  remove 1.05x; this one 0.78x and 0.97x.
- **The server**: still byte for byte master's (103 pages of hello, tasks, journal and board, signed
  out and in, linked with master's host and this one: `test/conformance/compare-hosts.sh`); the
  release server is 832 KB bigger (hello: 9.46 MB against 8.61).
- **Fixed in the integration**: `enhanced:src` in the browser (D-125), which the switch from
  runtime.js had lost (another photo kept the last one's copies; a page reached in place got none
  from its document); and, a bug of D-156's on master too, a phone applying a `<head>` stylesheet
  meant for print (examples/journal's print.css on Android).
- **The suites, on the merged tree**: just check; just test-rocx (test/*.test.mjs 169 of 170, the
  Postgres one skipped there and passing alone with a database; roc test 379 and every package's);
  just test-web (131 of 132, the dev-rebuild timing test passing alone); just test-server (server/test
  246, 11 skipped as before; packages 201; templates 42); just examples (all 12) and just
  examples-release (all 23, 234 tests); tasks and journal in Gecko (20, 21), board 21 in its own two
  browsers; the docs site in Gecko and Chromium by script; conformance 26 pages, the same 19 steps
  differing as before (comment labels, a phone's focus), none failed; cargo: engine 23 and 26,
  rocx-native 82, web/memory 3, server/host 32. On my own emulator and simulator, hello, tasks, board
  and journal: taps counted, a task added, a board joined and opened live, a post applauded.
- **Kept on master** of this folder: this report and MERGE.md. The conformance suite is
  `test/conformance/` (`just conformance`; its reference is runtime.js from master's last commit
  before D-158), beside the server's byte comparison and the phone drivers; the measuring scripts are
  `benchmarks/measure/` (`just measure`). The workstreams' notes, results and screenshots stayed on
  the local branch `spike-one-runtime`; what they found is here and in D-158.

## The done bar, item by item

| Item | Status | Evidence |
|---|---|---|
| hello, tasks, board and journal in the browser (Chromium and Gecko) | **Met** | Their own suites on the merged tree: tasks 20/20 in each browser, journal 21/21 in each, board 21/21 (it drives both browsers). hello by script in both: hydrates strictly, the button counts, nothing logged. Run again after round 2's engine changes, all passing |
| … on Android (the emulator) | **Met** | Every page shown, styled. hello counted three taps; in tasks a list opened and a task was added; board joined as Cyd and opened a board with its live stream; journal opened a post and Applause went from 12 to 13. hello and tasks driven again after round 2's changes |
| … on iOS (the simulator) | **Met, simulator only** | The same pages and flows; hello and tasks again after round 2. Taps go through the shell's own hit test, not real touches |
| the docs site hydrates and works in the browser | **Met** | site/test 51/51 in Chromium: every page hydrates strictly, the demos work, an in-place navigation gives the same bytes as a load. In Gecko: hydrates strictly, the counter counts, navigation in place and back work |
| the server renders with the engine, byte for byte master's | **Met** | The same app linked with master's server host and with the engine's: all 101 pages reachable by links in hello, tasks, journal and board (with and without a session) are identical. The deploy builds give the same HTML on the 8 example pages that were timed. The site's 3 timed pages differ only in what each build measures about itself. The server workstream compared 173 pages on its own branch, all identical |
| web/test, site/test, test/e2e and server/test run, pass rates reported | **Met** | The table below |
| REPORT.md and screenshots of the same pages on the three front ends | **Met** | This file and `shots/integrated/`. The browser pictures are pixel for pixel master's, so they weren't committed twice |

## The suites, on the merged tree

Each run alone, on a quiet machine.

| Suite | Passed | Failed | Skipped | Note |
|---|---|---|---|---|
| web/test/platform | 53 | 0 | 0 | Its runtime.js-specific checks now check the engine (below) |
| web/test/navigation | 27 | 0 | 0 | runtime.js's formKey unit test moved to the engine's cargo tests, with the same cases |
| site/test | 51 | 0 | 0 | |
| test/e2e | 14 | 0 | 0 | Its 9 pages byte for byte against the native server |
| server/test (own Postgres database) | 244 | 0 | 11 | Round 1. Skipped: needs the internet (1), needs S3 (8), two browser tests that run only on SQLite and passed there |
| conformance (26 pages, step by step) | 23 phone engine, 24 browser engine | 3 and 2 | 0 | untracked and alone differ only in comment labels: runtime.js's own mount writes other labels than the server, and both engines write the server's. On a phone nothing focuses `<body>` after a navigation (by design, below) |
| the examples' own suites | 102 | 0 | 0 | tasks and journal in Chromium and Gecko, board in both |
| cargo: engine (two feature sets), rocx-native | 21, 24, 76 | 0 | 1 | the skipped test was skipped before |

The five tests that read runtime.js's internals were rewritten against the engine, each keeping what it checks. Three of them then found real engine gaps, fixed in round 2:
- live text holes made comment markers where no server wrote the page;
- the observer wasn't told when a markup hole was rebuilt;
- a dev build didn't warn of a read in a component's body.

Two assertions now expect what the engine does:
- the observer reports a toggled row after the batch is applied;
- a boundary that failed on the server is claimed with nothing patched (runtime.js rebuilt it).

Also fixed since the workstreams' last runs: `<head>` tags doubled after a navigation, D-079's refused names, `Browser.focus!` on phones, and two conformance harness errors (the browser engine had been loading every nav document whole, because the documents came from another build; and the space before `<html>`).

## Size and speed against master

Master's `web/`, `signals.rs` and the four examples are the same as at the spike's fork point, so the fork point's builds stand in for master.

**Browser download** (the page's own files, brotli 11; round 2 added 169 bytes of wasm and 240 of JavaScript):

| App | master | engine | |
|---|---|---|---|
| hello | 56.0 KB | 195.5 KB | 3.5x |
| tasks | 182.7 KB | 318.9 KB | 1.75x |
| board | 224.7 KB | 362.4 KB | 1.61x |
| journal | 135.9 KB | 276.3 KB | 2.03x |
| docs site | 367.4 KB | 502.2 KB | 1.37x |

- The engine adds about 140 KB with brotli (about 470 KB raw) of wasm to every app.
- The JavaScript shrinks: 22 KB against runtime.js's 30 to 41 KB.
- A smaller compiler setting (opt-level z) would cut the wasm by 15% but cost 10% speed; it was tried and put back.
- Since D-148 these files are cached, so this is a first visit's cost.

**js-framework-benchmark**: three entries in one session, quiet machine, headless Chrome 158, 10 iterations:

| | runtime.js | engine before round 2 | engine |
|---|---|---|---|
| CPU geomean | 26.2 ms | 30.7 (1.17x) | 28.8 (1.10x) |
| create 1,000 / 10,000 | 32.6 / 341.1 | 35.5 / 372.0 | 33.1 / 345.2 |
| replace 1,000 / append 1,000 | 36.3 / 37.3 | 43.8 / 43.7 | 40.9 / 38.8 |
| partial update / select / swap / remove | 17.4 / 6.7 / 18.9 / 13.0 | 17.7 / 7.6 / 19.2 / 14.3 | 17.5 / 6.8 / 19.1 / 13.7 |
| clear 1,000 | 13.6 | 25.8 | 24.3 (1.8x) |
| memory with 1,000 rows | 4.6 MB | 3.6 | 3.1 |
| memory after 5 create-and-clear cycles | 1.9 MB | 4.0 | 3.1 |
| ready to use, cold | 248 ms | 821 | 815 |

- Making rows got 6 to 11% faster in round 2, because a row's text holes no longer carry comment markers. It is now within 1 to 4% of runtime.js; replace is 1.13x.
- Clearing is still 1.8x: the engine disposes each row's computations and frees each node, telling the page once per node.
- The cold load is the bigger download, which the benchmark's server compresses as it sends it; a static host with precompressed files would show less.
- Wasm memory isn't given back after create-and-clear cycles.

**Server render time** (median at the client, the two servers taking turns, load about 2):

| Pages | Engine against master |
|---|---|
| hello | 0.98x |
| tasks, 2 pages | 0.93x to 0.94x |
| board, 2 pages | 0.90x to 1.01x |
| journal, 3 pages | 0.92x to 0.93x |
| site `/`, `/components`, `/routing` | 0.81x to 0.83x (3.69 → 3.05 ms, 28.04 → 23.18, 11.88 → 9.67) |

- Under heavy load, the server workstream measured the whole site at 0.46x, with no page slower.
- The release server binary is 765 KB bigger (hello: 9.33 against 8.56 MB), because the whole engine is linked in.

**Phones:**
- APKs: hello 2,480 KB, tasks 3,508, board 4,840, journal 3,112.
- iOS debug executables: 17.0 to 19.5 MB; a release hello is 2.3 MB.
- iOS: the first page arrives and mounts in 6.5 to 13.7 ms (debug); a tap is handled and drawn in 0.7 to 3.4 ms (debug) and 0.4 ms (release).

## How each target behaves

- **Browser.** Roc's calls to the runtime are plain Rust calls inside the wasm. engine.js is about 3,000 lines, against runtime.js's 6,856. It hydrates by matching the engine's fresh render to the server's page. It also does events, fetch and streams, history, transitions, glides, drags, View Transitions, prefetch, the document cache and focus after navigation. The tests render pages in Node with the engine's server mode, so runtime.js's Node renderer is gone too.
- **Server.** Pages render in the engine's server mode: each part runs once, nothing is tracked. A writer walks the engine's document and writes exactly what signals.rs wrote. signals.rs (1,680 lines) is deleted. The server keeps its own per-request memory; phones and the browser keep rocx-memory.
- **Android.** The existing Kotlin shell over rocx-native. Every page is styled now, because the server's `<NoHydration>` regions (with the stylesheet link) are read in. Missing:
  - SVG files shown as images;
  - board's selected-colour ring.

  Also, an APK reads from the address it was built with, not the one it was started with.
- **iOS.** A new shell in Rust and objc2: no Swift, no Xcode project. It uses the Mac's arm64 Roc build, relabelled for the simulator, with CoreText for text, Core Animation for paint, and the display link for frames. It runs the same flows as Android. Missing: SVG images, and one emoji glyph.
- **After a navigation**, the browser focuses `<body>`'s start, as runtime.js did. A phone doesn't: its shells focus an `[autofocus]` field as they create it, and focusing a container would make Android's ScrollView follow it.

## The gaps

1. **Download size**: 1.4x to 3.5x master's. Not tried yet: building in only the engine features an app uses, keeping Rust's formatting code off hot paths, wasm-opt.
2. **Browser speed and memory**: 1.10x on the benchmark; clearing rows 1.8x, replacing 1.13x; memory isn't given back after create-and-clear cycles.
3. **Browser details**: files a handler names are kept by URL (the newest 256), not released with their owner.
4. **Server**:
   - the engine's server mode has no tests of its own beyond the writer;
   - a few cases where it differs from signals.rs were found by reading the code (a repeated key in a list, a failing selector, two error messages); none occurs in the site or examples;
   - the binary is 765 KB bigger.
5. **iOS**:
   - simulator only, no real touches yet;
   - not built yet: video, the file picker, date fields, page and element halves, Browser.call! halves besides the clipboard, SVG images, CSS filter, sticky, on:scroll, double-click, `:active`, sign-in through a browser tab;
   - no device build yet: it needs signing, HTTPS by rustls, and a fork target;
   - no `rocx build --ios` or `rocx dev --ios`;
   - the keyboard doesn't scroll the focused field into view.
6. **Android**:
   - SVG images;
   - board's colour ring;
   - the built-in address;
   - the emulator was driven by adb taps, not a person.
7. **Conformance** doesn't yet cover channels, actions, drags, glides, fades, scrolling, or a page that makes the engine focus something.
8. **Not built**: a flag to choose runtime.js or the engine (the spike switched outright); rocx-memory frames per engine; phone messages carrying the engine's instance number.
9. **Docs**: DECISIONS.md, the READMEs' layout sections, spike/native-apps/README.md's paths and agents/ are not updated.
10. **Found on master along the way**:
    - the docs site's site.js throws `ms.toFixed is not a function` after an in-place navigation once a demo was used (master's runtime.js does the same);
    - Roc's dev backend crashes 8 test apps on the Mac (a known Roc bug) and has no repro in test/compiler-bugs/;
    - the spike brief's first commit (d8f1e31), and the diff that removed it, contain an absolute home-directory path. The file itself is fixed, but that history must be rewritten if this branch is ever pushed;
    - navigation.test.mjs's check that focus lands at `<body>`'s start passes even when nothing focuses it, because a clicked link that leaves the page leaves the focus there too.

## What the real merge would still take

Master has moved: D-149 to D-156 changed native/core by about 2,150 lines, including code the split moved to `engine/`. Each phase starts by bringing that across.

| Phase | In the spike | Left to do | Size |
|---|---|---|---|
| 0. Conformance | 26 pages, three targets | channels, actions, drags, glides, scrolling; a CI run | days |
| 1. Split into rocx-engine and rocx-native | done; Android and the Mac runner behave as before | redo it on master's native/core, check Android again, docs | 1 to 2 days |
| 2. iOS | four apps in the simulator | fork iOS targets, rustls on both phones, signing and a device, `rocx build/dev --ios`, gap 5 | weeks |
| 3. Browser on the engine | switched outright; every suite passes | a flag or a decision to switch; then size, the clear path, memory | weeks, mostly size |
| 4. The switch | tests already render through the engine | delete runtime.js once the size bar is met | a day after 3 |
| 5. Server | done, byte for byte, faster | server-mode tests, a slimmer build, tests for gap 4 | days |

Phases 1 and 5 change nothing a browser receives, so they can land before any browser decision.

## Decisions for the maintainer

Needing your choice:
1. **Size bar for the browser.** Switch at about +140 KB brotli per app, or only after size work brings it under a target you set?
2. **Speed bar.** Accept 1.10x on the benchmark (rows within 1 to 4%), or fix clearing (1.8x) and replacing (1.13x) first?
3. **Land phases 1 and 5 now** (the split, and the server on the engine: byte for byte, faster, 765 KB bigger) with no browser change, or keep signals.rs?
4. **A flag or a straight switch** for the browser?
5. **iOS's shape.** A Rust and objc2 shell plus a fork change for real iOS targets? And iOS before or after the browser switch?
6. **The rewritten tests.** They now check the engine's equivalents (an observer op, a template-refusal hook, a Rust formKey test). Keep them that way, or drop the runtime.js-specific ones?
7. **Focus after a navigation on phones.** Leave it as is, or move a phone's focus somewhere (accessibility focus, say)?

With an obvious fix:
8. Fix site.js's navigation watcher on master.
9. Add a repro of the dev backend crash to test/compiler-bugs/.

## Checked again after the run (2026-11-29, morning)

Re-run outside the workstreams, on spike-one-runtime at a0f66d5, on a quiet machine:

- **The server, byte for byte:** the four examples linked with the fork point's host (signals.rs;
  master's `web/`, `signals.rs` and these examples are unchanged since) and with this tree's
  (`integration/compare-hosts.sh`), every page reached by links compared (`server/compare.mjs`):
  hello 1, tasks 26, journal 68, board 2 signed out (with its static files, so start.js's `?v=`
  too): all 97 identical. Board's signed-in pages weren't reached this time (the join post didn't
  sign in); the integration's run had them identical.
- **test/e2e** 14/14; **web/test/platform and navigation** 80/80.
- **examples/tasks** 20/20 in Chromium and 20/20 in Gecko (`ROCX_TEST_ENGINE=gecko`).
- The contact sheets (`shots/integrated/sheet-*.png`) show the same pages on the four targets; the
  phones' missing SVG images (journal's logo and a post's picture) and board's colour ring show
  there, as listed.

## Where things are

- `test/conformance/`: the conformance suite (`just conformance`), the server's byte comparison
  (`compare-hosts.sh`, `compare-server.mjs`) and the phone drivers (`android.sh`, `ios-steps.sh`).
- `benchmarks/measure/`: the downloads, render times, js-framework-benchmark runs and screenshots
  of two trees side by side (`just measure`).
- The workstreams' notes (`notes/*.md`), the measured results, the compared pages and the
  screenshots this report cites were on the spike's own branch and aren't on master.
