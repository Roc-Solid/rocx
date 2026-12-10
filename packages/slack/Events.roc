import crypto.Hex
import crypto.Hmac
import crypto.Sha256
import chat.Chat
import tools.JsonValue

## What Slack sends, read: a request's signature (`signed`), an Events API request's body
## (`outer`), a Socket Mode envelope (`envelope`), and an event as a message the bot is sent
## (`message`) or a message of a conversation (`of_history`). Plain functions, no effects.
Events := [].{

	## Whether a request is Slack's: its `x-slack-signature` is `v0=` and the hex of the
	## HMAC-SHA256, under the app's signing secret, of `v0:<timestamp>:<body>`, compared in constant
	## time; and its `x-slack-request-timestamp` is five minutes at most from now, so an old request
	## can't be sent again.
	signed : { secret : Str, timestamp : Str, signature : Str, body : List(U8), now_s : I64 } -> Bool
	signed = |given|
		match I64.from_str(given.timestamp) {
			Err(_) => Bool.False
			Ok(sent) => {
				fresh = (if (sent > given.now_s) sent - given.now_s else given.now_s - sent) <= 300
				base = "v0:${given.timestamp}:".to_utf8().concat(given.body)
				expected = "v0=${Hex.encode(Hmac.sha256(given.secret.to_utf8(), base))}".to_utf8()
				fresh and Hmac.equal(expected, given.signature.to_utf8())
			}
		}

	## What an Events API request's body asks: the URL's check when the app is set up
	## (`Challenge`, answered with its text), an event (its id, for retries, and the event), or
	## nothing the package handles.
	Outer : [Challenge(Str), Event({ id : Str, event : JsonValue }), Ignored]

	outer : Str -> Events.Outer
	outer = |body|
		match JsonValue.parse(body) {
			Err(_) => Ignored
			Ok(value) =>
				match text_at(value, "type") {
					"url_verification" => Challenge(text_at(value, "challenge"))
					"event_callback" => Event({ id: text_at(value, "event_id"), event: value.get("event") ?? Null })
					_ => Ignored
				}
		}

	## A Socket Mode message: `hello` once connected; `disconnect` when Slack wants a new
	## connection (its reason); an envelope to acknowledge by its id (its type, `EventsApi` for an
	## event or `Other` with Slack's name for one such as a slash command, and its payload); or
	## another.
	Envelope : [Hello, Disconnect(Str), Envelope({ id : Str, kind : [EventsApi, Other(Str)], payload : JsonValue }), Other]

	envelope : Str -> Events.Envelope
	envelope = |text|
		match JsonValue.parse(text) {
			Err(_) => Other
			Ok(value) =>
				match text_at(value, "type") {
					"hello" => Hello
					"disconnect" => Disconnect(text_at(value, "reason"))
					type if !text_at(value, "envelope_id").is_empty() => {
						kind = if (type == "events_api") EventsApi else Other(type)
						Envelope({ id: text_at(value, "envelope_id"), kind: kind, payload: value.get("payload") ?? Null })
					}
					_ => Other
				}
		}

	## The acknowledgement Socket Mode wants for an envelope, within three seconds.
	ack : Str -> Str
	ack = |id| JsonValue.to_str(Object([{ name: "envelope_id", value: String(id) }]))

	## An event as a message the bot is sent: a mention (`app_mention`), or a direct message (a
	## `message` in an `im`). Anything else is `Skipped`: the bot's own messages and other bots',
	## edits, deletions and joins, and messages in a channel that don't mention the bot (a mention
	## comes as its own `app_mention`, which this answers once). The bot's mention is taken out of
	## the text, and Slack's markup is read back into Markdown; the user's name is left for the
	## client to look up (`""`).
	message : JsonValue, { bot_user : Str } -> Try(Chat.Message, [Skipped])
	message = |event, bot| {
		kind = text_at(event, "type")
		subtype = text_at(event, "subtype")
		direct = text_at(event, "channel_type") == "im"
		own = text_at(event, "user") == bot.bot_user or !text_at(event, "bot_id").is_empty()
		wanted = (kind == "app_mention") or (kind == "message" and direct and (subtype.is_empty() or subtype == "file_share"))
		if !wanted or own or text_at(event, "user").is_empty() {
			Err(Skipped)
		} else {
			ts = text_at(event, "ts")
			thread = text_at(event, "thread_ts")
			Ok({
				id: ts,
				space: text_at(event, "channel"),
				thread: if (!thread.is_empty()) thread else if (direct) "" else ts,
				user: { id: text_at(event, "user"), name: "" },
				text: markdown(without_mention(text_at(event, "text"), bot.bot_user)),
				direct: direct,
				mentioned: kind == "app_mention" or text_at(event, "text").contains("<@${bot.bot_user}"),
				bot: Bool.False,
				files: files_of(event),
				raw: JsonValue.to_str(event),
			})
		}
	}

	## A message of a conversation, as `conversations.replies` or `conversations.history` lists it,
	## in `space`: `bot` when the bot wrote it.
	of_history : JsonValue, { bot_user : Str, bot_id : Str, space : Str, direct : Bool } -> Chat.Message
	of_history = |item, bot| {
		ts = text_at(item, "ts")
		thread = text_at(item, "thread_ts")
		user = text_at(item, "user")
		{
			id: ts,
			space: bot.space,
			thread: if (!thread.is_empty()) thread else if (bot.direct) "" else ts,
			user: { id: user, name: "" },
			text: markdown(without_mention(text_at(item, "text"), bot.bot_user)),
			direct: bot.direct,
			mentioned: text_at(item, "text").contains("<@${bot.bot_user}"),
			bot: user == bot.bot_user or (!bot.bot_id.is_empty() and text_at(item, "bot_id") == bot.bot_id),
			files: files_of(item),
			raw: JsonValue.to_str(item),
		}
	}
}

