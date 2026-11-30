# websocket

A WebSocket client for a Roc Solid app's server (RFC 6455), in plain Roc on the server platform's
`Tcp`: a connection to another server that stays open, for messages both ways. Slack's Socket Mode,
Discord's Gateway and a market's price feed all work this way. `ws://` URLs go over plain TCP,
`wss://` over TLS (the platform's, checked against the web's certificate authorities).

The package names the server platform, so only the server's half of an app uses it; the browser's
half doesn't see it. The user guide is the docs site's
[WebSocket page](https://roc-solid.github.io/ecosystem/websocket); this file is the reference.

## Installing it

Name the package in the app's header (it uses packages/crypto, which the app doesn't name):

```roc
app [program] { pf: platform "../server/platform/main.roc", websocket: "../packages/websocket/main.roc" }
```

Then `import websocket.WebSocket` where you use it.

## Using it

```roc
socket = WebSocket.connect!("wss://feed.example.com/v1?room=7", [{ name: "Authorization", value: "Bearer ${token}" }])?
socket.send!("{\"subscribe\":\"prices\"}")?
received = socket.receive!(30000)?            # wait 30 s at most
match received.got {
    Text(text) => …                           # a whole message, its parts joined
    Binary(bytes) => …
    Quiet => …                                # nothing in 30 s: the socket is still open
    Closed({ code, reason }) => …             # the server closed it (1006: the connection just ended)
}
next = received.socket.receive!(30000)?       # read on with the socket it gave back
received.socket.close!(1000, "done")
```

Roc values don't change, so `receive!` gives back the socket: it holds the bytes read past the
message, and the parts of a message not yet whole. Read on with that one, not the one you passed in.

A heartbeat loop, as Discord's Gateway wants (a heartbeat every so many seconds, messages or not),
waits for the next message only until the next heartbeat is due. The example's `Feed.listen!`
(`example/Feed.roc`) does it:

```roc
while $now < end {
    received = $socket.receive!(U64.min($next_beat, end) - $now)?
    $socket = received.socket
    match received.got { … }
    $now = Time.now_millis!({})
    if $now >= $next_beat and $now < end {
        $beats = $beats + 1
        $socket.send!("{\"op\":1,\"d\":${$beats.to_str()}}")?
        $next_beat = $next_beat + beat_ms
    }
}
```

A socket belongs to the call that opened it, as any `Tcp` connection does, and closes when that
call ends: a request's handler, a job, or a background loop (a plugin's `loops`) that keeps it open
for hours. A job's time limit ends a wait in `receive!` as it ends any other.

## API

### `WebSocket`

| Function | What it does |
|---|---|
| `connect! : Str, List({ name : Str, value : Str }) => Try(WebSocket, [WsErr(Str)])` | Opens `ws://host[:port]/path?query` or `wss://…`, with these headers in the upgrade request. The answer must come within 10 s, as `101 Switching Protocols` with the `Sec-WebSocket-Accept` for the key sent; anything else is a `WsErr` that names the status (`the server answered 401 Unauthorized, not 101 Switching Protocols`). |
| `send! : WebSocket, Str => Try({}, [WsErr(Str)])` | Sends a text message, as one frame. |
| `send_binary! : WebSocket, List(U8) => Try({}, [WsErr(Str)])` | Sends a binary message. |
| `ping! : WebSocket, List(U8) => Try({}, [WsErr(Str)])` | Sends a ping (125 bytes at most). `receive!` passes over the server's pong. |
| `receive! : WebSocket, U64 => Try({ socket : WebSocket, got : Got }, [WsErr(Str)])` | The next message, waiting `ms` at most. Pings are answered on the way, pongs passed over, a message in parts joined. |
| `close! : WebSocket, U16, Str => {}` | Sends a close frame (code, reason), waits a second at most for the server's, and closes the connection. |
| `Got : [Text(Str), Binary(List(U8)), Quiet, Closed({ code : U16, reason : Str })]` | What `receive!` got. `Quiet`: no whole message in the time given (part of one stays in the socket). `Closed`: the server's close frame, already answered with the same code; 1005 when it gave no code, 1006 when the connection ended without a close frame. |
| `max_message : U64` | 16 MiB: the longest message `receive!` takes. |

