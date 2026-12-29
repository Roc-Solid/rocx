# presence

Who is here, for Roc Solid apps: who is in a room right now (a name, a colour, a picture and a
status each), who joined and who left, who is typing, and where everyone's cursor is. A room is a
route's channel, and the server keeps it in its memory (`Kv`): there is no broker to run, and
nothing is written to the database. A member in two tabs is one face, and leaves when the last tab
does; a reload doesn't flicker, and a tab that vanishes without a word is swept out.

The docs site's [Presence page](https://roc-solid.github.io/ecosystem/presence) is the reference:
a live demo, each component's props, a room only some may see, how a room holds together, the
stores, the modules and their functions, and styling.

## Installing it

Name the package in the app's header, by its directory's name. It is not a plugin: there is
nothing to add to the program. `rocx generate` (which `rocx dev` and `rocx build` run first) copies
its components and the browser's stores into the app (`Generated/presence/`).

```roc
app [program] { pf: platform "…/server/platform/main.roc", presence: "…/packages/presence/main.roc" }
```

A room is a route's channel, under `api/`. Its URL names the room, its check lets a member in (who
they are is the server's say, from the middleware's context), and its hooks are
`PresenceServer`'s:

```roc
# routes/api/rooms/[room]/+server.roc: who is in the room, as a channel
import pf.Server
import pf.Endpoint
import pf.Channel
import presence.PresenceServer
import presence.Wire

channel! : { request : Server.Request, params : { room : Str }, context : { member : Str } } => Try(Channel(Wire.Member({}), Wire.Event(Wire.Meta({})), Wire.Said({})), Endpoint.Refusal)
channel! = |{ context, .. }| Ok(Channel.allow({ key: context.member, meta: Wire.meta(context.member, {}) }))

on_open! = PresenceServer.on_open!

on_close! = PresenceServer.on_close!

receive! = PresenceServer.receive!
```

A page joins it and feeds the components:

```roc
# routes/rooms/[room]/+page.rocx
import pf.Html
import presence.AvatarStack
import presence.TypingIndicator
import presence.LiveCursors
import presence.Presence
import presence.Wire
import ../../../Generated/Api

view! = |{ params }| {
    here = Presence.join!(Api.channel_rooms_room({ room: params.room }))
    <section>
        <Document on:visibilitychange.visible={here.visible!} />
        <AvatarStack faces!={(here.members!)().map(Wire.face)} />
        <LiveCursors cursors!={Wire.pointers((here.members!)(), (here.cursors!)())} on_move!={here.moved!} on_leave!={here.away!}>
            <textarea aria-label="Say something" on:input={here.typed!} on:blur={here.done!}></textarea>
        </LiveCursors>
        <TypingIndicator names!={Wire.names((here.members!)(), (here.typing!)())} />
    </section>
}
```

## API

The stores, called in a component as `create_signal!` is (`components/Presence.rocx`):

| Store | Gives |
|---|---|
| `watch!(channel)` | the room on a route's channel watched, never joined (its route's `on_open!` is `PresenceServer.watch!`): `members!` and `synced!`, as the channel says; this tab says nothing |
| `join!(channel)` | the room on a route's channel, joined while the component is there: everything `create_room!` gives, fed by the channel, and `others!` (who is here but this tab's member), plus what this tab says: `status!(status)`, `update!(data)` (its member's `data`), `typed!()` and `done!()` (a typist, pinging every 3 s at most), `moved!(point)` and `away!()` (a pointer, 20 times a second at most), `visible!(shown)` (`Away` while hidden). It says it is here every 15 s, and its `data` again then if the room has other data for its member |
| `create_room!(on_gap!)` | all the parts at once, fed by `heard!(event)`: `members!`, `synced!`, `me!` (`{ key, tab }`), `typing!` (keys, your own left out), `cursors!` (others'), `lost!`. Someone who leaves stops typing and loses their cursor. `on_gap!` runs when a change was missed |
| `create_presence!(on_gap!)` | `members!`, `synced!`, `receive!(message)`, `lost!` (who was here stays on show until the next snapshot) |
| `create_typing!(ttl)` | `who!`, `started!(key)`, `stopped!(key)`; a ping lasts `ttl` ms |
| `create_typist!(every, send!)` | `typed!()`, `done!()`; `send!` is given `Started` (at once, then at most every `every` ms) or `Stopped` |
| `create_cursors!({ idle, forget })` | `shown!` (each idle once still for `idle` ms), `moved!(move)`, `gone!(key)`; a cursor still for `forget` ms is forgotten |
| `create_pointer!(every, send!)` | `moved!(point)` (sent at once, then at most every `every` ms, the latest held and sent when due), `away!()` (what is held dropped); `send!` is given `Moved(point)` or `Away` |

`PROPOSALS.md` says what it waits on.

## On a phone

Presence has no script of its own: the stores and components are Roc on a route's channel, and
rocx-native carries channels over the same live stream as a browser (`native/README.md`, D-140).
So on Android and iOS a page joins its room, shows who is here and who is typing, and sees
others' cursors. On Android a finger over `<LiveCursors>` sends its own (`pointermove`) until it scrolls the
page, which it does as soon as it moves unless the area's CSS has a `touch-action`; iOS's shell doesn't send that yet. Neither phone sends `visibilitychange`, so a phone in
the background stays `Online` until its stream ends (`Gone`) or the 75-second sweep.
