import chat.Chat

## Acme's helpdesk bot, for any chat platform: it shows it's working, answers, and is done. `help`
## says what it does, `history` counts the thread's messages, `long` writes more than one message
## holds (sent in pieces), and anything else is said back. It names no platform: Slack's client,
## or any other with packages/chat's methods, answers it.
Helpdesk := [].{

	## A message, answered.
	answer! : Chat.Message, c => Try({}, Str)
		where [
			c.working! : c, Chat.Message, Bool => Try({}, Str),
			c.reply! : c, Chat.Message, Str => Try(Chat.Sent, Str),
			c.history! : c, Chat.Message, U64 => Try(List(Chat.Message), Str),
			c.max_length : c -> U64,
		]
	answer! = |message, client| {
		client.working!(message, Bool.True)?
		said = message.text.trim()
		answer =
			if said == "help" {
				"**Acme helpdesk.** Ask me anything, or say `history` to count this thread's messages."
			} else if said == "history" {
				earlier = client.history!(message, 50)?
				mine = earlier.count_if(|each| each.bot)
				"This thread has ${earlier.len().to_str()} messages, ${mine.to_str()} of them mine."
			} else if said == "long" {
				var $lines = []
				var $n = 1.U64
				while $n <= 400 {
					$lines = $lines.append("Line ${$n.to_str()} of a long answer.")
					$n = $n + 1
				}
				Str.join_with($lines, "\n")
			} else {
				"Hi ${message.user.name}, you said: _${said}_"
			}
		_ = Chat.reply_long!(client, message, answer)?
		client.working!(message, Bool.False)
	}
}
