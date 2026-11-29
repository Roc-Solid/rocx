# The one runtime, merged for real (2026-11-29)

The spike (README.md, REPORT.md beside this file) showed one Rust engine running the browser,
Android, iOS and the server. The maintainer decided, after REPORT.md:

1. **Size:** do the size work (let the linker drop what an app doesn't reach, and build only the
   engine features an app uses, as D-087 shakes runtime.js). No feature is cut to save bytes; the
   numbers are reported, whatever they are.
2. **Speed:** fix clearing rows (1.8x runtime.js in js-framework-benchmark), and look at replacing
   rows (1.13x) and wasm memory not given back after create/clear cycles.
3. **All at once:** the engine split, the server on the engine, the browser on the engine, the iOS
   shell, the size work and the clearing fix land on master together.
4. **No flag:** the browser switches outright; runtime.js and signals.rs are gone. If need be,
   master reverts the landing.
5. **iOS:** the Rust and objc2 shell stays as it is (simulator; a device build, a fork target and
   `rocx build/dev --ios` are later work, listed in TODO.md).
6. **The rewritten tests** (runtime.js's internals checked as the engine's equivalents) stay.
7. **Focus after a navigation on a phone** stays as it is (no body focus); noted as a gap.

## The order

1. **port** (on `spike-one-runtime`, worktree `~/rocx-wt/one-runtime`): master merged in. Master
   moved since the spike's fork point (f3ed4e0): D-149 to D-156 and more, about 2,150 lines of
   native/core among them (some in code the split moved to `engine/`: D-154's render costs, D-155's
   view flattening, D-156's stylesheet compiled at build time), server/host's timers (D-151), the
   websocket and chat packages' host read, the repro and site.js fixes. Each brought across so the
   merged tree does what master does, on the engine.
2. In parallel, each on its own branch cut from the ported head, in its own worktree:
   - **size** (`one-runtime-size`): the browser's download per app, the levers above, measured
     against master's (wasm + runtime.js, brotli) for hello, tasks, board, journal and the site.
   - **clear** (`one-runtime-clear`): clearing and replacing rows, and memory after create/clear
     cycles, measured with js-framework-benchmark against runtime.js (a quiet machine only: load
     under 8; else smaller timing harnesses, said so).
   - **docs** (`one-runtime-docs`): every doc the landing changes (below), and the decision entry.
3. **integration** (on `spike-one-runtime`): size, clear and docs merged; every suite run; master
   merged in again if it moved; then a **landing branch** `one-runtime-landing` cut from master's
   head with the whole change as a few clean commits (no spike history: the spike's first commit
   holds a home-directory path, which must never reach master), every suite green on it. The
   maintainer's session checks it and lands it; nobody else merges into master or pushes.

## Docs the landing changes (the docs workstream owns these)

DECISIONS.md (one new entry for the one runtime, superseding what it replaces: D-063's two engines,
D-090/D-091's host split, the twin rule; its number checked against master and every branch right
before), README.md (layout, tests), web/README.md and server/README.md (the engine, what is gone,
"Not yet"), AGENTS.md ("Targets: web, Android, iOS": the merge is done; a hosted function is
written once, in engine/; phone work rules as they now apply), agents/ only if what an app writes
changes, the docs site's pages that name runtime.js, signals.rs or the two engines, packages'
READMEs that do ("On a phone"), spike/native-apps/README.md's paths, TODO.md (the "One Rust engine"
item gone; the gaps REPORT.md lists as lines).

## Rules

As README.md's, and:
- Branch from the ported head: `git -C ~/rocx worktree add ~/rocx-wt/<branch> -b <branch> spike-one-runtime`, `.tools` linked.
- Never write an absolute path under the home directory into a file or a commit message: write
  `~/rocx-wt/…` or a path relative to the repository.
- Another session is bumping the Roc pin (rocx-fixes-7) on master meanwhile; take master as it is
  when you merge it.
- Ports as README.md's (port 8700-8709, size 8710-8719, clear 8720-8729, docs 8730-8739,
  integration 8750-8759). Own Postgres database for the Postgres tests
  (`docker exec rocx-postgres createdb -U rocx rocx_<branch>`, dropped after).
