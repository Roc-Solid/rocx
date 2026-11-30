## Flags as the browser's half of an app sees it: `Flag` and `Flags`, which use no platform, for a
## page that decides a flag itself (`rocx generate --client` names this header there). `main.roc`
## has these and `FeatureFlags`, on the server's.
package [Flag, Flags] { crypto: "../crypto/main.roc" }
