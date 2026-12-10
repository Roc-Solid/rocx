import Server
import Events
import Channel
import FormBody
import Host
import ErrorLog
import Search
import Errored

## An HTTP endpoint: a method at a path, which a route's `+server.roc` defines (`get!`, `post!`,
## `put!`, `patch!`, `delete!`; `events!`, a stream of events, asked for with GET). Anyone may call
## it over HTTP. The app calls it through what rocx writes from the routes (`Generated/Api.roc`), as
## a function of its params: its contract, the method, the URL and the types its handler's
## annotation gives, and nothing the handler does, so any module may import it (D-037). A component
## reads a GET endpoint as a plain value (`Api.get_board({}).read!()`): while the server renders
## the page, the server answers it, and the page carries the answer to the browser. It sends any
## endpoint (`Api.post_card({}).send!(card)`, a refusal as a value; a GET too, with `{}`), or
## listens to one's events (`listen!`). On the server, a handler
## sends one of the app's own endpoints with `send!` too, answered in-process by its route, behind
## its middleware (D-103), and a channel's messages are published to it (`publish!`).
##
## A handler is given the request, the context its middleware handed on, its path's params and its
## body, and answers `Ok(result)`, sent as JSON with the status 200, or a `Refusal`: a status and
## why, a failure on the server's side (`Failed`: why is logged, never sent), or an answer of its
## own (`Answer`: a redirect that sets a cookie).
##
## Its arg is one type whoever sends it: JSON (an action, a script) is read as JSON; a form's fields
## (a plain form, or one the runtime sent) are read by the arg's type too (`FormBody`, D-038), a
## number from its text, a box left unticked `Bool.False`, the values a name has as a `List`. The
## endpoint keeps that reader (`form`), made where its arg's type is known (`remote`, `local`).
##
## A form's URL may carry fields in its query, given ahead of time (`action="/todos/toggle?id=7"`,
## what Solid Router's `action.with` does: `with_query`): the endpoint reads them before the form's
## own, with JavaScript or without.
##
## Its arg may be checked as well as typed (`checked`, D-093): read by rules of the app's (a form of
## packages/forms), from a form's fields or a JSON object alike, and refused with their issues
## (422, as JSON) when it doesn't pass them. Generated/Api makes it so for a method whose route
## file names its body's rules (`post_body = Signup.form`).
Endpoint(context, arg, result) :: { method : Endpoint.Method, url : Str, run : Server.Request, context, arg => Try(result, Endpoint.Refusal), form : [Typed(List({ name : Str, value : Str }) -> Try(arg, Str)), Checked({ read : List({ name : Str, value : Str }) -> Try(arg, Str), write : arg -> Try(List({ name : Str, value : Str }), Str), schema : Str }), Untyped] }.{

	## What a handler may answer instead of its result: a status, and why (as text); a status, and a
	## body of JSON (`Json`: what packages/forms' `Issues.refusal` answers, a 422 of a form's issues),
	## sent as `application/json`; something that failed on the server's side (`Failed`: a query, a
	## service that didn't answer), whose why goes on the server's log, an error with the request's
	## path, method and route, while the client gets a plain 500 (`Internal server error`), never why
	## (a database's text can name the app's tables, columns and values); or exactly this answer.
	##
	## A database's errors are refusals as they come (D-208), so a handler `?`s a query, or a store
	## function of the app's whose errors are `Db`'s: `NotFound` (`Db.one!` read no row) is a 404, and
	## `DbErr` and `BadRow` are `Failed`'s, logged and answered with a plain 500.
	##
	##     get! = |{ params, .. }| Ok(Store.note!(params.id)?)
	Refusal : [BadRequest(Str), Unauthorized, Forbidden, NotFound, Conflict(Str), Status(U16, Str), Json(U16, Str), Failed(Str), DbErr(Str), BadRow(Str), Answer(Server.Response)]

	## An endpoint's method: the HTTP method a route's handler answers (`get!` and `events!` are
	## `Get`), or `Channel`, a route's `channel!`, which is subscribed to, said to and published on,
	## never sent as a request.
	Method : [Get, Post, Put, Patch, Delete, Channel]

	## A method as text, for a line of the log or a message: `GET`, … `DELETE`, `CHANNEL`.
	method_name : Endpoint.Method -> Str
	method_name = |method|
		match method {
			Get => "GET"
			Post => "POST"
			Put => "PUT"
			Patch => "PATCH"
			Delete => "DELETE"
			Channel => "CHANNEL"
		}

	## An endpoint of the app's own, with its handler, outside the routes: its method, its URL and
	## what it does (a test's, or a witness of its types). Its reader of a form (`FormBody`) is
	## made here, where its arg's type is known.
	local : Endpoint.Method, Str, (Server.Request, context, arg => Try(result, Refusal)) -> Endpoint(context, arg, result) where [arg.FormBody.Readable]
	local = |method, url, handler| { method: method, url: url, run: handler, form: Typed(|fields| FormBody.parse(fields)) }

	## As `local`, for a function generic in its arg that knows it as JSON alone
	## (`where [arg.Json.Parseable(…)]`, which can't be asked for with `FormBody`'s: see
	## test/compiler-bugs/two-formats-one-where): a witness of types, say. A form posted
	## to it is read as a record of strings.
	local_json : Endpoint.Method, Str, (Server.Request, context, arg => Try(result, Refusal)) -> Endpoint(context, arg, result)
	local_json = |method, url, handler| { method: method, url: url, run: handler, form: Untyped }

	## A contract: its method and URL, and nothing it does; its types are the annotation's of what
	## names it (`Generated/Api.roc`'s, copied from its handler's). Its `run` captures nothing, so
	## naming an endpoint allocates nothing: a read that isn't in yet unwinds the frame that named
	## it, and what that held would never be let go of. Its reader of a form's fields (`FormBody`,
	## D-038) is made here, where Api's annotation gives the arg its type, in both copies: the
	## server's router reads a form posted to it with it (`bind` keeps it), and the browser what a
	## form sent (`Router.use_submission!`).
	remote : Endpoint.Method, Str -> Endpoint(context, arg, result) where [arg.FormBody.Readable]
	remote = |method, url| { method: method, url: url, run: |_, _, _| crash "a contract (Generated/Api) has no handler: the router answers with Generated/Handlers' endpoint of the same name. Send it (Endpoint.send!)", form: Typed(|fields| FormBody.parse(fields)) }

	## On the server: the contract `endpoint` (Api's: its method, its URL, its types) with the
	## handler that answers it, as `Generated/Handlers.roc` pairs each route's
	## (`Endpoint.bind(Api.get_board(params), |request, context, {}| Route_BoardServer.get!({ request,
	## params, context }))`), so the compiler checks that they agree. The router answers with it (`respond!`,
	## `stream!`, `channel!`). It keeps the contract's reader of a form.
	bind : Endpoint(context, arg, result), (Server.Request, context, arg => Try(result, Refusal)) -> Endpoint(context, arg, result)
	bind = |endpoint, handler| { method: endpoint.method, url: endpoint.url, run: handler, form: endpoint.form }

	## A path's typed params (D-092), read from its parts as a form's fields are (`FormBody`):
	## `[{ name: "id", value: "7" }]` as `{ id : I64 }`, or why not. Generated/Routes and Root read a
	## typed path with it, and a part that doesn't read is no match (404).
	read_params : List({ name : Str, value : Str }) -> Try(params, Str) where [params.FormBody.Readable]
	read_params = |parts| FormBody.parse(parts)

	## The endpoint, its arg read and checked by `rules` (D-093): a form's fields, or a JSON object's
	## (as fields: text, numbers and yes-or-no as written, a list's items each a value), are given to
	## `rules.parse`, which answers the arg or its issues; the issues are its
	## refusal, 422, as JSON (`application/json`). Its body's schema in /openapi.json is
	## `rules.json_schema()`. Its typed arg is sent as the form's fields (D-249): `rules.write` gives
	## them, so `send!(arg)` and an action (`use_action!`) post them as a form does
	## (`application/x-www-form-urlencoded`), read on the server by the one path a form takes. An arg
	## `rules.write` refuses goes as JSON, and the log says why (`to_request!`).
	## Anything with those three methods is rules: packages/forms' `Form(a)`
	## (`Endpoint.checked(Endpoint.remote(Post, "/signup"), Signup.form)`), which the platform
	## doesn't know. Generated/Api makes a method's contract so when its route file names its body's
	## rules (`post_body = Signup.form`), in both copies, so a submission in the browser reads what
	## was typed by them too (`Submission.input!`: nothing while it doesn't pass).
	checked : Endpoint(context, arg, result), rules -> Endpoint(context, arg, result)
		where [
			rules.parse : rules, List({ name : Str, value : Str }) -> Try(arg, issues),
			rules.write : rules, arg -> Try(List({ name : Str, value : Str }), unwritten),
			rules.json_schema : rules -> Str,
			issues.Json.Encodable(e),
		]
	checked = |endpoint, rules| {
		read = |fields|
			match rules.parse(fields) {
				Ok(arg) => Ok(arg)
				Err(issues) =>
					match Json.to_str_try(issues) {
						Ok(json) => Err(json)
						Err(_) => crash "${Endpoint.method_name(endpoint.method)} ${endpoint.url}'s issues ${Server.unwritable}"
					}
			}
		write = |arg| rules.write(arg).map_err(|why| Str.inspect(why))
		{ ..endpoint, form: Checked({ read: read, write: write, schema: rules.json_schema() }) }
	}

	## Its body's JSON Schema, when it is checked (`checked`): what its rules say it takes.
	## `Err(Unchecked)` for one read by its arg's type alone.
	checked_schema : Endpoint(context, arg, result) -> Try(Str, [Unchecked])
	checked_schema = |endpoint|
		match endpoint.form {
			Checked(rules) => Ok(rules.schema)
			_ => Err(Unchecked)
		}

	## Its reader of a form's fields as its arg (`FormBody`, or its rules when it is `checked`: then
	## why is the issues' JSON), or why it can't: what a submission of a form to it reads what was
	## typed with (`Router.use_submission!`, `Submission.input!`).
	form_of : Endpoint(context, arg, result) -> (List({ name : Str, value : Str }) -> Try(arg, Str))
	form_of = |endpoint|
		match endpoint.form {
			Typed(reader) => reader
			Checked(rules) => rules.read
			Untyped => |_| Err("${Endpoint.method_name(endpoint.method)} ${endpoint.url} reads JSON alone (Endpoint.local_json)")
		}

	## A GET endpoint's answer, as a plain value, for a component or a computation
	## (`create_memo!(|| Api.get_profile({ id }).read!())`): one definition of a page's data, the
	## endpoint's, read where the page renders.
	##
	## - While the server renders the page, the server answers it in-process. The GET goes through the
	##   endpoint's route, as the browser's would, with `accept: application/json` and the page's
	##   cookies and headers, behind the route's middleware. The answer is noted for the page.
	## - Hydrating, the browser reads that answer from the page and asks nothing.
	## - Asked again later (`refresh!`), the browser GETs the endpoint's URL.
	##
	## An answer that isn't 200 fails the computation: the nearest <Errored> is given it as a value,
	## `Refused({ method, url, status, why })` (`Errored.Failure`); no answer at all, or one that isn't
	## the type, is `Failed(why)`. One no <Errored> of the page's catches reaches the app's root one
	## (rocx writes it), and the page is the app's error page (`+error.rocx`), answered with the
	## refusal's status when it is a 4xx (a note that isn't there is a 404, as a path no page has
	## is), else 500. A boundary of the
	## page's own that catches it shows its fallback, as it would in the browser, and the page is
	## answered as it is (200, unless the fallback says otherwise with `<HttpStatusCode>`). A
	## redirect, while the page renders (a signed-out visitor sent to sign in), is the page's answer
	## instead. `with_query` adds a query; `endpoint.send!({})` gives a refusal as a value, for a
	## computation that shows it itself.
	read! : Endpoint(context, {}, result) => result
		where [result.Json.Parseable([InvalidJson(Str)])]
	read! = |endpoint|
		match asked!(endpoint) {
			Ok(result) => result
			Err(problem) => {
				failure : Errored.Failure
				failure =
					match problem {
						Refused(status, said) => Refused({ method: http_method(endpoint.method), url: endpoint.url, status: status, why: said })
						_ => Failed("${Endpoint.method_name(endpoint.method)} ${endpoint.url}: ${Server.explain(problem)}")
					}
				Host.fail!(Errored.wire(failure))
				crash "unreachable: fail! doesn't return"
			}
		}

	## The endpoint, asked with a query, its names and values each encoded (`Search.text`):
	## `Api.get_notes({}).with_query([{ name: "q", value: query!() }])` asks `/api/notes?q=…`. The
	## page's own query is `use_search_params!().all!()`, to read the data for what it shows. Its
	## handler reads it as `request.query` (`Search.pairs` gives its names and values back). It
	## replaces a query the URL had; an empty list leaves the endpoint as it was.
	##
	## A form's fields given ahead of time (Solid Router's `action.with`) are a query too: the form's
	## `action` is `Endpoint.url_of(toggle.with_query([{ name: "id", value: todo.id.to_str() }]))`,
	## which the endpoint reads before the form's own fields, with JavaScript or without. Its submissions are
	## the endpoint's (`use_submission!(toggle)`): the runtime keeps a form's by its URL's path.
	with_query : Endpoint(context, arg, result), List({ name : Str, value : Str }) -> Endpoint(context, arg, result)
	with_query = |endpoint, pairs|
		if pairs.is_empty() {
			endpoint
		} else {
			bare =
				match endpoint.url.split_first("?") {
					Ok({ before, .. }) => before
					Err(_) => endpoint.url
				}
			{ ..endpoint, url: "${bare}?${Search.text(pairs)}" }
		}

	## Its answer, a refusal as a value: `Ok(result)`, or `Err(Refused(404, why))` and the like
	## (`Api.post_shout({}).send!({ word })`). From a handler, in the browser, the handler stops
	## until the answer is in, and runs again then; no answer at all (offline) shows the nearest
	## <Errored>. A GET
	## (`Api.get_board({}).send!({})`) is asked as `read!` asks it, while the page renders too, for a
	## computation that shows a refusal itself.
	## On the server, from the code answering a request (a handler, an MCP tool), one of the app's
	## own endpoints is answered in-process, by its route, as the browser's request would be: behind
	## the app's middleware and the endpoint's, with the request's headers (its cookies, its
	## `authorization`), so what guards the endpoint guards this call too (D-103).
	send! : Endpoint(context, arg, result), arg => Try(result, Server.Problem)
		where [arg.Json.Encodable(e), result.Json.Parseable([InvalidJson(Str)])]
	send! = |endpoint, arg|
		if endpoint.method == Get {
			asked!(endpoint)
		} else {
			answered = fetch!(Endpoint.to_request!(endpoint, arg))
			Endpoint.answer(endpoint, Ok({ status: answered.status, headers: [], body: answered.body }))
		}

	## In the browser, from a handler (an effect's `apply`, an event's): listens to an endpoint's events
	## (server-sent events: its `events!`), as they come (`Api.events_count_to({ to }).listen!(heard!)`): `heard!` runs, as
	## a handler does, for each event, typed, then once with `Ended`; or with what went wrong: a
	## refusal (an answer that isn't a stream), no answer (offline, or a stream cut off), or an event
	## it can't read.
	listen! : Endpoint(context, {}, Events(event)), ([Event(event), Ended, Failed(Server.Problem)] => {}) => {}
		where [event.Json.Parseable([InvalidJson(Str)])]
	listen! = |endpoint, heard!|
		listen_to!(
			endpoint.url,
			|heard|
				match heard {
					Event(data) =>
						match Json.parse(data) {
							Ok(event) => heard!(Event(event))
							Err(InvalidJson(why)) => heard!(Failed(BadAnswer(why)))
						}
					Ended => heard!(Ended)
					Refused(status, why) => heard!(Failed(Refused(status, why)))
					Failed(why) => heard!(Failed(HttpErr(why)))
				},
		)

	## From a component, in the browser: subscribes to a channel (a route's `channel!`), from an
	## effect, until the effect runs again or its component goes
	## (`create_effect!(|| org!(), |org| Api.channel_org_org_news({ org }).subscribe!(heard!))`).
	## `heard!` is given what its subscription hears (`Channel.Event`), in order, one at a time:
	## `Resync` when it should read its data again, then each `Message`; or why it hears nothing.
	##
	## Every subscription in a tab shares one stream (`/rocx/live`), which the runtime opens once the
	## page has rendered, and opens again, a little later each time, when it drops. When what the
	## page subscribes to changes, the runtime tells the stream so (a post), and the route's
	## `on_close!` hears `Dropped` for a channel the page no longer subscribes to. Two components on one channel share its subscription. A
	## message it can't read as `message` is a `Resync`. On a host with no server (a static copy), it
	## is `Refused(404, …)`, asked for once. On the server, it does nothing.
	subscribe! : Endpoint(context, {}, Channel(who, message, said)), (Channel.Event(message) => {}) => {}
		where [message.Json.Parseable([InvalidJson(Str)])]
	subscribe! = |endpoint, heard!| {
		each! = || {
			heard!(heard_of(Host.event_value!({})))
			""
		}
		Host.subscribe!(endpoint.url, Box.box(each!))
	}

	## From a component, in the browser: says `said` on a channel, to the server, where its route's
	## `receive!` hears it, if its check lets the page in
	## (`Api.channel_rooms_room({ room }).say!(Moved({ x, y }))`). What a page says in one frame goes
	## in one request (`POST /rocx/live/send`); nothing waits for it, and a refusal is a warning in
	## the console. Not on the server.
	say! : Endpoint(context, {}, Channel(who, message, said)), said => {}
		where [said.Json.Encodable(e)]
	say! = |endpoint, said|
		match Json.to_str_try(said) {
			Ok(json) => Host.say!(endpoint.url, json)
			Err(_) => crash "${endpoint.url}: what is said ${Server.unwritable}"
		}

	## From a component, in the browser: asks the server for a `Resync` on a channel this tab
	## subscribes to (and the route's `on_open!` messages after it), as when the page saw it missed
	## something (a gap in the numbers its messages carry). Every subscriber to it in the tab hears
	## it. Not on the server.
	resync! : Endpoint(context, {}, Channel(who, message, said)) => {}
	resync! = |endpoint| Host.resync!(endpoint.url)

	## On the server: publishes `message` to every page subscribed to a channel
	## (`Api.channel_org_org_news({ org: "acme" }).publish!(news)`), from a request, a
	## job or an actor: only those subscribed with the same params hear it. A subscriber hears the
	## messages on a channel in the order they were published; one that falls too far behind (256)
	## hears `Resync` instead of what it missed. In the server's memory (`Live`): published while
	## nobody listens, it is gone.
	publish! : Endpoint(context, {}, Channel(who, message, said)), message => {}
		where [message.Json.Encodable(e)]
	publish! = |endpoint, message|
		match Json.to_str_try(message) {
			Ok(json) => Host.live_publish!("channel:${topic_of(endpoint.url)}", json)
			Err(_) => crash "${endpoint.url}: a message ${Server.unwritable}"
		}

	## On the server: publishes `message` as `publish!` does, but only the latest with each `key`
	## matters (where each member's cursor is, say: its key, the member). A subscriber behind gets
	## only the newest with each key, and never a `Resync` for these: what it missed is replaced.
	## They aren't ordered with the channel's other messages.
	publish_latest! : Endpoint(context, {}, Channel(who, message, said)), Str, message => {}
		where [message.Json.Encodable(e)]
	publish_latest! = |endpoint, key, message|
		match Json.to_str_try(message) {
			Ok(json) => Host.live_publish!("latest:${topic_of(endpoint.url)}", "${Json.to_str(key)}\n${json}")
			Err(_) => crash "${endpoint.url}: a message ${Server.unwritable}"
		}

	## On the server: the answer to the host's question about a subscription (`/rocx/live`), as the
	## generated routes give it, behind the route's middleware: its check, given the context that
	## handed on; then, as the host asks (`x-rocx-channel`), who it let in and what it is sent first
	## (`open`), who it is now (`check`), or what a page said, for `received!` (`receive`). A refusal
	## is its status and why, or the answer it is (a redirect).
	##
	## Its hooks: `opened!`, the messages a subscriber is sent first; `received!`, what a page said, as
	## JSON (`receiving` reads it as the channel's `said`); `closes`, whether the host tells the route
	## when a subscription ends.
	channel! : Endpoint(context, {}, Channel(who, message, said)), Server.Request, context, { opened! : who, Str => List(message), received! : who, Str, Str => Try({}, Refusal), closes : Bool } => Server.Response
		where [who.Json.Encodable(e), message.Json.Encodable(f)]
	channel! = |endpoint, request, context, hooks| {
		tab = Server.header(request, "x-rocx-tab") ?? ""
		handler = endpoint.run
		match handler(request, context, {}) {
			Ok(channel) => {
				who = Channel.who_of(channel)
				match Endpoint.channel_asked(request) {
					Open => {
						opened! = hooks.opened!
						# Each part encoded on its own: a record holding `who` isn't, while `who` is a type
						# variable (the fork's compiler, 3f66e242ea).
						match (Json.to_str_try(who), messages_json(opened!(who, tab))) {
							(Ok(who_json), Ok(opened)) => json_answer("{\"url\":${Json.to_str(topic_of(endpoint.url))},\"who\":${who_json},\"opened\":${opened},\"closes\":${if (hooks.closes) "true" else "false"}}")
							_ => text(500, "${endpoint.url}: who the subscriber is, or a message, ${Server.unwritable}")
						}
					}
					Receive => {
						received! = hooks.received!
						match received!(who, tab, Server.text_of(request)) {
							Ok({}) => Server.response({ status: 204 })
							Err(Answer(own)) => own
							Err(refusal) => {
								told!(request, refusal)
								refusal_answer(refusal)
							}
						}
					}
					# The generated routes hand an end (`Close`) to `closed!`, and a request nobody asked
					# about (`None`) to its route, so only a check comes here besides.
					Check | Close | None =>
						match Json.to_str_try(who) {
							Ok(who_json) => json_answer("{\"who\":${who_json}}")
							Err(_) => text(500, "${endpoint.url}: who the subscriber is ${Server.unwritable}")
						}
				}
			}
			Err(Answer(own)) => own
			Err(refusal) => {
				told!(request, refusal)
				refusal_answer(refusal)
			}
		}
	}

	## On the server: a channel's `receive!` (`received!`), for `channel!`, given what a page said as
	## JSON: read as the channel's `said`, or refused (400) when it isn't one.
	receiving : Endpoint(context, {}, Channel(who, message, said)), (who, Str, said => Try({}, Refusal)) -> (who, Str, Str => Try({}, Refusal))
		where [said.Json.Parseable([InvalidJson(Str)])]
	receiving = |endpoint, received!| |who, tab, json|
		match Json.parse(json) {
			Ok(said) => received!(who, tab, said)
			Err(InvalidJson(why)) => Err(BadRequest("${endpoint.url} can't read what was said: ${why}"))
		}

	## On the server: a subscription has ended, as the host tells it (`x-rocx-channel: close`, its
	## body who the check said it was and why it ended): the route's `on_close!`, given them. Its
	## middleware doesn't run, nor its check: a subscription refused at a beat ends too.
	closed! : Endpoint(context, {}, Channel(who, message, said)), Server.Request, (who, Str, Channel.Closed => {}) => Server.Response
		where [who.Json.Parseable([InvalidJson(Str)])]
	closed! = |endpoint, request, on_close!| {
		tab = Server.header(request, "x-rocx-tab") ?? ""
		match closing(Server.text_of(request)) {
			Ok({ who, why }) => {
				on_close!(who, tab, why)
				Server.response({ status: 204 })
			}
			Err(InvalidJson(why)) => text(400, "${endpoint.url} can't read who the subscriber was: ${why}")
		}
	}

	## What the host asks of a channel's route about a subscription (its `x-rocx-channel` header):
	## to `Open` one (who it lets in, and what it is sent first), to `Check` one at a beat (who it is
	## now), what a page said (`Receive`), or that one ended (`Close`). `None` is a request from
	## anyone else: the host never passes on a header of that name from outside, nor asks anything
	## else, and one it doesn't know would be `None` too.
	##
	## ```roc
	## if Endpoint.channel_asked(request) == Check {
	## 	Rooms.beat.tell!(params.code, context.visitor)
	## }
	## ```
	channel_asked : Server.Request -> [Open, Check, Receive, Close, None]
	channel_asked = |request|
		match Server.header(request, "x-rocx-channel") {
			Ok("open") => Open
			Ok("check") => Check
			Ok("receive") => Receive
			Ok("close") => Close
			Ok(_) | Err(_) => None
		}

	## Its URL, with the query `with_query` gave it: where a form posts to it (its `action`), what its
	## submissions are kept by, and a revalidate key (`Router.revalidate!`).
	url_of : Endpoint(context, arg, result) -> Str
	url_of = |endpoint| endpoint.url

	## The request that sends it (`send!`, an action's, `Test.send!`): `arg` as JSON in its body
	## (with POST, PUT and PATCH; the others have none); a checked endpoint's arg (`checked`) as its
	## form's fields, as a form posts them (D-249), read on the server by the same rules. An arg its
	## rules don't write (a field made into another with no way back, packages/forms' `map`; a choice
	## none of whose options stands for it) goes as JSON, which the server reads by the same rules
	## too, and the field and why are said once for the endpoint (`ErrorLog.unwritten!`: on the
	## browser's console, a warning on the server's log).
	to_request! : Endpoint(context, arg, result), arg => { method : Server.Method, url : Str, headers : List({ name : Str, value : Str }), body : Str }
		where [arg.Json.Encodable(e)]
	to_request! = |endpoint, arg| {
		made = request_of(endpoint, arg)
		match made.sent {
			AsJson(why) => ErrorLog.unwritten!({ method: Endpoint.method_name(endpoint.method), url: endpoint.url }, why)
			AsMeant => {}
		}
		made.request
	}

	## Its answer, from the response to that request: its result from a success's body (any 2xx),
	## else its refusal. A success with no body (a 204) is read as `{}`: `Ok({})` for an endpoint
	## whose result is `{}`, and a `BadAnswer` saying it had no body for one that wants more.
	answer : Endpoint(context, arg, result), Try({ status : U16, headers : List({ name : Str, value : Str }), body : Str }, [HttpErr(Str)]) -> Try(result, Server.Problem)
		where [result.Json.Parseable([InvalidJson(Str)])]
	answer = |_, response|
		match response {
			Ok(answered) =>
				if answered.status >= 200 and answered.status <= 299 {
					empty = answered.body.trim().is_empty()
					match Json.parse(if (empty) "{}" else answered.body) {
						Ok(result) => Ok(result)
						Err(InvalidJson(why)) => Err(BadAnswer(if (empty) "its ${answered.status.to_str()} had no body" else why))
					}
				} else {
					Err(Refused(answered.status, answered.body))
				}
			Err(HttpErr(why)) => Err(HttpErr(why))
		}

	## On the server: the answer to a request to it, given the context its middleware handed on. Its
	## arg is the body, read when it says it is JSON (`application/json`, or a type ending `+json`)
	## or a form (`application/x-www-form-urlencoded`: its fields, as a browser posts them, read by
	## the arg's type, `FormBody`; a field it lacks or can't read is a 400 naming it). Any other body
	## (an upload: `application/octet-stream`, `video/mp4`, or no type at all) isn't read: the arg is
	## `{}`, and the handler reads `request.body`, the bytes as they came.
	## No body is `{}` too. A checked endpoint (`checked`) reads a form's fields, or a JSON object's,
	## by its rules instead, and refuses what doesn't pass them with their issues (422, JSON); a JSON
	## body that isn't an object of fields is a 400. Its result is sent as JSON, a refusal as its
	## status and why (text; JSON for `Json`), or as the answer it is. A body it doesn't read, for a
	## handler that wants an arg, is 415.
	##
	## A form a browser posted without the runtime (a plain `<form method="post">`: a form's body,
	## `accept: text/html`) gets neither its result nor its refusal, which would be a page of JSON or
	## of text: it goes back to the page it came from, which reads them with what was typed
	## (`Server.flash_back!`, `Server.flash!`, `use_submission!`). A form the runtime sent
	## (`x-rocx-submission`) gets them. An answer of the handler's own is sent as it is: a redirect
	## to the runtime's form comes back as 200 with `x-rocx-redirect` all the same, as the server
	## platform answers every request through `for_runtime`.
	respond! : Endpoint(context, arg, result), Server.Request, context => Server.Response
		where [arg.Json.Parseable([InvalidJson(Str)]), result.Json.Encodable(e)]
	respond! = |endpoint, request, context|
		answered!(
			endpoint,
			request,
			context,
			|result|
				match Json.to_str_try(result) {
					Ok(json) => Json(json)
					Err(_) => Unwritable
				},
		)

	## On the server: as `respond!`, for an endpoint whose result is an answer of its own: a handler
	## annotated `=> Try(Server.Response, Endpoint.Refusal)` (D-106), which `rocx build` answers
	## with this. Its `Ok` is sent as it is, as `Err(Answer(…))` is (a redirect to a form the runtime
	## sent comes back as 200 with `x-rocx-redirect`: `for_runtime`); its refusals are `respond!`'s. A
	## text, a file, a redirect that sets a cookie: an answer that isn't JSON, without its success
	## being an `Err`.
	respond_as_is! : Endpoint(context, arg, Server.Response), Server.Request, context => Server.Response
		where [arg.Json.Parseable([InvalidJson(Str)])]
	respond_as_is! = |endpoint, request, context| answered!(endpoint, request, context, |own| Own(own))

	## On the server: the answer to a request for an endpoint's events (`events!`, asked with
	## `accept: text/event-stream`), given the context its middleware handed on: a stream, each event
	## sent as JSON as it comes; a refusal as its status and why, or as the answer it is.
	stream! : Endpoint(context, {}, Events(event)), Server.Request, context => Server.Response
		where [event.Json.Encodable(e)]
	stream! = |endpoint, request, context| {
		handler = endpoint.run
		match handler(request, context, {}) {
			Ok(events) =>
				Server.events(
					Events.map(
						events,
						|event|
							match Json.to_str_try(event) {
								Ok(json) => json
								Err(_) => crash "${endpoint.url}: an event ${Server.unwritable}"
							},
					),
				)
			Err(Answer(own)) => own
			Err(refusal) => {
				told!(request, refusal)
				refusal_answer(refusal)
			}
		}
	}

	## An answer to a request the browser's runtime sent: a submission (`x-rocx-submission`), or a
	## form nothing on the page reads, which it posts as the browser would and follows in place
	## (`x-rocx-in-place`, D-118). A redirect (a handler's, a middleware's, a plain form's flash back
	## to its page) comes back as 200 with its `location` as `x-rocx-redirect`, the rest (a cookie it
	## sets) kept: `fetch` would follow it before the runtime could read where it goes. Any other
	## answer, or one to any other request, is as it is. The server platform answers every request
	## through it.
	for_runtime : Server.Request, Server.Response -> Server.Response
	for_runtime = |request, given|
		if Server.header(request, "x-rocx-submission").is_ok() or Server.header(request, "x-rocx-in-place").is_ok() {
			redirected(given)
		} else {
			given
		}

	## Who sent a request, as `respond!` answers each: `PlainForm`, a browser's form posted without the
	## runtime (a form's body, for a page: `accept: text/html`), or the runtime's as the browser would
	## post it (`x-rocx-in-place`, D-118), which goes back to its page with a flash; `Runtime`, a form the runtime sent or an action (`use_action!`: `x-rocx-submission`),
	## which gets the result as JSON or the refusal; `Other`, anything else (JSON from a script,
	## `Endpoint.send!`), which gets them too. A handler that answers its own way asks it: a plain
	## form's delete sends the browser to the list, where the runtime wants the list's id.
	posted_by : Server.Request -> [PlainForm, Runtime, Other]
	posted_by = |request|
		if Server.header(request, "x-rocx-submission").is_ok() {
			Runtime
		} else if is_form(media_type(Server.header(request, "content-type") ?? "")) and Server.wants_html(request) {
			PlainForm
		} else {
			Other
		}

	## A refusal's status, and why (a `Json` refusal's, its JSON), as the client is sent them: a
	## `Failed` refusal's why is the log's alone, so it is a 500, `Internal server error`.
	refused : Refusal -> (U16, Str)
	refused = |refusal|
		match refusal {
			BadRequest(why) => (400, why)
			Unauthorized => (401, "Unauthorized")
			Forbidden => (403, "Forbidden")
			NotFound => (404, "Not found")
			Conflict(why) => (409, why)
			Status(status, why) => (status, why)
			Json(status, json) => (status, json)
			Failed(_) | DbErr(_) | BadRow(_) => (500, Server.failed_text)
			Answer(own) => (own.status, Server.body_text(own))
		}

	## The answer a method that isn't there gets: 405, and the ones that are (`Allow`):
	## `Endpoint.not_allowed(request, [Post])`.
	not_allowed : Server.Request, List(Server.Method) -> Server.Response
	not_allowed = |request, allowed| {
		names = Str.join_with(allowed.map(Server.method_name), ", ")
		Server.response({
			status: 405,
			type: "text/plain; charset=utf-8",
			headers: [{ name: "allow", value: names }],
			body: Text("${request.path} takes ${names}, not ${Server.method_name(request.method)}"),
		})
	}
}

