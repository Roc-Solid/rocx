# slack

A Slack bot for a Roc Solid app's server, as a plugin (D-153). A message the bot is sent (a mention
in a channel, a direct message) comes to the app's handler with a client, `Slack`. The client has
packages/chat's methods (`reply!`, `edit!`, `react!`, `working!`, `history!`, `download!`), so a
handler written for packages/chat answers on Slack, and on any other platform that has them. For the
rest of Slack, the client calls any Web API method (`call!`). Plain Roc on the server platform's
`Http`, plus packages/websocket for Socket Mode: no SDK.

The docs site's page, `/ecosystem/slack`, is the guide; this is the reference. `example/` is Acme's
helpdesk. Its handler names no platform. Its tests (`test/`) run it against a stand-in for Slack
(`test/stand-in.mjs`), never Slack itself.

## Installing it

1. Name the package in the app's header, with the four it uses, and list its plugin with the
   handler:

   ```roc
      app [program] { chat: "../packages/chat/main.roc", crypto: "../packages/crypto/main.roc", pf: platform "../server/platform/main.roc", slack: "../packages/slack/main.roc", tools: "../packages/tools/main.roc", websocket: "../packages/websocket/main.roc" }

   import slack.Slack

   program = App.program({
       init!: |_started| Ok({}),
       plugins: [Slack.plugin({ on_message!: Helpdesk.answer! })],
   })
   ```

