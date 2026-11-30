# device

What a page asks of the device it runs on, for Roc Solid apps: sound files played from a handler
(`Audio`), the phone's vibration motor (`Vibrate`), and signals that keep themselves on the device
(`Local`). Each works in a browser through a plugin of its own, whose script is the browser's half,
and on a phone through the shell, which answers by the same name. An app lists the plugins of the
features it uses, so each script reaches only the apps that list it.

The user guide is the docs site's [Device page](https://roc-solid.github.io/ecosystem/device); this
file is the reference.

## Installing it

Name the package in the app's header, and list the plugin of each feature the app uses:

```roc
# main.roc
app [program] { device: "…/packages/device/main.roc", pf: platform "…/server/platform/main.roc" }

import device.AudioPlayer
import device.LocalStore
import device.Vibrator
import Generated/App

program = App.program({
	# …
	plugins: [AudioPlayer.plugin({}), Vibrator.plugin({}), LocalStore.plugin({})],
})
```

Then import the module where a handler or a component uses it, on either half of the app:

```roc
import device.Audio
import device.Vibrate
import device.Local

<button on:click={|| Audio.play!("/sounds/eat.wav")}>Eat</button>
<button on:click={|| Vibrate.pattern!([200, 100, 200])}>Buzz twice</button>

(games!, set_games!) = Local.signal!("rack.games", Rack.no_games)
```

## API

`Audio`, `Vibrate` and `Local` are compiled by both halves (`main.roc` and `browser.roc` list them);
the plugins by the server's half alone (`main.roc`). Each plugin takes `{}` though it has no options:
a plugin is generic in the app's context type, and in Roc a plain value can have only one type.

| Module | Function | What it does |
|---|---|---|
| `Audio` | `play! : Str => {}` | Plays the sound file at the URL, at its own volume and speed. |
| | `play_with! : Str, { volume : F64, rate : F64 } => {}` | Plays it at a `volume` (0 to 1) and a `rate` (2.0 is twice as fast, and an octave higher). |
| `AudioPlayer` | `plugin : {} -> Plugin.Value(context)` | The audio plugin: `static/audio.js`, the player, at `/rocx/plugins/audio/audio.js`. |
| `Vibrate` | `once! : U64 => {}` | Buzzes once for that many milliseconds: `pattern!([ms])`. |
| | `pattern! : List(U64) => {}` | Buzzes in a pattern: milliseconds on, off, on…, as `navigator.vibrate` takes them. Each step is cut to 10 s, and only the first 32 play. |
| `Vibrator` | `plugin : {} -> Plugin.Value(context)` | The vibrate plugin: `static/vibrate.js`, at `/rocx/plugins/vibrate/vibrate.js`. |
| `Local` | `signal! : Str, a => ((() => a), (a => {}))` | A signal kept under the key: `default` until what the device keeps is read (once the page is drawn), and when it keeps nothing there or something that isn't `a`'s JSON. Each `set!` keeps the value at once. `a` has `==` and JSON both ways. |
| | `loaded! : {} => (() => Bool)` | Whether the page's kept signals hold what the device keeps: false while the server renders and a browser hydrates, true once the page is drawn. Ask for it after the page's `signal!`s. |
| | `read! : Str => Try(a, [Missing, Unanswered, BadAnswer(Str)])` | What the device keeps under the key, now. |
| | `write! : Str, a => Try({}, [NotKept, Unanswered])` | Keeps the value under the key, now. |
| `LocalStore` | `plugin : {} -> Plugin.Value(context)` | The local plugin: `static/local.js`, at `/rocx/plugins/local/local.js`. |

Every page loads a listed plugin's script before `start.js`, so what it registers is there before
the page wakes.

## How it works

Each feature is a name and JSON arguments, the same on every target:

