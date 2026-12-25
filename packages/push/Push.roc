import crypto.Base64
import pf.AesGcm
import pf.Endpoint
import pf.Env
import pf.Http
import pf.Kv
import pf.Log
import pf.P256
import pf.Plugin
import pf.Random
import pf.Server
import pf.Time
import jobs.Job
import Delivery
import Notification
import Options
import PushStore
import Subscription
import Vapid
import WebPush
import "migrations/0001_push_subscriptions.sql" as table : Str
import "migrations/0001_push_subscriptions_sqlite.sql" as lite_table : Str
import "static/push-sw.js" as worker : List(U8)
import "static/push.js" as script : List(U8)

## Web Push from the server, as a plugin (`Push.plugin`): subscriptions saved as pages post them
## (the app's routes for them, `subscribe_route!`), notifications queued as jobs (`notify!`, `broadcast!`),
## one per subscription, and sent by the jobs plugin's workers (`deliver`): encrypted for the
## browser (RFC 8291), signed for its push service (VAPID, RFC 8292), posted (RFC 8030), and sent
## again later if the push service is busy or down, until the message's TTL runs out. A subscription
## the push service says is gone is deleted. Server-only: it imports the server platform's `Http`,
## `Plugin` and `Env`, and packages/jobs's `Job`.
##
## ```roc
## plugins: [Job.plugin({ jobs: App.jobs }), Push.plugin({})]
## ```
##
## Its endpoints are the app's routes (D-116), where `<PushButton api="/push">` looks, each calling
## its handler, behind the middleware of the folder it is in:
##
## ```roc
## # routes/push/key/+server.roc: GET, the public key
## respond! = |{ request, .. }| Push.key_route!(request)
## # routes/push/subscribe/+server.roc: POST; whose: Nobody for a visitor, or User(id), the app's id
## # for the user its folder's middleware handed on (`context.member`)
## respond! = |{ request, .. }| Push.subscribe_route!(request, Nobody)
## # routes/push/unsubscribe/+server.roc: POST
## respond! = |{ request, .. }| Push.unsubscribe_route!(request, Nobody)
## ```
##
## The keys come from the environment: `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` (a P-256 pair in
## base64url) and `VAPID_SUBJECT` (`mailto:` or `https:`), unless the app gives a function of its
## own (`Push.plugin({ keys! })`), read once as the server starts. Under `--dev` the plugin makes a pair
## when neither key is set, for that run alone (`keys!`), and logs the lines that keep it in `.env`;
## there `GET /__rocx/push/keys` answers a new pair each time, for a deployed server's environment.
## Elsewhere a key missing, keys that aren't a pair, or no contact stop the server at start, saying
## why.
##
## The elliptic curves are the server platform's (`P256`: the ECDH that encrypts, the ES256
## signature VAPID wants), and so is the AES (`AesGcm.seal_with_nonce!`, AES-128-GCM): D-080.
Push := [].{

	## Who a subscription is kept for, as the app knows them: `User(id)`, the app's id for someone
	## signed in, or `Nobody`, a visitor. The same union packages/guard, packages/posthog and
	## packages/flags take.
	Who : [Nobody, User(Str)]

	## The public key, `GET <api>/key` (`routes/push/key/+server.roc`, D-116), which a page subscribes
	## with. 405 for a method but GET.
	key_route! : Server.Request => Server.Response
	key_route! = |request| taking!(request, [Get], || key!())

	## A subscription a page posts, `POST <api>/subscribe` (`routes/push/subscribe/+server.roc`),
	## kept as `owner`'s: `User(id)` for a user (what the folder's middleware handed on, say), or
	## `Nobody` for a visitor. 405 for a method but POST.
	subscribe_route! : Server.Request, Who => Server.Response
	subscribe_route! = |request, owner| taking!(request, [Post], || subscribed!(request, owner))

	## A subscription a page drops, `POST <api>/unsubscribe` (`routes/push/unsubscribe/+server.roc`),
	## if it is `owner`'s. 405 for a method but POST.
	unsubscribe_route! : Server.Request, Who => Server.Response
	unsubscribe_route! = |request, owner| taking!(request, [Post], || unsubscribed!(request, owner))

	## The push plugin: the service worker at the
	## site's root (`/push-sw.js`, so its scope is the whole site) and the page's script
	## (`/rocx/plugins/push/push.js`, which every page loads: the `push.subscribe` and
	## `push.unsubscribe` effects `<PushButton>` calls), both served before the app and its
	## middleware; its table (`push/0001_push_subscriptions`, on Postgres or SQLite); and its job,
	## `push.deliver`, which the jobs plugin's workers run. It needs the jobs plugin, a database and
	## the VAPID keys; its start checks the keys (or, under `--dev` without them, makes a pair), and
	## under `--dev`, `GET /__rocx/push/keys` answers a new pair (`new_keys!`).
	plugin : Push.Setup -> Plugin.Value(context)
	plugin = |setup| {
		found_keys! = setup.keys!
		{
			name: "push",
			early: [{ method: Get, path: "/__rocx/push/keys", under: [Dev], answer!: |_| new_keys!() }],
			files: [
				{ path: "push-sw.js", at: Root, content_type: "text/javascript", body: worker },
				{ path: "push.js", at: Plugin, content_type: "text/javascript", body: script },
			],
			scripts: ["push.js"],
			migrations: [{ name: "0001_push_subscriptions", sql: table, on: Postgres }, { name: "0001_push_subscriptions", sql: lite_table, on: Sqlite }],
			calls: [Job.call(Push.deliver)],
			starts: [|_context| started!(found_keys!())],
			needs: [Plugin("jobs"), Database],
		}
	}

	## The plugin's options: the VAPID keys, a secret, which `keys!` finds when the server starts (a
	## P-256 pair in base64url and the contact push services are given), from the environment
	## (`VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT`) unless the app gives a function of
	## its own: `Push.plugin({ keys!: || Vault.vapid_keys!() })`.
	Setup := { keys! : (() => { public_key : Str, private_key : Str, subject : Str }) ?? keys_from_env! }

	## The server's VAPID keys, as the plugin's start found them (`keys!`: the environment's, by
	## default; without the plugin, the environment's), or what is wrong with them, and how to make
	## a pair. Under `--dev`, with neither key set, the pair this run made, kept in the server's memory (`Kv`) until it stops,
	## so a restart makes another, and every browser subscribed with this one must subscribe again
	## (the log says so, with the lines that keep it in `.env`); and with no `VAPID_SUBJECT`,
	## `mailto:dev@example.com`.
	keys! : () => Try(Vapid.Keys, Str)
	keys! = || {
		dev = Env.dev!()
		given = given_keys!()
		subject = if (given.subject.is_empty() and dev) dev_subject else given.subject
		text =
			if given.public_key.is_empty() and given.private_key.is_empty() {
				if dev {
					pair = dev_pair!()
					{ public_key: pair.public_key, private_key: pair.private_key, subject: subject }
				} else {
					return Err("VAPID_PUBLIC_KEY and VAPID_PRIVATE_KEY aren't set, and push needs a pair (and VAPID_SUBJECT, a mailto: or https: contact): ${making}")
				}
			} else {
				{ ..given, subject: subject }
			}
		match Vapid.from_text(text) {
			Ok(keys) => Ok(keys)
			Err(BadPublicKey) => Err("VAPID_PUBLIC_KEY isn't a P-256 public key in base64url (65 bytes, uncompressed): ${making}")
			Err(BadPrivateKey) => Err("VAPID_PRIVATE_KEY isn't a P-256 private key in base64url (32 bytes): ${making}")
			Err(BadSubject) => Err("VAPID_SUBJECT isn't a contact: write mailto: and an address, or an https: URL")
		}
	}

	## The public key in base64url, for the page to subscribe with (`applicationServerKey`); ""
	## when the server has no keys.
	public_key! : () => Str
	public_key! = ||
		match Push.keys!() {
			Ok(keys) => Base64.url_encode(keys.public_key)
			Err(_) => ""
		}

	## Saves the subscription a page posted (an endpoint's body), for `owner` (`User(id)`, or
	## `Nobody` for a visitor). Refused when it isn't one: `BadEndpoint`, not an https: URL;
	## `NotAPushService`, not at a browser's push service (`Subscription.known_service`; under
	## `--dev`, one on this machine is); `BadP256dh`, a key that isn't a point on P-256 (an ECDH
	## with it is tried); `BadAuth`, a secret that isn't 16 bytes. `PushErr` for the database's.
	subscribe! : Subscription.Body, Who => Try({}, [BadEndpoint, NotAPushService, BadP256dh, BadAuth, PushErr(Str)])
	subscribe! = |body, owner|
		match Subscription.from_body(body) {
			Ok(subscription) =>
				if !(subscription.known_service() or (Env.dev!() and !subscription.endpoint.starts_with("https://"))) {
					Err(NotAPushService)
				} else if P256.ecdh!(subscription.p256dh).is_err() {
					Err(BadP256dh)
				} else {
					PushStore.save!(subscription, owner_of(owner)).map_err(|DbErr(why)| PushErr(why))
				}
			Err(BadEndpoint) => Err(BadEndpoint)
			Err(BadP256dh) => Err(BadP256dh)
			Err(BadAuth) => Err(BadAuth)
		}

	## Forgets `owner`'s subscription at `endpoint` (the page unsubscribed).
	unsubscribe! : Str, Who => Try({}, [PushErr(Str)])
	unsubscribe! = |endpoint, owner| PushStore.remove!(endpoint, owner_of(owner)).map_ok(|_| {}).map_err(|DbErr(why)| PushErr(why))

	## Queues `notification` for each of the subscriptions of the user the app knows as `user` (a
	## browser each): how many. In a transaction (`Db.transaction!`), they are queued only if it
	## commits. Refused, with nothing queued, for a `BadTopic` or a notification `TooLarge` for a
	## push message (`Notification.check`); `PushErr` for the database's or the queue's. A visitor's
	## subscriptions, kept for `Nobody`, are reached by `broadcast!`.
	##
	##     Push.notify!(member.id, { title: "New reply", body: "Ada answered", url: "/questions/42" })
	notify! : Str, Notification => Try(U64, [BadTopic, TooLarge, PushErr(Str)])
	notify! = |user, notification| {
		checked = Notification.check(notification)?
		match PushStore.of_owner!(user) {
			Ok(ids) => queue_each!(ids, checked)
			Err(DbErr(why)) => Err(PushErr(why))
			Err(BadRow(why)) => Err(PushErr(why))
		}
	}

	## Queues `notification` for every subscription, users' and visitors': how many. Refused as
	## `notify!` is.
	##
	##     Push.broadcast!({ title: "Hello", body: "A notification for everyone", url: "/" })
	broadcast! : Notification => Try(U64, [BadTopic, TooLarge, PushErr(Str)])
	broadcast! = |notification| {
		checked = Notification.check(notification)?
		match PushStore.everyone!() {
			Ok(ids) => queue_each!(ids, checked)
			Err(DbErr(why)) => Err(PushErr(why))
			Err(BadRow(why)) => Err(PushErr(why))
		}
	}

	## A message for one subscription, as the job keeps it: the data (the notification's JSON), the
	## options (`urgency` as RFC 8030 writes it), when it was first queued, and how many times a
	## push service has said to come back later.
	Input : { subscription : I64, data : Str, ttl : U64, urgency : Str, topic : Str, queued_ms : I64, later : U64 }

	## The job that delivers a message to a subscription. A push service that is down, or answers
	## 5xx, or a request that fails, fails the attempt, and the worker tries again, waiting longer
	## each time (five attempts). One that says when to come back (`Retry-After`) gets a new job
	## then, five times at most. A message whose TTL has run out is dropped; a subscription that is
	## gone is deleted; a refusal (a bad VAPID key, a message too large) is logged and noted on the
	## subscription, not tried again.
	deliver : Job.Kind(_, Input)
	deliver = Job.define(delivery, |_context, input| deliver!(input))

	## One attempt at sending `data` (empty: a push with no data, which the service worker shows as
	## a notification with no text) to `subscription`, with `options`: what the push service's
	## answer means, or why no request was sent. The data is encrypted for the subscription's
	## browser (RFC 8291: a new ECDH key pair and a new salt each time, one record of `aes128gcm`),
	## and the request carries a VAPID token for the endpoint's origin, signed with `keys` (RFC 8292).
	send! : Vapid.Keys, Subscription, List(U8), Options => Try(Delivery.Outcome, Str)
	send! = |keys, subscription, data, options| {
		now = Time.now_millis!()
		claims =
			match Vapid.claims(keys, subscription.endpoint, now) {
				Ok(said) => said
				Err(BadEndpoint) => return Err("the subscription's endpoint isn't a URL: ${subscription.endpoint}")
			}
		input = Vapid.signing_input(claims)
		signature =
			match P256.sign!(keys.private_key, keys.public_key, input.to_utf8()) {
				Ok(signed) => signed
				Err(BadKey) => return Err(not_a_pair)
			}
		jwt =
			match Vapid.token(input, signature) {
				Ok(made) => made
				Err(BadSignature) => return Err("the host's ES256 signature isn't 64 bytes")
			}
		body = if (data.is_empty()) [] else encrypted!(subscription, data)?
		request = Delivery.request({ endpoint: subscription.endpoint, authorization: Vapid.authorization(jwt, keys.public_key), body, options })
		match Http.fetch!(request.url, { method: Post, headers: request.headers, body: Http.bytes(request.body), timeout_ms: 30_000, max_bytes: 65_536, redirect: Manual }) {
			Ok(res) => Ok(Delivery.outcome({ status: res.status, headers: res.headers, body: res.body }, Time.now_millis!()))
			Err(TimedOut) => Ok(Retry("the push service didn't answer within 30 seconds"))
			Err(TooLarge) => Ok(Retry("the push service's answer was too large to read"))
			Err(HttpErr(why)) => Ok(Retry("couldn't reach the push service: ${why}"))
		}
	}
}

