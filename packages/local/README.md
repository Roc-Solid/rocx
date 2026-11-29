# local

Signals that keep themselves on the device, for Roc Solid apps with nothing to keep on a server:
settings, a draft, the state of a game. In a browser the values are kept in `localStorage` (the
package's plugin); in an app on Android in its `SharedPreferences`, on iOS in its `NSUserDefaults`
(the phone's shell). The user guide is the docs site's
[Local page](https://roc-solid.github.io/ecosystem/local); this file is the reference.

## Installing it

Name the package in the app's header and add the plugin to the app's plugins:

```roc
# main.roc
app [program] { local: "…/packages/local/main.roc", pf: platform "…/server/platform/main.roc" }

import local.LocalStore
import Generated/App

program = App.program({
	# …
	plugins: [LocalStore.plugin({})],
})
```

Then import `Local` where a component keeps something:

```roc
import local.Local

view! = |_| {
	(games!, set_games!) = Local.signal!("rack.games", Rack.no_games)
	ready! = Local.loaded!({})
	<main>{if ready!() <Games games={games!()} /> else <p>Reading the games…</p>}</main>
}
```

## API

| Module | Compiled by | Function | What it does |
|---|---|---|---|
| `Local` | both halves (`main.roc` and `browser.roc` expose it) | `signal! : Str, a => ((() => a), (a => {}))` | A signal kept under the key: `default` until what the device keeps is read (once the page is drawn), and when it keeps nothing there or something that isn't `a`'s JSON. Each `set!` keeps the value at once. `a` has `==` and JSON both ways. |
| | | `loaded! : {} => (() => Bool)` | Whether the page's kept signals hold what the device keeps: false while the server renders and a browser hydrates, true once the page is drawn. Ask for it after the page's `signal!`s. |
| | | `read! : Str => Try(a, [Missing, Unanswered, BadAnswer(Str)])` | What the device keeps under the key, now. |
| | | `write! : Str, a => Try({}, [NotKept, Unanswered])` | Keeps the value under the key, now. |
| `LocalStore` | the server's half (`main.roc` alone) | `plugin : {} -> Plugin.Value(context)` | The plugin. Its one file is the browser's script, `static/local.js`, served at `/rocx/plugins/local/local.js` and loaded by every page before `start.js`. |

A key is the app's: a browser shares `localStorage` among every page of a site, so give the keys a
prefix (`rack.games`). A value is kept as its JSON, so change its type with care: a value of the old
shape is passed over (the signal holds its default) and replaced at the next `set!`.

## How it works

`Local` asks with `Browser.ask!` (D-159), the call that answers at once: `local.get` `{ key }`
answers the text kept under the key (`""` for none), and `local.set` `{ key, value }` keeps the text
(the value's JSON) and answers whether it did.

**When it reads.** A page's HTML is rendered where nothing is kept (by the server, or once by
`rocx build --static`), with the defaults. Reading the kept values while the browser hydrates that
HTML would make its first render differ from it, so `signal!` reads in an `on_settled!`: after the
page hydrates in a browser, at once on a phone (which renders nothing in advance). `loaded!` is
another `on_settled!`, after the signals' reads. A page shows a placeholder until it is true, so
nothing flashes by.

**In a browser**, the plugin's script answers from `localStorage`. A browser that keeps nothing for
the page (storage turned off, or full) answers `false` to `local.set` (`Err(NotKept)`): the signal
still changes, and the value lives as long as the page. Without the plugin, nothing answers: the
console says which plugin would, and the values live as long as the page.

## On a phone

| Target | Where the values are kept | Its half |
|---|---|---|
| A browser | `localStorage` | `static/local.js` |
| Android | the app's `SharedPreferences` (`rocx.local`), written to memory at once and to disk soon after | `native/android/app/src/dev/rocx/phone/Calls.kt` (`Calls.answer`) |
| iOS | the app's `NSUserDefaults`, under `rocx.local.<key>` | `native/ios/src/shell.rs` (`Ios::ask`) |
| The Mac runner (tests) | memory, for the run | `native/mac/src/main.rs` |

The values outlive the app being closed, and go when it is uninstalled.

## Not yet

- Two tabs of one app don't see each other's changes until a reload (solid-primitives' `sync`, from
  the browser's `storage` event).
- One value per key, read and written whole: a list of a thousand games is written whole at each
  change.

## Used by

`examples/rack` keeps its players, the game in progress and the games played with it.
