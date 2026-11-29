# packages/chat: proposals

What the package could do next. None of it is built.

## 1. More platforms

Telegram (its Bot API by long polling: no public URL, no WebSocket) and Discord (its Gateway, over
packages/websocket, for messages; slash commands over HTTP need Ed25519 signatures, which
packages/crypto doesn't check yet), each a package with these methods.

## 2. Buttons

A reply with buttons, and the handler told which was pressed: what an approval card needs ("Run
this change?" Approve / Cancel). Slack's Block Kit, Discord's components and Telegram's inline
keyboards all have them; the interface would need a type for a button and a second handler, or a
`Pressed` message.

## 3. A reply written as it streams

A reply posted at once and edited as an AI's answer comes in (`edit!`, throttled to the platform's
rate limits), as a helper over `reply!` and `edit!`.

## 4. Messages in a thread the bot is in

Today a channel's message reaches the bot when it names the bot. A reply in a thread the bot
already answered, without naming it again, is what a person expects of a conversation; it needs the
platform's channel messages and a note of the threads the bot is in.