## `respond!`'s and `respond_as_is!`'s answer: the body read as the endpoint reads it, its handler
## run, and its `Ok` answered as `ok` says (JSON, or an answer of its own), its refusals alike.
answered! : Endpoint(context, arg, result), Server.Request, context, (result -> [Json(Str), Own(Server.Response), Unwritable]) => Server.Response
	where [arg.Json.Parseable([InvalidJson(Str)])]
answered! = |endpoint, request, context, ok| {
	read = input_of(request)
	parsed : Try(arg, [Unreadable(Str), Unchecked(Str)])
	parsed = arg_of(endpoint, read)
	posted = Endpoint.posted_by(request)
	# A plain form goes back to its page with what it was answered, whatever it is.
	reply! = |status, kind, body|
		match posted {
			PlainForm => Server.flash_back!(request, { url: endpoint.url, input: form_input(read), status, body })
			_ => Server.response({ status: status, type: kind, body: Text(body) })
		}
	match parsed {
		Ok(arg) => {
			handler = endpoint.run
			match handler(request, context, arg) {
				Ok(result) =>
					match ok(result) {
						Json(json) => reply!(200, json_type, json)
						Own(own) => own
						Unwritable => reply!(500, text_type, "${Endpoint.method_name(endpoint.method)} ${request.path}'s answer: ${Server.unwritable}")
					}
				Err(Answer(own)) => own
				Err(refusal) => {
					told!(request, refusal)
					(status, why) = Endpoint.refused(refusal)
					reply!(status, type_of(refusal), why)
				}
			}
		}
		Err(Unchecked(issues)) => reply!(422, json_type, issues)
		Err(Unreadable(why)) =>
			match read {
				Unread(type) => text(415, "${Endpoint.method_name(endpoint.method)} ${request.path} reads JSON (application/json) or a form, not ${if (type.is_empty()) "a body with no content-type" else type}")
				_ => reply!(400, text_type, "${Endpoint.method_name(endpoint.method)} ${request.path} can't read its body: ${why}")
			}
	}
}

