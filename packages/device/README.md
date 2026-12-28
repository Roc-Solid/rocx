# device

What a page asks of the device it runs on, for Roc Solid apps: sound files played from a handler
(`Audio`), the phone's vibration motor (`Vibrate`), signals that keep themselves on the device
(`Storage`), and a phone app's updates over the air (`Updates`). Each works in a browser through a plugin of its own, whose script is the browser's half,
and on a phone through the shell, which answers by the same name. An app lists the plugins of the
features it uses, so each script reaches only the apps that list it.

The docs site's [Device page](https://roc-solid.github.io/ecosystem/device) is the reference: each
feature with its rules and its script, the name and JSON each sends, what each target does, and what
it doesn't do yet.

## Installing it

Name the package in the app's header, and list the plugin of each feature the app uses:

```roc
# main.roc
app [program] { device: "…/packages/device/main.roc", pf: platform "…/server/platform/main.roc" }

import device.AudioPlayer
import device.BrowserStorage
import device.Updater
import device.Vibrator
import Generated/App

program = App.program({
	# …
	plugins: [AudioPlayer.plugin(), Vibrator.plugin(), BrowserStorage.plugin(), Updater.plugin()],
})
```

Then import the module where a handler or a component uses it, on either half of the app:

```roc
import device.Audio
import device.Vibrate
import device.Storage
import device.Updates

<button on:click={|| Audio.play!("/sounds/eat.wav")}>Eat</button>
<button on:click={|| Vibrate.pattern!([200, 100, 200])}>Buzz twice</button>

(table!, set_table!) = Storage.signal!("rack.table", Rack.idle)

newer! = Updates.ready!()
{if (newer!()) <button on:click={|| Updates.restart!()}>Restart to update</button> else <></>}
```

### A list

A signal's `set!` writes its whole value. What grows (the games played, notes, a log) is a list, which
keeps each item by itself:

```roc
import device.Storage
import device.StorageList

games : StorageList(Game)
games = Storage.list("acme.games")

_ = games.put!(game.id, game)                    # one item written, however many there are
match games.latest!({ limit: 20 }) {             # a page, the newest first
	Ok(items) => …                               # each Kept({ id, at, value }) or Unreadable({ … })
	Err(_) => …
}
_ = games.remove!(game.id)                       # both answer a Try: what couldn't be kept
```

A page shows a list as a signal, `signal!`: the newest items, read once the page is drawn and again after
each `put!` and `remove!` called on it, and older ones as they are asked for:

```roc
view! = |_| {
	games = Acme.games.signal!({ limit: 20 })
	<>
		<ul>{...games.items!().map(|item| <Line key={Line.id(item)} item={item} />)}</ul>
		{if (games.more!()) <button on:click={|| games.load_more!()}>Older</button> else <></>}
	</>
}
```

It doesn't see a change made past it: on the list itself (`Acme.games.put!`), by another signal of the
list, or in another tab. A page made later reads what is kept then. There is no SQL and no search: an item is JSON, picked through in Roc. When the shape of
`Game` changes, the items kept before come back as `Unreadable` with their JSON, to convert and put
again. [Rack](../../examples/rack/History.roc) keeps its games so.

## API

`Audio`, `Vibrate`, `Storage`, `StorageList`, `ListSignal` and `Updates` are compiled by both halves (`main.roc` and `browser.roc` list them);
the plugins by the server's half alone (`main.roc`). Each plugin is a function of no arguments (`AudioPlayer.plugin()`):
a plugin is generic in the app's context type, and in Roc a plain value can have only one type.

