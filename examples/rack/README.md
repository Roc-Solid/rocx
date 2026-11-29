# Rack: a score keeper for letter-tile word games, with no server

Rack keeps the score of a crossword board game played with letter tiles, the job a pencil and a
score sheet do beside the board:

- **Players are remembered.** A new game picks 2 to 4 of the players played with before (or adds
  new ones), in the order they play.
- **A move is its points**, typed in, with a switch that adds 50 for using all seven tiles. A pass is
  a move of 0. The last move can be undone, and any move fixed.
- **The end of a game:** each player's leftover tiles, in points, are taken from their score, and
  the player who went out gets everyone else's.
- **The games played**, with their day, winner and scores; each opens to its score sheet and its
  moves, round by round.

Everything is kept on the device. Rack is the first example with no server: on the web it is a
static copy any host serves, and on Android and iOS it is an app built with no server address that
asks for nothing. The same pages run on all three. In prose it is "Rack", never "Acme Rack"; no name
of the app, its pages or its code uses the board game's trademarked name.

Read it to learn how to keep data on the device (packages/local), how a page shows a placeholder
until what the device keeps is read, and how one app is a static web copy and two phone apps.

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
`native/ios/run.sh` drives the simulator. The screenshots in `screens/` were taken so: the docs'
example page shows them (`just example-shots rack`).

## What's where

| File | What it is |
|---|---|
| `Rack.roc` | The rules, pure: a move's worth, the scores, whose turn it is, undoing and fixing a move, the end of a game, the winners, the players remembered, a day from a moment. Its `expect`s are its tests. |
| `main.roc` | The program: no database, one plugin, `LocalStore.plugin({})`, the browser's half of packages/local. |
| `routes/+layout.rocx` | The document around every page: the name as tiles, the two places, the styles (a link outside `<NoHydration>`). |
| `routes/+page.rocx` | The game: three signals kept on the device (`Local.signal!`: the players, the game in progress, the games played), a placeholder until they are read (`Local.loaded!`), then a new game or the board. |
| `components/NewGame.rocx` | Who plays, in what order. |
| `components/Board.rocx` | The scores, the move to enter, the moves, and the end. |
| `routes/games/+page.rocx` | The games played; `?game=<start>` opens one (a query, so one static page serves them all). |
| `test/` | `browser.test.mjs` plays a game in a real browser (Gecko when there is one), through a reload; `static.test.mjs` builds the static copy, serves it as plain files and plays a game there. |

## What it asked of the platform

- **Data kept on the device:** `Browser.ask!`, a call that answers at once, and packages/local on it
  (D-159).
- **Phone apps with no server:** the phone draws an app's pages itself, with no document, its reads
  asking their endpoints; `build.sh --no-server`; iOS's stylesheet compiled at build time, as
  Android's (D-160). Building it on iOS found a shell bug: a button that had been disabled took no
  more taps (fixed in D-160).
- **The rule for middleware**, written once in the routing docs: it runs on the requests that reach
  the server, so data is guarded in its endpoints.

## Tests

```sh
just examples rack                 # rocx check, the expects, then test/*.test.mjs
node --test 'examples/rack/test/*.test.mjs'
```

## Later

- Words entered letter by letter, each tapped for the square it landed on (2× or 3× a letter, 2× or
  3× the word, a blank for 0), scored from a table of the language's letter values: Polish first,
  then English.
- Checking a word against a list kept on the device, so still with no server. It needs a list under
  an open licence, since the official Polish one has a licence of its own.
- The phone apps in the stores: release builds (TODO.md, the D-063 line).

The plan and the maintainer's choices it was built from (2026-11-29) are in git's history of this
file.
