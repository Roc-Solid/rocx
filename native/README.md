# The phones: an app's `.rocx` pages as native views (D-063, D-158)

This is the phones' living document, with its design beside it ([DESIGN.md](DESIGN.md)); both were
`spike/native-apps/` until 2026-11-30, when the spike's write-up, its evidence and its screen moved
here, beside the hosts they describe.

Built 2026-11-23 on branch `nxy7/native-android` (from `native-apps`), following
[DESIGN.md](DESIGN.md); in master since 2026-11-24, as an experiment to iterate on: nothing of it
runs unless asked for (`rocx dev --android`, `rocx build --android`), and the web's code paths
are the same. One screen, [phone-hello](phone-hello/), runs as real Android views on
the emulator, with no JavaScript and no WebView, and talks to the app's rocx server with the same
typed endpoint calls the browser makes (`Api`, D-037). The same `.rocx` runs unchanged in a
browser.

Since D-158 (2026-11-29) a phone runs rocx-engine (`engine/`), the one engine the browser and the
server's render run too, so what the engine does (signals, holes, rows, navigation, actions, live
updates) a phone does as the browser does. Under the engine, `native/core` is rocx-native, the
phones' own: the native renderer and the phone's services. Under that, each phone has a shell,
which shows the views and does what only that phone can: Android's (`native/android`) and iOS's
(`native/ios`, on the simulator). Below, each part says which of the three it is, and "the host" is
the native library they make together (`librocx.so` on Android), the same one for every app, as against the shell's Kotlin or
UIKit side. `spike/one-runtime/` has how that came about.

```
native/phone-hello/routes/+page.rocx
   │ rocx generate --client                    (the browser's copy: main.roc on web/platform)
   └─roc --target=wasm32 ──► app.wasm (the app's Roc alone, D-279)
                                   │ over engine.wasm (engine/ for wasm32), by start.js: the browser
                                   │ over native/module, run by an interpreter, a phone, in
                                   ▼
        lib/arm64-v8a/librocx.so (engine/ + native/core + native/android, Rust, for every app)
                                   │ JNI
                                   ▼
                              Kotlin applier ──► android.widget.*
```

## What it is

