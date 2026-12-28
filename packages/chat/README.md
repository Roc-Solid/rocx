# chat

Chat platforms behind one interface (D-153). A message and where it came from is a `Chat.Message`;
what an app does with it is a method of the platform's client: `client.reply!(message, text)`. Each
platform is a package of its own that gives its client these methods: packages/slack today,
Telegram and Discord to come. An app writes its handler once, for any client that has the methods
it uses (Roc's static dispatch), and lists each platform's plugin with it. Plain Roc, on no
platform.

The docs site's [Chat page](https://roc-solid.github.io/ecosystem/chat) is the reference: a handler
for every platform, the methods and their types, a message's fields, the helpers, and what a new
platform's package gives.

## Installing it

Name the package in the app's header beside a platform's package (packages/slack, which needs it
too), import `chat.Chat` where the handler is, and give the handler to the platform's plugin:

```roc
app [program] { chat: "../packages/chat/main.roc", pf: platform "../server/platform/main.roc", slack: "../packages/slack/main.roc", … }

import chat.Chat
import slack.Slack
import Generated/App
import Helpdesk

program = App.program({
    init!: |_started| Ok({}),
    plugins: [Slack.plugin({ on_message!: Helpdesk.answer! })],
})
```

The package has no plugin, no settings and no routes: the platform's plugin has them.

## API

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

An `Err` is the platform's reason, in words. The helpers (`Chat.reply_long!`, `Chat.split`,
`Chat.key`) are on the page.

## On a phone

Pure Roc, on no platform, and run by the server: a bot answers in the chat platform, not on a page,
so a phone app has nothing to do with it. Nothing here reaches past Roc, so there is nothing for
Android or iOS to answer.

`PROPOSALS.md` says what it waits on.
