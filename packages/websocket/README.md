# websocket

A WebSocket client for a Roc Solid app's server (RFC 6455), in plain Roc on the server platform's
`Tcp`: a connection to another server that stays open, for messages both ways. Slack's Socket Mode,
Discord's Gateway and a market's price feed all work this way. `ws://` URLs go over plain TCP,
`wss://` over TLS (the platform's, checked against the web's certificate authorities). The package
names the server platform, so only the server's half of an app uses it.

The docs site's [WebSocket page](https://roc-solid.github.io/ecosystem/websocket) is the reference:
a session, a heartbeat loop, what it refuses, the protocol's modules (`Frame`, `Handshake`), how it
works and its tests.

## Installing it

Name the package in the app's header (it uses packages/crypto, which the app doesn't name):

```roc
app [program] { pf: platform "../server/platform/main.roc", websocket: "../packages/websocket/main.roc" }
```

Then `import websocket.WebSocket` where you use it.

## API

| `WebSocket.` | What it does |
|---|---|
| `connect! : Str, List({ name : Str, value : Str }) => Try(WebSocket, [WsErr(Str)])` | Opens `ws://host[:port]/path?query` or `wss://…`, with these headers in the upgrade request. The answer must come within 10 s, as `101 Switching Protocols` with the `Sec-WebSocket-Accept` for the key sent; anything else is a `WsErr` that names the status (`the server answered 401 Unauthorized, not 101 Switching Protocols`). |
| `send! : WebSocket, Str => Try({}, [WsErr(Str)])` | Sends a text message, as one frame. |
| `send_binary! : WebSocket, List(U8) => Try({}, [WsErr(Str)])` | Sends a binary message. |
| `ping! : WebSocket, List(U8) => Try({}, [WsErr(Str)])` | Sends a ping (125 bytes at most). `receive!` passes over the server's pong. |
| `receive! : WebSocket, U64 => Try({ socket : WebSocket, got : Got }, [WsErr(Str)])` | The next message, waiting `ms` at most. Pings are answered on the way, pongs passed over, a message in parts joined. |
| `close! : WebSocket, U16, Str => {}` | Sends a close frame (code, reason), waits a second at most for the server's, and closes the connection. |
| `Got : [Text(Str), Binary(List(U8)), Quiet, Closed({ code : U16, reason : Str })]` | What `receive!` got. `Quiet`: no whole message in the time given (part of one stays in the socket). `Closed`: the server's close frame, already answered with the same code; 1005 when it gave no code, 1006 when the connection ended without a close frame. |
| `max_message : U64` | 16 MiB: the longest message `receive!` takes. |

## On a phone

The package runs on the server only: a phone app's pages talk to their server as a browser does.

`PROPOSALS.md` says what it doesn't do yet.
