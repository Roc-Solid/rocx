# slack

A Slack bot for a Roc Solid app's server, as a plugin (D-153). A message the bot is sent (a mention
in a channel, a direct message) comes to the app's handler with a client, `Slack`. The client has
packages/chat's methods (`reply!`, `edit!`, `react!`, `working!`, `history!`, `download!`), so a
handler written for packages/chat answers on Slack, and on any other platform that has them. For the
rest of Slack, the client calls any Web API method (`call!`). Plain Roc on the server platform's
`Http`, plus packages/websocket for Socket Mode: no SDK.

The docs site's [Slack page](https://roc-solid.github.io/ecosystem/slack) is the reference: making
the Slack app from a manifest, how events arrive (Socket Mode or the Events API), what reaches the
handler, the client, Markdown as Slack's mrkdwn, the modules, and `example/`, Acme's helpdesk.

## Installing it

Name the package in the app's header, with the four it uses, and list its plugin with the handler:

```roc
app [program] { chat: "../packages/chat/main.roc", crypto: "../packages/crypto/main.roc", pf: platform "../server/platform/main.roc", slack: "../packages/slack/main.roc", tools: "../packages/tools/main.roc", websocket: "../packages/websocket/main.roc" }

import slack.Slack

program = App.program({
    init!: |_started| Ok({}),
    plugins: [Slack.plugin({ on_message!: Helpdesk.answer! })],
})
```

The plugin reads these as the server starts, unless its options give them (D-177). A secret's option
is a function, called once then, so a secret never sits in the code
(`bot_token!: |{}| Vault.slack_token!({})`):

| Variable | Or the option | What it is |
|---|---|---|
| `SLACK_BOT_TOKEN` | `bot_token! : {} => Str` | The bot's token (`xoxb-…`) |
| `SLACK_APP_TOKEN` | `app_token! : {} => Str` | An app-level token, for Socket Mode (`xapp-…`) |
| `SLACK_SIGNING_SECRET` | `signing_secret! : {} => Str` | What the Events API route checks Slack's requests against |
| `SLACK_API_URL` | `api_url : Str` | Where Slack's Web API is (`https://slack.com/api`) |

Outside `--dev` the server doesn't start without a bot token; under it, it logs `Slack off`.
`required: Bool.False` lets it start with the bot off anywhere, for an app whose bot is optional.

For the Events API (rather than Socket Mode), one route file:

- `routes/slack/events/+server.roc`: `respond! = |{ request, .. }| Slack.events_route!(request)`

The plugin adds two loops, `slack.socket` (Socket Mode) and `slack.worker` (the handler's queue).

## API

| Method | What it calls |
|---|---|
| `name`, `max_length` | `"slack"`, and 3,500 bytes: Slack takes more, but cuts text off past about 4,000 characters in places |
| `reply!(message, text)` | `chat.postMessage`: in the message's thread (`thread_ts`), the Markdown written as mrkdwn (`Mrkdwn`), links not unfurled |
| `edit!(sent, text)` | `chat.update` |
| `react!(message, emoji)` | `reactions.add`: a character (`"👀"`, `"✅"`, `"👍"`, `"🎉"`, … the common ones) or Slack's name (`"eyes"`, `":tada:"`); one already there is fine |
| `working!(message, on)` | 👀 on the message while the bot works, taken off after |
| `history!(message, limit)` | `conversations.replies` for a thread, `conversations.history` for a direct conversation's top level; oldest first; `bot` on the bot's own |
| `download!(file)` | The file's private URL, read with the bot's token (32 MiB at most) |
| `call!(method, fields)` | Any Web API method, its arguments as JSON's fields: its answer, or Slack's error (`channel_not_found`) |
| `named!(message)` | The message with its writer's name, as the worker gives it to the handler |

`Slack.client!({})` is the bot's client for a message the app sends on its own (a reminder, a
report): `Err(Off)` without the plugin or a token. Beside `Slack`, `Mrkdwn` writes Markdown as
Slack's mrkdwn (`of_markdown`, `escaped`), and `Events` reads what Slack sends (`signed`, `outer`,
`envelope`, `ack`, `message`, `of_history`).

## On a phone

The bot runs on the server only: Slack talks to the app's server (over Socket Mode or the Events
API), and its answers go to Slack, not to a page. A phone app's pages are unchanged, and there is
nothing for Android or iOS to answer.

`PROPOSALS.md` says what it waits on.