## `answer!` for a request whose method is one of `methods` (GET takes HEAD too), else 405.
taking! : Server.Request, List(Server.Method), (() => Server.Response) => Server.Response
taking! = |request, methods, answer!| {
	asked = if (request.method == Head) Get else request.method
	if (methods.contains(asked)) answer!() else Endpoint.not_allowed(request, methods)
}

## The plugin's start: the keys checked (keys that aren't a pair stop the server, saying why: a
## signature by them is tried), or, under `--dev` without them, a pair made for the run; and the
## jobs plugin told of `push.deliver`.
started! : { public_key : Str, private_key : Str, subject : Str } => Try({}, Str)
started! = |found| {
	given = { public_key: found.public_key.trim(), private_key: found.private_key.trim(), subject: found.subject.trim() }
	Plugin.keep!(given_kept, Json.to_str(given))
	keys = Push.keys!()?
	if Env.dev!() and given.subject.is_empty() {
		Log.warn!("push: VAPID_SUBJECT isn't set, so this run tells push services ${dev_subject}: set it in .env to a mailto: or https: contact of yours", {})
	}
	match P256.sign!(keys.private_key, keys.public_key, []) {
		Ok(_) => Job.adopt!(Push.deliver)
		Err(BadKey) => Err(not_a_pair)
	}
}