2. Make a Slack app (below), and give the server its credentials: `SLACK_BOT_TOKEN` (`xoxb-…`),
   plus `SLACK_APP_TOKEN` (`xapp-…`) for Socket Mode, or `SLACK_SIGNING_SECRET` for the Events
   API. They go in the environment, or in the `.env` that `rocx dev` reads. Outside `--dev` the
   server doesn't start without a bot token. Under it, it starts and logs `Slack off`. An app
   whose bot is optional (a feature, not the app's purpose) says `required: Bool.False`: without a
   token it starts with the bot off, outside `--dev` too.

3. For the Events API, a route file the URL points at:

   ```roc
   # routes/slack/events/+server.roc
   respond! = |{ request, .. }| Slack.events_route!(request)
   ```

Once started, the server logs who the bot is and how it hears events:

```text
Slack bot @helpdesk (U0123ABC), hearing events over Socket Mode
```

The plugin reads its settings from the environment as the server starts, unless its options give
them (D-177). A secret's option is a function, called once then, so a secret never sits in the
code (`bot_token!: |{}| Vault.slack_token!({})`); the API's URL is a value, `""` for its variable:

| Variable | Or the option | What it is |
|---|---|---|
| `SLACK_BOT_TOKEN` | `bot_token! : {} => Str` | The bot's token (`xoxb-…`) |
| `SLACK_APP_TOKEN` | `app_token! : {} => Str` | An app-level token, for Socket Mode (`xapp-…`) |
| `SLACK_SIGNING_SECRET` | `signing_secret! : {} => Str` | What the Events API route checks Slack's requests against |
| `SLACK_API_URL` | `api_url : Str` | Where Slack's Web API is (`https://slack.com/api`; the tests point it at their stand-in) |

`required` (above) says whether the server may start without a bot token.

## A Slack app

At api.slack.com/apps, **Create New App → From a manifest**, pick the workspace, and paste:

```yaml
display_information:
  name: Acme Helpdesk
features:
  bot_user:
    display_name: helpdesk
    always_online: true
  app_home:
    messages_tab_enabled: true
    messages_tab_read_only_enabled: false
oauth_config:
  scopes:
    bot: [app_mentions:read, chat:write, channels:history, groups:history, im:history, reactions:write, users:read, files:read]
settings:
  event_subscriptions:
    bot_events: [app_mention, message.im]
  socket_mode_enabled: true
```

Then:

1. **Install App**, which gives the bot token (`xoxb-…`).
2. Under **Basic Information → App-Level Tokens**, make a token with the `connections:write` scope
   (`xapp-…`).
3. Invite the bot into a channel (`/invite @helpdesk`), or write to it under **Apps** in Slack's
   sidebar.

For the Events API instead (a deployed app with a public URL), set `socket_mode_enabled: false` and
add `request_url: https://example.com/slack/events` under `event_subscriptions`. Slack checks the URL
when it's saved, and the route answers its challenge. The signing secret is under **Basic
Information**.

The bot answers whoever writes to it, in any channel it is in. Who may reach it is decided by where
it is invited.

## How events arrive

- **Socket Mode** (`SLACK_APP_TOKEN` set). The plugin asks Slack for a connection
  (`apps.connections.open`) and keeps a WebSocket open to it (loop `slack.socket`). It acknowledges
  each envelope at once, and opens a new connection when Slack asks for one (`disconnect`) or the
  old one breaks, waiting longer each time, a minute at most. No public URL is needed, so it works
  on a laptop.
- **Events API** (`SLACK_SIGNING_SECRET` set, and the route). Slack POSTs each event to the app.
  `events_route!` checks its signature: `v0=` and the HMAC-SHA256, under the signing secret, of
  `v0:<timestamp>:<body>`, compared in constant time. It also checks the timestamp is within five
  minutes of now. A request that fails is a 401. The route answers the URL's challenge and
  acknowledges each event with a 200 at once.

Either way, the event goes into a queue in the server's memory (`Kv`, its last 1,000), and the
plugin's worker (loop `slack.worker`) hands the queue to the handler one message at a time, in the
order they came. A long answer never keeps Slack waiting past its three seconds. An event Slack
sends again (it retries what it thinks wasn't received, with the same id) is handled once.

## What reaches the handler

- A mention in a channel (`app_mention`). The answer goes in a thread of its own: the mention's,
  or the thread the mention was in.
- A direct message (`message` in an `im`). The answer goes at the conversation's top level, or in
  the thread the message was in.

The bot's own messages and other bots' are left out, as are edits, deletions and joins. So are
messages in a channel that don't mention the bot. A mention comes as its own `app_mention`, which is
answered once.

Each message comes as a `Chat.Message`. The bot's mention is taken out of the text, and Slack's
markup is read back as Markdown: `<url|label>` becomes `[label](url)`, `<#C1|general>` becomes
`#general`, and `&amp;`, `&lt;` and `&gt;` become the characters. The writer's name is looked up
(`users.info`: their display name, else their real name, else their handle, kept a day).

A handler's `Err` is logged (`slack: the handler failed`, with the event and the reason), and the
next message goes on.

## The client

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
report): `Err(Off)` without the plugin or a token.

Every Web API call is a POST of JSON with the bot's token. A rate limit (429) is waited out, as
`retry-after` says (30 s at most), twice at most.

## Markdown to mrkdwn

`Mrkdwn.of_markdown(text)` makes these changes:

- `**bold**` (or `__bold__`) becomes `*bold*`; `*italic*` becomes `_italic_`; `~~struck~~` becomes
  `~struck~`.
- `[text](url)` becomes `<url|text>`.
- A heading becomes a bold line, and a bullet becomes `•`.
- Code spans and fenced blocks are kept as they are.
- `&`, `<` and `>` are escaped everywhere, as Slack asks, except a quote's `>` at the start of a
  line.
- A lone `*` (`2 * 3`) and `snake_case` stay as written.
- What Slack has no form for (a table, an image) stays as written.

## Modules

| Module | What it is |
|---|---|
| `Slack` | `plugin` and its `Options`, `client!`, `events_route!`, `call!`, packages/chat's methods, `named!` |
| `Events` | What Slack sends, read: `signed`, `outer` (an Events API body), `envelope` and `ack` (Socket Mode), `message` (an event as a `Chat.Message`), `of_history` |
| `Mrkdwn` | `of_markdown`, `escaped` |

## Not yet

PROPOSALS.md has them: buttons and the actions they send, slash commands, a thread's replies
without a mention, more than one message answered at once, and a workspace installing the app
(OAuth) rather than one bot token.
