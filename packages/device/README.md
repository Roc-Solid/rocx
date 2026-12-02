# device

What a page asks of the device it runs on, for Roc Solid apps: sound files played from a handler
(`Audio`), the phone's vibration motor (`Vibrate`), and signals that keep themselves on the device
(`Local`). Each works in a browser through a plugin of its own, whose script is the browser's half,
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
import device.LocalStore
import device.Vibrator
import Generated/App

program = App.program({
	# …
	plugins: [AudioPlayer.plugin(), Vibrator.plugin(), LocalStore.plugin()],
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
| `Local` | `signal! : Str, a => ((() => a), (a => {}))` | A signal kept under the key: `default` until what the device keeps is read (once the page is drawn), and when it keeps nothing there or something that isn't `a`'s JSON. Each `set!` keeps the value at once. `a` has `==` and JSON both ways. |
| | `loaded! : () => (() => Bool)` | Whether the page's kept signals hold what the device keeps: false while the server renders and a browser hydrates, true once the page is drawn. Ask for it after the page's `signal!`s. |
| | `read! : Str => Try(a, [Missing, Unanswered, BadAnswer(Str)])` | What the device keeps under the key, now. |
| | `write! : Str, a => Try({}, [NotKept, Unanswered])` | Keeps the value under the key, now. |
| `LocalStore` | `plugin : () -> Plugin.Value(context)` | The local plugin: `static/local.js`, at `/rocx/plugins/local/local.js`. |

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

### Local

| Target | Where `local.get` and `local.set` keep the values | Its half |
|---|---|---|
| A browser | `localStorage` | `static/local.js` |
| Android | the app's `SharedPreferences` (`rocx.local`), written to memory at once and to disk soon after | `native/android/app/src/dev/rocx/phone/Calls.kt` (`Calls.answer`) |
| iOS (the simulator) | the app's `NSUserDefaults`, under `rocx.local.<key>` | `native/ios/src/shell.rs` (`Ios::ask`) |
| The Mac runner (tests) | memory, for the run | `native/mac/src/main.rs` |

The values outlive the app being closed, and go when it is uninstalled.

`PROPOSALS.md` says what it waits on.
