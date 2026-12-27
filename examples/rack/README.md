# Rack: a score keeper for letter-tile word games, with no server

Rack keeps the score of a crossword board game played with letter tiles, the job a pencil and a
score sheet do beside the board. Each move is laid on Rack's own board as it is on the table, and
Rack scores it:

- **In Polish or English**, the device's language at first, or the one picked with the flag in the header
  (it shows the language Rack is in; a tap changes to the other, kept on the device).
- **A start screen** when no game is in progress: a new game, the games played (how many, and the
  last one's result). With a game in progress, Rack opens on its board. On a phone it also says which
  version runs, and offers a newer one that came over the air; the board never does, as starting the
  app again would lose the word being typed. In a browser it links to the Android app instead, with a
  QR code of the link for the phone (packages/qr). That, and that everything stays on the device, are at the
  bottom of the screen.
- **A new game** (`/new`) picks its 2 to 4 players, from those played with before or new
  ones; its tiles are the language's Rack is in as it starts (each letter's points, and how many tiles have it), and
  stay the game's if the language changes later. On a phone the button that starts it is at the bottom of
  the screen, in a thumb's reach, however many names there are; a × beside a player takes them out (a name mistyped), and a × on a name played with before
  forgets it.
- **The first round** settles the order, as the table draws for it: a tap on a player who hasn't
  played yet makes it their turn (the first added, unless another is tapped), and the last has no
  choice. After it, the order is the first round's.
- **A move** is laid where it is on the table: tap the square its word starts on (again, to go down
  instead of across; an arrow shows the way, on a tile's corner where the square has one), and type
  the word, the board's letters in it too (typing over them is quick: they stay as they are): each
  letter lands on the board's next square, the one after it marked. Only the tile set's letters are
  typed; anything else is dropped as it is typed. Rack shows what it scores once it can go there:
  every word it makes, the bonus squares under its new tiles (2L, 3L, 2W, 3W, the centre's double
  word; 2S and 3S for words in Polish), 50 for all seven tiles. A move lays seven tiles at most, a
  rack's: the letter that would be an eighth new tile isn't typed. A blank is marked by tapping its
  letter, and stays that letter's when the word is moved, turned or typed on. A word is checked when
  it is played, not on its way: Enter (or Play) plays it, or says why it can't go there (not in one
  line, a gap, touching nothing, the first not over the centre, a letter the set has no more of)
  until it changes. Backspace takes a letter back, Escape lets the word go. A turn can be a pass or
  an exchange. The game's menu (⋯, at the top of the move's panel) undoes the last move, ends the
  game or throws it away.
- **A past move changed** (a word mistyped, say): ✎ beside it in the moves shows the board as it
  was before it, with its word laid again to retype (or another square tapped to lay it elsewhere,
  or Pass or Exchange to make it one). Enter keeps the change, and every later move is scored
  again on the changed board (a word across it is spelled anew). A change that leaves a later move
  without a place (a tile of its on a square the word now takes, or a word touching nothing) is
  refused, naming that move.
- **The moves**, the newest first, in a box of one height that scrolls: each word spelled as small
  tiles with each letter's points (the move's own tiles marked), with what it scored, and the
  move's points. How they show the bonus squares a move covered is being picked: three drafts in
  `stories/Bonuses.rocx` (`rocx dev`, then /__rocx/stories).
- **The letters not seen yet** (in the bag or on a rack), with how many of each, unfolded by a tap.
- **The end of a game:** the letters left on each rack, typed in; whoever has none went out and gets
  everyone else's.
- **The games played**, with their day, winner and scores; each opens to its score sheet, its board
  replayed move by move, and its moves, round by round.
