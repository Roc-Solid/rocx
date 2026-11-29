## A chat platform's message, and what an app does with it, the same on every platform. Each
## platform's package (packages/slack) gives its client these methods, and an app's handler is
## written for any client that has the ones it uses:
##
## - `name : c -> Str`: the platform (`"slack"`);
## - `max_length : c -> U64`: the longest text one message may carry, in bytes;
## - `reply! : c, Chat.Message, Str => Try(Chat.Sent, Str)`: a message in reply, in the message's
##   thread (at a direct message's top level when it has none), its text Markdown, which the client
##   writes as its platform does;
## - `edit! : c, Chat.Sent, Str => Try({}, Str)`: a message sent, rewritten;
## - `react! : c, Chat.Message, Str => Try({}, Str)`: an emoji (`"👀"`) on a message;
## - `working! : c, Chat.Message, Bool => Try({}, Str)`: whether the bot is working on its answer,
##   shown as the platform shows it (a reaction, "typing…");
## - `history! : c, Chat.Message, U64 => Try(List(Chat.Message), Str)`: the conversation the
##   message is in, oldest first, at most that many, the bot's own messages too (`bot`);
## - `download! : c, Chat.File => Try(List(U8), Str)`: a file's bytes.
##
## ```roc
## # one handler, for Slack's client and any other with reply! and working!
## answer! = |message, client| {
##     client.working!(message, Bool.True)?
##     client.reply!(message, "Hi ${message.user.name}!")?
##     client.working!(message, Bool.False)
## }
##
## plugins: [Slack.plugin({ on_message!: answer! })]
## ```
##
## Left unannotated, a handler's type is inferred, with the methods it calls; annotated, it names
## them: `answer! : Chat.Message, c => Try({}, Str) where [c.reply! : c, Chat.Message, Str => Try(Chat.Sent, Str), …]`.
Chat := [].{

	## A message the bot was sent, or one of a conversation's (`history!`):
	##
	## - `id`: the platform's id for it;
	## - `space`: where it was written (a channel, a group, a direct conversation);
	## - `thread`: the thread replies to it go in (`""` for none: a direct message's top level);
	## - `user`: who wrote it, their id and the name they go by;
	## - `text`: what it says, as Markdown, the bot's own mention taken out;
	## - `direct`: whether it was written to the bot alone;
	## - `mentioned`: whether it names the bot;
	## - `bot`: whether the bot wrote it;
	## - `files`: what came with it;
	## - `raw`: the platform's own JSON for it, for what this doesn't say.
	Message : {
		id : Str,
		space : Str,
		thread : Str,
		user : { id : Str, name : Str },
		text : Str,
		direct : Bool,
		mentioned : Bool,
		bot : Bool,
		files : List(Chat.File),
		raw : Str,
	}

	## A message the bot sent: where, in which thread, and its id, to `edit!` it.
	Sent : { space : Str, thread : Str, id : Str }

	## A file that came with a message: its id, name, type and size, and where the platform keeps it
	## (`download!` reads it, with the bot's credentials).
	File : { id : Str, name : Str, mime : Str, size : U64, url : Str }

	## Where a conversation is kept (in `Kv`, a table): the platform, the space and the thread, so a
	## thread's messages find what was said before them.
	key : c, Chat.Message -> Str where [c.name : c -> Str]
	key = |client, message| "${client.name()}:${message.space}:${message.thread}"

	## `text` in replies of the client's longest message at most (`split`), one after another; what
	## each sent.
	reply_long! : c, Chat.Message, Str => Try(List(Chat.Sent), Str) where [c.reply! : c, Chat.Message, Str => Try(Chat.Sent, Str), c.max_length : c -> U64]
	reply_long! = |client, message, text| {
		var $sent = []
		for piece in Chat.split(text, client.max_length()) {
			$sent = $sent.append(client.reply!(message, piece)?)
		}
		Ok($sent)
	}

	## `text` in pieces of `max` bytes at most (16 at least), cut between lines where it can, then
	## between words, then between characters. A piece that ends inside a fenced code block closes
	## it, and the next opens it again.
	split : Str, U64 -> List(Str)
	split = |text, max| {
		room = U64.max(max, 16)
		if text.to_utf8().len() <= room {
			[text]
		} else {
			var $pieces = []
			var $current = ""
			var $open = Bool.False
			for line in text.split_on("\n") {
				opened = if (fence(line)) !$open else $open
				closing = if (opened) 4 else 0
				joined = if ($current.is_empty()) line else Str.concat(Str.concat($current, "\n"), line)
				if joined.to_utf8().len() + closing <= room {
					$current = joined
				} else {
					# The piece so far, its code block closed if one is open in it.
					if !$current.is_empty() {
						$pieces = $pieces.append(if ($open) Str.concat($current, "\n```") else $current)
					}
					if $open and fence(line) {
						# The line closes the block the piece just closed.
						$current = ""
					} else {
						reopened = if ($open and !$current.is_empty()) Str.concat("```\n", line) else line
						parts = cut(reopened, room - closing)
						$pieces = $pieces.concat(parts.drop_last(1))
						$current = parts.last() ?? ""
					}
				}
				$open = opened
			}
			if ($current.is_empty()) $pieces else $pieces.append($current)
		}
	}
}

