# Rack: a score keeper for letter-tile word games, with no server

Rack keeps the score of a crossword board game played with letter tiles, the job a pencil and a
score sheet do beside the board. Each move is laid on Rack's own board as it is on the table, and
Rack scores it:

- **A new game** picks its tiles (Polish or English: each letter's points, and how many tiles have
  it) and 2 to 4 players, from those played with before or new ones, in the order they play; a ×
  in the order takes a player out (a name mistyped), and a × on a name played with before forgets
  it.
- **A move** is laid where it is on the table: tap the square its word starts on (again, to go down
  instead of across), and type the word, the board's letters in it too: each letter lands on the
  board's next square, the one after it marked. Rack shows what it scores as it is typed: every
  word it makes, the bonus squares under its new tiles (2L, 3L, 2W, 3W, the centre's double word),
  50 for all seven tiles. A blank is marked by tapping its letter. A word that can't go there says
  why (not in one line, a gap, touching nothing, the first not over the centre, a letter the set has
  no more of). Enter plays it, Backspace takes a letter back, Escape lets the word go. A turn can be
  a pass or an exchange, and the last move can be undone.
- **The letters not seen yet** (in the bag or on a rack), with how many of each.
- **The end of a game:** the letters left on each rack, typed in; whoever has none went out and gets
  everyone else's.
- **The games played**, with their day, winner and scores; each opens to its score sheet, its board
  replayed move by move, and its moves, round by round.

Everything is kept on the device. Rack is the first example with no server: on the web it is a
static copy any host serves, and on Android and iOS it is an app built with no server address that
asks for nothing. The same pages run on all three. In prose it is "Rack", never "Acme Rack"; no name
of the app, its pages or its code uses the board game's trademarked name, and the board has a look
of its own.

Read it to learn how to keep data on the device (packages/local), how a page shows a placeholder
until what the device keeps is read, how a grid of 225 buttons is made usable by keyboard and screen
reader, and how one app is a static web copy and two phone apps.

## Using it without a mouse, or by ear

- Every field is in a form: Enter adds a player, plays a word, finishes a game.
- The board is a grid (`role="grid"`) with one square in the Tab order: the arrow keys move along
  it, Home and End to a row's ends, and Enter (or a tap) starts the word there; Enter again turns
  it. The typing goes to a field nobody sees (`#word`, fixed at the top of the screen, so a phone's
  keyboard comes up and the board doesn't scroll away), which a screen reader names by where the
  word starts (`The word from G8, across`). After a play, or Escape, the focus is back on the board.
- Each square is named as players say it, with what is on it (`H8, centre, double word`,
  `G8, K, 2 points, the last move`); what a word scores, or why it can't go there, is read out as it
  is typed (`aria-live`). Pressed buttons say so (`aria-pressed`); a focused control has a ring.
- On a phone the squares' names reach TalkBack and VoiceOver too (D-161).

## Run it

From the repository's root, after `just setup`:

```sh
cd examples/rack && ../../bin/rocx dev
```

Open http://localhost:8080. `rocx dev` serves the pages from a server while you work, but nothing in
Rack asks it for data: the players and games are in the browser's `localStorage`.

### On the web, with no server

```sh
cd examples/rack
../../bin/rocx build --static dist          # dist/: every page, the wasm, the local plugin's script
../../bin/rocx build --static dist --base /rack/   # the same, for a site under /rack/
```

Any static host serves `dist/`: GitHub Pages, a CDN, `python3 -m http.server`. The build says
nothing is left out, since no page needs a server.

### On Android and iOS, with no server

```sh
native/android/build.sh examples/rack --no-server --label Rack   # native/android/build/rack/rack.apk
native/ios/build.sh examples/rack --no-server --label Rack       # native/ios/build/rack/Rack.app (the simulator's)
```

`--no-server` gives the app no address (D-160): its pages are drawn from the app, its stylesheet is
compiled into it, its data is kept in the app's `SharedPreferences` (Android) or `NSUserDefaults`
(iOS), and a request it might make fails at once, with no network. Install and open them as
[spike/native-apps/README.md](../../spike/native-apps/README.md) says ("Building and running");
`native/ios/run.sh` drives the simulator (`tap:G8,_empty` taps a square by its name, `type:kot`
types onto the board). The
screenshots in `screens/` were taken so: the docs' example page shows them
(`just example-shots rack`).

## What's where

| File | What it is |
|---|---|
| `Rack.roc` | The rules, pure: each language's letters, the board's bonus squares, a word laid from a square and checked, what it scores (every word it makes), a game's scores replayed from its moves, the letters not seen yet, the end, the winners, the players remembered. A move keeps only its tiles; its score is worked out again from the board before it. Its `expect`s are its tests. |
| `main.roc` | The program: no database, one plugin, `LocalStore.plugin({})`, the browser's half of packages/local. |
| `routes/+layout.rocx` | The document around every page: the name as tiles, the two places, the colours, the styles (a link outside `<NoHydration>`). |
| `routes/+page.rocx` | The game: three signals kept on the device (`Local.signal!`: the players, the game in progress, the games played), a placeholder until they are read (`Local.loaded!`), then a new game or the board. |
| `components/NewGame.rocx` | Whose tiles, who plays, in what order. |
| `components/Grid.rocx` | The board: its squares, what each shows and is named, and the arrow keys. Played on or replayed. |
| `components/Board.rocx` | The game in progress: the scores, the board, the word being typed onto it and what it scores, the moves, the letters not seen yet, the end. |
| `routes/games/+page.rocx` | The games played; `?game=<start>` opens one (a query, so one static page serves them all) to its sheet and its replay. |
| `test/` | `browser.test.mjs` plays a game in a real browser (Gecko when there is one), through a reload, and by keyboard; `static.test.mjs` builds the static copy, serves it as plain files and plays there. |

## What it asked of the platform

- **Data kept on the device:** `Browser.ask!`, a call that answers at once, and packages/local on it
  (D-159).
- **Phone apps with no server:** the phone draws an app's pages itself, with no document, its reads
  asking their endpoints; `build.sh --no-server`; iOS's stylesheet compiled at build time, as
  Android's (D-160). Building it on iOS found a shell bug: a button that had been disabled took no
  more taps (fixed in D-160).
- **Screen readers on phones:** an element's `aria-label` names its view for TalkBack and VoiceOver
  (D-161).
- **The rule for middleware**, written once in the routing docs: it runs on the requests that reach
  the server, so data is guarded in its endpoints.

## Tests

```sh
just examples rack                 # rocx check, the expects, then test/*.test.mjs
node --test 'examples/rack/test/*.test.mjs'
```

## Later

- Checking a word against a list kept on the device, so still with no server. It needs a list under
  an open licence, since the official Polish one has a licence of its own.
- The phone apps in the stores: release builds (TODO.md, the D-063 line).

The plan and the maintainer's choices it was built from (2026-11-29) are in git's history of this
file: points typed in first, then, at the maintainer's word, the board.