- **`engine/`** (rocx-engine, D-158), the browser's and the server's render's too: web/platform's 83
  hosted functions (`engine/src/hosted.rs`), and the reactive engine they drive
  (`engine/src/engine.rs`): computations, signals, memos and their waits, selectors, `<Loading>`,
  `<Errored>`, a hole's `if` and `match` and its `.map`'s keyed rows (D-070, D-071; templates,
  D-084), contexts, effects and render effects, cleanups, handlers that wait for the server and run
  again, actions and submissions (`engine/src/engine/submissions.rs`), timers, frames, titles. It
  builds a document of its own (`engine/src/dom.rs`: elements, text, the comment pairs that mark a
  hole's range, fragments), which `web/engine.js` applies to a browser's DOM and the server writes
  as HTML. Navigation (`engine/src/nav.rs`) and live updates (`engine/src/live.rs`) are the
  engine's (below, Pages, sessions and the server). What it can't do itself (a request, a timer,
  the clock, a tap's default action) it asks of its front end's `Platform`
  (`engine/src/platform.rs`).
- **`native/core`** (rocx-native, Rust, no Android code): the phones' half under the engine, and the
  engine's `Platform` on a phone. Each shell gives it a `Platform` of its own (`src/lib.rs`: wake
  the main thread, apply a batch, measure text, and what only that phone does), which `Platform::…`
  means below. After each flush the engine's document is projected onto native views and compared
  with what was sent last (`src/native.rs`), laid out by Taffy (`src/layout.rs`, D-137), and what
  changed sent as ops. The page's CSS (`src/css.rs`, `src/values.rs`) is resolved as a browser
  resolves it, for the subset a phone does (below, CSS and layout). An HTTP/1.1 client
  (`src/http.rs`, with `src/tls.rs` for HTTPS) asks the server on threads of its own, with a cookie
  jar (`src/cookies.rs`). Images' files (`src/media.rs`) and what a browser does with a page's
  controls (`src/controls.rs`: a tap's default action, a form's validation and files) are D-139's
  (below, Controls, media and custom elements' phone halves); an app's page halves' questions and
  hooks (`src/pages.rs`) are D-141's (below, Page halves), and the page functions apps commonly
  register for `Browser.call!` are `src/calls.rs`; what moves on the screen (`src/motion.rs`: CSS
  animations and transitions, glides, page transitions, Roc's transition directives as the engine
  starts and ends them) is D-142's (below, Motion, keys and presses); an `<svg>`'s drawing is
  `src/svg.rs`, and signing in through a browser tab `src/handoff.rs` (D-144). `src/machine.rs` runs
  the app's Roc (D-267), `src/updates.rs` keeps its updates (D-268), and `src/items.rs` is the table of
  packages/device's lists (D-271; Android's shell has its own, `Items.kt`).
- **`native/android`**, Android's shell: its half in Rust (`src/lib.rs`: `JNI_OnLoad`, `Rocx.start`
  and `Rocx.send`, the main looper's wake pipe, logcat), and the Kotlin shell (`app/`): one
  activity, and an applier that walks a batch of ops into Android views (a box is a `Box`, a
  ViewGroup that puts each child at the frame the host's layout gave it; a block's text a `TextBox`,
  its styled runs drawn by a `StaticLayout`; every view's CSS paint a `CssPaint`; fields, checkboxes
  and radios the platform's own; an image an `ImageBox`, a video a `VideoBox`, a select a
  `SelectBox`; the system's pickers for dates and files; an app's phone halves of its custom
  elements, `Elements.kt`, and of its page scripts, `Pages.kt`; touches given to what is drawn where
  they land, `Touches.kt`; the display's frames for what moves, `Frames.kt`; a hardware keyboard's
  keys, `Keys.kt`; a press's ripple, `Press.kt`). `rocx build --android` builds an app's APK
  (with the Kotlin in the app's `android/` folder), and `rocx dev --android` the dev client.
- **`native/module`** and **`native/bridge`** (D-267): the app's Roc on a phone is a WebAssembly
  module, which `native/core`'s `machine.rs` runs in an interpreter (wasmi). `native/module` is
  what that module runs over, in the host since D-279 (its memory, and each hosted function passed on);
  `native/bridge` writes both sides of the way across from `engine/src/hosted.rs`, as they build
  (below, How the app's Roc runs).
- **`rocx dev --android`**: the dev mode (below). The dev client is an app's APK with no app in it; it
  starts each build `rocx dev` makes.
- **`native/ios`**, iOS's shell, on the simulator (D-158): Rust and objc2, with no Swift
  (`src/shell.rs`: the process, its `Platform` half, touches and keys; `src/applier.rs`: the same
  ops as UIKit views; text by CoreText, CSS paint on layers, SVG by Core Graphics). `rocx build
  --ios` builds it, `rocx run` opens it, and runs it with steps (`-- --steps "tap:Add dump"`).
- **`native/mac`**: the same engine, rocx-native and ops on the Mac, with a recording renderer: it
  mounts an app's module (`--app app.wasm`), prints the screen as an outline, and takes taps and typing as
  steps. It is how the engine was debugged, the build uses it to say what a phone ignores, and the
  conformance suite runs pages on it (`dom`, `fire:`, `--stdin`).
- **`web/platform`** is the phones' platform too, with no copy of it since D-279: an app's
  `app.wasm` is its Roc alone, and runs over `native/module` on a phone (`rocx self-build --host
  phone` links that, and the host has it in it) as it does over `web/host` in a browser. `web/host`
  and `web/engine.js` are the browser's alone.
- **`native/phone-hello`** (here, not in `examples/`, where every app has a page on the
  docs site): one page with a counter (a signal, a button, a text hole), a value
  read from `GET /api/greeting` through `Api` with `Endpoint.read!` in a memo, shown under
  `<Loading>` and `<Errored>`, with "Ask again" (`refresh!`), and a field whose text a button sends
  to `POST /api/echo` with `Api.post_echo({}).send!({ text })`, from a
  handler that waits for the answer, which is typed (`{ shout : Str, length : U64 }`, or a refusal).
- **`examples/pomodoro`** (2026-11-24), the first example app made for both: a focus timer whose
  page is a ring in SVG, buttons in a flex row and a bar of a percentage's width, and whose
  session's end plays a sound and buzzes the phone (the native handlers, below). It brought SVG,
  percentage sizes, `:where()` selectors and the phone's halves of `audio.play` and
  `vibrate.pattern`. `bin/rocx dev examples/pomodoro --android`.

## Setting up

**To build an app** with an installed rocx (D-277): the Android SDK's build-tools and its platform 36,
and Java. Android Studio brings both. Without it, a JDK (17 or later) and Google's command-line tools:

```sh
sdkmanager "build-tools;36.0.0" "platforms;android-36" platform-tools
```

rocx takes them from `$ANDROID_HOME` (else where Android Studio puts the SDK: `~/Library/Android/sdk`,
`~/Android/Sdk` on Linux) and `$JAVA_HOME` (else Android Studio's Java, else the `java` on PATH). An app with Kotlin of
its own in `android/` needs a Kotlin compiler too: `$KOTLINC`, else Android Studio's, else the `kotlinc`
on PATH, 2.3 or later. There is no Rust, no NDK and no Gradle. An update over the air (`--update`) needs none of
this, so a server's machine can make one. An APK can't be made on Linux on arm64: Google has no
build-tools for it.

The release has the rest built, in its `native/` (`release/hosts.sh`, `release/pack.sh`):

| There | What | In a clone |
|---|---|---|
| `android/librocx.so` | the host, one for every app, with what an app's Roc runs over in it (D-279) | `native/android`, `native/core` and `native/module`, by cargo, Zig and the NDK |
| `android/parts/` | the Kotlin as dexes, with the classes an app's own Kotlin is compiled against and `--shrink` starts from | `native/android/app` and `google`, by kotlinc and d8 |
| `bin/` | `rocx-css`, `rocx-update`, and on a Mac `rocx-native-mac`, which says what a phone ignores | `native/core` and `native/mac`, by cargo |

**To build the phones' half itself**, in a clone: these, kotlinc for every app, and

| What | How |
|---|---|
| Android NDK 30.0.16248370 (2.8 GB unpacked) | `sdkmanager "ndk;30.0.16248370"`, or with Nix `NIXPKGS_ALLOW_UNFREE=1 NIXPKGS_ACCEPT_ANDROID_SDK_LICENSE=1 nix build --impure --out-link .tools/android-ndk nixpkgs#androidenv.androidPkgs.ndk-bundle`. rocx looks at `$ANDROID_NDK`, then `.tools/android-ndk`, then the SDK's `ndk/` |
| Rust's std for `aarch64-linux-android` | rocx adds it with rustup, to the Rust `just setup` put in `.tools/rust` when the system's has no rustup |

iOS is built in a clone alone, with Xcode.

## Building and running

```sh
# The app's server, on the Mac (the emulator reaches it at 10.0.2.2:8095)
bin/rocx dev native/phone-hello --port 8095

# The APK: native/phone-hello/phone-hello.apk
bin/rocx build native/phone-hello --android --origin http://10.0.2.2:8095 --label "Phone hello"
# (against a server an app built with `rocx build --dev` or `rocx generate --dev`: add --stories,
# so the phone asks for the same stylesheet, whose name is a hash of the stories' styles too)

# The emulator (headless, its AVD left as it is), the APK installed and opened
~/Library/Android/sdk/emulator/emulator -avd Medium_Phone_API_37.0 -no-window -no-audio \
    -read-only -no-snapshot-save -gpu host -cores 4 -memory 4096 &
bin/rocx run native/phone-hello --android
adb logcat -s rocx                                  # the host's log: timings, CSS ignored

# The evidence (screenshots, the views, the APK's contents, timings), with adb alone
native/evidence/run.sh
# The same .rocx in a browser (Chromium's headless shell)
node native/evidence/web-check.mjs

# A release at its deployment, over HTTPS (D-165): the phone checks its certificate itself
bin/rocx build examples/board --android --origin https://board.acme.example
bin/rocx build examples/board --ios --origin https://board.acme.example

# An app with no server (D-160): its pages and data on the phone, no address at all
# (examples/rack/mobile.properties says origin=none; --no-server does it for one build)
bin/rocx build examples/rack --android
bin/rocx build examples/rack --ios     # the simulator's, its stylesheet compiled in too

# The app on the native host, on the Mac (no phone)
cargo build --manifest-path native/Cargo.toml -p rocx-native-mac
native/target/debug/rocx-native-mac --app native/phone-hello/build/apk/app.wasm --origin http://127.0.0.1:8095 show wait:800 tap:Tap type:hello tap:Send wait:800 show
# Navigation's steps (D-138), for an app with a sign-in page: a start path, the cookie jar's
# directory, links, back, the history. --app is always needed: build/apk/app.wasm of an app built with --android
native/target/debug/rocx-native-mac --app app/build/apk/app.wasm --origin http://127.0.0.1:8095 --path /login --files /tmp/jar \
    wait:800 type:ada@acme.example enter wait:800 where cookies link:Settings wait:800 back where
```

The runner's steps: `show`, `ops`, `wait:<ms>`, `tap:<text>` (a button), `type:<text>` (the first
field), `enter`, `textarea:<text>`, `check:<text>` (the checkbox or radio beside that text), `at:<id>`
and `at:<id>=<text>` (a view by its id: tapped, or typed into), `link:<text>` (a link), `nav:<to>`
(`Router.navigate!`), `back`, `where` (the location and the history), `cookies`, `css`; layout's
(D-137): `show` prints each view's frame (`[x y wxh]`, in its parent), `boxes` each element's box on
the page (tag, class, x, y, w, h: what a browser's `getBoundingClientRect` says, to compare),
`width:<dp>` (the screen's width: a rotation), `scroll:<dp>` (the screen scrolled that far, as a
shell tells it: `on:inview` and `on:passing` follow, D-198), `time` (the last layout's), `bench:<n>`
(n renders with nothing changed); signing in through a browser tab's (D-144): `--handoff <path>` and `--back
<uri>` (the manifest's), `tab-to:<file>` (the URL the last tab opened at, for a script to play the
tab), `return:<uri>` and `return-from:<file>` (the app opened at its URI, the second once a script
wrote it); Google's account sheet's (D-150): `--google <path>` (the manifest's), `google-to:<file>`
(the client id and nonce the sheet was shown with, for a script to make a token), `google:<token>`
and `google-from:<file>` (the sheet gave that ID token), `google-cancel`, `google-fail:<why>`.
The emulator reaches a server on the Mac at `10.0.2.2`; with `adb reverse tcp:<port> tcp:<port>` it
reaches it at `http://127.0.0.1:<port>`, the address `rocx dev` says is the server's own, so cookies, a
server's cross-site form check, its redirects to its own origin and a provider's way back to it agree
(`--origin http://127.0.0.1:<port>`; at `localhost` a provider's sign-in comes back without its cookies). `rocx run --path /login` opens the app at a path, `--origin` at another
server than its build's, and `--device` says which phone.

`rocx build --android` (`rocx-cli/Android.roc`, D-265; `rocx help build` lists its options) makes, in
order, with its work in the app's `build/apk/`: the browser's copy (`rocx generate --client`); the app's module, as a browser's is built
(`rocx-cli/AppWasm.roc`: `app.wasm`, which goes to `assets/rocx/`, stored); `cargo build --release --target
aarch64-linux-android -p rocx-android` (`lib/arm64-v8a/librocx.so`, 16 KB pages, linked by the NDK's
clang; the source files its panics name are written without the builder's home directory);
the Kotlin as dex parts (below); `aapt2 link`, the dex files and the library zipped in (the
library stored, `extractNativeLibs="false"`), `zipalign -P 16`, `apksigner` with the app's key,
else Android's debug key (below); then the same `app.wasm` mounted once on the Mac by `native/mac`, whose warnings are printed
as `phone: …`.

**The app's settings (D-269).** `mobile.properties`, beside the app's `main.roc`, is what both phones'
builds are told, `name=value` lines, committed with the app:

```properties
id=dev.acme.app
label=Acme
version=1.2.0
icon=icon.png
origin=https://app.acme.example
updates=/updates
google=/auth/google
```

`id` is its application id (Android; the package Google's Android OAuth client and a store know it by)
and its bundle id (iOS), `dev.rocx.example.<the folder>` without one: letters and digits alone suit both, as
Android takes no `-` and Apple no `_`. `label` is its name on the phone. `version` is the
one people read, one to three numbers with dots (`0.1` without it); the number Android compares two APKs by is
the build's own, the minutes since 1970. `icon` (D-276, Android's alone so far) is
a square PNG, 512 pixels at least (1024 suits both stores), filled to its edges, with what matters in its middle
two thirds: the launcher cuts it to its own shape. `origin` is its server, or `none`;
without one, `rocx dev`'s on this machine, which a phone away from it can't reach. `updates` (below, Updates
over the air) and `google` (below, Google's account sheet) are Android's alone so far. `--id`, `--label`,
`--origin`, `--no-server`, `--updates` and `--google` say otherwise for one build. A name that is none of these stops
the build. `rocx dev --android` reads none of it: the dev client asks `rocx dev`.

**The app's key (D-150, D-272).** Without a key of its own, an APK is signed with Android's debug key,
`~/.android/debug.keystore` (alias `androiddebugkey`, password `android`: Android Studio's; made as it
makes it if there is none), so the signing certificate's SHA-1, which an Android OAuth client names
with the package, is the same in every checkout and on every build. The build prints the package,
the SHA-1, which key signed it and the URI to list in `AUTH_APPS`.

An app that people install needs its own key first: Android puts an APK over an installed one only if the
same key signed both, and uninstalling loses what the app kept. Make it once (it asks for a password and a
name):

```sh
keytool -genkeypair -keystore acme.p12 -storetype PKCS12 -alias acme -keyalg RSA -keysize 4096 -validity 10950
base64 < acme.p12 | tr -d '\n'
```

and put both in the environment or the app's `.env`, which is never committed:

```sh
ROCX_ANDROID_KEYSTORE=…            # what base64 said
ROCX_ANDROID_KEYSTORE_PASSWORD=…
```

Keep a copy somewhere else: with the key lost, no APK can replace the installed ones.

**For Google Play (D-278)**, which takes an app bundle and makes each phone's APK of it:

```sh
bin/rocx build examples/rack --android --aab     # examples/rack/rack.aab
```

It is the APK's parts in another zip, signed (`jarsigner`) with the same key, which Play calls the upload key.
rocx writes it itself; Google's [bundletool](https://github.com/google/bundletool/releases) shows what Play would
make of it:

```sh
java -jar bundletool.jar validate --bundle=rack.aab
java -jar bundletool.jar build-apks --bundle=rack.aab --output=rack.apks --connected-device
java -jar bundletool.jar install-apks --apks=rack.apks
```

- **Play signs the APKs with a key it holds.** An app from Play and an APK from a site then don't install over
  each other, and a Google Android OAuth client names the SHA-1 the Play Console shows. To have one key for both,
  give Play the app's own when you first make the app there.
- **An app from Play takes updates over the air** as any other does: Play's
  [policy](https://support.google.com/googleplay/android-developer/answer/16559646) lets an app download code an
  interpreter runs, as the app's module is, if it does nothing the policy forbids. It doesn't let an app install
  its own APK from elsewhere: where `Updates.needs_install!` tells a page of a newer app, link its Play page.
- **No bundle of rocx's was uploaded to Play yet.**

**The Kotlin as dex parts (D-150).** The shell (native/android/app), Kotlin's library (whole),
the certificate check's Kotlin half (rustls-platform-verifier's, from its crate's AAR, D-165) and
Google's account sheet (native/android/google) are each compiled once, by kotlinc and d8 (nothing
shrunk), and kept in `native/android/build/parts/<part>-<hash>/`, named by a hash of their sources
and the tools; an app's phone halves are compiled alone against the shell's classes (`halves.jar`,
their list as `dev.rocx.apphalves.AppHalves`, which the shell finds by name), into the app's build
folder, again only when they changed. Each part is a dex of the APK's (`classes.dex`,
`classes2.dex`, …; Android 5 and later load them all), the sheet's only for an app that asks for it.
`--shrink` runs R8 over them all into one dex (Kotlin's library cut to what is used), for an APK to
ship. d8 says it can't read the Kotlin metadata of a kotlinc newer than itself for every class: one
line says how many (only Kotlin's reflection reads it, which nothing uses).

## Dev mode: `rocx dev --android`

An Expo-like loop: save a `.rocx` file, and the phone shows the change in about a second, with no
reinstall. Built 2026-11-23, after the spike, at the user's request.

```sh
bin/rocx dev native/phone-hello --port 8095 --android          # the emulator, or a phone on USB
bin/rocx dev native/phone-hello --port 8095 --android --lan    # and phones on this Wi-Fi
```

`rocx dev --android` does what `rocx dev` does (builds the app, serves it, builds again on each
save) and, with each build, builds the app's Roc for the phone too. At start it builds the dev
client (about a minute in a clone; seconds with an installed rocx, which has its parts, into the app's
`build/android/dev-client`) if it is missing, older than what
it is made from (native/'s sources, web/platform's header), or built for another fingerprint (another
Roc compiler; `rocx-dev.fingerprint` beside the APK notes the one it was built for). If `adb` sees the emulator or a phone
on USB, it reverses the server's port to it, installs the dev client if it was built or isn't on
the phone, opens it at `http://127.0.0.1:<port>`, and shows crashes from the phone's log (`adb
logcat`'s `AndroidRuntime`, `DEBUG` and `libc`) in the terminal.

**The phone's log comes over HTTP**, on Wi-Fi as on USB: the dev client sends its lines (the
engine's, Roc's `dbg`, its own) to the dev server every 200 ms (`POST /__rocx/dev/log`, a JSON
array; under `--dev` only), which logs them as its own with `from=phone`, so they show where rocx
dev runs, at their level (`dbg` at Debug). Lines the server can't take yet (it restarts between
builds) wait for the next try, the last 2,000 at most.

**Phones on Wi-Fi: `--android --lan`.** The server listens on this network (`--host 0.0.0.0`: the app, its
dev pages and endpoints are open to it while rocx dev runs), and rocx dev prints a QR code (the ecosystem's
`packages/qr`, plain Roc, which pages use too) for its page,
`http://<this computer>:<port>/rocx/android/connect.html`. The page opens the dev client at that
address (its `rocx-dev://connect?origin=…` link, through Chrome's `intent:`), or, where the client
isn't installed, downloads it (`rocx-dev.apk`, served beside the page, with Android's APK type).
Installing it that way passes Android's usual steps for an app from outside a store: Chrome's two
warnings about the download (plain HTTP; an APK), leave for Chrome to install apps, and Play
Protect's offer to scan it (choose "Install without scanning" to keep the build on the network).
The computer's address is `ipconfig getifaddr en0` (en1, en2; Linux's `hostname -I`), or
`$ROCX_LAN_IP`.

- **The dev client** (`rocx-dev.apk`, in a clone's `native/android/build/dev-client/`, else the app's
  `build/android/dev-client/`; `dev.rocx.devclient`, 6.1 MB: the
  host, the shell's dex and Kotlin's library's, whole) is the
  shell and the host every app has, with no app, and `rocx.dev` in its manifest, which says it is the
  dev client. Every 150 ms it asks the server for `/rocx/android/latest.json`; a new build's module is
  downloaded and started in place of the last (`Rocx.reload`).
- **A build for the phone** (`rocx-cli/Dev.roc`, `phone_build!`): the browser's copy compiled by
  Roc's dev backend into `app-<build>.wasm`, as an APK's is but for `--opt`, served from `build/android/static` (one more `--static` directory). It is
  announced (`latest.json`) once the server built with it has started, so the phone's first reads
  find it up; the host's HTTP client also tries a refused connection again for up to 3 s.
- **A reload** starts the app afresh, as `rocx dev`'s reload starts a page in the browser: the
  engine restarts (the last build's Roc values are dropped, never released: their code may be gone;
  answers and timers from it carry its generation and are ignored), the new build mounts, and only
  the scroll is kept. Load and mount take 3–13 ms. No state is kept across a reload, by choice
  (2026-11-24): Roc values are laid out by the code that made them, which the new build may have
  changed, and a fresh start can't be wrong about that (Expo's Fast Refresh keeps component state;
  this doesn't mean to).
- **Errors.** A build that fails shows the compiler's report, pointed into the `.rocx` file, on a red
  screen until the next build. A build for another platform (the fingerprint of web/platform's
  `main.roc` and `Host.roc` and the Roc compiler, made by `native/core/build.rs` and by `rocx dev`,
  differs) says to rebuild the dev client; rocx dev rebuilds it at its next start. A build that crashes the dev client natively (its
  library's code ends the process while it loads or mounts) is shown on the red screen at the next
  start instead of being loaded again (an app's Roc can't do that by itself: a crash or a trap of the
  module's is a page's error).
- **The app's phone halves** (D-139, D-141): when the app has an `android/` folder, rocx dev builds
  its Kotlin into a dex (kotlinc against the dev client's shell, then d8,
  some seconds; again only when the folder's Kotlin changed, at the next build) and names it in
  `latest.json` (`halves`); the client loads it from memory (`InMemoryDexClassLoader`) over its own
  classes before the build starts, so its element and page halves work in the dev loop as in an
  APK. The dev client keeps Kotlin's library whole for them (2.3 MB).
- **An app's own updates** come over the air another way (below): the dev client takes none.

Measured with `evidence/dev-loop.sh` (two taps and text typed in the field, an edit of the page's
heading, then a mistake, then its fix), on the Mac's clock from the file's write to the client's "shown" line in
`rocx dev`'s output:

| | |
|---|---|
| A `.rocx` edit, on the phone | 0.68–1.4 s after the save (100 ms debounce, the build 0.2–0.7 s, the server's restart, the 150 ms poll, the download 7–14 ms, load and mount 3–13 ms) |
| A mistake, on the red screen | 0.39–0.46 s after the save |
| What was tapped and typed | gone after the reload: a fresh start, the counter at 0 and the field empty, as the browser's reload |
| Over Wi-Fi (`--lan`, the build fetched from 192.168.0.4) | 1.0–1.4 s after the save (the download 93–136 ms; the "shown" line in the terminal up to 200 ms later, the log's batching) |

![](evidence/dev-02-reloaded.png) ![](evidence/dev-03-error.png)

`dev-01-before.png` (two taps, text typed), `dev-02-reloaded.png` (the new heading, and a fresh
start: the counter back at 0, the field empty), `dev-03-error.png`, `dev-04-fixed.png`, `dev-05-crash-guard.png` (a library whose
`roc_mount` writes to address 0, served as a build, and the client after it), `dev-06-fingerprint.png`
(the dev client uninstalled and a comment added to `Host.roc`: `rocx dev --android` installed and
opened the client, which refused the build for another platform), `dev-07-connect.png` (a client
with nothing saved: its connect screen, which loaded the build once given the address),
`dev-08-connect-page.png` (rocx dev's page for phones on Wi-Fi, in the emulator's Chrome, at the
Mac's Wi-Fi address), `dev-09-over-wifi.png` (the client after the page's link: an edit reloaded
over Wi-Fi), `dev-10-install.png` (the dev client uninstalled, the page's link fell back to the APK,
and Android's installer, after which the page's link opened it), `dev-lan.txt` (the QR code rocx dev
printed, read back by zbar) and `dev-loop.txt`. The QR encoder was checked the same way for 1 to
106 bytes (versions 1 to 6): zbar reads back every one.

## Updates over the air

An Android app can start a newer version of its pages than it was installed with (D-268):

```sh
bin/rocx build examples/pomodoro --android --origin https://pomodoro.acme.example --updates /updates
bin/rocx build examples/pomodoro --android --update      # into examples/pomodoro/static/updates
```

The first is the app, told where its updates are: a path is its own server's, an `http(s)://` address
any host of files. The second is an update, which the app's server serves with its other static files
once it is built with it; `--out` writes it elsewhere, to copy to such a host. It needs none of
Android's tools. Both need the app's key, `ROCX_UPDATES_KEY` in the environment or the app's `.env`; a build
without one prints a new key to keep.

```
<address>/<host>/latest.txt    the newest update for that host: the app's id, the host, its number (the
                               time it was built), its version, each file's hash and size; signed (Ed25519)
<address>/<host>/css.txt       the CSS properties a phone read when that host's first update was made
<address>/android/latest.txt   the newest update of any host, the same signed text
<address>/files/<sha256>       app.wasm and each stylesheet's table, and their order, gzipped, named by what they hold
```

- **The host** is `android-` and a hash of web/platform's header and `Host.roc`, `engine/src/hosted.rs`, what
  the shell answers (`Calls.kt`), the Kotlin in the app's `android/`, and how the Roc compiler lays out what an app
  and its host share, as it says in the platform's glue (`engine/src/roc_platform_abi.rs`). So a newer compiler with
  the same glue makes updates the installed apps take (D-296). An APK looks only under its own, so an
  update made after one of those changed is passed over by the apps installed before it; earlier hosts'
  folders stay beside it.
- **A newer app** (D-275). An APK also reads `android/latest.txt`: a newer version there, for another host, is
  one no update brings, and `Updates.needs_install!` tells the page, which says where the app is (examples/rack
  links its APK). `--update` warns when it is the first for its host beside another's: publish the new APK before that
  update, for the installed apps then ask for it. An APK built before D-275 doesn't look.
- **CSS.** The host leaves out how a phone draws (`native/core`), so that a fix there doesn't cut off every
  installed app. `--update` warns of each property its stylesheet uses that phones read now and didn't at
  that host's first update (`css.txt`): the oldest apps ignore it. It compares properties alone, not a new value or
  selector of one. Keep the folder between updates (`--out`), since both warnings read it.
- **The phone** (`native/core/src/updates.rs`) looks as the app starts, as it comes back to the screen
  (ten minutes or more after the last look), and when a page asks. It checks the signature before it
  reads anything else, then each file's hash, and keeps the update in the app's files once it is whole.
- **It starts** at the process's next start. Closing the app with back ends its process when an update
  waits, so opening it again starts it. A page is told, to offer a restart (packages/device's
  `Updates`; examples/pomodoro and examples/rack have the button), and which version runs
  (`Updates.version!`: the update's `version`, else the installed app's).
- **Going back.** An update that doesn't load gives way in the same start to the one before it, or to the
  APK's. One whose process ended twice before it had run for 5 s, or been left, isn't started a third time.
  A mistake that shows an error page but doesn't end the process isn't undone: publish a newer update
  (the old code built again is one).
- **A newer APK** wins over an older update.

examples/pomodoro's update is 123 KB. The files of older updates stay in `files/`; delete the folder and write
it again to be rid of them.

Tried on the Android 16 emulator, from the app's own server and from a plain file server: the
restart, back and open again, a file cut short, another key's signature, a module that isn't one, a process
ended twice, no server, and a newer APK over an older update.

## How the app's Roc runs

Since D-267 (2026-12-26) the app's Roc is a WebAssembly module on every phone, run by an interpreter
under the native engine. Until then it was machine code, linked into the host (D-063).

```
app.wasm: the app's Roc, over native/module        librocx.so: the same for every app
  its code, in one memory (1 MiB of stack)           engine/ + native/core + the shell, native/module in it
        rocx_mount, rocx_run  ◄───────────────────  a page mounts, a computation or handler runs
        roc_signal_write, …   ───────────────────►  the engine's hosted functions
```

- **Two modules, one file of the app's (D-279).** The host has `native/module` in it (`native/core/build.rs`
  takes `native/module/target/half.wasm`, which `rocx self-build --host phone` links), instantiates it, makes
  the room the app's module says it needs, and instantiates the app over it, as a page does over the
  engine's wasm. So an app of one page has the same `app.wasm` in both; one of several pages has the same
  format, but a phone's is the root with the table of the pages, in one file, and a browser's the paged one, cut.
- **What crosses.** Numbers, Strs (copied, a call's own `take` giving back an answer's bytes) and boxes:
  a box stays in the module's memory and the engine holds its address. `native/bridge` reads
  `engine/src/hosted.rs` and writes the module's half and the host's; a function whose types it doesn't
  know stops the build, saying which. The three that take or answer a list are written by hand
  (`BY_HAND`).
- **A read that isn't in yet, and a crash.** The hosted function notes why and the import answers an
  error, on which the interpreter unwinds the module: no jump over native frames. A trap (the stack's
  end, no memory left, an endless recursion) ends the same way, as a crash of that computation.
- **What a module can do.** Only call the hosted functions. Each address it gives is checked against
  its memory.
- **How deep.** 100,000 calls and a 64 MiB stack of the interpreter's (wasmi's own limit is 1,000
  calls).
- **Why an interpreter.** iOS lets no app make machine code, so no compiler of WebAssembly can run
  there; and what the stores let an app download is code it interprets. It costs little because most
  of an app's time is the engine's, layout's and the views', which stay native: `spike/ota-wasm`
  has the measurements, and those below are the build's as it is.

## How it runs on the phone

- **One thread.** `Rocx.start` (in the activity's `onCreate`), `Rocx.send` (a view's event) and the
  looper's callback all run on the main thread: the engine, Roc, rocx-native and the applier, as the
  browser runs the wasm and `web/engine.js` on its main thread. A request or a timer waits on a
  thread of its own, posts what happened, and writes a byte to a pipe the main `ALooper` watches;
  the callback drains it and runs `pump` (answers in, a flush, one batch out).
- **A read that isn't in yet** (`Endpoint.read!` before the answer, a memo without its first value)
  ends its computation: the hosted function notes why and the interpreter unwinds the module (above; a
  browser's is a `try` in the page's JavaScript).
  The engine then does what it does in a browser (`roc::Abort::Wait`): the nearest `<Loading>` shows
  its fallback, and the computation runs again once the answer is in. A handler that waits
  (`Endpoint.send!`) has its writes dropped and runs again with the answer, so the POST is typed end
  to end.
- **Two JNI calls a flush.** rocx-native projects the engine's document onto views after each flush
  and sends only what changed, as bytes, to `Rocx.apply`: `CREATE id kind tag`, `SET id key value`,
  `CHILDREN id [ids]`, `DESTROY id`, `ROOT id`, `TITLE text` (`native/core/src/native.rs`). Then it
  lays the views out (D-137: Taffy, the text measured by the applier, `Rocx.measure`) and sends
  their frames: `FRAME id x y w h` and, for what scrolls, `EXTENT id w h` (dp). A block of inline
  content is one text view of styled runs; text beside blocks gets an anonymous one (below, CSS and
  layout). A render with nothing changed since the last is skipped, and one with changes takes again
  the views of what didn't change (D-154): the very views sent last time, shared rather than copied,
  so the comparison, Taffy's tree and the frames pass over them, and its cost follows the change,
  not the page (one text changed on a page of 1,204 views: 0.5 ms, from 2.4–2.9 ms).
- **Boxes that only lay out get no view** (D-155, as React Native's view flattening): a `<div>` with
  no paint, no other property, no transform, nothing moving it, no `view-transition-name`, in the
  flow, not a custom element, nothing listening on it and no `:active` rule for it is `flat`. The
  host keeps it (in its tree, its layout and its frames: what selectors, events, glides and `boxes`
  see is the same), but the phone gets no view for it: its children are sent as its parent's, in
  its place, their `FRAME`s and `MOVE`s moved by where it is. Fewer Android views (202 of 1,204 on
  the benchmark page, every flex row, grid and wrapper that draws nothing), with every pixel where
  it was. A box that turns flat, or back, is destroyed or made, and what it holds moves between
  views by `CHILDREN`.
- **Events** come back as `(id, name, value)`: a tap is `click` (two soon after each other a
  `dblclick` too, where it is listened for), typing is `input` with the field's text, `change` when
  it loses the focus changed, the keyboard's done key `keydown Enter`, `focus` and `blur`, a
  checkbox's or radio's `click`, `input` and `change`, a select's or a date field's choice its `input`
  and `change`, a file input's picked files `files` (or `cancel`), a video's `play`, `pause`, `ended`
  and `loadedmetadata`. They bubble up the engine's document as the DOM's do, past a custom element's
  phone half (D-139), and a tap's default action follows (a form's submit button submits it, a link
  navigates, a summary toggles, a label passes it on). A hardware keyboard's keys are `keydown` and
  `keyup` (`Rocx.key`, answered with whether a handler took them), a press is `active` (D-142).
- **Frames** (D-142): while something moves, Kotlin's `Choreographer` calls `Rocx.tick` each vsync;
  the host sends each moving view's look as the same ops (`SET`, and `9 MOVE id x y w h`, a frame
  mid-transition, placed at once), and `10 SNAPSHOT id ids…` pictures the screen for a page's
  transition.

## Pages, sessions and the server (D-138, D-140)

The app's pages are all in its library; a navigation goes where the browser's would, the same way:

- **Where the app is** (`Router.location!`) is a source: what reads it in markup or a memo runs
  again when it changes (the generated `Root`'s route memo, a layout's header), and a level that
  read it once (a component's body) is made anew (the engine's `nav::read_once` and `remake_root`,
  the browser's too).
- **A page is drawn from the app, with no document (D-160).** The first page, and every navigation
  to one of the app's pages (a link, `Router.navigate!`, back), is drawn at once: its reads ask
  their endpoints, in parallel, under `<Loading>`, and the layouts the two pages share are kept. A
  read that a guard redirects to one of the app's pages (a signed-out visitor sent to `/login`)
  takes the app there, the entry replaced, as the server's render makes such a read the page's
  redirect; a read refused for who is asking (a 401 or 403: packages/auth's guard answers a
  signed-out read so) asks for the page's document once, so its guard says where the app goes. A
  page's own middleware runs on the requests that reach the server, so a page guards its data in
  its endpoints (the routing page says so for every target). A page whose component reads a value
  in its body, outside its markup, can't be drawn before its answer is in: its document is asked
  for and the page made from it, as before. The stylesheets are the
  build's (D-156, D-281): rocx-native starts with its compiled tables, in the root layout's order. What only the server's render has
  comes from the page's document, asked for in the background: its `<NoHydration>` parts, and the
  first page's `<head>` stylesheets where the build gave the phone none (the dev client, the Mac
  runner). A form's post, a submission's redirect and the way back from a browser tab still fetch
  the page's document (`accept: text/html`, `x-rocx-navigate: 1`): where the server sends the app,
  and the flash it says (`rocx-flash`). On the emulator, a tap to Rack's next page applied in under
  a millisecond.
- **A tree of pages mounted with `+mount.roc`** (packages/admin's consoles) is a document of its own.
  Opened at its path (`rocx run --path /admin/jobs`), it is drawn from the app as the other pages are.
  A link between it and the app's own pages opens the system's browser, without the app's session.
- **An app with no server** (`--no-server`, Android's and iOS's) has the address `none`,
  which rocx-native makes `nav::NO_SERVER` (`http://no-server.invalid`): a request is answered at
  once with "this app has no server", with no thread and no network. examples/rack keeps its data
  on the device (packages/device, `Browser.ask!`: D-159).
- **The query alone changing** is made in place, as the browser's is: the reads whose URL changed ask
  their endpoints (1–3 ms on the Mac runner); a page that read the location once is fetched instead.
- **What navigates**: a tap on an `<a href>` (a text view's link is a run of its own, a
  `ClickableSpan`; a view that is a link, or has a click handler, is tappable whole), `Router.navigate!`
  once its handler is done, `<Navigate>`, a GET form, a form the engine doesn't send (its POST's
  answer, redirect followed, is the page), a submission's `x-rocx-redirect` or followed redirect
  (D-117, D-119: what the page kept reads again). A link with a `target` or `download`, another site's,
  `mailto:` and `tel:` open in the system (an Intent); one of the app's paths that the server's
  redirects take to another site (a provider's sign-in) goes to a browser tab that comes back
  (D-144, below).
- **History**: an entry a navigation (its target, and where the screen was scrolled as it was left).
  Android's back (the button, the gesture: `OnBackInvokedCallback`, `onBackPressed` before API 33)
  goes to the entry before and its scroll; at the first, the activity finishes.
  `use_before_leave!`'s listeners are asked before each navigation and back (`Leave.prevent!`,
  `Leave.retry!`). `aria-current` is marked on links by the engine, as in the browser (D-086).
- **Forms**: a form nothing on the page reads goes as a plain form (`x-rocx-in-place`, D-118), its
  redirect followed in place; a form the engine sent is emptied once it succeeds (D-122), and a
  plain form's failure is shown around it (D-121). A checkbox or radio is sent as it was tapped. The
  keyboard's Enter in a form's field submits it.
- **Languages**: every request says `accept-language`, the phone's own languages (Android's for the
  app, where it has one), so a server that reads it (packages/intl's `Locale.wanted`) answers in them as it
  does a browser's.
- **Sessions**: a cookie jar (`cookies.rs`, RFC 6265's storage model: domain, path, `Expires` and
  `Max-Age`, deletion, `Secure` as browsers have it, sent over `http://localhost` too, the `__Secure-`
  and `__Host-` prefixes), sent with every request (reads, submissions, documents, stylesheets) and
  kept with every answer, a redirect's too. Those with an expiry are written to the app's files
  (`Rocx.files`), so a session outlives the app's process.
- **The HTTP client** (`http.rs`) follows redirects as `fetch` does (a 303, and a 301 or 302 to a
  POST, as a GET; a 307 or 308 as it was; another site's handed back, as where the answer ended),
  keeps connections alive (a small pool per host; one the server closed is replaced), times out (10
  s to connect, 30 s for an answer), and sends `Origin` with what isn't a GET, as a page does (a
  server's cross-site form check wants it). It speaks `http://` and `https://` (below, D-165), and
  unpacks a gzip'd answer.
- **Live (D-140)**: `listen!` reads an endpoint's server-sent events as they come, its handler run
  for each, and stops when what started it goes (the page left). Channels (`subscribe!`, `say!`,
  `resync!`) share one stream, `GET /rocx/live?tab=…&c=…`, as in the browser (`engine/src/live.rs`):
  its `hello`, the set followed by `subscribe`/`unsubscribe` posts naming it, what is said in one
  `POST /rocx/live/send` a flush, a dropped stream opened again after a doubling wait (0.5–30 s).
  Checked: a large app's board heard a post made in a browser tab and read itself again; the
  checkboxes example's channel resynced, heard what others said, and what the phone said reached
  them.

## HTTPS and gzip (D-165)

An app's server is `http://` or `https://`: `rocx build --android --origin
https://board.acme.example` (and `--ios`), or an `origin` at launch. Every request goes over it, the streams and images too.

- **TLS** is rustls with ring (the server's host's stack): TLS 1.3 and 1.2, the host asked for by
  SNI, ALPN's `http/1.1`, connections kept per scheme and host, the handshake done as the connection
  opens. `http.rs` has the client, `tls.rs` the check.
- **The certificate is checked by the phone**, as its browser checks it (rustls-platform-verifier):
  Android's trust manager, through JNI (the system's authorities and any the owner installed,
  revocation as Android checks it), which needs the app's context (`Rocx.files`) and the crate's
  Kotlin half (a dex part of the APK); Apple's Security framework on iOS and the Mac.
- **A refused certificate** fails the request, with nothing sent, in plain words: "localhost's
  certificate was refused: no certificate authority this phone trusts signed it (a self-signed
  certificate, or a private authority's)", or "it has expired", or "it is for another name
  (acme.example)". The app shows it where it shows a failed read (its error page), and the log says
  what to do. Nothing accepts one anyway.
- **A private authority** (a test server's, a company's): install it on the phone, or build the app
  to trust it beside the phone's, `rocx build --android --trust ca.pem` (a PEM file of certificates: the APK's
  `assets/rocx/trust.pem`, the iOS bundle's `rocx/trust.pem`; the Mac runner's `--trust`). On the
  simulator, `xcrun simctl keychain <udid> add-root-cert ca.pem` installs one with no rebuild.
- **gzip**: every request but a stream's asks for it, and a compressed answer (the rocx server's
  since D-245, a proxy's or a CDN's) is unpacked; a stream's events come as they are written.
- **Behind TLS**, the server wants `PUBLIC_URL=https://…`, so its cookies are `Secure` (D-123), and the
  phone's jar sends those over HTTPS alone. Dev stays plain `http://` to the Mac.

Trying it on the Mac, with a test authority, a server behind Caddy (any proxy that speaks TLS) and
the emulator (`adb reverse` makes the Mac's port the phone's `localhost`):

```sh
# A test authority, and a certificate it signed for localhost
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 30 -subj "/CN=Acme Test CA" \
    -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign
openssl req -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr -subj /CN=localhost
printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n' > leaf.ext
openssl x509 -req -in leaf.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 20 -extfile leaf.ext -out leaf.pem
cat leaf.pem ca.pem > chain.pem

# The app's server (`bin/rocx build examples/board` first), and Caddy in front of it, with that
# certificate (add `encode gzip` to try gzip)
(cd examples/board && PUBLIC_URL=https://localhost:8141 dist/server --port 8140 --static dist/static) &
printf 'localhost:8141 {\n\ttls chain.pem leaf.key\n\treverse_proxy 127.0.0.1:8140\n}\n' > Caddyfile
caddy run --config Caddyfile --adapter caddyfile &

bin/rocx build examples/board --android --origin https://localhost:8141 --trust ca.pem
adb reverse tcp:8141 tcp:8141
```

## Signing in through a browser tab (D-144)

A provider (Google) won't sign anyone in inside an app's own views, and the phone's browser shares
no cookies with the app, so a provider's sign-in, or an account connected at a platform, that the
system's browser opened (D-138) never came back. Now a navigation of one of the app's paths whose
redirects leave the site (not a form's post) goes to a tab over the app, which comes back to it with
a ticket (RFC 8252's pattern; native/core's `handoff.rs`, packages/auth's `app_route!` and
`back_to_app`):

1. The host makes a PKCE verifier (32 random bytes; kept in the app's files too, ten minutes, for a
   process Android ends while the tab is open) and asks `POST /auth/app/transfer` with the app's
   cookies: a ticket that signs the tab in as the same user (a connect flow needs them), `""` signed
   out. A server without the handoff (404, 405) or refusing it (403) gets the old way: the system's
   browser.
2. It opens the tab (`Platform::tab`, `Rocx.tab`: a Custom Tab, an ACTION_VIEW intent with the Custom
   Tabs session extra, no androidx; the default browser if it shows them, else the first that does)
   at `/auth/app/start?challenge=<S256>&back=<the app's URI>&then=<the path that left>&ticket=…`,
   saying it is the app's (`EXTRA_REFERRER`: Chrome sends `Referer: android-app://<package>/`, which
   the server wants before it takes a transfer ticket). The server keeps the challenge and the URI in
   the tab's cookie, signs the tab in by the ticket, and sends it on to `then`, which leaves for the
   provider or the platform as before.
3. The flow runs in the tab as in any browser. At the first of the app's pages it comes back to (the
   board after a sign-in, the sign-in page saying why not, `/accounts` after a platform), the server's
   middleware sends the tab to the app's URI, `<package>:/auth/app/back?ticket=…`, ending the tab's
   session.
4. The manifest's intent filter for that scheme brings the activity (`singleTask`) back, which closes
   the tab; `onNewIntent` (or `onCreate`, for a process that was ended) gives the URI to the host
   (`Rocx.ask("returned", …)`), which posts the ticket and the verifier to `/auth/app/exchange` as a
   navigation: the server's redirect (with the session cookie) is the page the app goes to. A
   navigation back from a tab never opens another one.

The server's half is packages/auth's (its README, Phone apps): a route file
(`routes/auth/app/[step]/+server.roc`), `Auth.back_to_app()` around every request, and the app's
URI in the plugin's `apps` or `AUTH_APPS`; `rocx build --android` prints the URI to list
(`<the app's id>:/auth/app/back`: its mobile.properties' `id`, D-269, else
`dev.rocx.example.<folder>`), and `--handoff <path>` moves the server's path (`""`
turns the tab off). The dev client's URI is `dev.rocx.devclient:/auth/app/back`.

Tried on the emulator (Chrome 158.0.8127.42, the Google Play image) against a large app's dev server, with
stand-ins on another origin (`http://127.0.0.1:<port>`: an OpenID Connect provider for its "Sign in
with Google", and a platform its fake connectors were pointed at): signed out, "Sign in with
Google" opened the Custom Tab at the stand-in (once past Chrome's first-run screen, which a fresh
emulator shows), its Sign in brought the app back signed in on its board in about 30 ms from the
return, the tab gone from the task, Chrome's own tab of the app signed out after; signed in,
Accounts → Connect → Facebook and Instagram opened the tab signed in by the transfer ticket, Allow
brought the app back on `/accounts?connected=2`; Refuse at the provider brought it back on `/login`
saying signing in didn't work; Accounts → Connect → TikTok (a transfer ticket taken with Chrome's
`android-app://` referrer) brought it back on `/accounts?connected=1`; with the app's process killed
while the tab was open, the return
started the app, which traded the ticket with the verifier from its files and opened on the board.
The Mac runner plays the same with a script as the tab (`--handoff`, `--back`, `tab-to:`,
`return-from:`).

## Signing in with Google's own account sheet (D-150)

On Android 14 and later, an app built with it signs in with Google with no tab: Google's account
sheet over the app (Android's Credential Manager, Google Play services its provider), and an ID token
from it that the server checks (packages/auth, Phone apps). The tab (above) stays for everything
else: a phone without the sheet, without a Google account on it, a server without the steps, and
every account connected at a platform.

1. The app opts in: `google=/auth/google` in its `mobile.properties` (the path of its sign-in
   with Google; `--google` says otherwise). `rocx build --android` adds the sheet's dex
   (native/android/google, `dev.rocx.google.Google`) and the manifest's `rocx.google`; at start the
   shell tells the host (`ask("google", …)`) when the phone has Credential Manager. An app without
   it gets nothing added.
2. A navigation of that path whose redirects leave for Google (the app's "Sign in with Google") goes
   to `handoff::begin` as before (D-144); for that path the host asks `POST <handoff>/nonce`
   (`provider=google`) instead of a transfer ticket: the web client's id and a nonce (its cookie in
   the jar). A 404 (a server without the step): the tab.
3. The shell shows the sheet (`Platform::google`, `Rocx.google`, `Google.signIn`): the framework's
   `android.credentials.CredentialManager.getCredential` with one `CredentialOption` of Google's
   type, `com.google.android.libraries.identity.googleid.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL`, and the
   bundle Google's `googleid` library (1.2.1) makes for its `GetGoogleIdOption` (read from its
   classes: `BUNDLE_KEY_SERVER_CLIENT_ID`, `BUNDLE_KEY_NONCE`, `BUNDLE_KEY_FILTER_BY_AUTHORIZED_ACCOUNTS`
   off, `BUNDLE_KEY_AUTO_SELECT_ENABLED` off, androidx's `BUNDLE_KEY_IS_AUTO_SELECT_ALLOWED` and
   `BUNDLE_KEY_TYPE_PRIORITY_VALUE` 500), a system provider required: what androidx's Credential
   Manager hands the framework on Android 14 and later, with no library in the APK.
4. Its outcome comes back (`ask("google-signed", …)`): a token (`BUNDLE_KEY_ID_TOKEN`) is posted to
   `<handoff>/id-token` (`provider`, `credential`, `then`: the `then` of the path that left) as a
   navigation, whose redirect, with the session cookie, is the page the app goes to (a refusal: the
   sign-in page saying why); the person closing the sheet (`TYPE_USER_CANCELED`) leaves the app where
   it was; anything else (`TYPE_NO_CREDENTIAL`: no Google account on the phone; Google refusing an
   app whose package and key no Android OAuth client names) opens the tab.

Google's setup is two OAuth clients in one Google Cloud project: the web one the server has
(`GOOGLE_CLIENT_ID`: the token's audience) and an Android one naming the app's package and its
signing key's SHA-1, which `rocx build --android` prints (Android's debug key's, above). The Android client's id
and secret are never used. The dev client has no sheet (its package, `dev.rocx.devclient`, is no
app's): it signs in through the tab.

The sheet's alternative, `GetSignInWithGoogleOption` ("Sign in with Google" in Google's own words),
was tried too: on a phone with no account it shows Google's "add an account to this device" screens
instead of failing, where this falls back to the tab, which signs in without adding the account.

Tried on the emulator (the Google Play image, no Google account on it) against a large app's dev
server: the "Sign in with Google" tap asked the server for the nonce, showed the sheet (Play
services' `GetGoogleIdOperation` ran) and, with no account, fell back to the tab 88 ms after the tap,
which (with the stand-in provider of D-144's checks) brought the app back signed in; with the app's
real Google client, the same up to the tab at accounts.google.com. A token from the sheet can't be
had without a Google account, so the rest ran on the Mac runner against the same server with a
stand-in's keys (`google-to:`, a script minting the token, `google-from:`): the token posted, the
server's check and sign-up in 7.4 ms (the keys' fetch in it), and the app on its board signed in;
`google-cancel` left it on `/login`, `google-fail:` opened the tab.

## Controls, media and custom elements' phone halves (D-139)

What the page's controls do is the browser's, done natively; what an app's page scripts do for its
custom elements is the app's own Kotlin, its "phone halves".

- **Images** (`media.rs`, `ImageBox.kt`): an `<img>`'s source is the one a browser picks (`srcset`'s
  `2x`, or its `640w` widths against the width `sizes` says on this screen, at the screen's density,
  `Rocx.density`), its file fetched off the main thread with the app's cookies (`http.rs`'s
  `fetch_bytes`) into the app's cache, kept on disk while its `cache-control` says (`max-age`,
  `immutable`), and its size in pixels read from the header (PNG, GIF, WebP, JPEG with its EXIF
  orientation) as its natural size, over its source's density. `width` and `height` give the box its
  size and ratio before the file is in. The view decodes the file off the main thread at about the
  size it is drawn (an LRU of bitmaps), turns it upright, and draws it as `object-fit` and
  `object-position` say, clipped to its corners (round avatars). A failure draws nothing, a broken
  image without its icon. `blob:file://…` URLs (a picked file, below) are read as they are. An `.svg` is
  drawn by the host instead, as an `svg` view (D-162, below). Not yet: `background-image: url()`, `loading="lazy"` (every image
  loads at once), and `enhanced:src`'s `srcset` (the server writes it into the page's HTML, which a
  phone doesn't read: its `src` is shown).
- **Video** (`VideoBox.kt`): a MediaPlayer on a TextureView (it scrolls and clips with the page),
  asked with the app's cookies (`Rocx.ask("cookie", url)`, so a members' video plays), under its
  `poster` (an image, loaded as an `<img>`'s) or else its frame at its `#t=` moment (`preload=metadata`
  previews: MediaMetadataRetriever, with the cookies), which goes once the video draws. `controls`: a
  tap plays and pauses it, a play button over it while paused; `autoplay`, `muted`, `loop`,
  `object-fit`. It tells the page `play`, `pause`, `ended` and `loadedmetadata` (the video's size,
  its element's natural size from then). Not yet: a seek bar and the other controls, fullscreen.
- **A tap's default action** (`controls.rs`), found from the element tapped up as the HTML spec
  finds it: a `<summary>` opens and closes its `<details>` (and fires `toggle`; a closed one's other
  children aren't shown), a `<label>` passes the tap to its control (a checkbox or radio toggled, a
  field focused, a file input's picker), interactive content inside them (a link, a button) its own.
- **Fields**: text, email, url, search, tel, number and password are EditTexts with their keyboards
  (`inputmode` too; a field of decimals takes the comma many keyboards have for its point), `placeholder`, `maxlength`, `readonly`, `disabled`, `autofocus`,
  `enterkeyhint`, autofill hints from `autocomplete` (`off`: a keyboard without suggestions, as Chrome's),
  `autocapitalize`; a value the app sets keeps the cursor where it was, and writes only what differs, so a
  letter typed meanwhile isn't lost; `input` as typed, `change` when the focus leaves it changed, `focus` and `blur` (`:focus` in
  CSS); the focused field is scrolled above the keyboard, clear of a bar fixed to the screen's top or bottom. A `<textarea>` is its `rows` tall unless CSS
  says. `date`, `time`, `datetime-local` and `month` open the system's date and time pickers, write
  HTML's formats (`2026-11-28T17:45`) and show the phone's locale's. A `<select>` shows its chosen
  option's label as its CSS draws it, with an arrow at its end where its width leaves room
  for one (a select whose CSS gives it no width is as wide as the chosen label, and shows none), and a tap opens the phone's list of its options (`<optgroup>`
  headings, disabled options shown but not chosen); a choice is its `input` then `change`.
  Checkboxes and radios are the platform's views, drawn as a browser draws them (D-141's
  `ControlDrawable`: as big as their box, a light or dark face, `accent-color` once checked;
  `appearance: none` leaves them to the CSS); a radio's group mates in its form are unticked. The
  system's dialogs are dark on a dark page.
- **Forms** are sent as `requestSubmit` sends them: not while a field keeps them back (`required` and
  empty, a radio group with none chosen, an `email` field that isn't an address; `novalidate`,
  `formnovalidate`), that field focused with its message beside it (`setError`). A field's value is
  what was typed or chosen, else its markup's (a select's chosen option, a textarea's `value`, else
  its text), which its view shows too. A form with files (`enctype="multipart/form-data"`) is sent
  as `multipart/form-data`, each file read on the request's thread; so is an action whose arg names
  a picked file (D-054's `fileOf`).
- **Files** (`Picker.kt`): a file input opens the system's photo picker when it takes only images or
  videos (Android 13's `ACTION_PICK_IMAGES`, no permission asked), else its documents
  (`ACTION_OPEN_DOCUMENT`), filtered by `accept`, several with `multiple`. Each file picked is copied
  into the app's cache and given to the page as a browser gives it (`input` and `change`,
  `Html.File`s whose `url` is a `blob:file://…` one, which an `<img>` shows), or `cancel`. An input of images with `capture` opens the
  camera app instead, as Chrome does on Android: no permission is asked, and the photo is taken off the
  phone's gallery once the page has its copy. The iOS shell has no file inputs yet. The photo picker names a file by its id
  (`22.mp4`), where a browser has its own name.
- **Screen readers** (D-161): an element's `aria-label` names its view for TalkBack
  (`contentDescription`) and VoiceOver (`accessibilityLabel`), on what a person reaches: a view
  tapped or reached by the keyboard, a control, an image, `role="img"`. A box that only lays out
  stays flat. The iOS shell's `tap:<text>` step finds a view by its label too, when it shows no text.
- **Double taps** are `dblclick` after their two clicks, on an element that listens for it;
  long-press is nothing of its own, as on the web. Drags (D-029, D-055) wait.
- **Custom elements' phone halves** (`Elements.kt`): an app whose page scripts give its custom
  elements their behaviour (`customElements.define` in a static script: an upload that reads a file,
  a copy button) gives a phone the same as Kotlin in its own `android/` folder, one `object` a tag:

  ```kotlin
  object CopyField : ElementHalf("copy-field") {
      override fun event(element: Element, name: String, target: Element, value: String) {
          if (name == "click" && target.tag == "button") Phone.copy(element.activity, element.attr("value") ?: "")
      }
  }
  ```

  `rocx build --android` builds the folder into the app's APK with the shell, and lists its halves
  (`AppHalves.kt`: each `object <Name> : ElementHalf("<tag>")`); the dev client loads them too (above).
  A file of them starts with a `package` of the app's own (`package com.example.acme`) and imports
  what it uses from `dev.rocx.phone`. A half is
  told of every event on its element and inside it, as its script's listeners on the element are
  (the engine's dispatch, `Platform::element`: the event, the element it happened on, its value: a
  file input's files, a field's text), and does what the script does with the `Element` it is given:
  reads attributes and tags (`Rocx.ask`), tells the page events with values (`tell`, which the
  page's `on:<event>.value` handlers read, as the script's `this.value` and `dispatchEvent`), asks the
  app's server (`fetch`: the host's HTTP client, the app's cookies and origin, answered on the main
  thread), loads the page again (`reload`), and uses the phone (`Phone.copy`, the clipboard;
  `Phone.say`; `Phone.files`, a change's files as files; `Phone.ask`, another app's screen opened for
  its answer, as the speech dialog's). `Browser.call!("clipboard.write", { text })`
  is the shell's own. Tried with a large app's halves of its upload and copy elements: images and a
  video chosen in the photo picker went to its endpoints (their sizes in pixels and lengths read with
  `BitmapFactory` and `MediaMetadataRetriever`) and showed in its compose form, its profile picture
  was changed, and its copy buttons put a link on the clipboard. Its page scripts that are no
  element's have page halves (D-141, below).

## Page halves (D-141)

An app's page scripts that are no element's (a cookie set on every page, menus closed by a tap
elsewhere, a question before a form is sent, `Browser.call!`'s page functions in
`window.rocxEffects`) get a phone half too: Kotlin in the app's `android/` folder, `object Name :
PageHalf()`, listed by rocx beside the element halves (`appPageHalves`), told what the
script's listeners on `window` would hear:

```kotlin
object Confirm : PageHalf() {
    override val events = setOf("submit")

    override fun before(page: Page, event: PageEvent): Boolean {
        val question = event.submitter?.attr("data-confirm") ?: event.target.attr("data-confirm")
        if (question.isNullOrEmpty()) return false
        val held = event.hold()
        Phone.confirm(page.activity, question) { ok -> if (ok) held.resume() else held.drop() }
        return true
    }
}
```

- **Hooks**: `start` (before the app's first page is asked for: a cookie set there goes with it),
  `navigated` (after each navigation, the first page's too, and when the app left with Back is opened
  again while its process lives: the same page on another activity), `before` (one of the `events` it names
  on its way to its target, before the page's handlers, as a capturing listener on `window`: true
  stops it, `event.hold()` stops it until `Held.resume()` sends it on: the page's handlers and its
  default action, a held submit's fields not checked again), `after` (once the page's handlers had
  it, before its default action, a bubbling listener), `back` (Android's back, before the app's
  history: true when the half took it, an open menu closed as Escape closes it), `call`
  (`Browser.call!(name, arg)`, before the shell's `Calls` and rocx-native's `calls.rs`). The events
  are the page's (`click`, `submit`, `input`, `change`, `toggle`…) and `pointerdown`, a finger down
  anywhere on the element under it. The engine asks (`Platform::page`, `Rocx.page`) only about the
  events the halves name: an app with none pays nothing.
- **The page** (`Page`): `path` and `url` (`location`), `cookie` (`document.cookie`: the app's jar,
  without its `HttpOnly` cookies; setting one keeps it in the jar for the requests after, a script's
  `HttpOnly` one ignored), `all`/`first` (`querySelectorAll` with the CSS selectors the phone reads);
  an `Element` also has `closest`, `matches`, `contains`, `all`/`first` inside it, `set` (an attribute
  set or taken away: what the browser owns, a `<details>`' `open`, whose `toggle` follows), `view`
  (its Android view, when it has one: a scroll view's scroll; a box that only lays out has none,
  D-155) and `box` (its place and size on the page as the host laid it out, view or not). `Phone.confirm` is `confirm()`'s dialog.
  `Picker.pick` opens the file input's picker, for a view of the half's own that takes files (a web view's `<input type="file">`).
- **Touches** (`Touches.kt`) go where they are drawn, as a browser's tap hits what is painted: the
  page's topmost view at a finger down is found (children before parents, the last drawn first, cut
  off only by a box that clips), and a gesture on a view hanging out of its box (a menu's items
  below its summary, which Android never handed a touch) goes to the deepest box that doesn't hold
  the point, in its own coordinates. A finger down off the focused field blurs it and the keyboard
  goes, as in a phone's browser; the keyboard goes when its field does (a navigation). A view that a
  half puts in a box of the page and that takes text (a web view, while a field of its page has the
  focus: Android's `onCheckIsTextEditor`) counts as a field too: the keyboard stays up for it, and a
  finger down off its box blurs it.
- **A finger's pointer events** (`native/core/src/pointer.rs`), on Android: `on:pointerdown`,
  `pointermove`, `pointerup`, `pointerenter`, `pointerleave`, `pointercancel` and `touchstart`, plain
  or with `.point`, as a browser's touch gives them. The host marks the views that hear them
  (`pointer`, with the element's `touch-action`), and `Touches.kt` tells it a finger's way over those
  alone (`touch`: `down|move|up|cancel,x,y`), so nothing else pays for a move. Past the slop, a finger
  that goes the way `touch-action` leaves to the browser (`pan-y`: up and down; with none, any way)
  scrolls and the pointer is cancelled; going another way it is the pointer's until it is lifted. A
  `<rect>` in an `<svg>` is found by its box; the other shapes don't hear a finger yet. A view with
  `pointer-events: none` lets a finger through to what is under it. Not on iOS yet.
- Tried with a large app's halves (in its repo): its zone cookie (days and times in the phone's zone,
  as Chromium's in the same zone), its header menus (closed by a tap outside, back and a choice; their
  links followed), `data-confirm` on a form and on a submit button (Cancel sends nothing), and its
  timeline's `zoom_to` flight (the zoom presets, Review flying to a draft). Its command palette opens
  only from a keyboard (⌘K, `/`), which a phone hasn't: the app's own to give a phone a button.

## Motion, keys and presses (D-142)

What moves on a phone moves as it does in a browser, worked out by rocx-native (`native/core/src/
motion.rs`) and drawn by the applier, with no Roc running for a frame (but `on_frame!`'s handlers):

- **The frame loop.** While anything moves, Kotlin's `Choreographer` asks the host for each frame of
  the display (`Frames.kt`, `Rocx.tick(frameTimeNanos)`); the host works out every moving view's look
  and sends it as the projection's own properties (`style.opacity`, `style.transform`,
  `style.background`, `style.color`, `style.border`, `style.shadow`, `style.ring`) and frames
  (`MOVE`), which the applier sets at once, as any change. Once nothing moves, frames stop: a still
  page draws nothing. The timing is the Web Animations model's (delay, iterations, direction, fill,
  play state; an animation starts at the next frame); easings CSS's (`cubic-bezier()` as Chromium
  solves it, the keywords, `steps()`, `linear()`); colours mix premultiplied.
- **CSS animations**: `@keyframes` (css.rs keeps them; in `@media` too) and `animation` and its
  longhands; each keyframe resolved for its element (its custom properties and colour), a transform
  once it is laid out; each keyframe's segment eased by its own `animation-timing-function` or the
  animation's; `infinite`, `alternate`, `forwards`, `paused`. What moves: opacity, transforms
  (`transform`, `translate`, `scale`, `rotate`), background and text colours, borders, shadows (a
  `pulse` growing a transparent ring too). A time may be a `calc()` (`calc(var(--delay) + 1.5s)`).
  An element whose animation of its opacity or a transform holds (`forwards`, `both`) or never ends is
  a stacking context, so what is positioned in it fades and moves with it. A turn about `x` or `y` is
  ignored: there is no third dimension. `animationend` is told to the element's handlers.
- **CSS transitions**: of the same, and of a box's size and place (`width`, `height`, insets) when its
  style changed them: the view's frame moves (`MOVE`), what it pushes around it goes to its place at
  once (a browser lays the page out each frame). A transition starts from what is shown (one
  interrupted, where it is), not on a layout change alone, not while the first page isn't whole yet
  (its first paint, which a browser has from the server), not for what `@container` queries change in
  one resolution. A flex link's text takes its link's `color` transition. `transitionend` is told.
- **Roc's transition directives**: `transition:in`, `transition:out`, `transition={…}` with
  `Transition`'s values, as a browser plays them (the engine keeps what goes while its transitions
  out play, `engine/src/engine/motion.rs`; rocx-native draws them): a part an `if`/`match` switches
  away from, or a `.map`'s row, with transitions out stays (inert) until they end; what comes plays
  in; nested parts play their own. `transition:move` (D-031): what a change of the page's structure
  moved glides from where it was seen to its place (FLIP, its size too), a keyed one between two
  lists from the other's place. Not yet: lifting a glider above a box that clips it
  (`web/engine.js`'s `lift`): it is clipped on its way. "Remove animations" (Android's accessibility
  setting) is `prefers-reduced-motion: reduce`, and none of these play then, as in a browser.
- **Page transitions** (D-040's view transitions): with `<html data-rocx-transitions>`, a navigation to
  another page pictures the screen first (`SNAPSHOT`), holes where views with a `view-transition-name`
  are (they stay, live), and plays `::view-transition-old(root)`'s animation on the picture and
  `::view-transition-new(root)`'s on the new page's outermost views that hold no named one (a
  quarter-second cross-fade without such rules); the picture goes after. Named groups of their own
  (an element's old and new pictures morphing) aren't drawn: a named element simply stays.
- **`on_frame!`** runs each frame while what made it lives (D-183), given the time since its last
  frame (the charts package's glides, an area chart's bands).
- **Keys** (`Keys.kt`): a hardware keyboard's keys are `keydown` and `keyup` on the focused element or
  the body, as a browser gives them: `KeyboardEvent.key` (`k`, `/`, `ArrowDown`), the key's `code`,
  the modifier keys (Mod is Ctrl, as on Linux and Windows); `on:keydown.Mod+K`, `.Escape`, `.keys`
  and `<Document on:keydown…>` as on the web, a handler's `preventDefault` keeping a field from typing
  it. Page halves hear `keydown` (`PageEvent.value`, read with `KeyPress.of`). Links, buttons,
  summaries and what has a `tabindex` take the focus from Tab (Android's focus search), Enter on one
  being a click. Android keeps the Meta key (⌘) for itself: neither it nor Meta+K reaches an app
  (Chrome's pages included); Ctrl+K does.
- **Presses**: a tappable view shows Android's ripple while pressed (`Press.kt`), shaped as its CSS
  box, in its element's colour at 12% (Material's pressed state), or `-webkit-tap-highlight-color`;
  none where the page styles the element `:active` (its own feedback) or that colour is transparent.
  A page that wants its own in browsers and the ripple here writes `:active:hover`: nothing is hovered on
  a phone.
  `:active` follows a press after Android's tap timeout (a finger that scrolls presses nothing).
- Tried with a large app: its Undo toast slides in (`toast-in`) and out (`transition:out`), its
  command palette fades and scales in (`transition:in`), opens with Ctrl+K and `/` (its keyboard half,
  in its repo), its arrows pick and Enter goes; a publishing post's step pulses (`pulse`, endless);
  a comment flies in; the calendar's posts glide as the arrow keys move them between days; the
  header's current link eases to its colour; a page's change cross-fades and rises
  (`page-leave`, `page-enter`) under a header that stays.

## What works (evidence)

All of it in [evidence/](evidence/), made by `evidence/run.sh` and `evidence/web-check.mjs`:

| | |
|---|---|
| ![](evidence/01-before-taps.png) | `01-before-taps.png`: just launched. The GET is on its way (`run.sh` puts a proxy that waits 2.5 s in front of the server; the emulator's own `network delay` doesn't slow 10.0.2.2), so `<Loading>`'s fallback, "Asking the server…", shows. |
| ![](evidence/02-get-answered.png) | `02-get-answered.png`: the answer is in: `{ message, at }`, typed, from the server on the Mac. |
| ![](evidence/03-after-taps.png) | `03-after-taps.png`: three `adb shell input tap`s on "Tap". |
| ![](evidence/04-post-answered.png) | `04-post-answered.png`: `adb shell input text "hello phone"`, then "Send": `POST /api/echo` and its typed answer. |
| ![](evidence/05-post-refused.png) | `05-post-refused.png`: the field emptied and sent again: the server's 422, as the typed answer's `Err`. |

- `evidence/uiautomator.xml` and `views.txt`: the hierarchy is `ScrollView`, `LinearLayout`,
  `TextView`, `Button` and `EditText`, all `android.widget.*`; no WebView. (Since D-137 a box is the
  shell's `Box` and text its `TextBox`, which says it is a `TextView` to accessibility.)
- `evidence/apk-contents.txt` (before D-267): the APK holds `classes.dex` (the shell, and what R8 keeps of
  Kotlin's library) and `lib/arm64-v8a/libapp.so`, which needs only `libc`, `libm`, `libdl`,
  `liblog` and `libandroid`, exports only JNI, and has no JS engine's symbols; no class uses
  `android.webkit` or JavaScript.
- `evidence/web.png` and `web-check.mjs`: the same page in Chromium, three taps, the GET, the
  POST; hydrated by `web/runtime.js` when it was made (the engine's wasm and `web/engine.js` since
  D-158).
- On the Mac (`native/mac`), against the same server: the screen before and after the GET, taps,
  typing, the POST and its refusal, "Ask again" (`refresh!` reads the server's clock again), and,
  with the server down, `<Errored>`'s fallback with the request's failure and "Again".
- The spike changed nothing of the web's: `web/runtime.js`, the browser's runtime then, was
  untouched, and `web/platform/main.roc` only gained its two targets. The web platform's tests
  passed, 46 of 46, when it was built (`evidence/web-tests.txt`, through `/tmp/rocx-gate.sh`), and
  master's whole gate when it landed.
- Beyond the screen, two of `web/test/app`'s pages built for the Mac and driven by `native/mac`
  behave as they do in the browser: `effects_app.roc` (an effect's runs and cleanups in order, an
  interval counting until a hole's `if` hides it, `Browser.call!`, and `listen!`, a stub then that
  failed with why, real since D-140) and `picks_app.roc` (a keyed `.map` keeping and moving its rows
  on reverse, adding, its fallback when empty, one keyed by position, a hole's `if` and `match`, a
  context).

## The hosted functions

All 63 were there when it landed (2026-11-24): 49 when the spike was built, and 14 that master's
D-040, D-053 and D-054 brought. web/platform has 83 now (`Host.roc`), each written once in
`engine/src/hosted.rs`, which the browser, the phones and the server's render all link (D-158), so a
phone does each as the browser does; what a front end must do for one is a `Platform` method
(`engine/src/platform.rs`), on a phone rocx-native's with its shell's help. The reactive engine's:
`keep!`, `signal_new!`, `signal_get!`, `signal_set!`, `memo_new!`, `memo_done!`, `memo_get!`,
`selector_new!` and `selector_is!` (`create_selector!`, D-083), `refresh!`, `is_pending!`, `fail!`,
`event_value!` (and the typed `event_viewport!`, `event_passing!`, `event_point!`, `event_turn!`,
`event_drag_items!`, `event_files!`, D-233), `boundary!`, `problem!`, `retry!`, `for_new!`, `row_index!`, `row_set!`, `row_get!`,
`row_keys!` (a `.map`'s keys, each made to appear once, D-232), `template!` (a `.map`'s rows made as copies of a template, D-084), `context_value!`,
`context_find!`, `context_get!`, `timeout!`, `interval!`, `clear_timer!`, `frames!` (`on_frame!`,
D-183), `now_millis!`, `now_nanos!`, `random_u64!` (`Random`, rocx-native's, from `/dev/urandom`, D-249), `warn!` (a mistake the
platform works around, said once on the log, D-249),
`effect_new!`, `effect_options!`, `cleanup!`, `untrack!`,
`read_at!`, `title!` (on Android, the activity's title); what values are compared with
(`memo_last!`, a memo's last, D-109; `row_last!`, a `.map` row's, D-071; `signal_latest!`, a
setter's, D-145; and the `same` that `memo_done!` and `row_set!` take), and `own_writes!` (what
`update!` reads in a handler: its own writes, not yet applied, D-094). Requests, actions and
submissions: `fetch!` (an endpoint's read or send), `action!`, `submission!`, `submissions!`,
`on_submit!` (`Action.on_submit!`, run as each submission is sent, D-266), `submission_clear!`, `submission_drop!`, `submit!`; the router actions' (D-054: `revalidate!` by
URL, as an answer's `x-rocx-revalidate` too, `submission_retry!`, and `optimistic_set!`, whose
writes a transition holds until the submissions sent with them are done); and `guess!` and
`guess_at!` (`create_optimistic_store!`'s guesses, each held until its own submissions are done,
D-181). A hole's `if` or `match` (`Html.switched`, as a route's level is) is made anew when its
case's name changes. The conformance suite (`just conformance`) runs `web/test/app`'s pages on the
phone (`native/mac`) and in the browser, and compares them.

Navigation's (D-040, as a phone does it since D-138: above): `app!` (the route table: its pages and
the endpoints that take a POST), `location!` (tracked), `page!` (which page is shown, D-226),
`part!` (a `<Lazy>` part's code, there at once on a phone, D-254), `navigate!`, `is_routing!` (tracked),
`before_leave!`, `leave_prevent!` and `leave_retry!`; `flash!` (the flash the page's document came
with); and `head!` (a `<Meta>`, `<Link>` or `<Style>`: a phone has no `<head>`, so nothing).

Four do on a phone what they do in a browser: `request!` (none), `status!` and `set_page!` (nothing) and
`live_publish!`, which fails (it is the server's). Live updates (D-140): `listen!`, `subscribe!`,
`say!` and `resync!`, the engine's `live.rs` (above).

`browser_call!` is queued as in the browser, and once the handler is done goes, on Android, to the
app's page halves (D-141) and then the shell's native handler by its name (`Platform::call`:
Android's are Kotlin's, `Calls.kt`; iOS's shell has `clipboard.write` alone so far), else to one of
the page functions apps commonly register, done by rocx-native on the engine's document with the
arguments they take in a browser (`calls.rs`, D-138): `focus { selector }`, `click { selector }`,
`reveal { selector }`, `go { url }`, `replace_query { drop }`, and rocx's own `rocx:focus`
(`Browser.focus!`; what takes the focus off the screen is scrolled to its middle). Kotlin's: `clipboard.write` (`{ text }` on the clipboard, D-139), `audio.play`
(packages/device's `Audio.play!`: a MediaPlayer, the sound fetched from the app's server when its
URL is a path) and `vibrate.pattern` (packages/device's `Vibrate.pattern!`: Android's `Vibrator`,
the pattern as a waveform; the manifest asks for `VIBRATE`). A name with no handler is logged ("the
push plugin has no native half on this platform"), as the browser logs an effect no script
registered. The Mac runner prints each call (`call audio.play {…}`).

`browser_ask!` (`Browser.ask!`, D-159) is answered at once: rocx's own `rocx:languages` by
rocx-native (the system's languages, from the shell, D-164), any other by the shell
(`Platform::ask`: Android's `Calls.answer`, iOS's `Ios::ask`, each with packages/device's
`storage.get`, `storage.set` and the rest), else "" and a warning, once a name.

A `<NoHydration>`'s parts are the server's: a phone asks for the page's document in the background
and fills them from it while the page is still shown (`engine/src/nav.rs`'s `fill_regions`, D-160),
a moment after the page; an app with no server has them empty.

An `<svg>` is one view (kind `svg`), drawn by the applier's `SvgView` on a canvas from the shapes the
host makes of it (native/core/src/svg.rs), sent as one property (`svg`, JSON) and sent again when
any of it changes. rocx-native does the work: `rect` (rounded too), `circle`, `ellipse`, `line`,
`polyline` and `polygon` become paths; a path's data is made absolute and plain (`M`, `L`, `C`, `Q`,
`Z`: `H`/`V` as lines, `S`/`T` with their control points reflected, arcs as cubic curves); `g`,
`a` and nested `svg`s pass their `transform`s down as one matrix a shape; paint is resolved as SVG
resolves it (a presentation attribute, the stylesheet's rules, the `style` attribute; inherited
down the tree; `currentColor` the CSS `color`; a group's `opacity` multiplied in): `fill`,
`stroke`, `stroke-width`, `-linecap`, `-linejoin`, `-dasharray`, `-dashoffset`, `fill-opacity`,
`stroke-opacity`, and `pathLength`, whose units the applier scales the dashes by. `<text>` is drawn
at its `x`/`y` with `text-anchor`, `font-size`, `font-weight`, `text-transform` and tabular digits.
The `viewBox` is fitted and centred (`xMidYMid meet`); with no height of its own the view is as tall
as the viewBox's shape at its width. A `<use>` draws the element its `href` names, moved by its `x`
and `y` and inheriting from it; `<defs>`' content and `<symbol>`s are drawn only so. An `<img>` of
an SVG file is an `svg` view too (D-162): the file read as a document of its own (the engine's
reader keeps SVG's names' case), styled by its own `<style>`s only, as a browser draws one, its
drawing made once as it loads; its natural size its `width` and `height`, else its viewBox's ratio
in 300 by 150. Gradients and patterns (drawn as none), a `<symbol>`'s own viewBox, clipping,
masks, `<image>` and `<foreignObject>` warn once and are left out.

## CSS and layout (D-137)

The phone reads the stylesheets the page carries, after a phone user-agent sheet close to the HTML
spec's (`native/core/src/css.rs`: displays, headings, paragraphs, lists and their markers, `button`,
`input` and `textarea` as Chromium draws them unstyled, `details`): those the page's document links
in its `<head>` as the server rendered it (D-156: rocx's scoped `Generated/Styles` is a `<link>` to
its file since D-040, which most layouts put in a `<NoHydration>`, empty in the phone's own
document), then the `<style>`s and `<link>`s in the phone's document. **The app's stylesheets are
compiled at build time** (D-156, D-281): the one its components' `<style>`s make, and each of its
`static/` that its markup links (`/theme.css`). `rocx build` makes each file into a table (native/core's
`rocx-css`: the rules, selectors and declarations as `parse` makes them, in a binary layout of its own),
which the APK and its updates carry in `assets/rocx/` and the shell hands the host at start; a `<link>` to
that file is read from the table, with nothing fetched or parsed, and the first frame doesn't wait for
it. The file's name has its content's hash in it, and an app older than its server keeps its own (D-282):
where a document of the server's links another build of a stylesheet the app has (`/theme-<another
hash>.css`), the app's is applied and nothing is fetched. What the server writes in a `<NoHydration>` is
still the newer build's, so a class only that build has is unstyled until the app is updated. Tables and fetched sheets apply in the order the document links them; before the phone has
a document, in the order of the root layout, which the build writes beside the tables (`sheets.txt`: a
line each, an address, a tab and its `media`). Any other stylesheet (one whose address isn't written in
the markup, another site's, the dev client's, one a newer server added) is
asked of the server as a browser asks for it, its first frame waiting, and parsed once for its
text. `@media` is kept with its rules and answered for the screen at hand, so a rotation
or the phone's "remove animations" parses nothing again. What a phone ignores of the
stylesheet is printed at build time, by the `.rocx` file (and component) its rule is in.

**Selectors**: type, class, id, `*`, attributes (`[x]`, `=`, `~=`, `|=`, `^=`, `$=`, `*=`, ` i`), all
four combinators, `:not()`, `:is()`, `:where()`, `:has()`, `:root`, `:empty`, `:first-child`,
`:last-child`, `:only-child`, `:nth-child(An+B of S)` and the `-of-type` kin, `:disabled`,
`:enabled`, `:checked` (a checkbox's tapped state too), `:focus`, `:focus-visible` and
`:focus-within` (the native focus), `:link`, `:open`, `:placeholder-shown`, `:required`;
`::before` and `::after` (their `content`, strings and `attr()`: a run of their element's text, or a
view of their own when positioned, a block or shaped by their CSS), `::placeholder` (a field's hint
colour) and `::marker`. `:active` matches while a finger presses (D-142); `:hover` and `:visited`
match nothing; other pseudo-elements
(`::view-transition-*`, `::selection`) drop their rule quietly. The cascade: the page's rules over the
UA sheet's whatever they weigh (`:where()` too), specificity, order, `!important`, the `style`
attribute; shorthands expanded after `var()`; inheritance (a unitless
`line-height` inherited as a number, an `em` one as px). At-rules: `@media` (width, height,
orientation, colour scheme (always light so far), reduced motion, hover and pointer as a phone's), `@supports`, `@layer`
(its rules in place), `@container` (against the nearest size container's width as last laid out, the
screen's before that: a container whose width changes has the screen projected again). Values: px, rem, em, %, vw/vh and
their `s`/`l`/`d` kin, vmin/vmax, ch, ex, pt…, `calc()`, `min()`, `max()`, `clamp()` (kept as an
expression when a percentage is in it, resolved by Taffy against its basis), colours (hex, `rgb()`,
`hsl()`, `hwb()`, `oklab()`, `oklch()`, named, `color-mix()`, `light-dark()`), gradients, shadows,
transforms.

**Boxes** (`native.rs`'s projection, as CSS makes boxes of the DOM): an element's `display` says what
it is. A block, or a flex or grid item, is a view; one whose content is all inline (text, `span`,
`strong`, `a`…) is one **text view** (Kotlin's `TextBox`, a `StaticLayout`) whose runs carry their
colour, weight, size, family, letter spacing, decoration and background, an inline element's
horizontal margin, border and padding are room at its start and end, and a link's (or a tappable
element's) run sends `click` to that element when tapped; whitespace collapses across runs as
`white-space` says. Inline content beside blocks gets an anonymous text view. An inline box among
text (`inline-block`, `inline-flex`, an `<svg>`, an image, a field, a button) makes its block a
**line**: a flex row that wraps, its inline boxes and the text between them its items (CSS's line
boxes, approximated: a text beside a box wraps as one piece). `display: contents` gives its children
to its parent; `display: none` and a closed `<details>`'s content are nothing; `<button>`s are
styled views (the UA sheet's look, the app's CSS over it), not Android `Button`s.

**Layout** (`layout.rs`): Taffy 0.16 lays the views out (block with margin collapsing, flex with
wrapping, grid with `repeat()`, `minmax()`, `auto-fill`, areas, line names and placement, absolute
and fixed boxes against their containing blocks, `aspect-ratio`, min/max sizes, `box-sizing`,
`overflow`), on a tree of the engine's own kept between flushes, so only what changed is laid out
again. Text is measured by the platform through Taffy's measure function (Android: the text view's
own `StaticLayout`, over JNI, at a width, its padding and border left out, at its widest or narrowest;
cached by the text's version and width; the Mac runner: a rough monospace measure). Where Taffy and CSS part, the engine's tree
follows CSS: a flex or grid box's `aspect-ratio` for a width given from outside, a flex box's
fit-content width (no wider than its room unless its narrowest is), `order` (the items sorted), a
replaced element's percentage size adding nothing to its container's intrinsic size. The screen's
size comes from the activity (`Rocx.viewport`, from its insets, again on a rotation): media queries
and viewport units follow.

**Scrolling**: the page scrolls (the activity's `ScrollView`, the root view as tall as the page); an
element with `overflow: auto` or `scroll` on an axis is a native `ScrollView` or
`HorizontalScrollView` (both, nested) around a box of its content's size (`EXTENT`), nested
scrolling on; its scroll is sent (`scroll` events) when something listens. An absolutely positioned
view is laid out in its containing block and drawn in the stacking context that is in (the nearest
view above it positioned with a `z-index`, fixed, sticky, translucent or transformed, or the page; not
past one that scrolls or clips), so a header's menu is drawn over the row beneath it. `position:
fixed` views sit on a layer over the page that doesn't scroll; `position: sticky` keeps its `top`
(or `bottom`) from its scroll view's edge within its parent, moved by the applier as the scroll
goes. `on:viewport` handlers are
told their element's scroll and size after each layout that changed them (a header that packs what
doesn't fit into "More" does), and after a scroll that no render follows. `on:inview` and `on:passing` handlers (D-198) are told where their
element is on the screen, worked out from its view's frame and those it is drawn in, less the scroll
of each scroll view above it and the screen's: after each render, and after a scroll, since once a
page has such a handler every scroll view tells its scroll, and each shell tells the screen's
(`screen:scroll`: Android's activity, iOS's screen delegate). Android's shell says the screen's
scroll in dp, as its views are measured.

**Paint** (Kotlin's `CssPaint`, every view's background): a colour, gradient layers (linear with an
angle or a side, radial with its centre and size, conic), borders per side (width, colour; dashed and
dotted), radii per corner (px or a percentage), the first outer `box-shadow` (a blurred shadow
around the box; none once its spread shrinks it to nothing), an inset one drawn as a ring inside it (`inset 0 0 0 2px`), `outline` (with its
offset; `:focus-visible`'s), `opacity`, `visibility`, `overflow` clipping to the corners (the box's own
alone: what a child draws outside its own box, a shadow say, is cut only there),
`transform` (translate, scale and rotate, percentages of the box, about `transform-origin`, as the
view's properties), `z-index` (siblings drawn in its order, positioned ones over the rest),
`clip-path: inset(50%)` (a visually hidden element's) as nothing. The canvas: the `html`'s
background, or else the `body`'s, under the whole screen; the system bars' icons dark on a light one.
**Fonts**: the system's sans (Roboto), serif and monospace for a `font-family` list
(`ui-monospace`, `Menlo`… monospace; `serif`, `Georgia`… serif; the rest sans).

Anything else (a property, a pseudo-class, an at-rule) is warned of once, `rocx: CSS … isn't on
phones yet: ignored`, in logcat and, at build time, by `rocx build` (`phone: …`), and never fails the
build: the user's answer to question 1. Not warned of, as a phone has no use for them: `cursor`,
`user-select`, scrollbars, `will-change` and the like. `transition`, `animation` and `@keyframes` run
(D-142, above: Motion, keys and presses); a keyframe's property that doesn't move on a phone is
warned of. Nor is there a warning for a property the phone reads but does nothing with (`float`,
`text-indent`, `vertical-align`, `hyphens`, `overflow-wrap`), or for a value it can't draw (a
`background-image: url()`, a `clip-path` shape, a repeating gradient): Gaps, below, lists them.

Compared with Chromium at 412 px (`--es snapshot <ms>` saves the whole page as the phone draws it,
at twice its CSS px, to the app's external files, `page.png`): a large app's landing page (5,856 px
tall on the phone, 5,847 in Chromium), its sign-in page and its members pages (the board with its
timeline and drafts, the calendar with posts, a post's page, the composer, analytics, accounts with
connected ones, organizations, profile, billing; the header's menus open) match in structure,
sizes, spacing, colours, wrapping, grids and headers; the differences left are the fonts' (Chromium
on the Mac has SF Pro Rounded for `ui-rounded`, a phone Roboto, a little wider, so a line can break
a word earlier), the checkboxes and radios (the platform's own, D-139's), and the page's timed
animations. examples/pomodoro and phone-hello look as they do in Chromium.

## Measurements

Since D-267 (2026-12-26): release APKs on an Android 16 emulator on a Mac's processor, against APKs of the
same apps with their Roc compiled to machine code, as it was. `examples/board` with its server (medians
of 3 pairs of runs) and js-framework-benchmark's keyed table (2 pairs), each run 3 rounds, in alternating
order, while the machine was quiet. No phone in the hand, and nothing on iOS, was measured.

| ms | machine code | the module | |
|---|---|---|---|
| board: cold start, first frame | 36 | 48 | 1.33x |
| board: open a card, first time | 9.6 | 12.6 | 1.32x |
| board: open a card, again | 12.9 | 13.0 | 1.01x |
| board: open a board; back to the boards | 3.1; 3.9 | 3.0; 3.8 | 0.97x |
| table: create 1,000 rows | 78.9 | 85.5 | 1.08x |
| table: update every 10th | 8.5 | 9.2 | 1.08x |
| table: swap; select a row; clear | 34.1; 28.2; 7.3 | 32.1; 26.0; 7.0 | 0.92 to 0.96x |
| memory (PSS), board; table | 40; 99 MB | 48; 105 MB | |
| APK, board; table | 5.7; 4.5 MB | 7.6; 6.2 MB | |

board's `app.wasm` was 1,624 KB, 287 KB with brotli; the table's 193 KB and 48 KB. Built for size since
(D-284, 2026-12-27): 1,026 and 194 KB; 100 and 30 KB. The table's taps then take 0.84 to 1.10 times what they
did, and Rack's first frame 38 ms in place of 32.

Before D-267, on 2026-11-23, with the app's Roc compiled into `libapp.so`:

The Mac was shared with other sessions' builds the whole time (load average 8–12 while measuring,
over 100 earlier); the emulator is `Medium_Phone_API_37.0` (arm64, API 37) with 4 cores and the
host's GPU.

| | |
|---|---|
| APK | 983,554 bytes (960 KB): `libapp.so` 940,664 bytes, stored uncompressed (`extractNativeLibs="false"`); `classes.dex` 35 KB |
| In `libapp.so` | 766 KB of code; the app's Roc is about 186 KB of it, the rest the host (the engine, Rust's std, serde_json then, the engine's own JSON reader since spike/wasm-engine's round 3, jni) |
| Build, first | 81 s (the host built from nothing by cargo, under load) |
| Build, a `.rocx` changed | 4.2–4.5 s (Roc 2.5–3 s; the Mac's check about 1 s) |
| Build, the Kotlin shell changed | 10–18 s (kotlinc's start, R8) |
| Launch to first frame (cold, `am start -W`) | 114–220 ms over 9 launches; 353 ms for the first launch after the emulator booted |
| In it: `libapp.so` loaded | 1–11 ms |
| In it: the app mounted, first batch applied | 4–40 ms (2,975 bytes of ops, 15 views) |
| A tap to the screen patched | 0.14–0.60 ms (the handler, the flush, the ops applied; logcat `tap on #…`); a "Send" that starts a request up to 2.4 ms |
| On the Mac (`native/mac`, a debug build) | mounted in 1.3–2.5 ms |

D-137's, on the emulator (`rocx:` lines in logcat give each render's times), against a large app's
dev server:

| | |
|---|---|
| APK | about 8.5 MB for the large app; the host grew about 0.85 MB with Taffy and its CSS parser (phone-hello's APK: 2.0 MB) |
| Its landing page (340 views), first frame | 64–72 ms after `onCreate`, its document fetched and its two stylesheets read: the first styled render projected in 5.7–9 ms, its 40 KB of ops applied in 2–4.5 ms, laid out in 4–6 ms (text measured by `StaticLayout`), its 10–12 KB of frames applied in 1 ms |
| A members page (the calendar, 182 views), cold start | its styled screen 32–35 ms after the process started (its document's render projected in 1.1 ms, laid out in 1.8 ms); `am start -W` 96–129 ms |
| A tap to the screen patched | 1.8–3.8 ms (a segmented control's link on the analytics page: the handler, a render that projects the changed part, its layout); examples/pomodoro's Start 0.9 ms |
| A render with nothing changed | skipped (0.01 ms) |
| A page of 1,204 views (a test: `cargo test --release -p rocx-native thousand -- --ignored --nocapture`, on the Mac) | first render 25 ms (projection 20 ms, layout 3.3 ms), again with nothing it comes from changed about 1 ms |

D-141's, the same large app with its page halves, signed in (load average about 4):

| | |
|---|---|
| Cold start to its board (111 views) | 37–44 ms after the process started (its document in and mounted in 10–15 ms); `am start -W` 117–132 ms |
| A navigation by a header link | 6–12 ms (document and commit), then a render of 117–133 views: projected 1.5–1.8 ms, applied 0.7–0.9 ms, laid out 0.8–1.3 ms |
| A tap to the screen patched | 0.14–0.37 ms (a link, before its navigation); a menu opened 1.8–5 ms |
| Scrolling a long page, six flings (`dumpsys gfxinfo`) | 333–338 frames, 2.7–3.9% janky, p50 18 ms, p99 20 ms, no slow UI-thread frame (the janky ones are the emulator GPU's "slow issue draw commands") |
| A finger down's look for the view under it (`Touches`) | well under a millisecond at 300 views |

D-142's, the same app (its dev server, load average 4–6):

| | |
|---|---|
| A publishing step pulsing (an endless `box-shadow` keyframe animation) | 484 frames in 8 s, none janky, no missed deadline; the host's tick 0.38–0.43 ms a frame, at most about 1 ms; the app at 8–12% CPU |
| Navigations with page transitions, the palette coming and going | frames p50 17 ms, p99 21–24 ms, no slow UI-thread frame; the page left recorded in 0.5–0.85 ms |
| A calendar post's glide between days | 16 frames, p50 17 ms, p99 18 ms |
| A tap to the screen patched | 0.24–0.48 ms (a header link, before its navigation) |
| A still page | no frames drawn (Choreographer asked for none) |
| `on_frame!` (`on:frame` when measured: the uptime example's sparklines gliding after a live check, in the dev client) | a render a frame, the host's tick 2.6 ms on average (at most 5–11 ms: unoptimised Roc), each frame resending the redrawn `<svg>`s whole (about 23 KB of ops for four) |

D-154's and D-155's (the benchmark page on the Mac, `cargo test --release -p rocx-native thousand
-- --ignored --nocapture`, against master's from the same commit under the same load; the emulator
against examples' dev servers):

| | |
|---|---|
| A render with nothing changed, 1,204 views | 0.14–0.22 ms (1.9–2.1 before) |
| One text changed, 1,204 views | 0.45–0.59 ms (2.4–2.9 before), the first change after another render too (10–15 ms before: the whole page projected anew) |
| Boxes with no view (flat), 1,204 views | 202: the flex rows and the list's grid |
| examples/pomodoro, examples/board | each screen pixel for pixel master's (raw screenshots compared below the status bar): pomodoro at start and after a tap on Break, board's join page and its boards page after joining |

D-150's build, the same app (`--host-only`, its Roc as last built; load average 8–50),
against the old step (kotlinc and R8 over the shell, the halves and Kotlin's library):

| | Before (one dex, R8 each time) | Dex parts |
|---|---|---|
| The Kotlin, nothing built yet | 16 s | 17 s (the shell 7, Kotlin's library 4, the sheet 3, the halves 3), once per checkout |
| The Kotlin, the app's halves changed | 9 s | 3 s (the halves alone) |
| The Kotlin, nothing changed | skipped | skipped (the parts' hashes) |
| APK | 11,284 KB, `classes.dex` 210 KB | 11,924 KB, 4 dex (Kotlin's library whole: 2.1 MB, about 640 KB compressed) |
| `--shrink` | | R8 4 s; 11,284 KB, one dex of 216 KB (the sheet's in it) |
| phone-hello (no halves, no sheet) | | 3,096 KB, 2 dex |
| The dev client | | 2,864 KB, 2 dex |

## Gaps and next steps

1. **The conformance suite** (D-158, `just conformance`, `test/conformance/`): web/test's pages,
   step by step, on the browser's engine and on the phone's (the runner, on macOS or Linux), their
   documents compared after each step with runtime.js's recorded from before D-158 (a page changed
   since, the engine's; the phone's own where it differs by design). CI runs it. What it doesn't
   cover yet is in TODO.md ("Tests").
2. **What a run that waits leaves behind.** Freed since D-091: the jump past Roc's frames used to
   leak what they held; each call now runs in a frame of rocx-memory's (`web/memory`, the browser's
   host's too), and the engine reclaims one that ended early once it has let go of what the run
   made (`native/mac` says `notes kept: 0` after a run). A list's rows' nodes are freed too
   (spike/wasm-engine's round 2); other nodes taken off the engine's document stay in its arena,
   and every request's answer stays in its table.
3. **Layout's gaps** (D-137). Text beside an inline box wraps as one piece (a line is a flex row,
   not CSS's line boxes; whitespace between two inline boxes is a quarter of an em);
   `vertical-align` and baselines aren't kept (a line's items are centred); floats, tables (rows are
   flex rows, cells share them), `column-count`, `@font-face` (the system's fonts stand in), dark
   mode (`prefers-color-scheme` is light), animations of a size (a keyframe's `width`; a transition's
   moves the view's frame alone, D-142), of a gradient, an outline or an SVG's paint (the landing's
   `stroke-dashoffset` flow, hidden on phones anyway), a run's colour inside a text (an inline link's),
   `filter`, `backdrop-filter`,
   `clip-path` but `inset(50%)`, `background-image: url()`, more than one outer `box-shadow` (the
   first is drawn), `text-shadow`, `text-indent`, `hyphens`, `overflow-wrap: normal` (Android breaks
   a word that doesn't fit) and a `:has()` left of a rule's subject reprojecting all its element
   holds. Drawn more simply than in a browser: a percentage radius is of the box's shorter side, and
   a radius with a `/` isn't an ellipse; `border-style: double` is solid; a repeating gradient is
   drawn once, and `background-size` and `background-position` aren't applied; an underline is
   plain whatever its style and colour; `list-style-type`'s numerals are decimal; `<sup>` and `<sub>`
   aren't raised or lowered; a tab in a `<pre>` is one space; a `<summary>` has no triangle;
   a disabled button or field isn't greyed; `ch` and `ex` are half an `em`.
4. **CSS at build time** (D-156). The app's stylesheet is a table in the APK, its warnings printed
   at build time by file and component. Not yet: the line in the `.rocx` file (the stylesheet marks
   each file's `<style>`s, not their lines), `rocx check --android`, and the dev client's builds
   (the dev client fetches and parses the stylesheet, once for its text).
5. **The server over HTTP and HTTPS** (keep-alive, cookies, redirects and streams since D-138 and
   D-140; TLS with the phone's own certificate check and gzip since D-165). Not yet: HTTP/2,
   brotli, certificate pinning, an app's own authorities scoped to one host (`--trust` trusts them
   for every server), and rustls-platform-verifier 0.7 (it speaks jni 0.22; the shell speaks 0.21).
   Requests don't say the app's build yet (§9).
6. **Pages.** Since D-138, as the browser's (above); requests say their page (`Referer`, D-141). Not yet: prefetching (a link's page fetched on
   touch), a hash's element scrolled to (the top instead), the focus moved to a new page and the new
   page said to a screen reader, deep links (an Android App Link opening the app at a path: the
   activity takes a `path` extra, and its sign-in URI, D-144), and the leave listeners asked before
   the app closes. A provider's sign-in and a connected account come back through a browser tab
   (D-144); a form's post that leaves the site (a payment's checkout) still opens in the system's
   browser, without the app's session, and so does a download link. The tab's way back is a custom
   scheme; an https App Link (assetlinks.json) is production's upgrade. Google's own account sheet
   (D-150) skips the tab for Google on Android 14 and later; below 14, the tab (androidx's Play
   services path for older phones would need its libraries: not done).
7. **Google Play, and the dev mode's next steps.** `rocx build --android` (D-265) builds an APK
   for arm64, and with `--aab` the bundle Google Play takes (D-278), not uploaded there yet. The dev mode
   (above) reloads in about a second, on USB and Wi-Fi, each a fresh start; next: the server's
   restart off the reload's path, and the page's APK
   copied again when the dev client is rebuilt while rocx dev runs (it is copied at start).
8. **Controls** (D-139's left): lazy images, SVG's gradients and patterns, `background-image:
   url()`, `enhanced:src`'s copies (the document's `srcset`, as `web/engine.js`'s `enhancedFrom`
   reads it), a video's seek bar and fullscreen, `<input type="range">`, `color`, `week`, a
   `multiple` select (one choice), `<datalist>`, `popover` (D-139's recommendation for menus: light
   dismiss done natively), drags, accessibility roles beyond the platform's own views, picked files'
   own names from the photo picker, a glide's lift above what clips it (D-031's `lift`: a card
   gliding out of a box that clips is cut off), a view transition's named groups' own morph (a named
   element stays as it is), the Meta key (Android's own: ⌘K reaches no app, Ctrl+K does), and an
   `<svg>` an `on_frame!` redraws sent whole each frame (one property, D-063's: a chart's glide
   costs a few ms a frame).
9. **Typing.** Once, `adb shell input text` typed while the keyboard was still starting gave a
   doubled first letter ("hhello"); with the keyboard up it never did. Whether that is adb and
   Gboard or the applier isn't settled (a plain `EditText` app would tell). Letters lost in a field whose
   app writes each one again (Rack's capitals) were the applier's, which set the whole text (fixed 2026-12-27).
10. **Release.** An app's own key since D-272 (its SHA-1 goes to the Android OAuth client too). Not yet:
    other ABIs (`x86_64` emulators), the icon on iOS. `--shrink` makes the release's one small dex.
11. **iOS**: a shell in Rust and objc2 over the same `native/core` runs the four examples in the
    simulator since D-158 (`native/ios`), over HTTPS too since D-165. `rocx build --ios` and `rocx run`
    build and open it (D-265; not tried with Xcode yet), and the app's Roc is the module Android runs, so
    it needs no target of the fork (D-267). Still to do: signing and a device, `rocx dev --ios`, updates
    over the air, a build with an installed rocx, and the gaps TODO.md lists.
12. **The dev backend on the Mac** (fixed in the fork since `rocx-fixes-7`, D-157). Built with
    `--opt=dev` for `arm64mac`, the app crashed in Roc's refcounting: a long string literal sat at
    an address that isn't a multiple of 8, because Roc's Mach-O writer put the read-only data where
    the code ended, often 4 bytes past a multiple of 8
    (test/compiler-bugs/literal-misaligned-arm64mac-dev). The fork's writer now starts it at its
    alignment.