## The environment variable `name` (`Env.var!` trims it); "" when it isn't set.
setting! : Str => Str
setting! = |name| Env.var!(name) ?? ""

## The VAPID keys from the environment, as text ("" for one that isn't set): what `keys!` gives
## when the app gives no function of its own.
keys_from_env! : () => { public_key : Str, private_key : Str, subject : Str }
keys_from_env! = || { public_key: setting!("VAPID_PUBLIC_KEY"), private_key: setting!("VAPID_PRIVATE_KEY"), subject: setting!("VAPID_SUBJECT") }

## Where the plugin's start keeps the keys `keys!` found (`Plugin.keep!`).
given_kept : Str
given_kept = "push:keys"

## The keys as text, as the plugin's start kept them; the environment's, without the plugin.
given_keys! : () => { public_key : Str, private_key : Str, subject : Str }
given_keys! = ||
	match Plugin.kept!(given_kept) {
		Ok(text) =>
			match Json.parse(text) {
				Ok(found) => found
				Err(InvalidJson(_)) => keys_from_env!()
			}
		Err(NotFound) => keys_from_env!()
	}

## How to make a VAPID pair, for a message that wants one.
making : Str
making = "`rocx dev` makes one: without keys it makes a pair and logs the lines for .env, and GET /__rocx/push/keys on it answers a new pair each time"