| Feature | The call | Its arguments | Its answer |
|---|---|---|---|
| `Audio.play!`, `Audio.play_with!` | `Browser.call!("audio.play", …)` | `{ url, volume, rate }` | none |
| `Vibrate.once!`, `Vibrate.pattern!` | `Browser.call!("vibrate.pattern", …)` | `{ pattern }` | none |
| `Local.read!`, `Local.signal!` | `Browser.ask!("local.get", …)` | `{ key }` | the text kept under the key, `""` for none |
| `Local.write!`, a signal's `set!` | `Browser.ask!("local.set", …)` | `{ key, value }` (the value's JSON) | whether it was kept |

`Browser.call!` runs once the handler is done and the page is patched with what the handler wrote;
a handler that waits for the server and runs again calls once. Only a handler calls it (an event's
handler, a timer, an effect's apply): called while a hole, a memo or a component's body is
computed, or on the server, it fails. `Browser.ask!` (D-159) answers at once, anywhere.

**Sounds.** A URL that begins with `/` is the site's, under its base (`under`, which the runtime
gives every effect: `/sounds/eat.wav` is `/rocx/sounds/eat.wav` on a copy served at `/rocx/`); a
whole URL plays from anywhere. A volume or rate no sound could use (NaN, an infinity, below 0, above
1000) is 1 before it is sent; the player keeps the volume between 0 and 1 and the rate between 1/16
and 16, with `preservesPitch` off, so the pitch moves with the speed. Browsers keep a page silent
until the reader has done something on it: until then nothing plays, and that is no error. A file
that can't be played is told on the console. The package brings no sound files: the app serves its
own, as any other file (the docs site's are made by `site/sounds.mjs`, examples/quiz's and
examples/pomodoro's by a `sounds.mjs` of their own).

**Vibration.** A browser with no motor, or none it lets a page use (a computer's, Safari, Firefox),
does nothing, and nothing fails. A browser may refuse to buzz for a page the reader hasn't touched
yet; that isn't an error either.

**Kept values.** A key is the app's: a browser shares `localStorage` among every page of a site, so
give the keys a prefix (`rack.games`). A value is kept as its JSON, so change its type with care: a
value of the old shape is passed over (the signal holds its default) and replaced at the next
`set!`. A page's HTML is rendered where nothing is kept (by the server, or by `rocx build --static`),
with the defaults, so `signal!` reads in an `on_settled!`: after the page hydrates in a browser, at
once on a phone. `loaded!` is another `on_settled!`, after the signals' reads; a page shows a
placeholder until it is true, so nothing flashes by. A browser that keeps nothing for the page
(storage turned off, or full) answers `false` to `local.set` (`Err(NotKept)`): the signal still
changes, and the value lives as long as the page.

Without a feature's plugin in the app's plugins, nothing answers it in a browser: the console says
which plugin would ("no effect is called audio.play: the audio plugin's script registers it: is the
audio plugin in the app's plugins?"), and a kept value lives as long as the page.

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

### Local

| Target | Where `local.get` and `local.set` keep the values | Its half |
|---|---|---|
| A browser | `localStorage` | `static/local.js` |
| Android | the app's `SharedPreferences` (`rocx.local`), written to memory at once and to disk soon after | `native/android/app/src/dev/rocx/phone/Calls.kt` (`Calls.answer`) |
| iOS (the simulator) | the app's `NSUserDefaults`, under `rocx.local.<key>` | `native/ios/src/shell.rs` (`Ios::ask`) |
| The Mac runner (tests) | memory, for the run | `native/mac/src/main.rs` |

The values outlive the app being closed, and go when it is uninstalled.

## Not yet

- A sound can't be stopped, paused or looped once it starts; a play answers nothing, so the app
  can't tell when a sound ends, or whether it played; a file can't be loaded ahead of its first play.
- iOS plays no sound and buzzes no motor (TODO.md, "Phones").
- Two tabs of one app don't see each other's kept values change until a reload, and a value is read
  and written whole (`PROPOSALS.md`).

## Used by

`examples/pomodoro` plays a chime and buzzes `[300, 150, 300]` when a focus session ends;
`examples/quiz` plays its sounds; `examples/rack` keeps its players, the game in progress and the
games played; the docs site's games play theirs.
