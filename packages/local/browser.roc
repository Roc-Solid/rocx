## Data kept on the device as the browser's half of an app sees it: `Local` (`signal!`, `loaded!`,
## `read!`, `write!`), on the browser's platform (`rocx generate --client` names this header there).
## `main.roc` has it and the plugin (`LocalStore`), on the server's.
package [Local] { pf: platform "../../web/platform/main.roc" }