## The endpoint's arg, from what its request sent (`input_of`): a checked endpoint's by its rules
## (a form's fields, or a JSON object's), a typed one's by its arg's type (`FormBody`), an untyped
## one's (`local_json`) as JSON, a form's fields as strings. No body is `{}`.
arg_of : Endpoint(context, arg, result), [Fields(List({ name : Str, value : Str })), Read(Str), Unread(Str)] -> Try(arg, [Unreadable(Str), Unchecked(Str)])
	where [arg.Json.Parseable([InvalidJson(Str)])]
arg_of = |endpoint, read|
	match endpoint.form {
		Checked(rules) => {
			checks = rules.read
			match read {
				Fields(fields) => checks(fields).map_err(|why| Unchecked(why))
				Read(json) =>
					match json_fields(json) {
						Ok(fields) => checks(fields).map_err(|why| Unchecked(why))
						Err(why) => Err(Unreadable(why))
					}
				Unread(_) => Err(Unreadable(""))
			}
		}
		Typed(reader) =>
			match read {
				Fields(fields) => reader(fields).map_err(|why| Unreadable(why))
				Read(json) => Json.parse(json).map_err(|InvalidJson(why)| Unreadable(why))
				Unread(_) => Json.parse("{}").map_err(|InvalidJson(why)| Unreadable(why))
			}
		Untyped =>
			match read {
				Fields(fields) => Json.parse(fields_json(fields)).map_err(|InvalidJson(why)| Unreadable(why))
				Read(json) => Json.parse(json).map_err(|InvalidJson(why)| Unreadable(why))
				Unread(_) => Json.parse("{}").map_err(|InvalidJson(why)| Unreadable(why))
			}
	}

