## Slack for a Roc Solid app's server (D-153): a bot whose messages reach the app's handler with a
## client that has packages/chat's methods, so a handler written for any chat platform answers on
## Slack (`Slack`); Slack's markup (`Mrkdwn`) and what it sends, read (`Events`). It names the server
## platform, so only an app on it names this package.
package [Events, Mrkdwn, Slack] { chat: "../chat/main.roc", crypto: "../crypto/main.roc", pf: platform "../../server/platform/main.roc", tools: "../tools/main.roc", websocket: "../websocket/main.roc" }
