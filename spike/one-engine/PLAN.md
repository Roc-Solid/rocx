# One runtime for every front end: the plan (2026-11-29)

The goal (the user's, 2026-11-29): the browser, Android and iOS share their runtime's code. One
engine, in Rust, holds what every front end does the same way: signals, memos, effects, the
document, and the app's logic (navigation, actions, channels, what a transition decides). Each target
keeps only what is its own: the browser its DOM and its APIs; a phone its views, its text, its frames
and its touches.

`REPORT.md` beside this file (2026-11-26) is the investigation: what each part takes to move, and
how hydration, events and the server are done. This file is the order of the work, rewritten for
the front ends first, after D-137 to D-143 made the phone's engine much larger. Its open questions
are at the end.

## Today

| | What it is | Lines |
|---|---|---|
| Browser | web/runtime.js does everything; web/host passes Roc's 67 hosted calls on to 70 JavaScript functions | 6,845 JS, 890 Rust |
| Phones | native/core: the reactive engine (runtime.js's, ported function by function) about 6,900; navigation and network about 2,800; what a browser does itself (form controls, page halves, media) about 1,800; the native renderer (CSS, Taffy's layout, motion, SVG) about 9,900. Android's shell: JNI 617, Kotlin about 4,000 | about 22,100 Rust |
| Server | server/host/src/signals.rs renders a page once to HTML, code of its own | 1,677 Rust |

Shared already: rocx-memory (D-091), the hosted functions' ABI file (one generated file, used by
both web/host and native/core), and the platform's Roc modules. runtime.js's rules are written twice,
in JavaScript and in Rust; iOS would make it three times if it isn't shared.

## The shape

```
Roc app (web/platform's Host.roc)
    |
rocx-engine: Rust, no_std + alloc, one thread, no OS calls
    signals, memos, effects, owners, <Loading>/<Errored>, rows, templates,
    the markup's reader, the document, navigation/actions/submissions/channels,
    transitions' and glides' decisions, events' dispatch, head tags
    -> the document's changes as ops; effects asked of a Platform trait
    |
    +-- the browser: a JavaScript applier (about 1,000 to 1,500 lines): ops into the DOM,
    |   hydration's cursor, events (cancelled or not, at once), fetch and streams, history,
    |   element.animate, View Transitions, drags, observers, popover
    |
    +-- rocx-native (Rust): the CSS cascade, Taffy's layout, motion, SVG, HTTP with cookies
          +-- Android: JNI, and Kotlin applying the views' ops
          +-- iOS: objc2 (or Swift) applying the same ops, CoreText measuring text,
              CADisplayLink's frames
```

- **The Platform trait** is where the engine asks for what isn't its own: a request and a stream,
  a timer, the clock, history, storage, a log line, focus and scroll, measuring, `Browser.call!`'s
  other half. Phones implement it in Rust (threads are fine there, outside the engine); the browser
  in JavaScript. Today's engine starts OS threads and reads `SystemTime` itself, which panics on
  wasm32: that moves behind the trait.
- **Two kinds of ops.** The engine says how the document changed (spike/wasm-engine's ops: create,
  set, children, free, template, clone, replace, clear). The browser applies those to the DOM.
  rocx-native turns the document into views and says how they changed (native.rs's ops 1 to 10,
  MOVE and SNAPSHOT among them), which each phone's shell applies. iOS reads the same view ops as
  Android, so its shell is an applier, a text measurer, a frame clock and its touches, as Android's.
- **In the browser the engine is web/host.** Linked into the app's wasm, Roc's calls are Rust calls,
  with no JavaScript between: the per-hole cost js-framework-benchmark points at (a call into wasm
  and the runtime's bookkeeping for each hole). Linked with the app, the engine's code that the app
  never reaches can be dropped by the linker (to measure: the web host is linked `--whole-archive`
  today).

## The phases

Each is useful alone, and none changes the browser until phase 3.

0. **A conformance suite.** web/test/app's pages and scripted steps, on runtime.js in Chromium and
   on the engine (the Mac runner), the two documents compared after each step. It is already
   Android's next item (D-063's phase 0), it finds where the phone's engine differs, and it is the
   test of every phase after.
1. **native/core split into crates, with no change in behaviour.** rocx-engine (the reactive part,
   the document, navigation, actions, channels) and rocx-native (the renderer and the phone's
   services). engine.rs's calls into controls, pages, nav and http go behind traits; threads and the
   clock move to the Platform. Android and the Mac runner work as before, and the engine builds for
   wasm32 with no path that panics.
2. **iOS on rocx-native.** The fork's iOS target (an object or a static library for Xcode's link,
   not yet tried), an objc2 applier, CoreText, CADisplayLink; SNAPSHOT's picture from UIKit's own
   snapshot, as Android records a `Picture`; HTTPS by rustls for both phones (Android is plain http
   today; iOS's App Transport Security requires HTTPS). It shows the native half is shared.
3. **The browser on rocx-engine, behind a flag.** The applier grows from spike/wasm-engine/engine.js.
   Hydration is a claim mode (REPORT.md's "Hydration in the browser": the engine renders as if anew
   and walks the server's DOM, given as data, claiming nodes; a mismatch goes back to it). Events
   decide at once; transitions, glides and drags are JavaScript the engine drives. web/test,
   site/test and the examples run on both engines in CI.
4. **The switch.** The engine by default once it passes everything there and its download is
   measured; runtime.js retired, and the tests' Node renderer with it (the tests render through
   the server, or the engine's wasm in Node).
5. **The server, if wanted.** Its render on rocx-engine with an HTML writer, each render's engine
   state its own (REPORT.md's "The server"); signals.rs retired, and with it the details the server
   and the browser render differently today (REPORT.md lists five).

## The download

The engine's page was 118.5 KB with brotli (spike/wasm-engine, round 3) against 67 KB today for
the wasm and runtime.js together, measured before D-137 to D-142 added about 9,900 lines that only a
phone runs (not left out of a wasm32 build yet). To measure again in phase 1. What can make it
smaller: the linker dropping what an app doesn't reach (above), cargo features rocx build picks per
app as D-087 shakes runtime.js, opt-level z for code that runs rarely, no `core::fmt`. Since D-148
the browser keeps the wasm, so its size is a first visit's cost.

## Open questions for the user

1. **When:** phases 0 and 1 now (neither changes what either target does, and both help the
   polishing), or after both targets are polished, as decided on 2026-11-28?
2. **iOS before the browser's switch**, or after it?
3. **The server (phase 5):** in, or signals.rs stays?
4. **The switch's bar:** the browser's default changes only at today's download size, or a larger
   first load is accepted for one engine?