## A GET endpoint's answer, as `read!` reads it, with a refusal as a value (`send!` of a GET).
asked! : Endpoint(context, arg, result) => Try(result, Server.Problem)
	where [result.Json.Parseable([InvalidJson(Str)])]
asked! = |endpoint|
	if endpoint.method == Get {
		answered = fetch!({ method: Get, url: endpoint.url, headers: [{ name: "accept", value: "application/json" }], body: "" })
		Endpoint.answer(endpoint, Ok({ status: answered.status, headers: [], body: answered.body }))
	} else {
		Host.fail!("${Endpoint.method_name(endpoint.method)} ${endpoint.url} isn't read: send it with Endpoint.send!, from a handler")
		crash "unreachable: fail! doesn't return"
	}

## An HTTP request (an endpoint's: `send!`, `read!`), its answer read as a plain value. In the
## browser, a handler or computation that asks stops until it is in, and runs again then; no answer
## at all (offline) shows the nearest <Errored>. On the server, while a page renders, a GET of one of
## the app's own paths is answered in-process and noted for the page (`read!`), and any other
## request is a handler's, which fails there; outside a render, a request of the code answering one
## (a handler's `send!`) to one of the app's own paths is answered in-process, by its route, behind
## its middleware (D-103).
fetch! : { method : Server.Method, url : Str, headers : List({ name : Str, value : Str }), body : Str } => { status : U16, body : Str }
fetch! = |request| {
	lines = Str.join_with(request.headers.map(|header| "${header.name}: ${header.value}"), "\n")
	answered : Try({ status : U16, body : Str }, [InvalidJson(Str)])
	answered = Json.parse(Host.fetch!(Server.method_name(request.method), request.url, lines, request.body))
	match answered {
		Ok(answer) => answer
		Err(InvalidJson(why)) => {
			Host.fail!("${Server.method_name(request.method)} ${request.url}: ${why}")
			crash "unreachable: fail! doesn't return"
		}
	}
}

