import pf.Endpoint
import pf.Env
import pf.Http
import pf.Kv
import pf.Log
import pf.Middleware
import pf.Plugin
import pf.Process
import pf.Random
import pf.Server
import pf.Time
import pf.Trace
import crypto.Sha256
import AiEvents
import Event
import Fingerprint

## Errors, sent to PostHog's error tracking, from the app itself: no platform hook. What it reports:
##
## - every answer with a 5xx status (`middleware`): its route's pattern, its method, its text;
## - an error the app dealt with but wants seen (`capture!`), with fields;
## - a job that failed for good (`job_failed!`, the jobs plugin's `on_failed!`);
## - an error nothing caught in a browser, a Roc crash there or an error the app didn't handle
##   (the engine's `rocx:error`: `RocCrash`, `RocError`), and a hydration mismatch (the page's script,
##   `script_route`, sends it to its own path without `.js`, where the app calls `errors_route!`).
##
## Each is kept in the server's memory (`Kv`, the newest 1,000) and an interval sends what there is
## every `interval_ms` (10 s) and as the server stops (`Process`, D-151), as `$exception` events (`Event`)
## grouped by a fingerprint of their own (`Fingerprint`); one issue is sent at most 20 times a
## minute. Without a project key it is all off, and costs nothing.
##
## A crash in Roc on the server ends its call before the middleware sees an answer: the host answers
## it, and logs it (`rocx server: Roc crashed`), so the server's crashes are on its log, not here. A
## crash in a browser is here (`RocCrash`).
##
## ```roc
## plugins: [PostHog.plugin({})]   # POSTHOG_KEY, POSTHOG_HOST and POSTHOG_RELEASE, from the environment
## # routes/rocx-errors/+server.roc: where a page's script sends errors (D-116: the app's routes)
## respond! = |{ request, .. }| PostHog.errors_route!(request, Nobody)
## # routes/rocx-errors.js/+server.roc: the script, which sends to its own path without `.js`
## respond! = |{ request, .. }| PostHog.script_route(request)
## middleware = Middlewares.member.then(PostHog.middleware({ user: |context| User(context.member.id) }))   # routes/+middleware.roc
##
## PostHog.capture!(Nobody, "the payment provider refused a refund", { order: order.id, why: why })
## ```
##
## And what people do, from the server, with no cookie and no script (`Event.tracked`, kept and sent
## with the errors, in the same batches):
##
## - an event the app tracks (`track!`): `PostHog.track!(User(member.id), "post scheduled", { platforms: 2 })`;
## - who someone is (`identify!`): properties PostHog keeps on their person;
## - every page a browser loads or navigates to in place (`middleware`, with `pageviews`): a `$pageview`
##   with the route's pattern as its path (`/posts/[id]`, never the ids or a query), for someone
##   signed in or a visitor known for the day by a hash of their address and browser.
PostHog := [].{

	## The project's key, which `key!` finds when the server starts (`POSTHOG_KEY`, from the
	## environment, unless the app gives a function of its own; "" turns reporting off); where
	## PostHog takes events (`host`; "" for `POSTHOG_HOST`, else `https://us.i.posthog.com`, or
	## `https://eu.i.posthog.com` for EU Cloud); the app's version on each event (`release`, a
	## commit; "" for `POSTHOG_RELEASE`); and how often what was kept is sent (`interval_ms`).
	Options := {
		key! : (() => Str) ?? key_from_env!,
		host : Str ?? "",
		release : Str ?? "",
		interval_ms : U64 ?? 10_000,
	}

	## The PostHog plugin: its options kept when the server starts, with an interval that sends what
	## was kept, and a last send as the server stops (`Process`, D-151), when reporting is on; and a
	## look once started (`posthog.reporting`: where errors go, or that reporting is off). No routes (D-116): the page's script and where it sends errors are the
	## app's, calling `script_route` and `errors_route!`.
	plugin : Options -> Plugin.Value(context)
	plugin = |options| {
		key! = options.key!
		host = options.host
		release = options.release
		interval_ms = options.interval_ms
		{
			name: "posthog",
			starts: [|_context| keep!({ key: key!(), host: host, release: release, interval_ms: interval_ms })],
			checks: [{ name: "posthog.reporting", run!: |_context| check!() }],
		}
	}

	## Who is asking, as the app knows them: `User(id)`, the app's id for someone signed in, or
	## `Nobody`. The same union packages/guard, packages/push and packages/flags take.
	Who : [Nobody, User(Str)]

	## Where a page's script sends an error (`routes/rocx-errors/+server.roc`, D-116): a POST of JSON
	## (at most 16 KiB), kept to be sent; 405 for any other method. `user` is who the app knows the
	## page's reader as: their errors are theirs. `Nobody`: the person the page's posthog-js says, if
	## it runs.
	##
	##     respond! = |{ request, .. }| PostHog.errors_route!(request, Nobody)
	errors_route! : Server.Request, Who => Server.Response
	errors_route! = |request, user| if (request.method == Post) browser!(request, user) else Endpoint.not_allowed(request, [Post])

	## The page's script (`routes/rocx-errors.js/+server.roc`), which every page loads
	## (`<script src="/rocx-errors.js" defer>`): it sends a page's uncaught errors, rejected promises,
	## Roc's crashes and errors the app didn't handle (`rocx:error`) and hydration mismatches to its
	## own path without `.js`, where `errors_route!` is. A GET (HEAD
	## too); 405 for any other method.
	script_route : Server.Request -> Server.Response
	script_route = |request| if (request.method == Get or request.method == Head) script() else Endpoint.not_allowed(request, [Get])

	## What the middleware reads and does: who asked (`user`, from what the middleware before it
	## handed on; `Nobody` when it doesn't say), and whether it tracks page views too (`pageviews`,
	## off unless asked).
	Watching(context) := { user : (context -> Who) ?? (|_| Nobody), pageviews : Bool ?? Bool.False }

	## Reports every answer with a 5xx status, from the middleware after it: its route's pattern, its
	## method, its status and its text (the first line, when it isn't HTML), for `user`. Put it after
	## the middleware that knows who is signed in.
	##
	## With `pageviews: Bool.True`, it also tracks every page a browser is answered with, as a
	## `$pageview`: one it loads, and one a navigation in place fetches (`x-rocx-navigate: 1`), but
	## not a prefetch (`preload`), a read or anything not a page. Its path is the route's pattern
	## (`/posts/[id]`): no ids, no query. Someone `Nobody` knows is a visitor, known for the day by a
	## hash of their address and browser with a secret that changes daily, kept in the server's
	## memory; neither the address nor the hash's parts are sent.
	##
	##     # routes/+middleware.roc
	##     middleware = Middlewares.member.then(PostHog.middleware({ user: |c| User(c.member.id), pageviews: Bool.True }))
	middleware : Watching(context) -> Middleware(context, context)
	middleware = |watching| {
		user = watching.user
		pageviews = watching.pageviews
		Middleware.make(
			|request, context, next!| {
				answer = next!(request, context)
				who = user(context)
				if (answer.status >= 500) answered!(request, answer, who) else {}
				if (pageviews and is_page_view(request, answer)) viewed!(request, who) else {}
				answer
			},
		)
	}

	## Reports an error the app dealt with but wants seen, with fields (a record, as `Log.error!`
	## takes them), and the request being answered, if one is. Its fingerprint is the message's:
	## one issue wherever it happens.
	##
	## `user` is who it happened to (`Nobody` when no one the app knows): PostHog counts the people
	## an issue reached.
	##
	##     PostHog.capture!(User(member.id), "the payment provider refused a refund", { order: order.id, why: why })
	capture! : Who, Str, fields => {} where [fields.Json.Encodable(e)]
	capture! = |user, message, fields| {
		request = Server.request!()
		# Outside a request (a job, a loop) the request is an empty GET of `/`.
		answering = !request.headers.is_empty()
		report!(
			{
				kind: "Error",
				message: message,
				handled: Bool.True,
				source: Server,
				place: if (answering) request.path else "",
				method: if (answering) Server.method_name(request.method) else "",
				status: 0,
				user: id_of(user),
				fields: written(fields),
				stack: "",
				session: "",
			},
			["Error", message],
		)
	}

	## Tracks what someone did (`event`, its name: `post scheduled`), with properties (a record, as
	## `Log.info!` takes them). `user` says who; `Nobody`'s event makes no person. Kept, and sent with
	## the next batch; nothing when reporting is off.
	##
	##     PostHog.track!(User(member.id), "post scheduled", { platforms: 2, kind: "video" })
	track! : Who, Str, properties => {} where [properties.Json.Encodable(e)]
	track! = |user, event, properties| tracked!({ event: event, user: id_of(user), visitor: "", properties: object!(properties, event), set: "" })

	## Sets properties on someone's person in PostHog (`$identify` with `$set`): what a filter or a
	## cohort reads (`{ plan: "pro" }`). Nothing for `Nobody`.
	##
	##     PostHog.identify!(User(member.id), { plan: "pro", orgs: 2 })
	identify! : Who, properties => {} where [properties.Json.Encodable(e)]
	identify! = |user, properties|
		match user {
			Nobody => {}
			User(id) => tracked!({ event: "$identify", user: id, visitor: "", properties: "{}", set: object!(properties, "$identify") })
		}

	## Reports a job that failed for good: what the jobs plugin calls with its `on_failed!`.
	##
	##     plugins: [Job.plugin({ jobs: App.jobs, on_failed!: PostHog.job_failed! }), PostHog.plugin({})]
	job_failed! : { kind : Str, id : I64, attempts : U64, error : Str } => {}
	job_failed! = |failure|
		report!(
			{
				kind: "JobFailed",
				message: failure.error,
				handled: Bool.False,
				source: Job,
				place: failure.kind,
				method: "",
				status: 0,
				user: "",
				fields: "{\"job\":${failure.id.to_str()},\"attempts\":${failure.attempts.to_str()}}",
				stack: "",
				session: "",
			},
			[failure.kind, failure.error],
		)
}

