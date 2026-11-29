## A WebSocket client for Roc Solid's server (RFC 6455), in plain Roc on the platform's `Tcp`: a
## connection to another server that stays open, for messages both ways (`WebSocket`), over TLS for
## `wss://`. Its frames (`Frame`) and its opening handshake (`Handshake`) are pure, checked by their
## `expect`s. It names the server platform, so only an app on it names this package; the browser's
## half doesn't see it.
package [Frame, Handshake, WebSocket] { crypto: "../crypto/main.roc", pf: platform "../../server/platform/main.roc" }