## Listens to a stream of events at `url`, from a handler (`listen!`): `heard!` runs, as a handler
## does, for each event's data as it comes, then once with `Ended`; or `Refused(status, why)` (an
## answer that isn't a stream), or `Failed(why)` (offline, or a stream cut off).
listen_to! : Str, ([Event(Str), Ended, Refused(U16, Str), Failed(Str)] => {}) => {}
listen_to! = |url, heard!| {
	each! = || {
		heard =
			match Json.parse(Host.event_value!({})) {
				Ok(said) => said
				Err(InvalidJson(why)) => Failed("${url}: ${why}")
			}
		heard!(heard)
		""
	}
	Host.listen!(url, Box.box(each!))
}

## What a subscription heard, as the runtime tells it (`Host.event_value!`): `"Resync"`,
## `{"Message":"<the message's JSON>"}`, `{"Refused":[403,"why"]}`, `{"Ended":"why"}`. A message it
## can't read as the channel's, or anything else, is a `Resync`: the subscriber reads its data again.
heard_of : Str -> Channel.Event(message) where [message.Json.Parseable([InvalidJson(Str)])]
heard_of = |value| {
	told : Try([Message(Str), Resync, Refused(U16, Str), Ended(Str)], [InvalidJson(Str)])
	told = Json.parse(value)
	match told {
		Ok(Message(data)) =>
			match Json.parse(data) {
				Ok(message) => Message(message)
				Err(InvalidJson(_)) => Resync
			}
		Ok(Resync) => Resync
		Ok(Refused(status, why)) => Refused(status, why)
		Ok(Ended(why)) => Ended(why)
		Err(InvalidJson(_)) => Resync
	}
}