## Where errors go, as the plugin's start found them; `key` "" when reporting is off.
Settings : { key : Str, host : Str, release : Str, interval_ms : U64 }

## The part of a problem its reporter knows: `report!` adds its fingerprint, time and id.
Reported : { kind : Str, message : Str, handled : Bool, source : Event.Source, place : Str, method : Str, status : U16, user : Str, fields : Str, stack : Str, session : Str }

## The part of an event its tracker knows: `tracked!` adds its time and id.
Track : { event : Str, user : Str, visitor : Str, properties : Str, set : Str }

## Where the plugin keeps its settings, and the problems waiting to be sent.
settings_key : Str
settings_key = "posthog:settings"

queue_key : Str
queue_key = "posthog:queue"

## Where the events the app tracks wait (`Event.Tracked`).
events_key : Str
events_key = "posthog:events"

## How many problems wait at most: past that, the oldest go.
kept : U64
kept = 1_000

## How many tracked events wait at most: past that, the oldest go.
kept_events : U64
kept_events = 5_000

## How many times one issue is sent a minute, at most: a loop of errors doesn't flood the project.
per_issue_minute : I64
per_issue_minute = 20

## How many errors all browsers together send a minute, at most: a stranger can send as many as
## they like.
browsers_minute : I64
browsers_minute = 120

