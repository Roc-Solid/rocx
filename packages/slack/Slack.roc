import pf.Endpoint
import pf.Env
import pf.Http
import pf.Kv
import pf.Live
import pf.Log
import pf.Plugin
import pf.Server
import pf.Time
import chat.Chat
import tools.JsonValue
import websocket.WebSocket
import Events
import Mrkdwn

## A Slack bot, as a plugin: the messages it is sent (a mention in a channel, a direct message)
## come to the app's handler with a client (`Slack`), which has packages/chat's methods (`reply!`,
## `edit!`, `react!`, `working!`, `history!`, `download!`), so a handler written for packages/chat
## answers on Slack too; and Slack's own Web API (`call!`) for anything else.
##
## Events come two ways: by Slack's Events API to a route of the app's (`events_route!`, behind its
## signing secret: a deployed app), or, with an app-level token, over a Socket Mode connection the
## plugin keeps open itself (no public URL: a laptop). Either way the plugin acknowledges each at
## once, keeps it in a queue in the server's memory (`Kv`), and a loop of its own (`slack.worker`)
## hands them to the handler one at a time, in the order they came, so a long answer never keeps
## Slack waiting. An event Slack sends twice (it retries what it thinks wasn't received) is handled
## once.
##
## ```roc
## plugins: [Slack.plugin({ on_message!: Bot.answer! })]   # SLACK_BOT_TOKEN, SLACK_APP_TOKEN or SLACK_SIGNING_SECRET
## ```
Slack := { token : Str, api : Str, bot_user : Str, bot_id : Str }.{

	## The plugin's options: the handler each message goes to (with the client, to answer it); the
	## bot's credentials, secrets, which the plugin finds when the server starts, each from the
	## environment unless the app gives a function of its own: its bot token (`bot_token!`,
	## `SLACK_BOT_TOKEN`, `xoxb-…`), an app-level token for Socket Mode (`app_token!`,
	## `SLACK_APP_TOKEN`, `xapp-…`) and the signing secret its route checks Slack's requests against
	## (`signing_secret!`, `SLACK_SIGNING_SECRET`); and where Slack's Web API is (`api_url`; "" for
	## `SLACK_API_URL`, else `https://slack.com/api`: tests point it at a stand-in).
	Options := {
		on_message! : Chat.Message, Slack => Try({}, Str),
		bot_token! : (() => Str) ?? bot_token_from_env!,
		app_token! : (() => Str) ?? app_token_from_env!,
		signing_secret! : (() => Str) ?? signing_secret_from_env!,
		api_url : Str ?? "",
		required : Bool ?? Bool.True,
	}

	## The Slack plugin: its settings kept when the server starts (the bot's own id asked of Slack,
	## so its messages and mentions are told apart), the worker that hands each message to
	## `on_message!`, the Socket Mode connection when there is an app-level token (`slack.socket`),
	## and a look once started (`slack.bot`: who the bot is, or that it's off). Outside `--dev` the
	## server doesn't start without a bot token; under it, it starts, off. An app whose bot is
	## optional says `required: Bool.False`: without a token it starts with the bot off everywhere.
	plugin : Slack.Options -> Plugin.Value(context)
	plugin = |options| {
		bot_token! = options.bot_token!
		app_token! = options.app_token!
		signing_secret! = options.signing_secret!
		api_url = options.api_url
		required = options.required
		handler! = options.on_message!
		{
			name: "slack",
			starts: [|_context| keep!({ bot_token: bot_token!(), app_token: app_token!(), signing_secret: signing_secret!(), api_url: api_url, required: required })],
			loops: [{ name: "slack.worker", run!: |_context| worker!(handler!) }, { name: "slack.socket", run!: |_context| socket!() }],
			checks: [{ name: "slack.bot", run!: |_context| check!() }],
		}
	}

	## The bot's client, for a message the app sends on its own (a reminder, a report): `Off`
	## without the plugin or a bot token.
	client! : () => Try(Slack, [Off])
	client! = || {
		settings = settings!()
		if (settings.bot_token.is_empty()) Err(Off) else Ok(client_of(settings))
	}

	## Where Slack's Events API sends events (a route file of the app's, D-116:
	## `respond! = |{ request, .. }| Slack.events_route!(request)`): a POST checked against the
	## signing secret (401 when it isn't Slack's), the URL's check answered when the app is set up,
	## and an event acknowledged at once and queued for the worker.
	events_route! : Server.Request => Server.Response
	events_route! = |request|
		if request.method != Post {
			Endpoint.not_allowed(request, [Post])
		} else {
			settings = settings!()
			signed = Events.signed({
				secret: settings.signing_secret,
				timestamp: header(request, "x-slack-request-timestamp"),
				signature: header(request, "x-slack-signature"),
				body: request.body,
				now_s: Time.now_millis!() // 1000,
			})
			if settings.signing_secret.is_empty() or !signed {
				Server.response({ status: 401, body: Text("not a request of Slack's") })
			} else {
				match Events.outer(Str.from_utf8_lossy(request.body)) {
					Challenge(challenge) => Server.response({ type: "text/plain", body: Text(challenge) })
					Event({ id, event }) => {
						queued!(id, event)
						Server.response({})
					}
					Ignored => Server.response({})
				}
			}
		}

	## Any of Slack's Web API methods (`chat.postMessage`, `conversations.info`, …), with its
	## arguments as JSON's fields: its answer, or Slack's error (`channel_not_found`). A rate limit
	## (429) is waited out, as `retry-after` says, twice at most.
	call! : Slack, Str, List({ name : Str, value : JsonValue }) => Try(JsonValue, Str)
	call! = |client, method, fields| {
		init : Http.Init
		init = {
			method: Post,
			headers: [{ name: "authorization", value: "Bearer ${client.token}" }, { name: "content-type", value: "application/json; charset=utf-8" }],
			body: Http.bytes(JsonValue.to_str(Object(fields)).to_utf8()),
			timeout_ms: 30_000,
			max_bytes: 8_388_608,
		}
		var $tries = 0
		while $tries < 3 {
			match Http.fetch!("${client.api}/${method}", init) {
				Ok(res) =>
					if res.status == 429 and $tries < 2 {
						waited = (U64.from_str(res.header("retry-after") ?? "1") ?? 1).min(30)
						Log.warn!("slack: rate limited, waiting", { method: method, wait_s: waited })
						Time.sleep!(waited * 1000)
						$tries = $tries + 1
					} else {
						answer = JsonValue.parse(res.text()) ?? Null
						return
							if answer.get("ok") == Ok(Boolean(Bool.True)) {
								Ok(answer)
							} else {
								match answer.get("error") {
									Ok(String(why)) => Err(why)
									_ => Err("Slack answered ${res.status.to_str()}")
								}
							}
					}
				Err(HttpErr(why)) => return Err("Slack couldn't be reached: ${why}")
				Err(TimedOut) => return Err("Slack took too long")
				Err(TooLarge) => return Err("Slack's answer was too large")
			}
		}
		Err("Slack kept answering 429")
	}

	## The platform's name, for packages/chat.
	name : Slack -> Str
	name = |_client| "slack"

	## The longest text one message carries, in bytes: Slack takes more, but cuts a message's text
	## off past about 4,000 characters in places.
	max_length : Slack -> U64
	max_length = |_client| 3_500

	## A message in reply, in the message's thread (at a direct message's top level when it has
	## none), its Markdown written as Slack writes it (`Mrkdwn`). Links aren't unfurled.
	reply! : Slack, Chat.Message, Str => Try(Chat.Sent, Str)
	reply! = |client, message, text| {
		threaded = if (message.thread.is_empty()) [] else [{ name: "thread_ts", value: String(message.thread) }]
		answer = client.call!("chat.postMessage", [{ name: "channel", value: String(message.space) }, { name: "text", value: String(Mrkdwn.of_markdown(text)) }, { name: "unfurl_links", value: Boolean(Bool.False) }].concat(threaded))?
		Ok({ space: message.space, thread: message.thread, id: text_at(answer, "ts") })
	}

	## A message the bot sent, rewritten.
	edit! : Slack, Chat.Sent, Str => Try({}, Str)
	edit! = |client, sent, text| {
		_ = client.call!("chat.update", [{ name: "channel", value: String(sent.space) }, { name: "ts", value: String(sent.id) }, { name: "text", value: String(Mrkdwn.of_markdown(text)) }])?
		Ok({})
	}

	## An emoji on a message: a character (`"👀"`, `"✅"`, `"👍"`, …, the common ones Slack names) or
	## Slack's own name (`"eyes"`, `":tada:"`). One already there is fine.
	react! : Slack, Chat.Message, Str => Try({}, Str)
	react! = |client, message, emoji|
		match client.call!("reactions.add", [{ name: "channel", value: String(message.space) }, { name: "timestamp", value: String(message.id) }, { name: "name", value: String(emoji_name(emoji)) }]) {
			Ok(_) => Ok({})
			Err("already_reacted") => Ok({})
			Err(why) => Err(why)
		}

	## Whether the bot is working on its answer: 👀 on the message while it is, taken off after.
	working! : Slack, Chat.Message, Bool => Try({}, Str)
	working! = |client, message, on|
		if on {
			client.react!(message, "👀")
		} else {
			match client.call!("reactions.remove", [{ name: "channel", value: String(message.space) }, { name: "timestamp", value: String(message.id) }, { name: "name", value: String("eyes") }]) {
				Ok(_) => Ok({})
				Err("no_reaction") => Ok({})
				Err(why) => Err(why)
			}
		}

	## The conversation a message is in, oldest first, `limit` at most: its thread's messages
	## (`conversations.replies`), or a direct conversation's latest (`conversations.history`), the
	## bot's own too (`bot`). Names aren't looked up (`""`).
	history! : Slack, Chat.Message, U64 => Try(List(Chat.Message), Str)
	history! = |client, message, limit| {
		threaded = !message.thread.is_empty()
		answer =
			if threaded {
				client.call!("conversations.replies", [{ name: "channel", value: String(message.space) }, { name: "ts", value: String(message.thread) }, { name: "limit", value: JsonValue.uint(limit) }])?
			} else {
				client.call!("conversations.history", [{ name: "channel", value: String(message.space) }, { name: "limit", value: JsonValue.uint(limit) }])?
			}
		items =
			match answer.get("messages") {
				Ok(Array(listed)) => listed
				_ => []
			}
		bot = { bot_user: client.bot_user, bot_id: client.bot_id, space: message.space, direct: message.direct }
		# Replies come oldest first; a conversation's history, newest first.
		ordered = if (threaded) items else reversed(items)
		Ok(ordered.map(|item| Events.of_history(item, bot)).take_last(limit))
	}

	## A file's bytes, read with the bot's token (32 MiB at most).
	download! : Slack, Chat.File => Try(List(U8), Str)
	download! = |client, file| {
		init : Http.Init
		init = { method: Get, headers: [{ name: "authorization", value: "Bearer ${client.token}" }], timeout_ms: 60_000, max_bytes: 33_554_432 }
		match Http.fetch!(file.url, init) {
			Ok(res) => if (res.status >= 200 and res.status < 300) Ok(res.bytes()) else Err("Slack answered ${res.status.to_str()} for ${file.name}")
			Err(HttpErr(why)) => Err("Slack couldn't be reached: ${why}")
			Err(TimedOut) => Err("${file.name} took too long")
			Err(TooLarge) => Err("${file.name} is over 32 MiB")
		}
	}

	## The message with its writer's name: their display name, else their real name, else their
	## handle, as `users.info` says (kept a day, so a person is looked up once).
	named! : Slack, Chat.Message => Chat.Message
	named! = |client, message| {
		cached : Try(Str, [NotFound, BadValue(Str)])
		cached = Kv.get!("slack:user:${message.user.id}")
		found =
			match cached {
				Ok(known) => known
				Err(_) =>
					match client.call!("users.info", [{ name: "user", value: String(message.user.id) }]) {
						Ok(answer) => {
							person = answer.get("user") ?? Null
							profile = person.get("profile") ?? Null
							picked = [text_at(profile, "display_name"), text_at(profile, "real_name"), text_at(person, "name")].find_first(|each| !each.is_empty()) ?? message.user.id
							Kv.set!("slack:user:${message.user.id}", picked, { ttl_ms: 86_400_000 })
							picked
						}
						Err(_) => message.user.id
					}
			}
		{ ..message, user: { id: message.user.id, name: found } }
	}
}

