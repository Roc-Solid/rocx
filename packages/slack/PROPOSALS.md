# packages/slack: proposals

What the package could do next. None of it is built.

## 1. Buttons and what they send

Block Kit's buttons on a reply, and the actions Slack sends when one is pressed (`block_actions`,
over Socket Mode or to an interactivity URL), handed to the app: what an approval card needs.
Waits on packages/chat's buttons (its PROPOSALS.md, 2), so a handler stays platform-free.

## 2. Slash commands

`/helpdesk where is my order`: a command's request (an envelope over Socket Mode, a POST to a URL
otherwise), answered within three seconds and then in the channel.

## 3. Replies in a thread the bot is in

The `message.channels` and `message.groups` events, and a note (in `Kv`) of the threads the bot
answered, so a reply there reaches it without naming it again.

## 4. More than one message at a time

The worker answers one message after another. A few workers, each taking the next message whose
thread no other is answering, would let two threads be answered at once without two answers racing
in one thread.

## 5. Installed by a workspace

The app installed by any workspace through Slack's OAuth (`oauth.v2.access`), each workspace's bot
token kept (sealed, packages/auth's way), and each event's client the token of the workspace it
came from. Today the app has one bot token, for one workspace.

## 6. Slack's assistant threads

Slack's AI app surface: the split view with suggested prompts and a status line while the bot works
(`assistant.threads.setStatus`), in place of the 👀 reaction.