## `POSTHOG_KEY`, from the environment; "" when it isn't set.
key_from_env! : () => Str
key_from_env! = || Env.var!("POSTHOG_KEY") ?? ""

## The plugin's start: its options (the key as `key!` found it), with the environment's where they
## leave something out, kept.
keep! : Settings => Try({}, Str)
keep! = |given| {
	key = given.key.trim()
	named = if (given.host.is_empty()) (Env.var!("POSTHOG_HOST") ?? "") else given.host
	host = if (named.trim().is_empty()) "https://us.i.posthog.com" else named.trim().drop_suffix("/")
	release = (if (given.release.is_empty()) (Env.var!("POSTHOG_RELEASE") ?? "") else given.release).trim()
	found : Settings
	found = { key: key, host: host, release: release, interval_ms: U64.max(given.interval_ms, 100) }
	Plugin.keep!(settings_key, Json.to_str(found))
	# Reporting on: what was kept sent every `interval_ms`, and once more as the server stops.
	if !found.key.is_empty() {
		# The spans that finish, kept for the AI's to be sent (`AiEvents`, D-199).
		Trace.subscribe!(subscriber)
		_ = Process.set_interval!(found.interval_ms, || sent!(found))
		Process.on_stop!(|| sent!(found))
	}
	Ok({})
}

