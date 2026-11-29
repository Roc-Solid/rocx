# chat

Chat platforms behind one interface (D-153). A message and where it came from is a `Chat.Message`;
what an app does with it is a method of the platform's client: `client.reply!(message, text)`. Each
platform is a package of its own that gives its client these methods: packages/slack today,
Telegram and Discord to come. An app writes its handler once, for any client that has the methods
it uses (Roc's static dispatch), and lists each platform's plugin with it. Plain Roc, on no
platform.

The docs site's page, `/ecosystem/chat`, is the guide; this is the reference.

## A handler for every platform

```roc
answer! = |message, client| {
    client.working!(message, Bool.True)?
    _ = Chat.reply_long!(client, message, "Hi ${message.user.name}, you said: _${message.text}_")?
    client.working!(message, Bool.False)
}

program = App.program({
    init!: |_started| Ok({}),
    plugins: [Slack.plugin({ on_message!: answer! })],
})
```

Each platform's plugin calls the handler with its own client type, so the same function answers on
each. Left unannotated, its type is inferred with the methods it calls; annotated, it names them:

```roc
answer! : Chat.Message, c => Try({}, Str)
    where [
        c.working! : c, Chat.Message, Bool => Try({}, Str),
        c.reply! : c, Chat.Message, Str => Try(Chat.Sent, Str),
        c.max_length : c -> U64,
    ]
```

A platform's package still has its own API beside these (Slack's Web API through `Slack.call!`),
for what only that platform does.

## The methods

What every platform's client has:

| Method | What it does |
|---|---|
| `name : c -> Str` | The platform: `"slack"` |
| `max_length : c -> U64` | The longest text one message carries, in bytes |
| `reply! : c, Chat.Message, Str => Try(Chat.Sent, Str)` | A message in reply, in the message's thread (at a direct message's top level when it has none). The text is Markdown; the client writes it as its platform does |
| `edit! : c, Chat.Sent, Str => Try({}, Str)` | A message sent, rewritten |
| `react! : c, Chat.Message, Str => Try({}, Str)` | An emoji on a message: a character, `"👀"` |
| `working! : c, Chat.Message, Bool => Try({}, Str)` | Whether the bot is working on its answer, shown as the platform shows it (a reaction, "typing…") |
| `history! : c, Chat.Message, U64 => Try(List(Chat.Message), Str)` | The conversation the message is in, oldest first, at most that many, the bot's own messages too (`bot`) |
| `download! : c, Chat.File => Try(List(U8), Str)` | A file's bytes |

An `Err` is the platform's reason, in words.

## Types

`Chat.Message`:

| Field | What it is |
|---|---|
| `id` | The platform's id for it |
| `space` | Where it was written: a channel, a group, a direct conversation |
| `thread` | The thread replies go in; `""` for none (a direct message's top level) |
| `user` | `{ id, name }`: who wrote it, and the name they go by |
| `text` | What it says, as Markdown, the bot's own mention taken out |
| `direct` | Whether it was written to the bot alone |
| `mentioned` | Whether it names the bot |
| `bot` | Whether the bot wrote it (`history!`) |
| `files` | `List(Chat.File)`: `{ id, name, mime, size, url }` |
| `raw` | The platform's own JSON for the message, for what this doesn't say |

`Chat.Sent` is `{ space, thread, id }`: a message the bot sent, to `edit!`.

## Helpers

| Function | What it does |
|---|---|
| `Chat.reply_long!(client, message, text)` | `text` in as many replies as it takes, each within the client's `max_length` |
| `Chat.split(text, max)` | `text` in pieces of `max` bytes at most, cut between lines, then words, then characters; a code block cut in two is closed and opened again |
| `Chat.key(client, message)` | `"<platform>:<space>:<thread>"`: where to keep a conversation (in `Kv`, a table), so a thread finds what was said before |

## A new platform

A platform's package gives its client type these methods, with these exact types, and a plugin
whose options take the app's handler for its own type (`on_message! : Chat.Message, Slack =>
Try({}, Str)`). Its plugin acknowledges the platform's events quickly and calls the handler in a
loop of its own, so a long answer never keeps the platform waiting. packages/slack is the one to
copy.