## The contact a push service is given under `--dev` when `VAPID_SUBJECT` isn't set.
dev_subject : Str
dev_subject = "mailto:dev@example.com"

## Where the pair a `--dev` run made is kept (`Kv`).
dev_kept : Str
dev_kept = "push:dev-keys"

## The pair this `--dev` run made, in base64url, for a server with no VAPID keys: made by the first
## to ask, kept in the server's memory until it stops, and logged, with the lines that keep it.
dev_pair! : () => { public_key : Str, private_key : Str }
dev_pair! = ||
	match Kv.get!(dev_kept) {
		Ok(kept) => kept
		Err(_) => {
			made = P256.generate!()
			pair = { public_key: Base64.url_encode(made.public_key), private_key: Base64.url_encode(made.private_key) }
			match Kv.add!(dev_kept, pair, {}) {
				Ok({}) => {
					Log.warn!("push: no VAPID keys, so this run made a pair, which the next start replaces (a browser subscribed with it then subscribes again); to keep it, put these in .env, a line each: VAPID_PUBLIC_KEY=${pair.public_key} VAPID_PRIVATE_KEY=${pair.private_key}", {})
					pair
				}
				Err(Exists) => Kv.get!(dev_kept) ?? pair
			}
		}
	}

## `GET /__rocx/push/keys`, under `--dev`: a new VAPID pair each time, as the lines that set it, for
## `.env` or a deployed server's environment (`curl -s localhost:8080/__rocx/push/keys >> .env`).
## Never the running server's pair, and never kept.
new_keys! : () => Server.Response
new_keys! = || {
	made = P256.generate!()
	Server.response({
		type: "text/plain; charset=utf-8",
		headers: [{ name: "cache-control", value: "no-store" }],
		body: Text("VAPID_PUBLIC_KEY=${Base64.url_encode(made.public_key)}\nVAPID_PRIVATE_KEY=${Base64.url_encode(made.private_key)}\n"),
	})
}

