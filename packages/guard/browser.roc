## Guard as the browser's half of an app sees it: the modules that use no platform (the logic:
## rate limits, client addresses, security headers, checks), which a page may use
## (`rocx generate --client` names this header there). `main.roc` has these and the server's
## middleware (`Guard`, `Kept`).
package [Checks, ClientIp, Ip, RateLimit, Security, Tally] { crypto: "../crypto/main.roc" }
