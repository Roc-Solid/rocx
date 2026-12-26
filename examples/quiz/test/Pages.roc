## Pinwheel over HTTP (`rocx test examples/quiz`), as its pages use it without a channel followed:
## the join forms and their refusals, the editor's, and the pages rendered on the server. A whole
## game, the room's timers and presence follow the room's channel as it streams, so they stay in
## test/game.test.mjs. Each test opens rooms of its own and names its players apart, as the tests
## share one database.
import pf.Http
import pf.Server
import pf.Test
import testing.Dom
import ../Generated/Api

Pages := [].{

	joining = Test.define(
		"joining: the forms' issues at their fields, a plain post's flash, a room's own form, and no room at all",
		|| {
			code = open_room!("joining-host", "Around the Globe")?
			_ = joined!("joining-gus", code, "Gus")?

			_ = Test.visit!("joining-someone", "/", html)?
			# As the runtime sends a form: 422 and the issues, as JSON, at their fields.
			nope = submit!("joining-someone", "/api/join", [{ name: "code", value: "nope" }, { name: "name", value: "" }])?
			expect issues(nope.text()) == Ok([("code", "A code is four letters, like BKRT."), ("name", "Fill this in")])
			taken = submit!("joining-someone", "/api/join", [{ name: "code", value: code.with_ascii_lowercased() }, { name: "name", value: "gus" }])?
			expect issues(taken.text()) == Ok([("name", "Someone in that room has this name already.")])
			no_room = submit!("joining-someone", "/api/join", [{ name: "code", value: "ZZZZ" }, { name: "name", value: "Hal" }])?
			expect issues(no_room.text()) == Ok([("code", "There's no room with that code.")])
			# The form checks its body whatever it comes as (D-093): JSON is read by the same rules, and the
			# issues come back as JSON, saying so.
			scripted = Test.visit!("joining-someone", "/api/join", { method: Post, headers: [{ name: "accept", value: "application/json" }], body: Http.json({ code: "nope", name: "" }) })?
			expect scripted.status == 422
			expect scripted.header("content-type") == Ok("application/json")
			expect issues(scripted.text()) == Ok([("code", "A code is four letters, like BKRT."), ("name", "Fill this in")])

			# Without the runtime, the form posts, and comes back to the front page with a flash.
			posted = post!("joining-someone", "/", "/api/join", [{ name: "code", value: "ZZZZ" }, { name: "name", value: "Hal" }])?
			expect posted.status == 303
			location = posted.header("location") ?? ""
			url = Test.url!()
			expect location.drop_prefix(url) == "/"
			# What the flash holds, as the server says it under --dev (`x-rocx-flash`).
			told = Server.decode_segment(posted.header("x-rocx-flash") ?? "")
			expect told.contains("\"status\":422")
			back = Test.visit!("joining-someone", "/", html)?
			# The page it came back to shows why.
			expect Dom.parse(back.text()).count(Text("There's no room with that code.")) >= 1

			# A room's own page asks a newcomer only for a name.
			page = Test.visit!("joining-someone", "/play/${code}", html)?
			expect Dom.parse(page.text()).contains(Named("heading", "Join room ${code}"))
			named = post!("joining-someone", "/play/${code}", "/api/play/${code}", [{ name: "name", value: "Hal" }])?
			expect named.status == 303
			expect named.header("location") == Ok("/play/${code}")
			seat = Test.send!("joining-someone", Api.get_rooms_code({ code: code }), {})?
			expect
				match seat.who {
					Player(id) => id.starts_with("p") and id.count_utf8_bytes() > 1 and id.drop_prefix("p").to_utf8().all(|b| b >= '0' and b <= '9')
					_ => Bool.False
				}

			# A code with no room: the pages say so; its channel refuses (404).
			play = Test.visit!("joining-someone", "/play/ZZZZ", html)?
			expect Dom.parse(play.text()).contains(Named("heading", "There's no room ZZZZ"))
			host = Test.visit!("joining-someone", "/host/ZZZZ", html)?
			expect Dom.parse(host.text()).contains(Named("heading", "There's no room ZZZZ"))
			vacant = Test.send!("joining-someone", Api.get_rooms_code({ code: "ZZZZ" }), {})?
			expect vacant.view.stage == Vacant
			events = first_events!("joining-someone", "/rocx/live?tab=x&c=%2Fapi%2Frooms%2FZZZZ", 2)?
			# The stream's id first (D-057).
			expect events.map(|each| each.event) == ["hello", "refused"]
			refusal_data = events.get(1).map_ok(|each| each.data) ?? ""
			refusal : { status : U16 }
			refusal = Json.parse(refusal_data.split_on("\n").get(1) ?? "")?
			expect refusal.status == 404
			Ok({})
		},
	)

	the_editor = Test.define(
		"the editor: what it refuses, field by field; a new set, first on the host's page; a room for it, and what opening one refuses",
		|| {
			editor = Test.visit!("writer", "/sets/new", html)?
			expect Dom.parse(editor.text()).contains(Label("Questions"))
			refused = submit!("writer", "/api/sets", [{ name: "title", value: "" }, { name: "blurb", value: "" }, { name: "questions", value: "Which?\n- a\n- b" }])?
			expect refused.status == 422
			expect issues(refused.text()) == Ok([("title", "Fill this in"), ("questions", "Question 1: mark exactly one choice right, with *.")])

			questions = "Which of these is a citrus fruit?\n- Apple\n* Lime\n- Fig\n\nHow many strings has a violin?\n* Four\n- Six"
			saved = post!("writer", "/sets/new", "/api/sets", [{ name: "title", value: "Snack Time" }, { name: "blurb", value: "Fruit and fiddles." }, { name: "questions", value: questions }])?
			expect saved.status == 303
			location = saved.header("location") ?? ""
			made = location.drop_prefix("/host?made=")
			expect location.starts_with("/host?made=") and !made.is_empty() and made.to_utf8().all(|b| b >= '0' and b <= '9')
			sets = Test.send!("writer", Api.get_host({}), {})?
			first = sets.first()?
			expect first.title == "Snack Time"
			expect first.questions == 2
			hosting = Test.visit!("writer", location, html)?
			expect Dom.parse(hosting.text()).contains(Named("button", "Open a room for Snack Time"))

			code = open_room!("writer", "Snack Time")?
			seat = Test.send!("writer", Api.get_rooms_code({ code: code }), {})?
			expect seat.who == Host
			expect seat.view.title == "Snack Time"
			expect seat.view.total == 2

			# A room for a set that isn't a number is refused before the handler runs, naming the field
			# (D-038); one for a set that isn't there, by the handler.
			not_a_number = submit!("writer", "/api/rooms", [{ name: "set", value: "two" }])?
			expect not_a_number.status == 400
			said = not_a_number.text()
			expect said.contains("set") and said.contains("whole number")
			no_set = submit!("writer", "/api/rooms", [{ name: "set", value: "999999" }])?
			expect no_set.status == 400
			expect no_set.text() == "There's no such set."
			# Posted without the runtime, it comes back to the host's page, which says why.
			back = post!("writer", "/host", "/api/rooms", [{ name: "set", value: "999999" }])?
			expect back.status == 303
			told = Test.visit!("writer", "/host", html)?
			expect Dom.parse(told.text()).contains(Text("There's no such set."))
			Ok({})
		},
	)

	the_pages = Test.define(
		"the pages render on the server, each with what it is for",
		|| {
			home_page = Test.visit!("visitor", "/", html)?
			home = Dom.parse(home_page.text())
			expect home.contains(Named("heading", "Join a game"))
			expect home.contains(Label("Room code"))
			expect home.contains(Named("link", "Open a room"))
			hosting = Test.visit!("visitor", "/host", html)?
			# Buttons named "Open a room for …": `roles` gives each accessible name, where a query matches a whole one.
			open_buttons = Dom.parse(hosting.text()).roles().keep_if(|each| each.role == "button" and each.name.starts_with("Open a room for"))
			expect open_buttons.len() >= 3
			nowhere = Test.visit!("visitor", "/nowhere", html)?
			expect Dom.parse(nowhere.text()).contains(Named("heading", "Nothing here"))

			code = open_room!("pages-host", "Science Snacks")?
			screen_page = Test.visit!("pages-host", "/host/${code}", html)?
			screen = Dom.parse(screen_page.text())
			expect screen.contains(Named("heading", "Join on your phone with"))
			expect screen.contains(Named("button", "Waiting for players…"))
			spelled = Str.join_with(code.to_utf8().map(|b| Str.from_utf8([b]) ?? ""), " ")
			shown = screen.get(Label("Room code: ${spelled}"))?
			expect shown.text() == code
			Ok({})
		},
	)
}