## The settings the plugin's start kept, or `Off`: no key, or no plugin.
settings! : () => Try(Settings, [Off])
settings! = ||
	match Plugin.kept!(settings_key) {
		Ok(text) =>
			match Json.parse(text) {
				Ok(found) => if (found.key.is_empty()) Err(Off) else Ok(found)
				Err(InvalidJson(_)) => Err(Off)
			}
		Err(NotFound) => Err(Off)
	}

## Where errors go, or that reporting is off, said on the log once the server has started.
check! : () => Try(Str, Str)
check! = ||
	match settings!() {
		Ok(settings) => Ok("errors and events go to ${settings.host}, every ${settings.interval_ms.to_str()} ms")
		Err(Off) => Ok("off: no POSTHOG_KEY")
	}

## Keeps a problem to be sent: its fingerprint from its source's name and `parts`, unless that
## issue was sent its 20 times this minute; nothing when reporting is off.
report! : Reported, List(Str) => {}
report! = |reported, parts|
	match settings!() {
		Err(Off) => {}
		Ok(_) => {
			fingerprint = Fingerprint.of(List.concat([Event.source_name(reported.source)], parts))
			match Kv.increment!("posthog:seen:${fingerprint}", 1, { ttl_ms: 60_000 }) {
				Ok(count) if count <= per_issue_minute => {
					problem : Event.Problem
					problem = {
						kind: reported.kind,
						message: cut(reported.message, 2_000),
						handled: reported.handled,
						source: reported.source,
						place: reported.place,
						method: reported.method,
						status: reported.status,
						user: reported.user,
						fields: reported.fields,
						stack: cut(reported.stack, 8_000),
						session: cut(reported.session, 200),
						fingerprint: fingerprint,
						at_ms: Time.now_millis!(),
						id: Event.uuid(Random.bytes!(16)),
					}
					Kv.push!(queue_key, problem, { keep: kept })
				}
				_ => {}
			}
		}
	}

## Keeps an event to be sent; nothing when reporting is off.
tracked! : Track => {}
tracked! = |given|
	match settings!() {
		Err(Off) => {}
		Ok(_) => {
			event : Event.Tracked
			event = {
				event: cut(given.event, 200),
				user: cut(given.user, 200),
				visitor: given.visitor,
				properties: given.properties,
				set: given.set,
				at_ms: Time.now_millis!(),
				id: Event.uuid(Random.bytes!(16)),
			}
			Kv.push!(events_key, event, { keep: kept_events })
		}
	}

## A page a browser loads or navigates to: a GET answered 200 with a page, not a prefetch.
is_page_view : Server.Request, Server.Response -> Bool
is_page_view = |request, answer|
	if request.method != Get or answer.status != 200 or (Server.header(request, "x-rocx-navigate") ?? "") == "preload" {
		Bool.False
	} else {
		match answer.body {
			Page(_) => Bool.True
			_ => Bool.False
		}
	}