## A channel's topic in `Live`: its URL's path, without a query.
topic_of : Str -> Str
topic_of = |url|
	match url.split_first("?") {
		Ok({ before, .. }) => before
		Err(_) => url
	}

## The messages, as a JSON list.
messages_json : List(message) -> Try(Str, [Unwritable]) where [message.Json.Encodable(e)]
messages_json = |messages| {
	var $written = []
	for message in messages {
		match Json.to_str_try(message) {
			Ok(json) => {
				$written = $written.append(json)
			}
			Err(_) => return Err(Unwritable)
		}
	}
	Ok("[${Str.join_with($written, ",")}]")
}

## An answer to the host: JSON.
json_answer : Str -> Server.Response
json_answer = |json| Server.response({ type: "application/json", body: Text(json) })

## What the host says when a subscription ends: who it was, and why it ended.
closing : Str -> Try({ who : who, why : Channel.Closed }, [InvalidJson(Str)]) where [who.Json.Parseable([InvalidJson(Str)])]
closing = |body| Json.parse(body)

## What an endpoint's arg is read from: a form's fields (`Fields`, read by the arg's type: the
## URL's query first, fields given ahead of time, `action="/todos/toggle?id=7"`; then the body's,
## URL-encoded or multipart, a file's its name); the body as JSON, when it says it is JSON, or `{}` for no body
## (`Read`). A body of any other type isn't read (`Unread`, with its type): an upload, which the
## handler reads itself.
input_of : Server.Request -> [Fields(List({ name : Str, value : Str })), Read(Str), Unread(Str)]
input_of = |request| {
	type = media_type(Server.header(request, "content-type") ?? "")
	if type == "application/x-www-form-urlencoded" {
		Fields(Server.form_fields(request.query).concat(Server.form_fields(Server.text_of(request))))
	} else if type == "multipart/form-data" {
		match Server.multipart(request) {
			Ok(parts) => Fields(Server.form_fields(request.query).concat(parts.fields))
			Err(NotMultipart) => Unread("multipart/form-data with no boundary")
		}
	} else if type == "application/json" or type.ends_with("+json") {
		body = Server.text_of(request)
		Read(if (body.trim().is_empty()) "{}" else body)
	} else if request.body.is_empty() {
		Read("{}")
	} else {
		Unread(type)
	}
}

## Whether a body of this type is a form's: URL-encoded, or multipart (a form with files).
is_form : Str -> Bool
is_form = |type| type == "application/x-www-form-urlencoded" or type == "multipart/form-data"

## What a form sent, as a flash keeps it (`Server.flash_back!`): its fields, the URL's and the
## body's (a file's its name), URL-encoded.
form_input : [Fields(List({ name : Str, value : Str })), Read(Str), Unread(Str)] -> Str
form_input = |read|
	match read {
		Fields(fields) => Search.text(fields)
		Read(json) => json
		Unread(_) => ""
	}

## A form's fields as a JSON object of strings (`{"item":"tea","count":"2"}`), so an untyped
## endpoint (`local_json`) reads them as a record of `Str`s.
fields_json : List({ name : Str, value : Str }) -> Str
fields_json = |fields| "{${Str.join_with(fields.map(|field| "${Json.to_str(field.name)}:${Json.to_str(field.value)}"), ",")}}"

## A record's JSON (`{"id":7,"tags":["a","b"],"done":true}`) as a form's fields: text as it is,
## a number, `true` or `false` as written, `null` as nothing, a list as its items, each a field of
## the same name. A record or a list inside one has no form: why not.
json_fields : Str -> Try(List({ name : Str, value : Str }), Str)
json_fields = |json| {
	bytes = json.to_utf8()
	var $at = spaces(bytes, 0)
	if (bytes.get($at) ?? ' ') != '{' {
		return Err("its fields are a record's")
	}
	$at = spaces(bytes, $at + 1)
	var $fields = []
	while (bytes.get($at) ?? '}') != '}' {
		name = json_string(bytes, $at)?
		$at = spaces(bytes, name.next)
		if (bytes.get($at) ?? ' ') != ':' {
			return Err("its JSON isn't a record's")
		}
		$at = spaces(bytes, $at + 1)
		if (bytes.get($at) ?? ' ') == '[' {
			$at = spaces(bytes, $at + 1)
			while (bytes.get($at) ?? ']') != ']' {
				item = json_scalar(bytes, $at, name.text)?
				$fields = $fields.concat(item.values.map(|value| { name: name.text, value }))
				$at = spaces(bytes, item.next)
				if (bytes.get($at) ?? ' ') == ',' {
					$at = spaces(bytes, $at + 1)
				}
			}
			$at = spaces(bytes, $at + 1)
		} else {
			value = json_scalar(bytes, $at, name.text)?
			$fields = $fields.concat(value.values.map(|each| { name: name.text, value: each }))
			$at = spaces(bytes, value.next)
		}
		if (bytes.get($at) ?? ' ') == ',' {
			$at = spaces(bytes, $at + 1)
		}
	}
	Ok($fields)
}

## Past the spaces at `at`.
spaces : List(U8), U64 -> U64
spaces = |bytes, at| {
	var $at = at
	while [' ', '\n', '\r', '\t'].contains(bytes.get($at) ?? 'x') {
		$at = $at + 1
	}
	$at
}

## A JSON string at `at` (its opening quote), read, and where it ends.
json_string : List(U8), U64 -> Try({ text : Str, next : U64 }, Str)
json_string = |bytes, at| {
	if (bytes.get(at) ?? ' ') != '"' {
		return Err("its JSON isn't a record's")
	}
	var $at = at + 1
	var $escaped = Bool.False
	while $escaped or (bytes.get($at) ?? '"') != '"' {
		$escaped = !$escaped and bytes.get($at) == Ok('\\')
		$at = $at + 1
	}
	quoted = Str.from_utf8_lossy(bytes.sublist({ start: at, len: $at + 1 - at }))
	match Json.parse(quoted) {
		Ok(read) => Ok({ text: read, next: $at + 1 })
		Err(InvalidJson(why)) => Err(why)
	}
}

## A field's value at `at`: text, a number, `true` or `false` (one value), or `null` (none).
json_scalar : List(U8), U64, Str -> Try({ values : List(Str), next : U64 }, Str)
json_scalar = |bytes, at, name|
	match bytes.get(at) ?? ' ' {
		'"' => json_string(bytes, at).map_ok(|found| { values: [found.text], next: found.next })
		'{' => Err("the field ${name} is a record, which a form doesn't have")
		'[' => Err("the field ${name} is a list of lists, which a form doesn't have")
		_ => {
			var $end = at
			while !([',', '}', ']', ' ', '\n', '\r', '\t'].contains(bytes.get($end) ?? ',')) {
				$end = $end + 1
			}
			word = Str.from_utf8_lossy(bytes.sublist({ start: at, len: $end - at }))
			Ok({ values: if (word == "null") [] else [word], next: $end })
		}
	}

## A redirect, for the runtime (`Endpoint.for_runtime`): 200, its `location` as `x-rocx-redirect`,
## the rest (a cookie it sets) kept. Any other answer as it is.
redirected : Server.Response -> Server.Response
redirected = |own|
	if own.status >= 300 and own.status < 400 and own.headers.any(|header| header.name.with_ascii_lowercased() == "location") {
		headers = own.headers.map(|header| if (header.name.with_ascii_lowercased() == "location") { name: "x-rocx-redirect", value: header.value } else header)
		{ status: 200, headers, body: Text("") }
	} else {
		own
	}

## A `content-type`'s type, without its parameters, in lower case: `application/json`.
media_type : Str -> Str
media_type = |given| {
	bare =
		match given.split_first(";") {
			Ok({ before, .. }) => before
			Err(_) => given
		}
	bare.trim().with_ascii_lowercased()
}