| Module | Function | What it does |
|---|---|---|
| `Audio` | `play! : Str => {}` | Plays the sound file at the URL, at its own volume and speed. |
| | `play_with! : Str, { volume : F64, rate : F64 } => {}` | Plays it at a `volume` (0 to 1) and a `rate` (2.0 is twice as fast, and an octave higher). |
| `AudioPlayer` | `plugin : () -> Plugin.Value(context)` | The audio plugin: `static/audio.js`, the player, at `/rocx/plugins/audio/audio.js`. |
| `Vibrate` | `once! : U64 => {}` | Buzzes once for that many milliseconds: `pattern!([ms])`. |
| | `pattern! : List(U64) => {}` | Buzzes in a pattern: milliseconds on, off, on…, as `navigator.vibrate` takes them. Each step is cut to 10 s, and only the first 32 play. |
| `Vibrator` | `plugin : () -> Plugin.Value(context)` | The vibrate plugin: `static/vibrate.js`, at `/rocx/plugins/vibrate/vibrate.js`. |
| `Storage` | `signal! : Str, a => ((() => a), (a => {}))` | A signal kept under the key: `default` until what the device keeps is read (once the page is drawn), and when it keeps nothing there or something that isn't `a`'s JSON. Each `set!` keeps the value at once. `a` has `==` and JSON both ways. |
| | `loaded! : () => (() => Bool)` | Whether the page's kept signals hold what the device keeps: false while the server renders and a browser hydrates, true once the page is drawn. Ask for it after the page's `signal!`s. |
| | `read! : Str => Try(a, [Missing, Unanswered, BadAnswer(Str)])` | What the device keeps under the key, now. |
| | `write! : Str, a => Try({}, [NotKept, Unanswered])` | Keeps the value under the key, now. |
| | `remove! : Str => Try({}, [NotKept, Unanswered])` | Keeps nothing under the key any more. |
| | `list : Str -> StorageList(a)` | A list kept under the name, each item by itself: for what grows. |
| `StorageList` | `put! : StorageList(a), Str, a => Try({}, [NotKept, Unanswered])` | Keeps the item under its id: the newest, or in its place when the list has that id. |
| | `latest! : StorageList(a), { limit, before } => Try(List(Item(a)), [Unanswered, BadAnswer(Str)])` | The newest items: `limit` at most (50), from `Newest` or `Before(at)`, the page after one whose last item was at `at`. Each is `Kept({ id, at, value })`, or `Unreadable({ id, at, json, why })` when it isn't `a`'s JSON any more. |
| | `get! : StorageList(a), Str => Try(a, [Missing, Unanswered, BadAnswer(Str), Unreadable({ json : Str, why : Str })])` | The item under the id, or its JSON when it isn't `a`'s any more. |
| | `remove! : StorageList(a), Str => Try({}, [NotKept, Unanswered])` | Keeps the item no more. |
| | `count! : StorageList(a) => Try(U64, [Unanswered, BadAnswer(Str)])` | How many items there are. |
| | `signal! : StorageList(a), { limit } => ListSignal(a)` | The list as a page shows it: the newest `limit` items (50), read once the page is drawn. `a` has `==` too. |
| `ListSignal` | `items! : ListSignal(a) => List(Item(a))` | The items read so far, the newest first. |
| | `count! : ListSignal(a) => U64` | How many the list has. |
| | `more! : ListSignal(a) => Bool` | Whether it has older ones than those read. |
| | `load_more! : ListSignal(a) => {}` | Reads the next `limit`. |
| | `put!`, `remove!` | As the list's, and the items read again. |
| `BrowserStorage` | `plugin : () -> Plugin.Value(context)` | The storage plugin: `static/storage.js`, at `/rocx/plugins/storage/storage.js`. |
| `Updates` | `ready! : () => (() => Bool)` | Whether a newer version of the phone's app waits for it to start again; false in a browser. |
| | `needs_install! : () => (() => Bool)` | Whether a newer version is there that no update brings: the person installs it (D-275); false in a browser. |
| | `version! : () => (() => Str)` | The version that runs, `version` in `mobile.properties` as it was built: the update's once one started. `""` in a browser and under `rocx dev`. |
| | `restart! : () => {}` | Ends the app and opens it again, at its first page, with the version that waits. |
| | `check! : () => {}` | Looks for a newer version now. The app looks by itself as it starts, and when it comes back to the screen ten minutes or more after the last look. |
| `Updater` | `plugin : () -> Plugin.Value(context)` | The updater plugin: `static/updates.js`, at `/rocx/plugins/updates/updates.js`, which answers that a browser has nothing to update. |

Every page loads a listed plugin's script before `start.js`, so what it registers is there before
the page wakes.

