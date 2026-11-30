## Flags: feature flags for Roc Solid apps.
##
## - The logic, plain Roc on no platform, so the server and the browser decide alike: a flag as the
##   code defines it (`Flag`), and who has it on (`Flags`: rules, rollouts by a stable hash,
##   overrides, the values a page is sent).
## - The flags while the server runs (`FeatureFlags`): the environment, the overrides an admin sets
##   (in the server's memory, on `Kv`, and in the app's database with the plugin), and the two
##   middlewares that ride on a flag, `required` and `maintenance`.
##
## It names the server platform, for `FeatureFlags`; the browser's half sees `Flag` and `Flags`
## (`browser.roc`). The component that shows a flagged part of a page is `components/Flagged.rocx`.
## See README.md.
package [FeatureFlags, Flag, Flags] { crypto: "../crypto/main.roc", pf: platform "../../server/platform/main.roc" }