## Whether a method's request has a body (its arg).
has_body : Endpoint.Method -> Bool
has_body = |method|
	match method {
		Post | Put | Patch => Bool.True
		Get | Delete | Channel => Bool.False
	}

## A method as a request's (`to_request!`'s). A channel is never sent as a request (it is subscribed
## to, said to and published on, and its type has no `send!`'s answer); were one, it would say so.
http_method : Endpoint.Method -> Server.Method
http_method = |method|
	match method {
		Get => Get
		Post => Post
		Put => Put
		Patch => Patch
		Delete => Delete
		Channel => Other("CHANNEL")
	}

text : U16, Str -> Server.Response
text = |status, body| Server.response({ status: status, type: text_type, body: Text(body) })

text_type : Str
text_type = "text/plain; charset=utf-8"

## `to_request!`'s request, and how its arg went: `AsJson(why)` when a checked endpoint's rules
## didn't write it as their form's fields, so it went as JSON.
request_of : Endpoint(context, arg, result), arg -> { request : { method : Server.Method, url : Str, headers : List({ name : Str, value : Str }), body : Str }, sent : [AsMeant, AsJson(Str)] }
	where [arg.Json.Encodable(e)]
request_of = |endpoint, arg|
	if has_body(endpoint.method) {
		match endpoint.form {
			Checked(rules) => {
				written = rules.write
				match written(arg) {
					Ok(fields) => { request: { method: http_method(endpoint.method), url: endpoint.url, headers: [{ name: "content-type", value: form_type }, { name: "accept", value: json_type }], body: Search.text(fields) }, sent: AsMeant }
					Err(why) => { request: json_request(endpoint, arg), sent: AsJson(why) }
				}
			}
			_ => { request: json_request(endpoint, arg), sent: AsMeant }
		}
	} else {
		{ request: { method: http_method(endpoint.method), url: endpoint.url, headers: [{ name: "accept", value: json_type }], body: "" }, sent: AsMeant }
	}

## The request with `arg` as JSON in its body.
json_request : Endpoint(context, arg, result), arg -> { method : Server.Method, url : Str, headers : List({ name : Str, value : Str }), body : Str }
	where [arg.Json.Encodable(e)]
json_request = |endpoint, arg| {
	body =
		match Json.to_str_try(arg) {
			Ok(json) => json
			Err(_) => crash "${Endpoint.method_name(endpoint.method)} ${endpoint.url}: its body ${Server.unwritable}"
		}
	{ method: http_method(endpoint.method), url: endpoint.url, headers: [{ name: "content-type", value: json_type }], body }
}

json_type : Str
json_type = "application/json"

form_type : Str
form_type = "application/x-www-form-urlencoded"

## A refusal that failed on the server's side (`Failed`, a database's `DbErr` and `BadRow`): why
## goes on the server's log, with the request it answers (`ErrorLog`). Any other is the client's to
## read, and nothing is logged.
told! : Server.Request, Endpoint.Refusal => {}
told! = |request, refusal| {
	logged! = |why| ErrorLog.failed!({ path: request.path, method: Server.method_name(request.method), route: request.route }, why)
	match refusal {
		Failed(why) | DbErr(why) => logged!(why)
		BadRow(why) => logged!("a row isn't the type it is read as: ${why}")
		_ => {}
	}
}

## What a refusal's body is: JSON for a `Json` refusal, else text.
type_of : Endpoint.Refusal -> Str
type_of = |refusal|
	match refusal {
		Json(_, _) => json_type
		_ => text_type
	}

## A refusal as an answer: its status, and why, as text, or its JSON as JSON (`Json`).
refusal_answer : Endpoint.Refusal -> Server.Response
refusal_answer = |refusal|
	match refusal {
		Answer(own) => own
		_ => {
			(status, why) = Endpoint.refused(refusal)
			Server.response({ status: status, type: type_of(refusal), body: Text(why) })
		}
	}

shout : Endpoint({}, Str, Str)
shout = Endpoint.local(Post, "/shout", |_, _, said| if (said.is_empty()) Err(BadRequest("say something")) else Ok(said.with_ascii_uppercased()))

expect request_of(shout, "hi") == { request: { method: Post, url: "/shout", headers: [{ name: "content-type", value: "application/json" }], body: "\"hi\"" }, sent: AsMeant }
expect Endpoint.answer(shout, Ok({ status: 200, headers: [], body: "\"HI\"" })) == Ok("HI")
expect Endpoint.answer(shout, Ok({ status: 201, headers: [], body: "\"HI\"" })) == Ok("HI")
expect Endpoint.answer(shout, Ok({ status: 400, headers: [], body: "say something" })) == Err(Refused(400, "say something"))
expect Endpoint.answer(shout, Ok({ status: 204, headers: [], body: "" })) == Err(BadAnswer("its 204 had no body"))
expect Endpoint.answer(Endpoint.local(Post, "/done", |_, _, {}| Ok({})), Ok({ status: 204, headers: [], body: "" })) == Ok({})
expect Endpoint.answer(Endpoint.local(Post, "/done", |_, _, {}| Ok({})), Ok({ status: 200, headers: [], body: "{}" })) == Ok({})
expect Endpoint.refused(NotFound) == (404, "Not found")
expect {
	read : Try({ id : I64, kind : [Low, High] }, Str)
	read = Endpoint.read_params([{ name: "id", value: "7" }, { name: "kind", value: "High" }])
	read == Ok({ id: 7, kind: High })
}
expect {
	read : Try({ id : I64 }, Str)
	read = Endpoint.read_params([{ name: "id", value: "seven" }])
	read.is_err()
}
expect Endpoint.url_of(Endpoint.bind(Endpoint.remote(Post, "/shout"), |_, _, said| Ok(Str.concat(said, "!")))) == "/shout"
expect Endpoint.url_of(Endpoint.with_query(shout, [{ name: "weeks", value: "1" }])) == "/shout?weeks=1"
expect Endpoint.url_of(Endpoint.with_query(Endpoint.with_query(shout, [{ name: "weeks", value: "1" }]), [{ name: "weeks", value: "2" }])) == "/shout?weeks=2"
expect Endpoint.url_of(Endpoint.with_query(shout, [])) == "/shout"
expect Endpoint.url_of(shout.with_query([{ name: "q", value: "tea & cake" }, { name: "tag", value: "a/b" }])) == "/shout?q=tea%20%26%20cake&tag=a%2Fb"
expect input_of(Server.from_http("POST", "/shout", "content-type: application/json", "\"hi\"".to_utf8())) == Read("\"hi\"")
expect input_of(Server.from_http("POST", "/shout", "Content-Type: application/merge-patch+json; charset=utf-8", "{}".to_utf8())) == Read("{}")
expect input_of(Server.from_http("POST", "/shout", "content-type: application/x-www-form-urlencoded", "said=hi".to_utf8())) == Fields([{ name: "said", value: "hi" }])
expect input_of(Server.from_http("POST", "/shout", "content-type: application/json", " ".to_utf8())) == Read("{}")
expect input_of(Server.from_http("PUT", "/upload", "content-type: video/mp4", [0, 0xFF, 0xD8])) == Unread("video/mp4")
expect input_of(Server.from_http("PUT", "/upload", "content-type: text/plain", "\"hi\"".to_utf8())) == Unread("text/plain")
expect input_of(Server.from_http("PUT", "/upload", "", [0xFF])) == Unread("")
expect input_of(Server.from_http("DELETE", "/upload", "content-type: video/mp4", [])) == Read("{}")
expect media_type("Application/JSON ; charset=utf-8") == "application/json"
expect Endpoint.posted_by(Server.from_http("POST", "/shout", "content-type: application/x-www-form-urlencoded\naccept: text/html,*/*", [])) == PlainForm
expect Endpoint.posted_by(Server.from_http("POST", "/shout", "content-type: application/x-www-form-urlencoded\naccept: application/json\nx-rocx-submission: 1", [])) == Runtime
expect Endpoint.posted_by(Server.from_http("POST", "/shout", "content-type: application/json\naccept: text/html", [])) == Other
expect Endpoint.posted_by(Server.from_http("POST", "/shout", "content-type: application/x-www-form-urlencoded", [])) == Other
expect redirected(Server.with_cookie(Server.redirect("/members"), "member", "Ada")).headers == [{ name: "x-rocx-redirect", value: "/members" }, { name: "set-cookie", value: "member=Ada; Path=/; HttpOnly; SameSite=Lax" }]
expect redirected(Server.redirect("/members")).status == 200
expect redirected(Server.refused(409, "taken")).status == 409
expect Endpoint.not_allowed(Server.from_host("/shout", ""), [Post]).headers.contains({ name: "allow", value: "POST" })
expect json_fields("{\"done\":true,\"id\":7,\"note\":\"a, \\\"b\\\"\",\"tags\":[\"x\",\"y\"],\"gone\":null}") == Ok([{ name: "done", value: "true" }, { name: "id", value: "7" }, { name: "note", value: "a, \"b\"" }, { name: "tags", value: "x" }, { name: "tags", value: "y" }])
expect json_fields("{\"at\":{\"x\":1}}") == Err("the field at is a record, which a form doesn't have")
expect input_of(Server.from_http("POST", "/todos/toggle?id=7", "content-type: application/x-www-form-urlencoded", "done=on".to_utf8())) == Fields([{ name: "id", value: "7" }, { name: "done", value: "on" }])
expect input_of(Server.from_http("POST", "/photos", "content-type: multipart/form-data; boundary=b", "--b\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"a.png\"\r\n\r\nPNG\r\n--b--".to_utf8())) == Fields([{ name: "photo", value: "a.png" }])

