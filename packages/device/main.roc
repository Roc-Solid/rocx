## Device for Roc Solid apps: what a page asks of the device it runs on, each from a handler or a
## component, in a browser and on a phone. Sound files (`Audio.play!`), the vibration motor
## (`Vibrate.pattern!`), signals kept on the device (`Storage.signal!`) and a phone app's updates over
## the air (`Updates.ready!`), each with a plugin that serves its browser's half, a script that
## answers it (`AudioPlayer`, `Vibrator`, `BrowserStorage`, `Updater`):
## an app lists the plugins of the features it uses, so a script reaches only those apps. It names
## the server platform, for the plugins; the browser's half sees `Audio`, `Vibrate`, `Storage` and `Updates`
## (`browser.roc`), which both halves compile. On a phone the shell answers by the same names. See
## README.md.
package [Audio, AudioPlayer, BrowserStorage, ListSignal, Storage, StorageList, Updater, Updates, Vibrate, Vibrator] { pf: platform "../../server/platform/main.roc" }
