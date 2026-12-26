## Device as the browser's half of an app sees it: `Audio` (`play!`, `play_with!`), `Vibrate`
## (`once!`, `pattern!`), `Local` (`signal!`, `loaded!`, `read!`, `write!`) and `Updates` (`ready!`,
## `restart!`, `check!`), on the browser's platform (`rocx generate --client` names this header there). `main.roc` has them and the plugins
## (`AudioPlayer`, `Vibrator`, `LocalStore`, `Updater`), on the server's.
package [Audio, Local, Updates, Vibrate] { pf: platform "../../web/platform/main.roc" }