## What the plugin found as the server started (its secrets as its functions answered); what it
## keeps (the environment's API URL in for one left out, and the bot's own ids).
Given : { bot_token : Str, app_token : Str, signing_secret : Str, api_url : Str, required : Bool }

## The bot's credentials, from the environment; "" for one that isn't set.
bot_token_from_env! : () => Str
bot_token_from_env! = || Env.var!("SLACK_BOT_TOKEN") ?? ""

app_token_from_env! : () => Str
app_token_from_env! = || Env.var!("SLACK_APP_TOKEN") ?? ""

signing_secret_from_env! : () => Str
signing_secret_from_env! = || Env.var!("SLACK_SIGNING_SECRET") ?? ""

Settings : { bot_token : Str, app_token : Str, signing_secret : Str, api : Str, bot_user : Str, bot_id : Str, bot_name : Str }

settings_key : Str
settings_key = "slack:settings"

## Where events wait for the worker, and the topic that wakes it.
queue_key : Str
queue_key = "slack:events"

topic : Str
topic = "slack:events"

## An event waiting: its id (for retries) and its JSON.
Queued : { id : Str, event : Str }

## The plugin's start: its settings kept, the bot's ids asked of Slack (`auth.test`); without a
## bot token, the bot off, or the server stopped (`refused`).
keep! : Given => Try({}, Str)
keep! = |given| {
	api = (if (given.api_url.is_empty()) (Env.var!("SLACK_API_URL") ?? "") else given.api_url).trim()
	resolved : Settings
	resolved = {
		bot_token: given.bot_token.trim(),
		app_token: given.app_token.trim(),
		signing_secret: given.signing_secret.trim(),
		api: if (api.is_empty()) "https://slack.com/api" else api.drop_suffix("/"),
		bot_user: "",
		bot_id: "",
		bot_name: "",
	}
	if resolved.bot_token.is_empty() {
		if refused({ token: resolved.bot_token, dev: Env.dev!(), required: given.required }) {
			Err("no SLACK_BOT_TOKEN: the Slack plugin needs its bot's token (xoxb-…), in the environment or from its bot_token! (or `required: Bool.False`, for an app whose bot is optional)")
		} else {
			Plugin.keep!(settings_key, Json.to_str(resolved))
			Ok({})
		}
	} else {
		known =
			match client_of(resolved).call!("auth.test", []) {
				Ok(answer) => { ..resolved, bot_user: text_at(answer, "user_id"), bot_id: text_at(answer, "bot_id"), bot_name: text_at(answer, "user") }
				Err(why) => {
					Log.warn!("slack: couldn't ask who the bot is, so its own messages may be answered", { error: why })
					resolved
				}
			}
		Plugin.keep!(settings_key, Json.to_str(known))
		Ok({})
	}
}