## On a phone

A phone needs no script: the host hands each call to a native half with the same name, and an app
lists the plugins only for its browsers. Where a target has no half, the call does nothing, and
fails nothing: the engine logs it as unanswered.

### Audio

| Target | What `audio.play` does | Its half |
|---|---|---|
| A browser | plays the file in an HTML `Audio` element | `static/audio.js` |
| Android | plays the file with a `MediaPlayer`, fetched from the app's server when its URL is a path, at the volume and rate given | `native/android/app/src/dev/rocx/phone/Calls.kt` (`Calls.call`) |
| iOS (the simulator) | nothing yet: the call is logged as unanswered | none |
| The Mac runner (tests) | prints the call | `native/mac/src/main.rs` |

### Vibrate

| Target | What `vibrate.pattern` does | Its half |
|---|---|---|
| A browser | passes the pattern to `navigator.vibrate`: Chrome on Android buzzes; elsewhere nothing | `static/vibrate.js` |
| Android | plays the pattern on Android's `Vibrator`, as a waveform; the app's manifest asks for `android.permission.VIBRATE`, granted at install | `native/android/app/src/dev/rocx/phone/Calls.kt` (`Calls.call`) |
| iOS (the simulator) | nothing yet: the call is logged as unanswered | none |
| The Mac runner (tests) | prints the call | `native/mac/src/main.rs` |

### Storage

| Target | Where `storage.get`, `storage.set` and `storage.remove` keep the values | Its half |
|---|---|---|
| A browser | `localStorage` | `static/storage.js` |
| Android | the app's `SharedPreferences` (`rocx.local`), written to memory at once and to disk soon after | `native/android/app/src/dev/rocx/phone/Calls.kt` (`Calls.answer`) |
| iOS (the simulator) | the app's `NSUserDefaults`, under `rocx.local.<key>` | `native/ios/src/shell.rs` (`Ios::ask`) |
| The Mac runner (tests) | memory, for the run | `native/mac/src/main.rs` |

| Target | Where `storage.list.*` keep a list's items | Its half |
|---|---|---|
| A browser | `localStorage`, a key an item (`rocx.list:<list>/<id>`), about 5 MB with all the site keeps | `static/storage.js` |
| Android | a table in the app's SQLite database, `rocx.storage.db` | `native/android/app/src/dev/rocx/phone/Items.kt` |
| iOS (the simulator) | the same table, in `Application Support/rocx.storage.db`, by the system's SQLite | `native/core/src/items.rs` |
| The Mac runner (tests) | the same, in memory for the run | `native/core/src/items.rs` |

What is kept outlives the app being closed, and goes when it is uninstalled.

### Updates

| Target | What `updates.state`, `updates.version`, `updates.restart` and `updates.check` do | Its half |
|---|---|---|
| A browser | nothing to update: `ready!()` and `needs_install!()` stay false, `version!()` is `""`, the calls do nothing | `static/updates.js` |
| Android | for an app built with `--updates` (D-268), the updates it found, and a restart into one; for any other, only its version | `native/core/src/updates.rs`, and `native/android/app/src/dev/rocx/phone/Updates.kt` |
| iOS (the simulator) | takes no updates yet: `ready!()` stays false; `version!()` is the app's | `native/core/src/updates.rs` |
| The Mac runner (tests) | takes none | `native/core/src/updates.rs` |

A version found starts by itself the next time the app starts, so a page that says nothing of it is
up to date a start later. An app looks as it starts and as it comes back to the screen; a page that stays
open asks again with `set_interval!(300_000, Updates.check!)`. `ready!()` and `restart!()` are for the page that offers it sooner; what the
page holds and didn't keep is gone with the restart, so a person chooses when. A page that shows either asks the phone
`updates.state` every five seconds until it is told so, and never again in a browser, where there is nothing to update. `needs_install!()` is for a version whose phone half this app lacks:
no update brings it, so the page says where the newer app is (its page in Google Play for an app from there, else an APK). `native/README.md`,
"Updates over the air", says how to build and serve them.

`PROPOSALS.md` says what it waits on.