## An endpoint made as a function generic in its arg as JSON makes one (`local_json`): no reader.
ordering : Endpoint({}, { item : Str, count : Str }, Str)
ordering = Endpoint.local_json(Post, "/order", |_, _, order| Ok("${order.count} ${order.item}"))

expect arg_of(ordering, input_of(Server.from_http("POST", "/order", "content-type: application/x-www-form-urlencoded", "item=tea&count=2".to_utf8()))) == Ok({ item: "tea", count: "2" })
expect arg_of(ordering, input_of(Server.from_http("POST", "/order?item=tea", "content-type: application/x-www-form-urlencoded", "count=2".to_utf8()))) == Ok({ item: "tea", count: "2" })
expect arg_of(ordering, input_of(Server.from_http("POST", "/order?count=2", "content-type: multipart/form-data; boundary=b", "--b\r\nContent-Disposition: form-data; name=\"item\"\r\n\r\ntea\r\n--b--".to_utf8()))) == Ok({ item: "tea", count: "2" })
expect arg_of(ordering, Read("{\"item\":\"tea\",\"count\":\"2\"}")) == Ok({ item: "tea", count: "2" })
expect arg_of(ordering, input_of(Server.from_http("POST", "/order", "content-type: application/x-www-form-urlencoded", "item=tea".to_utf8()))).is_err()
expect fields_json([{ name: "a\"b", value: "c d" }, { name: "e", value: "" }]) == "{\"a\\\"b\":\"c d\",\"e\":\"\"}"
expect Endpoint.posted_by(Server.from_http("POST", "/photos", "content-type: multipart/form-data; boundary=b\naccept: text/html", [])) == PlainForm
expect Endpoint.posted_by(Server.from_http("POST", "/shout", "content-type: application/x-www-form-urlencoded\naccept: text/html,*/*;q=0.8\nx-rocx-in-place: 1", [])) == PlainForm
expect Endpoint.for_runtime(Server.from_http("POST", "/shout", "x-rocx-in-place: 1", []), Server.redirect("/notes")).headers == [{ name: "x-rocx-redirect", value: "/notes" }]
expect Endpoint.for_runtime(Server.from_http("POST", "/shout", "x-rocx-submission: 1", []), Server.redirect("/sign-in")).status == 200
expect Endpoint.for_runtime(Server.from_http("POST", "/shout", "accept: text/html", []), Server.redirect("/notes")).status == 303
expect Endpoint.for_runtime(Server.from_http("POST", "/shout", "x-rocx-in-place: 1", []), Server.response({ status: 409, body: Text("no") })).status == 409

## Rules of an app's own (packages/forms' `Form` is such): an age of at least `min`, and a name.
Adult := { min : U64 }.{
	parse : Adult, List({ name : Str, value : Str }) -> Try({ name : Str, age : U64 }, List({ field : Str, message : Str }))
	parse = |rules, fields| {
		name = fields.find_first(|field| field.name == "name").map_ok(|field| field.value) ?? ""
		age = fields.find_first(|field| field.name == "age").map_ok(|field| U64.from_str(field.value) ?? 0) ?? 0
		if age < rules.min {
			Err([{ field: "age", message: "Enter ${rules.min.to_str()} or more" }])
		} else {
			Ok({ name: name, age: age })
		}
	}

	json_schema : Adult -> Str
	json_schema = |rules| "{\"type\":\"object\",\"properties\":{\"age\":{\"type\":\"integer\",\"minimum\":${rules.min.to_str()}}}}"

	## The record as the form's fields: what `parse` reads back.
	write : Adult, { name : Str, age : U64 } -> Try(List({ name : Str, value : Str }), [Unwritable])
	write = |_, said| if (said.name.is_empty()) Err(Unwritable) else Ok([{ name: "name", value: said.name }, { name: "age", value: said.age.to_str() }])
}

adult : Adult
adult = { min: 18 }

signing : Endpoint({}, { name : Str, age : U64 }, Str)
signing = Endpoint.checked(Endpoint.local(Post, "/sign", |_, _, said| Ok(said.name)), adult)

expect Endpoint.form_of(signing)([{ name: "name", value: "Ada" }, { name: "age", value: "36" }]) == Ok({ name: "Ada", age: 36 })
expect Endpoint.form_of(signing)([{ name: "name", value: "Ada" }, { name: "age", value: "12" }]) == Err("[{\"field\":\"age\",\"message\":\"Enter 18 or more\"}]")
expect Endpoint.checked_schema(signing) == Ok("{\"type\":\"object\",\"properties\":{\"age\":{\"type\":\"integer\",\"minimum\":18}}}")
expect Endpoint.checked_schema(shout) == Err(Unchecked)
# A checked endpoint's arg goes as its form's fields (D-249), which its rules read back.
expect request_of(signing, { name: "Ada L", age: 36 }) == { request: { method: Post, url: "/sign", headers: [{ name: "content-type", value: "application/x-www-form-urlencoded" }, { name: "accept", value: "application/json" }], body: "name=Ada%20L&age=36" }, sent: AsMeant }
expect Endpoint.form_of(signing)(Server.form_fields(request_of(signing, { name: "Ada L", age: 36 }).request.body)) == Ok({ name: "Ada L", age: 36 })
# An arg its rules don't write goes as JSON, said with why, and the server reads it by the same rules.
expect request_of(signing, { name: "", age: 36 }) == { request: { method: Post, url: "/sign", headers: [{ name: "content-type", value: "application/json" }], body: "{\"age\":36,\"name\":\"\"}" }, sent: AsJson("Unwritable") }
expect arg_of(signing, Read(request_of(signing, { name: "", age: 36 }).request.body)) == Ok({ name: "", age: 36 })
expect arg_of(signing, Read(request_of(signing, { name: "", age: 12 }).request.body)) == Err(Unchecked("[{\"field\":\"age\",\"message\":\"Enter 18 or more\"}]"))
expect Endpoint.url_of(Endpoint.with_query(signing, [{ name: "x", value: "1" }])) == "/sign?x=1"
expect Endpoint.refused(Json(422, "[]")) == (422, "[]")
expect Endpoint.refused(Failed("no such table: notes")) == (500, "Internal server error")
expect refusal_answer(Failed("no such table: notes")).headers == [{ name: "content-type", value: "text/plain; charset=utf-8" }]
expect type_of(Json(422, "[]")) == "application/json" and type_of(Status(422, "no")) == "text/plain; charset=utf-8"
expect refusal_answer(Json(422, "[]")).headers == [{ name: "content-type", value: "application/json" }]
expect refusal_answer(NotFound).status == 404