## Whether the server mustn't start: no bot token, outside `--dev`, for a bot the app requires.
refused : { token : Str, dev : Bool, required : Bool } -> Bool
refused = |start| start.token.is_empty() and !start.dev and start.required

## The settings the start kept; none (off) without the plugin.
settings! : () => Settings
settings! = || {
	none : Settings
	none = { bot_token: "", app_token: "", signing_secret: "", api: "https://slack.com/api", bot_user: "", bot_id: "", bot_name: "" }
	match Plugin.kept!(settings_key) {
		Ok(text) => {
			parsed : Try(Settings, [InvalidJson(Str)])
			parsed = Json.parse(text)
			parsed ?? none
		}
		Err(NotFound) => none
	}
}

client_of : Settings -> Slack
client_of = |settings| { token: settings.bot_token, api: settings.api, bot_user: settings.bot_user, bot_id: settings.bot_id }

## Said on the log once the server has started.
check! : () => Try(Str, Str)
check! = || {
	settings = settings!()
	if settings.bot_token.is_empty() {
		Ok("Slack off: no SLACK_BOT_TOKEN")
	} else {
		how = if (!settings.app_token.is_empty()) "over Socket Mode" else if (!settings.signing_secret.is_empty()) "at the app's events route" else "nowhere yet: no SLACK_APP_TOKEN or SLACK_SIGNING_SECRET"
		Ok("Slack bot @${settings.bot_name} (${settings.bot_user}), hearing events ${how}")
	}
}

