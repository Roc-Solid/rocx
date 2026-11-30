## Device as the browser's half of an app sees it: `Audio` (`play!`, `play_with!`), `Vibrate`
## (`once!`, `pattern!`) and `Local` (`signal!`, `loaded!`, `read!`, `write!`), on the browser's
## platform (`rocx generate --client` names this header there). `main.roc` has them and the plugins
## (`AudioPlayer`, `Vibrator`, `LocalStore`), on the server's.
package [Audio, Local, Vibrate] { pf: platform "../../web/platform/main.roc" }