- **On a desktop** (a window 60rem wide or more), a board's page puts the board on the left, as big
  as the window's height lets it be (42rem at most), and the rest in a column beside it: the move's panel, the
  scores, the letters not seen and the moves (their box reaching down to the board's foot). A game
  played has its sheet beside the board and its rounds under the two, across the page, so each
  player's column has room. On a phone the page is one column: the scores, one
  row with whose move it is and what the word scores, the board nearly as wide as the screen, then what to
  do and the buttons, so the board stays in sight above the keyboard; the header has the R alone. A game
  played's rounds scroll sideways in their own box when they are wider than the screen.

- **It moves a little:** a letter lands on its square as it is typed, a played word is put down, a score that
  changed grows into place, a new move pushes the others down, the letters not seen unfold, and a button
  pressed gives (on Android the shell's ripple shows it instead). All of it is CSS and `transition:`
  directives, and none of it plays for someone who asked their device for less motion.

Everything is kept on the device. Rack is the first example with no server: on the web it is a
static copy any host serves, and on Android and iOS it is an app built with no server address that
asks for nothing. The same pages run on all three. In prose it is "Rack", never "Acme Rack"; no name
of the app, its pages or its code uses the board game's trademarked name, and the board has a look
of its own.

Read it to learn how to keep data on the device (packages/device), how a page shows a placeholder
until what the device keeps is read, how an app with no server speaks its person's language
(packages/intl's `Language.device_store!`, on `Browser.languages!`), how a grid of 225 buttons is
made usable by keyboard and screen reader, and how one app is a static web copy and two phone apps.

## Using it without a mouse, or by ear

- Every field is in a form: Enter adds a player, plays a word, finishes a game.
- The board is a grid (`role="grid"`) with one square in the Tab order: the arrow keys move along
  it, Home and End to a row's ends, and Enter (or a tap) starts the word there; Enter again turns
  it. The typing goes to a field nobody sees (`#word`, fixed at the top of the screen, so a phone's
  keyboard comes up and the board doesn't scroll away), which a screen reader names by where the
  word starts (`The word from G8, across`). After a play, or Escape, the focus is back on the board.
- The game's page has a heading only a screen reader meets (`Game`): the board shows everyone else
  what the page is.
- Each square is named as players say it, with what is on it (`H8, centre, double word`,
  `G8, K, 2 points, the last move`, in Polish `G8, K, 2 punkty, ostatni ruch`); what a word scores
  is read out as it is typed, and why it can't go there once it is played (`aria-live`). In the
  first round the players are buttons (`aria-pressed` on whose turn it is). Each move's ✎ is named
  for it (`Change move 1: Ada, KOR`), and changing one focuses the field with its word in it. Pressed buttons say so (`aria-pressed`); a focused control has a ring.
- On a phone the squares' names reach TalkBack and VoiceOver too (D-161).

## Run it

From the repository's root, after `just setup`:

```sh
cd examples/rack && ../../bin/rocx dev
```

Open http://localhost:8080. `rocx dev` serves the pages from a server while you work, but nothing in
Rack asks it for data: the players and games are in the browser's `localStorage`, or in the phone's own
storage (packages/device).

### On the web, with no server

```sh
cd examples/rack
../../bin/rocx build --static                 # dist/: every page, the wasm, the storage plugin's script
../../bin/rocx build --static --base /rack/   # the same, for a site under /rack/
```

Rack is at https://roc-solid.github.io/rack/ so, with its APK (`just deploy-rack`, the maintainer's, which also
publishes the update its installed apps take; the start screen looks for one every five minutes, and says
when a new APK must be installed instead). Any static host serves `dist/`: GitHub Pages, a CDN, `python3 -m http.server`. The build says
nothing is left out, since no page needs a server.

### On Android and iOS, with no server

```sh
bin/rocx build examples/rack --android --updates ""   # examples/rack/rack.apk
bin/rocx build examples/rack --ios                    # examples/rack/Rack.app (the simulator's)
```

`mobile.properties` says what Rack is on both: its id, its name, its version, its icon (`icon.png`),
where its updates over the air are, and `origin=none`, which gives the
app no address (D-160): its pages are drawn from the app, its stylesheet is
compiled into it, its data is kept in the app's `SharedPreferences` (Android) or `NSUserDefaults`
(iOS), the games played in its SQLite database, `rocx.storage.db`, and a request it might make fails at once, with no network. `--updates ""` builds an Android app that
takes no updates, which needs no key; Rack's own keys are its maintainer's. `bin/rocx run
examples/rack/rack.apk` (or `Rack.app`) installs and opens one;
`rocx run`'s `-- --steps "…"` drives the simulator (`tap:G8,_empty` taps a square by its name, `type:kot`
types onto the board). The
screenshots in `screens/` were taken so: the docs' example page shows them
(`just example-shots rack`).

## What's where

| File | What it is |
|---|---|
| `Rack.roc` | The rules, pure: each language's letters, the board's bonus squares, a word laid from a square and checked, what it scores (every word it makes), a game's scores replayed from its moves, a past move changed (`edit`, with `retyped` to lay its word again), the letters not seen yet, the end, the winners, the players remembered. A move keeps only its tiles; its score is worked out again from the board before it. Its `expect`s are its tests. |
| `History.roc` | The games played, a list kept on the device (`Storage.list`): each kept by itself, and those an earlier Rack kept as one value moved to it. |
| `I18n.roc` | Rack's two languages (packages/intl): every word in English and in Polish (with Polish's three plurals), a new game's tiles, a problem in words. |
| `main.roc` | The program: no database, two plugins, `BrowserStorage.plugin()` and `Updater.plugin()`, the browser's halves of packages/device. |
| `routes/+layout.rocx` | The document around every page: the tab's icon (the R tile, an SVG in the page, so it shows under any base), the name as tiles (`components/Name.rocx`), the two places, the language and its flag (`components/Flag.rocx`) (intl's `Language.device_store!`, given as its context: English as rendered, then the one picked before or the device's; the places and the flag shown once it has settled), the colours, the width a board's page takes on a desktop (`--wide`; the header spans it too), the styles (a link outside `<NoHydration>`). |
| `routes/+page.rocx` | The start: the game in progress, a signal kept on the device (`Storage.signal!`), and how many games were played and the last (`History.summary!`), a placeholder until they are read (`Storage.loaded!`), then the game's board, or the start screen. |
| `routes/new/+page.rocx` | A new game: the players played with (kept on the device) and the form; with a game in progress, the way back to it instead. |
| `components/Intro.rocx` | The start screen: on a phone the name in big tiles; a new game, the games played, the last game's result (the name is the header's), and on a phone the offer of a newer version; at the screen's foot, where the data is kept, and the version or, in a browser, the Android app and its code. |
| `components/NewGame.rocx` | The new game's form: who plays. |
| `components/Grid.rocx` | The board: its squares, what each shows and is named, and the arrow keys. Played on or replayed. |
| `components/Board.rocx` | The game in progress: the scores (in the first round, who plays next), whose move it is and what the word scores, the board, the word being typed onto it, what to do and the buttons, the moves (each one changed in place), the letters not seen yet, the end. On a desktop, the board on the left and the rest beside it (a CSS grid's areas, the markup in the same order). |
| `stories/Intros.rocx` | The start screen as the app shows it and a plainer draft, for the dev build's catalog; one will be picked and the file removed. |
| `stories/Bonuses.rocx` | Three drafts of the bonus squares in the moves, for the dev build's catalog; one will be picked and the file removed. |
| `components/Spelled.rocx` | A word a move made, as small tiles with each letter's points, and its score: in the moves and the games played's rounds. |
| `routes/+error.rocx` | What a path nothing answers shows (404), and a failure nothing caught (500): two blank tiles, and its words once the language has settled. |
| `routes/games/+page.rocx` | The games played, 50 at a time; `?game=<start>` opens one (a query, so one static page serves them all) to its sheet and its replay, the replay beside the sheet on a desktop, the rounds under the two. |
| `test/` | `browser.test.mjs` plays a game in a real browser, in each engine (Chromium, and Gecko: Zen or Firefox; one whose browser isn't there is skipped), through a reload, by keyboard, with a past move changed, with the first round's order picked, and in Polish (picked, and a device's, with no word shown before the language settles, on every page and a path nothing answers); `static.test.mjs` builds the static copy, serves it as plain files and plays there; `server.test.mjs` gives the server static files of another build, whose manifest has no line for a page (D-253). |

## What it asked of the platform

- **Data kept on the device:** `Browser.ask!`, a call that answers at once, and packages/device on it
  (D-159).
- **Phone apps with no server:** the phone draws an app's pages itself, with no document, its reads
  asking their endpoints; `rocx build --no-server`; iOS's stylesheet compiled at build time, as
  Android's (D-160). Building it on iOS found a shell bug: a button that had been disabled took no
  more taps (fixed in D-160).
- **Screen readers on phones:** an element's `aria-label` names its view for TalkBack and VoiceOver
  (D-161).
- **The device's language:** `Browser.languages!` (D-164), as a server reads `Accept-Language`;
  then packages/intl's `Language.device_store!` (D-247), which settles on the language picked
  before or the device's, keeping only a pick, where Rack had built its store itself.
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
- The phone apps in the stores (TODO.md, the D-063 line). An APK can have Rack's own key and take updates
  over the air (D-272, native/README), as the one at
  https://roc-solid.github.io/rack/ does.
- Changing a move of a game already finished, from the games played (its score sheet and replay
  would follow; the racks' letters at the end stay as typed).
- A game's day is written in UTC (`intl.date`): one started after midnight but before 1 or 2 am in
  Poland shows the day before. The device's time zone, asked as its languages are, would fix it.

The plan and the maintainer's choices it was built from (2026-11-29) are in git's history of this
file: points typed in first, then, at the maintainer's word, the board.