## An event, acknowledged: queued for the worker, once (Slack sends again what it thinks wasn't
## received, with the same id), and the worker woken.
queued! : Str, JsonValue => {}
queued! = |id, event| {
	fresh =
		if id.is_empty() {
			Bool.True
		} else {
			match Kv.add!("slack:seen:${id}", Bool.True, { ttl_ms: 3_600_000 }) {
				Ok({}) => Bool.True
				Err(Exists) => Bool.False
			}
		}
	if fresh {
		Kv.push!(queue_key, { id: id, event: JsonValue.to_str(event) }, { keep: 1_000 })
		Live.publish!(topic, id)
	}
}

## The Socket Mode connection, while there is an app-level token: a URL asked of Slack
## (`apps.connections.open`, with that token), the WebSocket opened, each envelope acknowledged at
## once and its event queued. A new connection when Slack asks for one (`disconnect`), at once; when
## the connection breaks, after a wait that doubles each time (a second, then two, up to a minute),
## until the server stops.
socket! : () => {}
socket! = || {
	var $wait = 1_000
	var $going = Bool.True
	while $going {
		settings = settings!()
		if settings.app_token.is_empty() or settings.bot_token.is_empty() or Plugin.stopping!() {
			$going = Bool.False
		} else {
			match connected!(settings) {
				Ok(Again) => {
					$wait = 1_000
				}
				Ok(Stopping) => {
					$going = Bool.False
				}
				Err(why) => {
					Log.warn!("slack: the Socket Mode connection broke, connecting again", { error: why, wait_ms: $wait })
					Time.sleep!($wait)
					$wait = U64.min($wait * 2, 60_000)
				}
			}
		}
	}
}