What `receive!` refuses: a frame whose header says it is longer than `max_message`, or a message
whose parts add up past it, before the rest is read (close code 1009); a masked frame, reserved bits
set, an unknown opcode, a control frame split or longer than 125 bytes, a part with no message to
continue, a message begun before the last one ended, a close frame of one byte (1002); text that
isn't UTF-8 (1007). Each sends the server a close frame with that code, closes the connection, and
is a `WsErr` that says why. A socket used after it closed is `WsErr("the socket is closed")`.

What `connect!` refuses before connecting: a URL that isn't `ws://` or `wss://`, has a `#fragment`
or a user (`user@`: send credentials in a header), or a port that isn't one; a header with a line
break or a colon in its name; a header the handshake writes itself (`Host`, `Upgrade`, `Connection`,
`Sec-WebSocket-Key`, `Sec-WebSocket-Version`, `Sec-WebSocket-Extensions`). After connecting, a
server that agrees to an extension nobody asked for is refused too.

### `Frame` and `Handshake`

The protocol's pure parts, which the package's `expect`s check (`roc test packages/websocket/main.roc`),
against RFC 6455's own examples where it has them:

| Function | What it does |
|---|---|
| `Frame.encode : { fin : Bool, op : Frame.Op, payload : List(U8), mask : List(U8) } -> List(U8)` | A frame's bytes: the length in 7, 16 or 64 bits, the payload masked when `mask` is four bytes (a client's frame), as it is when `mask` is `[]` (a server's). |
| `Frame.decode : List(U8), U64 -> [Whole(Frame.Decoded), Partial, TooLarge(U64), Broken(Str)]` | The frame at the start of the bytes, its payload unmasked; `Partial` until all of it is there; `TooLarge` when its header says it is longer than the limit; `Broken` when it breaks the protocol. |
| `Frame.apply_mask`, `Frame.close_payload`, `Frame.close_of` | Masking (and unmasking); a close frame's payload written (the reason cut to fit 125 bytes) and read. |
| `Handshake.target : Str -> Try(Handshake.Target, Str)` | A URL read: TLS or not, host (an IPv6 address without its brackets), port (80 or 443 by default), resource, `Host` header. |
| `Handshake.request`, `Handshake.accept_key`, `Handshake.head_end`, `Handshake.answer`, `Handshake.check` | The upgrade request; the `Sec-WebSocket-Accept` a key must get (SHA-1 and Base64 from packages/crypto); where the answer's head ends; the answer read; and checked. |

## How it works

`connect!` opens a `Tcp` connection (`connect_tls!` for `wss://`), writes the upgrade request with a
`Sec-WebSocket-Key` of 16 bytes from `pf.Random`, and reads the answer's head (64 KiB at most). The
bytes after the head are the start of the first frames, kept in the socket. Each frame the client
sends is masked with a new key of four random bytes, as RFC 6455 requires.

`receive!` decodes frames from the bytes it holds; when they don't make a whole frame, it reads more
with `Tcp.read_within!` (D-152), which waits only until the time given runs out and then answers
`TimedOut` with nothing lost. That is what lets a loop wake up to send a heartbeat, and tell a quiet
connection (`Quiet`) from a broken one (`WsErr`, or `Closed` with 1006).

## Tests

- `roc test packages/websocket/main.roc`: the frames (RFC 6455's examples, each length form at its
  edges, partial frames, too large, broken) and the handshake (RFC 6455's key and accept, URLs,
  requests, answers).
- `example/test/websocket.test.mjs` (in `just test-server`): the example app (Acme Ticker) against a
  WebSocket server written in the test with `node:http`'s `upgrade` event, no npm dependencies. A
  header the server checks, text both ways, a message in parts with a ping between them, 100,000
  bytes each way (a 64-bit length), pings both ways, a quiet socket answering `Quiet` in the time
  given and working after, the server's close and a connection that just ends, a frame past 16 MiB
  and a masked frame refused, a wrong accept key and a 401 refused, and the heartbeat loop. The
  server checks that every frame the app sent was masked, each with a key of its own. Without
  `FEED_URL` the example doesn't start (`Feed.url!`, in its `init!`).

## On a phone

The package runs on the server only: a phone app's pages talk to their server as a browser does.

See PROPOSALS.md for what it doesn't do yet.