## A field that is text; "" if it isn't there, or isn't text.
text_at : JsonValue, Str -> Str
text_at = |value, field|
	match value.get(field) {
		Ok(String(said)) => said
		_ => ""
	}

## A field that is a count; 0 if it isn't there.
count_at : JsonValue, Str -> U64
count_at = |value, field|
	match value.get(field) {
		Ok(Number(written)) => U64.from_str(written) ?? 0
		_ => 0
	}

## The files a message carries.
files_of : JsonValue -> List(Chat.File)
files_of = |event|
	match event.get("files") {
		Ok(Array(items)) =>
			items.map(
				|item| {
					download = text_at(item, "url_private_download")
					{ id: text_at(item, "id"), name: text_at(item, "name"), mime: text_at(item, "mimetype"), size: count_at(item, "size"), url: if (download.is_empty()) text_at(item, "url_private") else download }
				},
			)
		_ => []
	}

## The text without the bot's mention (`<@U123>` or `<@U123|name>`), trimmed.
without_mention : Str, Str -> Str
without_mention = |text, bot_user|
	if bot_user.is_empty() {
		text.trim()
	} else {
		var $kept = text
		match $kept.split_first("<@${bot_user}|") {
			Ok({ before, after }) =>
				match after.split_first(">") {
					Ok(rest) => {
						$kept = Str.concat(before, rest.after)
					}
					Err(_) => {}
				}
			Err(_) => {}
		}
		$kept.replace_each("<@${bot_user}>", "").trim()
	}

## Slack's markup read back as Markdown: `<url|label>` a link, `<url>` the URL, `<#C1|name>` as
## `#name`, `<@U1>` kept (a person), and `&amp;`, `&lt;` and `&gt;` as the characters.
markdown : Str -> Str
markdown = |text| {
	var $out = ""
	var $rest = text
	var $going = Bool.True
	while $going {
		match $rest.split_first("<") {
			Err(_) => {
				$out = Str.concat($out, $rest)
				$going = Bool.False
			}
			Ok({ before, after }) =>
				match after.split_first(">") {
					Err(_) => {
						$out = Str.concat($out, $rest)
						$going = Bool.False
					}
					Ok(inside) => {
						$out = Str.concat(Str.concat($out, before), linked(inside.before))
						$rest = inside.after
					}
				}
		}
	}
	$out.replace_each("&lt;", "<").replace_each("&gt;", ">").replace_each("&amp;", "&")
}

