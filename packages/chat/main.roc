## Chat platforms behind one interface (D-153): a message and where it came from (`Chat.Message`),
## and what an app does with it through methods each platform's package gives its own client
## (`client.reply!(message, text)`). An app writes its handler once, for any client that has the
## methods it uses (Roc's static dispatch), and each platform's plugin calls it with its own: Slack's
## (packages/slack), and Telegram's or Discord's as they come. Plain Roc, on no platform.
package [Chat] {}