## A page view, kept: its route's pattern, the host, where the visitor came from (another site's
## origin, or `$direct`), how they got there, their browser; who, or the visitor.
viewed! : Server.Request, PostHog.Who => {}
viewed! = |request, who| {
	user = id_of(who)
	host = Server.header(request, "host") ?? ""
	scheme = Server.header(request, "x-forwarded-proto") ?? "http"
	page = if (request.route.is_empty()) request.path else request.route
	agent = cut(Server.header(request, "user-agent") ?? "", 500)
	in_place = (Server.header(request, "x-rocx-navigate") ?? "") == "1"
	came_from = referrer(Server.header(request, "referer") ?? "", host)
	properties =
		[
			Ok("\"$current_url\":${Json.to_str("${scheme}://${host}${page}")}"),
			Ok("\"$host\":${Json.to_str(host)}"),
			Ok("\"$pathname\":${Json.to_str(page)}"),
			if (in_place) Err(None) else Ok("\"$referrer\":${Json.to_str(came_from)}"),
			if (agent.is_empty()) Err(None) else Ok("\"$raw_user_agent\":${Json.to_str(agent)}"),
			Ok("\"navigation\":${if (in_place) "\"in place\"" else "\"load\""}"),
		].keep_oks(|each| each)
	visitor = if (user.is_empty()) visitor_of!(request, agent) else ""
	tracked!({ event: "$pageview", user: user, visitor: visitor, properties: "{${Str.join_with(properties, ",")}}", set: "" })
}

## Where a page view came from: the origin of a `referer` on another host, or `$direct` (none, or
## this site's own).
referrer : Str, Str -> Str
referrer = |referer, host| {
	origin =
		match referer.split_first("://") {
			Ok({ before: scheme, after: rest }) => {
				at =
					match rest.split_first("/") {
						Ok({ before, .. }) => before
						Err(_) => rest
					}
				if (at.is_empty()) "" else "${scheme}://${at}"
			}
			Err(_) => ""
		}
	if (origin.is_empty() or origin.ends_with("://${host}")) "$direct" else cut(origin, 300)
}

expect referrer("", "example.com") == "$direct"
expect referrer("https://example.com/posts/7?x=1", "example.com") == "$direct"
expect referrer("https://www.google.com/search?q=secret", "example.com") == "https://www.google.com"
expect referrer("android-app://com.slack/", "example.com") == "android-app://com.slack"

## A visitor nobody knows, the same all day: a hash of the day's secret, their address (the one a
## proxy in front says, `cf-connecting-ip` or `x-forwarded-for`'s first, else the connection's) and
## their browser. The secret is made the first time a day needs one and kept for two days in the
## server's memory: a restart makes a new one, and yesterday's visitors are strangers today.
visitor_of! : Server.Request, Str => Str
visitor_of! = |request, agent| {
	day = Time.now_millis!() // 86_400_000
	salt_key = "posthog:salt:${day.to_str()}"
	made = Event.uuid(Random.bytes!(16))
	_ = Kv.add!(salt_key, made, { ttl_ms: 2 * 86_400_000 })
	salt : Str
	salt = Kv.get!(salt_key) ?? made
	forwarded =
		match (Server.header(request, "x-forwarded-for") ?? "").split_first(",") {
			Ok({ before, .. }) => before.trim()
			Err(_) => (Server.header(request, "x-forwarded-for") ?? "").trim()
		}
	address = Server.header(request, "cf-connecting-ip") ?? (if (forwarded.is_empty()) request.peer else forwarded)
	Sha256.hex(Sha256.hash("${salt}|${address}|${agent}".to_utf8())).to_utf8().take_first(32) |> Str.from_utf8_lossy
}

## The id PostHog is given for `who`: "" for `Nobody`, whose event makes no person.
id_of : PostHog.Who -> Str
id_of = |who|
	match who {
		Nobody => ""
		User(id) => id
	}

## A 5xx answer, reported.
answered! : Server.Request, Server.Response, PostHog.Who => {}
answered! = |request, answer, user| {
	text = Server.body_text(answer).trim()
	line =
		match text.split_first("\n") {
			Ok({ before, .. }) => before.trim()
			Err(_) => text
		}
	said = if (line.is_empty() or line.starts_with("<")) "" else cut(line, 300)
	message = if (said.is_empty()) "answered ${answer.status.to_str()}" else "answered ${answer.status.to_str()}: ${said}"
	place = if (request.route.is_empty()) request.path else request.route
	report!(
		{
			kind: "ServerError",
			message: message,
			handled: Bool.False,
			source: Server,
			place: place,
			method: Server.method_name(request.method),
			status: answer.status,
			user: id_of(user),
			fields: "{}",
			stack: "",
			session: "",
		},
		["ServerError", place, message],
	)
}

## What a page's script sends: the error's type, message and stack, the page's path, and the person
## and session posthog-js has, when the page runs it ("" when not).
Sent : { kind : Str, message : Str, stack : Str, page : Str, person : Str, session : Str }

## What a page's script sent before it sent the person and the session (a page loaded with the
## script of an earlier version, kept in its cache an hour).
SentBefore : { kind : Str, message : Str, stack : Str, page : Str }

## What a script sent, in either shape.
sent_of : Str -> Try(Sent, [InvalidJson(Str)])
sent_of = |text| {
	parsed : Try(Sent, [InvalidJson(Str)])
	parsed = Json.parse(text)
	match parsed {
		Ok(sent) => Ok(sent)
		Err(_) => {
			before : Try(SentBefore, [InvalidJson(Str)])
			before = Json.parse(text)
			match before {
				Ok(old) => Ok({ kind: old.kind, message: old.message, stack: old.stack, page: old.page, person: "", session: "" })
				Err(why) => Err(why)
			}
		}
	}
}

expect sent_of("{\"kind\":\"TypeError\",\"message\":\"x\",\"stack\":\"\",\"page\":\"/\",\"person\":\"p\",\"session\":\"s\"}") == Ok({ kind: "TypeError", message: "x", stack: "", page: "/", person: "p", session: "s" })
expect sent_of("{\"kind\":\"TypeError\",\"message\":\"x\",\"stack\":\"\",\"page\":\"/\"}") == Ok({ kind: "TypeError", message: "x", stack: "", page: "/", person: "", session: "" })
expect sent_of("[]").is_err()

## An error a page's script sent (`POST <at>`): reported, unless browsers sent their 120 this
## minute; `user` as the app knows them, else the person posthog-js names. 204 whatever happens to
## it, 400 for what isn't one, 413 for over 16 KiB.
browser! : Server.Request, PostHog.Who => Server.Response
browser! = |request, who|
	if request.body.len() > 16_384 {
		Server.response({ status: 413 })
	} else {
		parsed = sent_of(Str.from_utf8_lossy(request.body))
		match parsed {
			Err(_) => Server.response({ status: 400 })
			Ok(sent) => {
				match Kv.increment!("posthog:browsers", 1, { ttl_ms: 60_000 }) {
					Ok(count) if count <= browsers_minute => {
						kind = if (sent.kind.trim().is_empty()) "Error" else cut(sent.kind.trim(), 100)
						report!(
							{
								kind: kind,
								message: sent.message,
								handled: Bool.False,
								source: Browser,
								place: cut(sent.page, 500),
								method: "",
								status: 0,
								user: match who {
									User(id) => id
									Nobody => cut(sent.person.trim(), 200)
								},
								fields: "{}",
								stack: sent.stack,
								session: sent.session.trim(),
							},
							[kind, sent.message],
						)
					}
					_ => {}
				}
				Server.response({ status: 204 })
			}
		}
	}

## The page's script (`GET <at>.js`, in a layout: `<script src="/rocx-errors.js" defer></script>`):
## an error nothing caught, a promise nothing caught the rejection of, a Roc crash or an error the
## app didn't handle (the engine's `rocx:error`: `RocCrash`, `RocError`, its message), and a page
## that wasn't what the app renders (the runtime's `rocx:mismatch`, D-112), sent where the script
## came from without `.js`; ten a page at most.
script : () -> Server.Response
script = ||
	Server.response({
		type: "text/javascript; charset=utf-8",
		headers: [{ name: "cache-control", value: "public, max-age=3600" }],
		body: Text("(()=>{const src=document.currentScript.src;const who=()=>{try{const p=window.posthog;if(p?.__loaded)return{person:String(p.get_distinct_id()??\"\"),session:String(p.get_session_id()??\"\")}}catch{}return{person:\"\",session:\"\"}};const at=src.slice(0,src.lastIndexOf(\".js\"));let left=10;const send=(kind,message,stack)=>{if(left<=0)return;left-=1;const body=JSON.stringify({kind:String(kind||\"Error\"),message:String(message??\"\").slice(0,1000),stack:String(stack??\"\").slice(0,4000),page:location.pathname,...who()});if(!navigator.sendBeacon?.(at,new Blob([body],{type:\"application/json\"})))fetch(at,{method:\"POST\",body,headers:{\"content-type\":\"application/json\"},keepalive:true}).catch(()=>{})};addEventListener(\"error\",(e)=>send(e.error?.name,e.error?.message??e.message,e.error?.stack));addEventListener(\"unhandledrejection\",(e)=>send(e.reason?.name??\"UnhandledRejection\",e.reason?.message??e.reason,e.reason?.stack));document.addEventListener(\"rocx:mismatch\",(e)=>send(\"HydrationMismatch\",e.detail?.message,\"\"));document.addEventListener(\"rocx:error\",(e)=>send(e.detail?.kind===\"crash\"?\"RocCrash\":\"RocError\",e.detail?.message,\"\"))})();\n"),
	})

## Sends what was kept, oldest first: the errors and the events, in one batch. PostHog not
## answering (or answering 5xx) puts them back for the next time; refusing them (4xx: a wrong key)
## drops them, said on the log; an answer too large to read (over 64 KiB: not PostHog's) drops them
## too, said, since they may have been taken.
sent! : Settings => {}
sent! = |settings| {
	ai_kept!()
	problems = taken_problems!()
	events = taken_events!()
	if problems.is_empty() and events.is_empty() {
		{}
	} else {
		lines = reversed(problems).map(|problem| Event.exception(settings.release, problem)).concat(reversed(events).map(|event| Event.tracked(settings.release, event)))
		body = Event.body(settings.key, lines)
		init : Http.Init
		init = { method: Post, headers: [{ name: "content-type", value: "application/json" }], body: PlainText(body), timeout_ms: 10_000, max_bytes: 65_536, redirect: Manual }
		count = lines.len()
		again! = || {
			put_back!(problems)
			put_back_events!(events)
		}
		match Http.fetch!("${settings.host}/batch/", init) {
			Ok(res) =>
				if res.ok {
					{}
				} else if res.status >= 500 {
					Log.warn!("posthog: PostHog didn't take the events, sent again next time", { count: count, status: res.status })
					again!()
				} else {
					Log.warn!("posthog: PostHog refused the events, and they go", { count: count, status: res.status, answer: cut(res.text(), 300) })
				}
			Err(HttpErr(why)) => {
				Log.warn!("posthog: the events couldn't be sent, sent again next time", { count: count, error: why })
				again!()
			}
			Err(TimedOut) => {
				Log.warn!("posthog: the events couldn't be sent, sent again next time", { count: count, error: "timed out" })
				again!()
			}
			Err(TooLarge) => Log.warn!("posthog: the answer to the events sent was too large to read, so they may not have been taken, and go", { count: count, host: settings.host })
		}
	}
}

## The errors kept, newest first, taken from the queue.
taken_problems! : () => List(Event.Problem)
taken_problems! = || {
	taken : Try(List(Event.Problem), [NotFound, BadValue(Str)])
	taken = Kv.take!(queue_key)
	match taken {
		Ok(newest_first) => newest_first
		Err(NotFound) => []
		Err(BadValue(why)) => {
			Log.warn!("posthog: the errors kept can't be read, and go", { error: why })
			[]
		}
	}
}

## The events kept, newest first, taken from their queue.
taken_events! : () => List(Event.Tracked)
taken_events! = || {
	taken : Try(List(Event.Tracked), [NotFound, BadValue(Str)])
	taken = Kv.take!(events_key)
	match taken {
		Ok(newest_first) => newest_first
		Err(NotFound) => []
		Err(BadValue(why)) => {
			Log.warn!("posthog: the events kept can't be read, and go", { error: why })
			[]
		}
	}
}

## The plugin's name for the spans it takes (`Trace.subscribe!`).
subscriber : Str
subscriber = "posthog"

## The spans that finished since the last send: the AI's (`AiEvents`) kept as events, the rest let
## go. Spans the host had to drop (more finished between two sends than it keeps) said on the log.
ai_kept! : () => {}
ai_kept! = || {
	taken = Trace.take!(subscriber)
	if taken.dropped > 0 {
		Log.warn!("posthog: spans were dropped before they were read", { dropped: taken.dropped })
	}
	for span in taken.spans {
		match AiEvents.of(span) {
			Ok(made) => {
				event : Event.Tracked
				event = { event: made.event, user: cut(made.user, 200), visitor: "", properties: made.properties, set: "", at_ms: made.at_ms, id: Event.uuid(Random.bytes!(16)) }
				Kv.push!(events_key, event, { keep: kept_events })
			}
			Err(NotAi) => {}
		}
	}
}

## Events not sent, back in their queue, the newest at its front again.
put_back_events! : List(Event.Tracked) => {}
put_back_events! = |newest_first|
	for event in reversed(newest_first) {
		Kv.push!(events_key, event, { keep: kept_events })
	}

## Problems not sent, back in the queue, the newest at its front again.
put_back! : List(Event.Problem) => {}
put_back! = |newest_first|
	for problem in reversed(newest_first) {
		Kv.push!(queue_key, problem, { keep: kept })
	}

## `list`, last first.
reversed : List(a) -> List(a)
reversed = |list| {
	var $out = List.with_capacity(list.len())
	var $at = list.len()
	while $at > 0 {
		$at = $at - 1
		$out =
			match list.get($at) {
				Ok(each) => $out.append(each)
				Err(_) => $out
			}
	}
	$out
}

expect reversed([1, 2, 3]) == [3, 2, 1]
expect reversed([]) == []

## The fields as a JSON object (a record that can't be written, said so).
written : fields -> Str where [fields.Json.Encodable(e)]
written = |fields|
	match Json.to_str_try(fields) {
		Ok(json) => json
		Err(_) => "{\"fields\":\"they hold a number JSON can't write (an F64 that is NaN or an infinity)\"}"
	}

## The properties as a JSON object, or "{}", said on the log, when they aren't a record: `{ org }`
## is a block that answers `org`, not a record (write `{ org: org }`), and PostHog takes an object.
object! : properties, Str => Str where [properties.Json.Encodable(e)]
object! = |properties, event| {
	json = written(properties)
	if json.trim().starts_with("{") {
		json
	} else {
		Log.warn!("posthog: an event's properties aren't a record, and go (`{ name }` alone is a block: write `{ name: name }`)", { event: event })
		"{}"
	}
}

## At most `max` bytes of `text` (a character cut in two ends in U+FFFD).
cut : Str, U64 -> Str
cut = |text, max| if (text.count_utf8_bytes() <= max) text else Str.from_utf8_lossy(text.to_utf8().take_first(max))