## A page, as a browser asks for one.
html : Http.Init
html = { headers: [{ name: "accept", value: "text/html" }] }

## A form as the runtime sends it once the page has hydrated (`x-rocx-submission`): the endpoint's
## result or refusal comes back as it is.
submit! : Str, Str, List({ name : Str, value : Str }) => Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])
submit! = |who, path, fields| Test.visit!(who, path, { method: Post, headers: [{ name: "accept", value: "application/json" }, { name: "x-rocx-submission", value: "1" }], body: Http.form(fields) })

## A form posted from the page at `from`, as a browser without the runtime posts it: the answer, its
## redirect not followed.
post! : Str, Str, Str, List({ name : Str, value : Str }) => Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])
post! = |who, from, path, fields| Test.visit!(who, path, { method: Post, headers: [{ name: "accept", value: "text/html,application/xhtml+xml,*/*;q=0.8" }, { name: "referer", value: "${Test.url!()}${from}" }], body: Http.form(fields), redirect: Manual })

## A form's issues, as the endpoint answers them (JSON): each field and its message.
issues : Str -> Try(List((Str, Str)), [InvalidJson(Str)])
issues = |text| {
	parsed : List({ field : Str, message : Str })
	parsed = Json.parse(text)?
	Ok(parsed.map(|issue| (issue.field, issue.message)))
}

