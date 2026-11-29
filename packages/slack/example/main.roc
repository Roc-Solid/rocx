## Acme's helpdesk on Slack (packages/slack): a bot that answers a mention in a channel, in a thread
## of its own, and a direct message, with a handler written for packages/chat (`Helpdesk.answer!`,
## which knows nothing of Slack). Events come to `routes/slack/events` (Slack's Events API, checked
## against SLACK_SIGNING_SECRET); with SLACK_APP_TOKEN set, over Socket Mode instead.
app [program] { chat: "../../chat/main.roc", crypto: "../../crypto/main.roc", pf: platform "../../../server/platform/main.roc", slack: "../main.roc", tools: "../../tools/main.roc", websocket: "../../websocket/main.roc" }

import slack.Slack
import Helpdesk
import Generated/App

program = App.program({
	init!: |_started| Ok({}),
	plugins: [Slack.plugin({ on_message!: Helpdesk.answer! })],
})
