## Guard: rate limits and small request guards, for Roc Solid apps.
##
## - The logic, plain Roc on no platform, so the server and the browser decide alike and a test
##   runs it with a fake clock: rate limits as state in and state out (`RateLimit`, kept for many
##   clients in `Tally`), who a client is behind proxies (`ClientIp`, `Ip`), security headers
##   (`Security`) and checks on a request (`Checks`).
## - The middleware that runs them on the server (`Guard`), with what it keeps between requests in
##   the server's memory (`Kept`: the rate limits' tallies), on `Kv` (D-043).
##
## It names the server platform, for the middleware; the browser's half sees the modules both
## halves can compile (`browser.roc`). Feature flags are packages/flags. See README.md.
package [Checks, ClientIp, Guard, Ip, Kept, RateLimit, Security, Tally] { crypto: "../crypto/main.roc", pf: platform "../../server/platform/main.roc" }