## `GET <at>/key`: the public key, as JSON, for the page to subscribe with.
key! : () => Server.Response
key! = || {
	key = Push.public_key!()
	if (key.is_empty()) refused(503, "the server has no VAPID_PUBLIC_KEY") else json(Json.to_str(key))
}

## What a subscription is kept for in the table: the user's id, or "" for a visitor.
owner_of : Push.Who -> Str
owner_of = |who|
	match who {
		Nobody => ""
		User(id) => id
	}

## `POST <at>/subscribe`: the subscription the page posted (`toJSON()`'s), kept for `owner`.
subscribed! : Server.Request, Push.Who => Server.Response
subscribed! = |request, owner| {
	body : Try(Subscription.Body, [InvalidJson(Str)])
	body = Json.parse(Server.text_of(request))
	match body {
		Err(InvalidJson(why)) => refused(400, "POST ${request.path} can't read its body: ${why}")
		Ok(given) =>
			match Push.subscribe!(given, owner) {
				Ok({}) => json("{}")
				Err(BadEndpoint) => refused(400, "the endpoint isn't an https: URL")
				Err(NotAPushService) => refused(400, "the endpoint isn't at a browser's push service")
				Err(BadP256dh) => refused(400, "keys.p256dh isn't a point on P-256, in base64url")
				Err(BadAuth) => refused(400, "keys.auth isn't 16 bytes in base64url")
				Err(PushErr(why)) => Server.failed!(request, why)
			}
	}
}

## `POST <at>/unsubscribe`: `owner`'s subscription at the endpoint the page posted, forgotten.
unsubscribed! : Server.Request, Push.Who => Server.Response
unsubscribed! = |request, owner| {
	body : Try({ endpoint : Str }, [InvalidJson(Str)])
	body = Json.parse(Server.text_of(request))
	match body {
		Err(InvalidJson(why)) => refused(400, "POST ${request.path} can't read its body: ${why}")
		Ok(given) =>
			match Push.unsubscribe!(given.endpoint, owner) {
				Ok({}) => json("{}")
				Err(PushErr(why)) => Server.failed!(request, why)
			}
	}
}

json : Str -> Server.Response
json = |text| Server.response({ type: "application/json", body: Text(text) })

refused : U16, Str -> Server.Response
refused = |status, why| Server.response({ status: status, type: "text/plain; charset=utf-8", body: Text(why) })

## What a VAPID pair that isn't one is said to be.
not_a_pair : Str
not_a_pair = "VAPID_PRIVATE_KEY and VAPID_PUBLIC_KEY aren't a pair: ${making}"

## `data` encrypted for `subscription` (RFC 8291): a new key pair, a new salt, one record.
encrypted! : Subscription, List(U8) => Try(List(U8), Str)
encrypted! = |subscription, data| {
	{ as_public, ecdh_secret } =
		match P256.ecdh!(subscription.p256dh) {
			Ok({ public_key, secret }) => { as_public: public_key, ecdh_secret: secret }
			Err(BadKey) => return Err("the subscription's p256dh isn't a point on P-256")
		}
	sealing =
		match WebPush.prepare({ ua_public: subscription.p256dh, auth_secret: subscription.auth, as_public, ecdh_secret, salt: Random.bytes!(16), data, padding: 0 }) {
			Ok(ready) => ready
			Err(BadKeys) => return Err("the subscription's keys, or the host's ECDH, aren't P-256's")
			Err(TooLarge) => return Err("the message is ${data.len().to_str()} bytes: a push message holds ${WebPush.max_data.to_str()} at most")
		}
	match AesGcm.seal_with_nonce!(sealing.key, sealing.nonce, sealing.record) {
		Ok(sealed) => Ok(WebPush.body(sealing, sealed))
		Err(_) => Err("AES-128-GCM refused the content key or the nonce: they aren't 16 and 12 bytes")
	}
}