## One Socket Mode connection, until Slack asks for another (`Again`), the server stops
## (`Stopping`), or it breaks (`Err`).
connected! : Settings => Try([Again, Stopping], Str)
connected! = |settings| {
	opener = { ..client_of(settings), token: settings.app_token }
	opened = opener.call!("apps.connections.open", [])?
	var $socket =
		match WebSocket.connect!(text_at(opened, "url"), []) {
			Ok(socket) => socket
			Err(WsErr(why)) => return Err(why)
		}
	Log.info!("slack: connected over Socket Mode", {})
	var $result = Ok(Again)
	var $open = Bool.True
	while $open {
		if Plugin.stopping!() {
			WebSocket.close!($socket, 1000, "the server is stopping")
			$result = Ok(Stopping)
			$open = Bool.False
		} else {
			match WebSocket.receive!($socket, 5_000) {
				Err(WsErr(why)) => {
					$result = Err(why)
					$open = Bool.False
				}
				Ok({ socket, got }) => {
					$socket = socket
					match got {
						Text(text) =>
							match Events.envelope(text) {
								Hello => {}
								Disconnect(reason) => {
									Log.info!("slack: Slack asked for a new Socket Mode connection", { reason: reason })
									WebSocket.close!($socket, 1000, "reconnecting")
									$open = Bool.False
								}
								Envelope({ id, kind, payload }) =>
									match WebSocket.send!($socket, Events.ack(id)) {
										Ok({}) =>
											match kind {
												EventsApi => queued!(text_at(payload, "event_id"), payload.get("event") ?? Null)
												Other(_) => {}
											}
										Err(WsErr(why)) => {
											$result = Err(why)
											$open = Bool.False
										}
									}
								Other => {}
							}
						Binary(_) => {}
						Quiet => {}
						Closed({ code, reason }) => {
							$result = Err("Slack closed the connection (${code.to_str()}: ${reason})")
							$open = Bool.False
						}
					}
				}
			}
		}
	}
	$result
}

