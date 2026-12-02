import Options
import WebPush

## A notification, and how a push service treats it: one record, which `Push.notify!` and
## `Push.broadcast!` take. What it shows, as this package's service worker (`static/push-sw.js`)
## reads it from a push message's data: a title, a body, the page a click opens (`url`, on this
## site), a `tag` (a newer notification with the same tag replaces an older one, rather than piling
## up) and an `icon`'s URL; empty ones are left out of the JSON, and the service worker does
## without them. And how a push service treats the message (RFC 8030, section 5): how long it keeps
## it for a browser that is offline (`ttl`, seconds: a day; 0, deliver now or never), how soon it
## must arrive (`urgency`: a phone on battery may hold `VeryLow` and `Low` back), and its `topic`,
## by which a newer message replaces one still waiting (`"order-17"`: only the latest status
## arrives).
##
## ```roc
## Push.broadcast!({ title: "Your export is ready", body: "orders-2026-11.csv, 3 MB" })
## Push.notify!(member.id, { title: "New reply", body: "Ada answered", url: "/questions/42", tag: "question-42", urgency: High })
## ```
Notification := {
	title : Str,
	body : Str,
	url : Str ?? "",
	tag : Str ?? "",
	icon : Str ?? "",
	ttl : U64 ?? 86_400,
	urgency : [VeryLow, Low, Normal, High] ?? Normal,
	topic : Str ?? "",
}.{

	## The JSON the service worker reads: what it shows.
	to_json : Notification -> Str
	to_json = |notification| {
		fields = [("title", notification.title), ("body", notification.body), ("url", notification.url), ("tag", notification.tag), ("icon", notification.icon)]
		"{${Str.join_with(fields.keep_if(|(_, value)| !value.is_empty()).map(|(name, value)| "\"${name}\":${Json.to_str(value)}"), ",")}}"
	}

	## How the push service is told to treat it: its `ttl`, `urgency` and `topic`.
	options : Notification -> Options
	options = |notification| { ttl: notification.ttl, urgency: notification.urgency, topic: notification.topic }

	## The notification, or why no push service would take it: `BadTopic`, a topic that isn't 32
	## characters at most of letters, digits, `-` and `_` (RFC 8030); `TooLarge`, JSON longer than a
	## push message holds (`WebPush.max_data`).
	check : Notification -> Try(Notification, [BadTopic, TooLarge])
	check = |notification|
		if Options.check(Notification.options(notification)).is_err() {
			Err(BadTopic)
		} else if Notification.to_json(notification).to_utf8().len() > WebPush.max_data {
			Err(TooLarge)
		} else {
			Ok(notification)
		}
}

expect Notification.to_json({ title: "Hi", body: "there" }) == "{\"title\":\"Hi\",\"body\":\"there\"}"
expect Notification.to_json({ title: "New reply", body: "Ada \"answered\"", url: "/questions/42", tag: "q42", icon: "/icon.png" }) == "{\"title\":\"New reply\",\"body\":\"Ada \\\"answered\\\"\",\"url\":\"/questions/42\",\"tag\":\"q42\",\"icon\":\"/icon.png\"}"
expect Notification.to_json({ title: "", body: "" }) == "{}"
expect Notification.options({ title: "", body: "" }) == { ttl: 86_400, urgency: Normal, topic: "" }
expect Notification.options({ title: "", body: "", ttl: 60, urgency: High, topic: "order-17" }) == { ttl: 60, urgency: High, topic: "order-17" }
expect Notification.check({ title: "Hi", body: "", topic: "order 17" }).is_err()
expect Notification.check({ title: Str.repeat("a", 4_000), body: "" }).is_err()
expect Notification.check({ title: "Hi", body: "", topic: "order-17" }).is_ok()