## Queues a `notification` already checked (`Notification.check`) for each of `ids`.
queue_each! : List(I64), Notification => Try(U64, [PushErr(Str)])
queue_each! = |ids, notification| {
	data = Notification.to_json(notification)
	now = Time.now_millis!()
	var $count = 0
	for id in ids {
		input = { subscription: id, data, ttl: notification.ttl, urgency: urgency_text(notification.urgency), topic: notification.topic, queued_ms: now, later: 0 }
		match Job.enqueue!(Push.deliver, input, {}) {
			Ok({}) => {}
			Err(JobErr(why)) => return Err(PushErr(why))
		}
		$count = $count + 1
	}
	Ok($count)
}

urgency_text : [VeryLow, Low, Normal, High] -> Str
urgency_text = |urgency|
	match urgency {
		VeryLow => "very-low"
		Low => "low"
		Normal => "normal"
		High => "high"
	}

urgency_of : Str -> [VeryLow, Low, Normal, High]
urgency_of = |text|
	match text {
		"very-low" => VeryLow
		"low" => Low
		"high" => High
		_ => Normal
	}

## The `deliver` job's name, attempts and time limit.
delivery : Job.KindOpts
delivery = { name: "push.deliver", attempts: 5, timeout_ms: 60_000 }

## The `deliver` job as `deliver!` queues it again: queueing reads a kind's name and attempts, never
## what running it does. Not `Push.deliver`, which `deliver!` is the run of: Roc gives a constant its
## own code reads one type, so its context would be one context, and not whichever the app has.
again : Job.Kind({}, Push.Input)
again = Job.define(delivery, |_, _| Err("push.deliver is run by Push.deliver"))

## An attempt of the `deliver` job.
deliver! : Push.Input => Try({}, Str)
deliver! = |input| {
	row =
		match PushStore.find!(input.subscription) {
			Ok(Found(found)) => found
			Ok(Missing) => return Ok({})
			Err(DbErr(why)) => return Err(why)
			Err(BadRow(why)) => return Err(why)
		}
	subscription =
		match Subscription.from_text({ endpoint: row.endpoint, p256dh: row.p256dh, auth: row.auth }) {
			Ok(read) => read
			Err(_) => {
				_ = PushStore.remove_id!(row.id)
				return Ok({})
			}
		}
	now = Time.now_millis!()
	options =
		match Options.remaining({ ttl: input.ttl, urgency: urgency_of(input.urgency), topic: input.topic }, input.queued_ms, now) {
			Ok(left) => left
			Err(Expired) => {
				Log.info!("push: a message's TTL ran out before it was delivered", { subscription: row.id, ttl: input.ttl })
				return Ok({})
			}
		}
	keys = Push.keys!()?
	match Push.send!(keys, subscription, input.data.to_utf8(), options)? {
		Delivered => PushStore.delivered!(row.id).map_ok(|_| {}).map_err(|DbErr(why)| why)
		Gone => {
			Log.info!("push: a subscription is gone, so it is deleted", { subscription: row.id, owner: row.owner })
			PushStore.remove_id!(row.id).map_ok(|_| {}).map_err(|DbErr(why)| why)
		}
		RetryAfter(ms) =>
			if input.later < 5 and Options.remaining(options, now, now + ms).is_ok() {
				Job.enqueue!(again, { ..input, later: input.later + 1 }, { when: At(now + ms) }).map_err(|JobErr(why)| why)
			} else {
				Err("the push service said to come back in ${(ms // 1000).to_str()} s, which is past the message's TTL or its fifth time")
			}
		Retry(why) => Err(why)
		Refused(why) => {
			Log.warn!("push: a push service refused a message", { subscription: row.id, why })
			PushStore.refused!(row.id, why).map_ok(|_| {}).map_err(|DbErr(problem)| problem)
		}
	}
}
