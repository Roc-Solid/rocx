## Data kept on the device for Roc Solid apps: signals that keep themselves (`Local.signal!`), in
## the browser's `localStorage`, an Android app's `SharedPreferences` and an iOS app's
## `NSUserDefaults`, and the plugin that serves the browser's half, a script that answers
## `Browser.ask!("local.get" | "local.set")` (`LocalStore.plugin`). It names the server platform, for
## the plugin; the browser's half sees `Local` alone (`browser.roc`), which both halves compile. On
## a phone the shell answers itself. See README.md.
package [Local, LocalStore] { pf: platform "../../server/platform/main.roc" }