## A new room for the set called `title`, opened by the host `who`: its code.
open_room! : Str, Str => Try(Str, [HttpErr(Str), TimedOut, TooLarge, NoSet(Str), NotOpened(U16, Str), Refused(U16, Str), Unreadable(Str), BadAnswer(Str)])
open_room! = |who, title| {
	sets = Test.send!(who, Api.get_host({}), {})?
	set = sets.find_first(|each| each.title == title).map_err(|_| NoSet(title))?
	_ = Test.visit!(who, "/host", html)?
	opened = post!(who, "/host", "/api/rooms", [{ name: "set", value: set.id.to_str() }])?
	if opened.status == 303 {
		Ok((opened.header("location") ?? "").split_on("/").last() ?? "")
	} else {
		Err(NotOpened(opened.status, opened.text()))
	}
}

## `name` joined to room `code` as the browser `who`: their player's id.
joined! : Str, Str, Str => Try(Str, [HttpErr(Str), TimedOut, TooLarge, NotJoined(U16, Str), NotAPlayer])
joined! = |who, code, name| {
	_ = Test.visit!(who, "/", html)?
	answer = post!(who, "/", "/api/join", [{ name: "code", value: code }, { name: "name", value: name }])?
	if answer.status != 303 or answer.header("location") != Ok("/play/${code}") {
		Err(NotJoined(answer.status, answer.text()))
	} else {
		seat = Test.send!(who, Api.get_rooms_code({ code: code }), {}).map_err(|_| NotAPlayer)?
		match seat.who {
			Player(id) => Ok(id)
			_ => Err(NotAPlayer)
		}
	}
}

## The first `count` events of the stream at `path`, as the browser `who` (its cookies) listens to it,
## each `{ event, data }`: read as they come, and the stream hung up on then, as a page that goes
## does.
first_events! : Str, Str, U64 => Try(List({ event : Str, data : Str }), [HttpErr(Str), TimedOut, TooLarge, Ended(Str)])
first_events! = |who, path, count| {
	jar = Test.cookies!(who)
	cookie = if (jar.is_empty()) [] else [{ name: "cookie", value: Str.join_with(jar.map(|each| "${each.name}=${each.value}"), "; ") }]
	init : Http.Init
	init = { headers: cookie.append({ name: "accept", value: "text/event-stream" }), timeout_ms: 10_000 }
	read = Http.fetch_chunks!(
		"${Test.url!()}${path}",
		init,
		[],
		|bytes, received|
			match received {
				Head(_) => Ok(bytes)
				Chunk(more) => {
					now = bytes.concat(more)
					if (parsed_events(now).len() >= count) Err(Enough(now)) else Ok(now)
				}
			},
	)
	match read {
		Err(Stopped(Enough(bytes))) => Ok(parsed_events(bytes).take_first(count))
		Ok(bytes) => Err(Ended(Str.from_utf8_lossy(bytes)))
		Err(HttpErr(why)) => Err(HttpErr(why))
		Err(TimedOut) => Err(TimedOut)
		Err(TooLarge) => Err(TooLarge)
	}
}

## The whole events in what a stream sent so far: each `event:` and its `data:` lines.
parsed_events : List(U8) -> List({ event : Str, data : Str })
parsed_events = |bytes| {
	text = Str.from_utf8_lossy(bytes)
	blocks = text.split_on("\n\n")
	# The last block is whole only when the text ends with its blank line.
	whole = blocks.drop_last(1)
	whole.keep_if(|block| !block.trim().is_empty()).map(
		|block| {
			lines = block.split_on("\n")
			event = lines.find_first(|line| line.starts_with("event:")).map_ok(|line| line.drop_prefix("event:").trim()) ?? "message"
			data = Str.join_with(lines.keep_if(|line| line.starts_with("data:")).map(|line| line.drop_prefix("data:").drop_prefix(" ")), "\n")
			{ event, data }
		},
	).keep_if(|each| !each.data.is_empty() or each.event != "message")
}
