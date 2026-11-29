## Acme Ticker: an app that talks to another server over a WebSocket (packages/websocket), the
## feed at FEED_URL (`ws://…` or `wss://…`), with the token in FEED_TOKEN. POST /listen follows the
## feed for a while, sending a heartbeat on time as Discord's Gateway asks (Feed.roc); POST /session
## runs a session step by step, which the package's tests drive against a server of their own.
app [program] { pf: platform "../../../server/platform/main.roc", websocket: "../main.roc" }

import Generated/App

program = App.program({
	init!: |_started| Ok({}),
})