## The worker: each event queued, oldest first, as a message for the handler (with the writer's
## name), until the server stops. A handler's `Err` is logged; the next event goes on.
worker! : (Chat.Message, Slack => Try({}, Str)) => {}
worker! = |handler!| {
	Live.listen!(topic)
	var $going = Bool.True
	while $going {
		taken : Try(List(Queued), [NotFound, BadValue(Str)])
		taken = Kv.take!(queue_key)
		newest_first = taken ?? []
		for queued in reversed(newest_first) {
			handled!(queued, handler!)
		}
		$going = !Plugin.stopping!() and Live.next!(2_000) != Gone
	}
}

## One event, handed to the handler when it is a message for the bot.
handled! : Queued, (Chat.Message, Slack => Try({}, Str)) => {}
handled! = |queued, handler!| {
	settings = settings!()
	event = JsonValue.parse(queued.event) ?? Null
	match Events.message(event, { bot_user: settings.bot_user }) {
		Err(Skipped) => {}
		Ok(message) => {
			client = client_of(settings)
			match handler!(client.named!(message), client) {
				Ok({}) => {}
				Err(why) => Log.error!("slack: the handler failed", { event: queued.id, space: message.space, error: why })
			}
		}
	}
}

## A request's header, `""` when it has none.
header : Server.Request, Str -> Str
header = |request, wanted|
	match request.headers.find_first(|each| each.name == wanted) {
		Ok(found) => found.value
		Err(_) => ""
	}

## A field that is text; "" if it isn't there, or isn't text.
text_at : JsonValue, Str -> Str
text_at = |value, field|
	match value.get(field) {
		Ok(String(said)) => said
		_ => ""
	}

## Slack's name for an emoji: a common one's, or the name given, its colons taken off.
emoji_name : Str -> Str
emoji_name = |emoji|
	match emoji {
		"👀" => "eyes"
		"✅" => "white_check_mark"
		"👍" => "+1"
		"👎" => "-1"
		"❌" => "x"
		"⏳" => "hourglass_flowing_sand"
		"🎉" => "tada"
		"❤️" => "heart"
		"🙏" => "pray"
		"🤔" => "thinking_face"
		"⚠️" => "warning"
		"🔥" => "fire"
		"💯" => "100"
		"👋" => "wave"
		other => other.drop_prefix(":").drop_suffix(":")
	}

reversed : List(a) -> List(a)
reversed = |items| {
	var $out = []
	for item in items {
		$out = [item].concat($out)
	}
	$out
}

expect emoji_name("👀") == "eyes" and emoji_name(":tada:") == "tada" and emoji_name("rocket") == "rocket"

# Without a token: off under --dev, or when the app's bot is optional; refused otherwise.
expect refused({ token: "", dev: Bool.False, required: Bool.True })
expect !refused({ token: "", dev: Bool.True, required: Bool.True }) and !refused({ token: "", dev: Bool.False, required: Bool.False })
expect !refused({ token: "xoxb-1", dev: Bool.False, required: Bool.True })
