# packages/websocket: proposals

What the client doesn't do yet, and what each would take. None of it is built.

## 1. Compression and other extensions

The upgrade asks for no extension, and a server that agrees to one anyway is refused. Discord's
Gateway can send its messages zlib-compressed (`compress=zlib-stream`) and many servers offer
`permessage-deflate` (RFC 7692). Either needs DEFLATE: inflating in plain Roc is a package of its
own (it would serve gzip'd HTTP answers too), or a host function over a Rust crate. Until then, ask
a server for uncompressed messages (Discord: leave out `compress`).

## 2. Sending from another call while one reads

A socket belongs to the call that opened it (`Tcp`'s rule), so only that call sends and receives.
A bot that answers a request ("post this in the channel") through a socket a background loop holds
needs the loop to take the message: today, through `Kv` or an actor's mailbox that the loop reads
between `receive!`s, which waits as long as the loop's time given. A platform change could let a
loop wait on its socket and its mailbox at once (`receive!` answering a message from either).

## 3. A server side

`Frame` and `Handshake` are pure and would serve a server too (an unmasked frame is `mask: []`),
but the server platform's HTTP answers have no upgrade: browsers talk to an app over its channels
(server-sent events up, requests down: D-020). A WebSocket endpoint would need the host to hand a
route the upgraded connection.

## 4. A message's size, chosen

`max_message` is 16 MiB for every socket. A setting on the socket (`socket.limited(1_000_000)`) would
let an app that expects small messages refuse large ones sooner.

## 5. Large messages sent in parts

`send!` sends a message as one frame, however long. Servers take that, but one that limits a frame's
size (some proxies do) would want a long message in parts (`fin` unset on all but the last).

## 6. Proxies

`wss://` through an HTTP proxy (`CONNECT`) isn't supported: `Tcp` connects directly. The platform's
`Http` speaks to proxies already (D-056); `Tcp` could take the same `Via`.