## What is between `<` and `>`, as Markdown.
linked : Str -> Str
linked = |inside|
	if inside.starts_with("#") {
		match inside.split_first("|") {
			Ok({ after, .. }) => "#${after}"
			Err(_) => inside
		}
	} else if inside.starts_with("@") or inside.starts_with("!") {
		"<${inside}>"
	} else {
		match inside.split_first("|") {
			Ok({ before, after }) => "[${after}](${before})"
			Err(_) => inside
		}
	}

expect {
	secret = "8f742231b10e8888abcd99yyyzzz85a5"
	body = "token=xyzz0WbapA4vBCDEFasx0q6G&team_id=T1DC2JH3J".to_utf8()
	signature = "v0=${Hex.encode(Hmac.sha256(secret.to_utf8(), "v0:1531420618:".to_utf8().concat(body)))}"
	Events.signed({ secret: secret, timestamp: "1531420618", signature: signature, body: body, now_s: 1531420700 })
		and !Events.signed({ secret: secret, timestamp: "1531420618", signature: signature, body: body, now_s: 1531421000 })
		and !Events.signed({ secret: "other", timestamp: "1531420618", signature: signature, body: body, now_s: 1531420700 })
		and !Events.signed({ secret: secret, timestamp: "1531420618", signature: signature, body: "changed".to_utf8(), now_s: 1531420700 })
}

expect Events.outer("{\"type\":\"url_verification\",\"challenge\":\"3eZbrw1aB\"}") == Challenge("3eZbrw1aB")

expect
	match Events.envelope("{\"envelope_id\":\"57d6a792\",\"type\":\"events_api\",\"payload\":{\"event_id\":\"Ev1\"},\"accepts_response_payload\":false}") {
		Envelope({ id, kind, payload }) => id == "57d6a792" and kind == EventsApi and payload.get("event_id") == Ok(String("Ev1"))
		_ => Bool.False
	}

expect Events.envelope("{\"type\":\"disconnect\",\"reason\":\"refresh_requested\"}") == Disconnect("refresh_requested")

expect Events.ack("57d6a792") == "{\"envelope_id\":\"57d6a792\"}"

# A mention, in a channel: answered in a thread of its own, the mention taken out, the markup read back.
expect {
	event = JsonValue.parse("{\"type\":\"app_mention\",\"user\":\"U2\",\"text\":\"<@UBOT> what's on <https://example.com|our site> &amp; <#C9|general>?\",\"ts\":\"1700.01\",\"channel\":\"C1\"}") ?? Null
	match Events.message(event, { bot_user: "UBOT" }) {
		Ok(message) => message.text == "what's on [our site](https://example.com) & #general?" and message.thread == "1700.01" and message.mentioned and !message.direct and message.space == "C1"
		Err(Skipped) => Bool.False
	}
}

# A direct message: at the conversation's top level; the bot's own, and an edit, skipped.
expect {
	direct = JsonValue.parse("{\"type\":\"message\",\"channel_type\":\"im\",\"user\":\"U2\",\"text\":\"hi\",\"ts\":\"1700.02\",\"channel\":\"D1\"}") ?? Null
	own = JsonValue.parse("{\"type\":\"message\",\"channel_type\":\"im\",\"user\":\"UBOT\",\"text\":\"hello\",\"ts\":\"1700.03\",\"channel\":\"D1\"}") ?? Null
	edited = JsonValue.parse("{\"type\":\"message\",\"channel_type\":\"im\",\"subtype\":\"message_changed\",\"ts\":\"1700.04\",\"channel\":\"D1\"}") ?? Null
	in_channel = JsonValue.parse("{\"type\":\"message\",\"channel_type\":\"channel\",\"user\":\"U2\",\"text\":\"<@UBOT> hi\",\"ts\":\"1700.05\",\"channel\":\"C1\"}") ?? Null
	bot = { bot_user: "UBOT" }
	when_direct = Events.message(direct, bot).map_ok(|message| message.direct and message.thread == "" and message.text == "hi")
	when_direct == Ok(Bool.True) and Events.message(own, bot) == Err(Skipped) and Events.message(edited, bot) == Err(Skipped) and Events.message(in_channel, bot) == Err(Skipped)
}
