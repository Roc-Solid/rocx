# Rack: a score keeper for letter-tile word games (planned)

Nothing is built yet. This README is the plan, written 2026-11-29. The work starts once the work in
progress lands, the one-runtime merge first ([TODO.md](../../TODO.md)).

Rack keeps the score of a crossword board game played with letter tiles, the job a pencil and a
score sheet do beside the board. The first version counts points typed in, so it suits any language.
Each language's letter values come later, with words entered letter by letter. Polish is first. In
prose it is "Rack", never "Acme Rack". No name of the app, its pages or its code uses the board
game's trademarked name.

It is the first example with no server. The web gets a static copy (`rocx build --static`, D-073),
and the phone apps get no server address at all. Every example so far has had a server, so Rack
pushes Roc Solid where it hasn't been: data kept on the device, a phone app that asks no server for
anything, and iOS.

## What the first version does

- **Players are remembered.** A new game picks 2 to 4 of the players played with before, or adds
  new ones, in the order they play in.
- **A move is its points, typed in**, with a switch that adds 50 for using all seven tiles. A pass
  is a move of 0. A move can be undone, and an earlier one fixed.
- **The end of a game:** each player's leftover tiles, typed in as points, are taken from their
  score, and the sum goes to the player who went out.
- **Past games:** every finished game, with its date, players, scores and winner. Each opens to
  its moves.
- **Everything is kept on the device:** the players, the game in progress and the past games. A
  reload or a closed app loses nothing.
- **It runs in a browser, on Android and on iOS.** No accounts, no server, no network. In the
  browser it is a web page: no web manifest or service worker that would make it an installed app.

Later:

- **Words entered letter by letter**, each tapped for the square it landed on (2× or 3× a letter,
  2× or 3× the word, a blank for 0), scored from a table of the language's letter values: Polish
  first, then English.
- **Checking a word.** The word list would be a static file, looked up on the device, so this still
  needs no server. It needs a list under an open licence, since the official Polish one has a licence
  of its own.

## What Roc Solid needs for it

1. **Data kept on the device, on every target.** A package can't read a value back today:
   `Browser.call!` answers `{}`. The plan is `Browser.ask!(name, arg)`, a call that answers JSON,
   with a half on each target: the package's script in the browser, `Calls.kt` on Android, and the
   same name answered on iOS. On top of it goes a package of signals that keep themselves, modelled
   on solid-primitives' `makePersisted` (to check against its docs first):

   ```roc
   (games!, set_games!) = Local.signal!("games", [])   # read once, written on each change
   ```

   That gives Roc Solid one primitive any package can use (the clipboard, settings, location), with
   storage as a package (D-025). The alternative was a `Local` module in the platform
   (`Local.get!(key)`, `Local.set!(key, value)`).
   Still open, for when the package is built: the static page is rendered with no data at build
   time. Reading the kept data before hydration can clash with that HTML. Reading it after shows
   the empty page for a moment.

2. **The phone as a pure SPA.** The phone already draws every page itself from the APK. It fetches
   a page's HTML from the server only to read four things out of it: the answers to the page's
   reads, where a guard's redirect ended, the stylesheet link and the flash
   (`native/core/src/nav.rs`). Without a server, each start and page change first waits for a
   request that fails (up to a 10-second connect timeout on a real phone), and an app whose styles
   sit in a `<NoHydration>` gets no styles. The plan: the phone never fetches a page's HTML.
   - A page's reads go to their endpoints, in parallel. The page shows at once, with its
     `<Loading>` placeholders.
   - A read that middleware redirects takes the app to that address. That is the rule the server
     already follows when a read redirects while it renders a page.
   - `build.sh` gives the phone the stylesheet's name at start.
   - The flash comes from a small server addition. Browsers get exactly what they got before.
   - An app with no server is built with no server address, so it makes no requests.

   This changes the phone's navigation, which the one-runtime merge is moving, so it comes after
   that merge.

3. **Middleware's rule in the docs.** Written once, in the routing page's middleware section:
   middleware runs on the requests that reach the server, and data is guarded in its endpoints. A
   page's middleware isn't counted on to run on every navigation. The browser fetches a page's
   document when it changes page, so a guard redirects before the page shows. A change of the query,
   a static copy and the phone ask only for the page's reads. The web keeps fetching documents: a
   `<NoHydration>` part exists only in the server's render, and one request carries every read's
   answer.

4. **iOS**, in the first version. The one-runtime merge brings it (in the simulator only so far).
   Rack needs its no-server build and the iOS half of `Browser.ask!`. A real device and the App
   Store need an Apple developer account.

5. **An Android release build**, signed with a release key, as an AAB for the Play Store. Today
   `build.sh` signs with the debug key. Not needed for the first version.

6. **An example with no server.** `just examples` and the docs' examples page assume a server. Rack's
   static build must have nothing that only a server answers. The docs site can host the static copy
   as a live demo (deployed on the maintainer's go).

## Order

1. Wait for the work in progress to land, the one-runtime merge first.
2. The app with its data in memory: the pages (a game, a new game, past games), the scoring, and
   `roc test` for the scoring. In the browser under `rocx dev`, then as a static copy.
3. The phone as a pure SPA, and the build with no server address: Rack on Android.
4. `Browser.ask!` and the package of kept signals: players and games survive a reload on the web
   and on Android.
5. Rack on iOS, with the package's iOS half.
6. The docs page and the live demo.
7. Later: words entered letter by letter, then checking words.

## Decided (2026-11-29, the maintainer)

1. The first version counts points typed in, keeps a list of past games, and remembers players.
   Words entered letter by letter come later. There's no clock per player.
2. Data on the device: `Browser.ask!` and a package (above), not a platform module.
3. The web is a web page. No web manifest or service worker.
4. iOS is in the first version, after the one-runtime merge lands.