## Whether a line opens or closes a fenced code block.
fence : Str -> Bool
fence = |line| line.trim().starts_with("```")

## A line in parts of `max` bytes at most: between words where it can, else between characters.
cut : Str, U64 -> List(Str)
cut = |line, max|
	if line.to_utf8().len() <= max {
		[line]
	} else {
		var $parts = []
		var $current = ""
		for word in line.split_on(" ") {
			for chunk in cut_bytes(word, max) {
				joined = if ($current.is_empty()) chunk else Str.concat(Str.concat($current, " "), chunk)
				if joined.to_utf8().len() <= max {
					$current = joined
				} else {
					$parts = $parts.append($current)
					$current = chunk
				}
			}
		}
		if ($current.is_empty()) $parts else $parts.append($current)
	}

## A word in parts of `max` bytes at most, each ending where a character does.
cut_bytes : Str, U64 -> List(Str)
cut_bytes = |word, max| {
	bytes = word.to_utf8()
	if bytes.len() <= max {
		[word]
	} else {
		var $parts = []
		var $start = 0
		while $start < bytes.len() {
			var $end = U64.min($start + max, bytes.len())
			# Back to a character's first byte (not 0b10xxxxxx), unless that leaves nothing.
			while $end < bytes.len() and $end > $start + 1 and (bytes.get($end) ?? 0).bitwise_and(0xC0) == 0x80 {
				$end = $end - 1
			}
			$parts = $parts.append(Str.from_utf8_lossy(bytes.sublist({ start: $start, len: $end - $start })))
			$start = $end
		}
		$parts
	}
}

expect Chat.split("short", 100) == ["short"]

# Between lines first.
expect Chat.split("one two\nthree four\nfive", 18) == ["one two\nthree four", "five"]

# A line too long is cut between words, a word too long between characters.
expect Chat.split("aaaa bbbb cccc dddd eeee", 16) == ["aaaa bbbb cccc", "dddd eeee"]
expect Chat.split("abcdefghijklmnopqrstuvwxyz", 16) == ["abcdefghijklmnop", "qrstuvwxyz"]

# Never inside a character: "é" is two bytes.
expect Chat.split("éééééééééé", 16).all(|piece| Str.from_utf8(piece.to_utf8()).is_ok())

# A piece that ends inside a code block closes it, and the next opens it again.
expect {
	text = "Here:\n```\nline one\nline two\nline three\n```\nDone."
	pieces = Chat.split(text, 24)
	pieces.all(|piece| piece.to_utf8().len() <= 24) and pieces.all(|piece| (piece.split_on("```").len() - 1) % 2 == 0)
}
