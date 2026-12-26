## Device as the browser's half of an app sees it: `Audio` (`play!`, `play_with!`), `Vibrate`
## (`once!`, `pattern!`), `Storage` (`signal!`, `loaded!`, `read!`, `write!`, `remove!`) and `Updates` (`ready!`,
## `restart!`, `check!`), on the browser's platform (`rocx generate --client` names this header there). `main.roc` has them and the plugins
## (`AudioPlayer`, `Vibrator`, `BrowserStorage`, `Updater`), on the server's.
package [Audio, ListSignal, Storage, StorageList, Updates, Vibrate] { pf: platform "../../web/platform/main.roc" }
