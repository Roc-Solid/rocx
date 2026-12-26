## Board over HTTP (`rocx test examples/board`), as a browser without JavaScript and as the page's
## runtime ask it: joining, the seeded board ("launch"), moves and their ranks, taking a card to
## edit, the forms, a database that can't be read, and the rate limit on writes. The tests share one database, in this order: each
## names the cards and columns it changes. What needs a stream read as it comes (the board's
## channel, presence), requests at the same time, or a lease that runs out soon stays in
## test/http.test.mjs.
import pf.Db
import pf.Http
import pf.Test
import auth.Rules
import testing.Dom
import ../Generated/Api
import Visits
import "../migrations/0002_seed.sql" as seed : Str

Launch := [].{

	joining = Test.define(
		"someone new is sent to join, picks a name and a colour, and comes back",
		|| {
			front = Visits.page!("visitor", "/b/launch")?
			expect front.status == 303
			expect front.header("location") == Ok("/join?then=%2Fb%2Flaunch")
			people = Test.send!("visitor", Api.get_join({}), {})?
			expect people.map(|person| person.name) == ["Ada", "Bo", "Cyd"]
			page = Visits.page!("visitor", "/join?then=%2Fb%2Flaunch")?
			dom = Dom.parse(page.text())
			expect dom.contains(Named("button", "Ada"))
			# Each form sends where to go after, from the query (`use_search_params!`).
			thens = dom.all(Attr("name", "then")).keep_if(|input| input.tag() == "input" and input.attr("value") == Ok("/b/launch"))
			expect thens.len() == 4
			expect dom.contains(Label("Your name"))

			joined = Visits.post!("visitor", "/api/join", [{ name: "name", value: " Dee " }, { name: "color", value: "#0b7285" }, { name: "then", value: "/b/launch" }], "/join?then=%2Fb%2Flaunch")?
			expect joined.status == 303
			expect joined.header("location") == Ok("/b/launch")
			board = Test.send!("visitor", Api.get_b_board({ board: "launch" }), {})?
			expect board.me.name == "Dee"
			expect board.me.color == "#0b7285"
			# Who joined is a session (packages/auth): the cookie holds a random token, whose SHA-256 the
			# sessions' table keeps with the person's id. A cookie that holds an id is nobody.
			token = (Test.cookies!("visitor").find_first(|each| each.name == "board_session") ?? { name: "", value: "" }).value
			expect token.to_utf8().len() == 43
			expect token.to_utf8().all(|byte| (byte >= 'A' and byte <= 'Z') or (byte >= 'a' and byte <= 'z') or (byte >= '0' and byte <= '9') or byte == '_' or byte == '-')
			kept : List({ user_id : Str })
			kept = Db.all!("select user_id from auth_sessions where id = $1", [Text(Rules.hash(token))])?
			expect kept == [{ user_id: board.me.id }]
			forged = Test.visit!("forger", "/b/launch", { headers: [{ name: "accept", value: "text/html" }, { name: "cookie", value: "board_session=${board.me.id}" }], redirect: Manual })?
			expect forged.header("location") == Ok("/join?then=%2Fb%2Flaunch")

			# The same name, whatever its case, is the same person, in the colour picked last.
			_ = Visits.post!("again", "/api/join", [{ name: "name", value: "dee" }, { name: "color", value: "#e67700" }, { name: "then", value: "/" }], "/join")?
			again = Test.send!("again", Api.get_b_board({ board: "launch" }), {})?
			expect (again.me.id, again.me.name, again.me.color) == (board.me.id, "Dee", "#e67700")

			# Joining as someone else ends the session you had: its token is nobody's now.
			_ = Visits.post!("visitor", "/api/join", [{ name: "name", value: "Ada" }, { name: "color", value: "#c2255c" }, { name: "then", value: "/" }], "/join")?
			ada = Test.send!("visitor", Api.get_b_board({ board: "launch" }), {})?
			expect ada.me.name == "Ada"
			stale = Test.visit!("stale", "/api/b/launch/columns", { method: Post, headers: [{ name: "accept", value: "application/json" }, { name: "content-type", value: "application/json" }, { name: "cookie", value: "board_session=${token}" }], body: Http.plain_text("{\"name\":\"Stale\"}"), redirect: Manual })?
			expect stale.status == 401

			# Only this site's paths, and only the colours there are.
			elsewhere = Visits.post!("eve", "/api/join", [{ name: "name", value: "Eve" }, { name: "color", value: "#0b7285" }, { name: "then", value: "//elsewhere.example/" }], "/join")?
			expect elsewhere.header("location") == Ok("/")
			_ = Visits.page!("refused", "/join")?
			refused = Visits.post!("refused", "/api/join", [{ name: "name", value: "Eve" }, { name: "color", value: "red" }, { name: "then", value: "/" }], "/join")?
			expect refused.status == 303
			expect Visits.flash(refused) == { status: 400, body: "Pick one of the colours." }
			jar = Test.cookies!("refused")
			expect !jar.any(|each| each.name == "board_session")
			Ok({})
		},
	)

	seeded = Test.define(
		"the seeded board: three people, four columns, ten cards, and running the seed again adds nothing",
		|| {
			ada = Visits.as!("Ada")?
			board = Test.send!(ada, Api.get_b_board({ board: "launch" }), {})?
			expect board.name == "Acme Rocket Launch"
			expect board.columns.map(|column| column.name) == ["Ideas", "To do", "Doing", "Done"]
			expect board.cards.len() == 10
			expect board.people.map(|person| person.name).keep_if(|name| ["Ada", "Bo", "Cyd"].contains(name)) == ["Ada", "Bo", "Cyd"]
			pad = board.cards.find_first(|card| card.title == "Book the launch pad")?
			expect pad.checklist.map(|item| item.text) == ["Call the pad crew", "Sign the booking form", "Tell the press office"]
			expect pad.labels == ["ops", "urgent"]
			expect is_date(pad.due)

			# The seed is several statements, run again as one script.
			Db.script!(seed)?
			counts : { cards : U64, items : U64 }
			counts = Db.one!("select (select count(*) from cards) as cards, (select count(*) from checklist_items) as items", [])?
			expect counts == { cards: 10, items: 11 }
			Ok({})
		},
	)

	moves = Test.define(
		"a move puts the card between its new neighbours, writing its row alone",
		|| {
			ada = Visits.as!("Ada")?
			press_kit = Visits.card!("Press kit")?
			doing = Visits.column!("Doing")?
			to_do = Visits.column!("To do")?
			ideas = Visits.column!("Ideas")?
			others! = || {
				rows : List({ id : Str, rank : Str })
				rows = Db.all!("select cast(id as text) as id, rank from cards where id <> $1 order by id", [Text(press_kit)])?
				Ok(rows)
			}
			before = others!()?
			move! = |card, column, before_card| Test.send!(ada, Api.post_b_board_move({ board: "launch" }), { card: card, column: column, before: before_card })

			# Into another column, between two cards.
			moved = move!(press_kit, doing, Visits.card!("Rehearse the countdown")?)
			expect Visits.status(moved) == 200
			board = Test.send!(ada, Api.get_b_board({ board: "launch" }), {})?
			expect Visits.titles(board, doing) == ["Telemetry dashboard", "Press kit", "Rehearse the countdown"]
			after = others!()?
			expect after == before

			# To the top of a column, and to its end.
			pad = Visits.card!("Book the launch pad")?
			_ = move!(Visits.card!("Fix the fuel gauge rounding")?, to_do, pad)?
			_ = move!(pad, to_do, "")?
			ends = Test.send!(ada, Api.get_b_board({ board: "launch" }), {})?
			expect Visits.titles(ends, to_do) == ["Fix the fuel gauge rounding", "Weather go/no-go checklist", "Book the launch pad"]

			# Before a card that has gone to another column since: the end of the column instead.
			weather = Visits.card!("Weather go/no-go checklist")?
			_ = move!(weather, ideas, "")?
			_ = move!(press_kit, to_do, weather)?
			gone = Test.send!(ada, Api.get_b_board({ board: "launch" }), {})?
			expect Visits.titles(gone, to_do) == ["Fix the fuel gauge rounding", "Book the launch pad", "Press kit"]

			# Every rank is a rank, and no two cards in a column share one.
			ranks : List({ col : Str, rank : Str })
			ranks = Db.all!("select cast(column_id as text) as col, rank from cards", [])?
			expect ranks.all(|row| is_rank(row.rank))
			spots = ranks.map(|row| "${row.col} ${row.rank}")
			expect Set.from_list(spots).len() == spots.len()
			Ok({})
		},
	)

	impossible_moves = Test.define(
		"moves that can't be: before itself, a card or a column that isn't there, someone who hasn't joined",
		|| {
			ada = Visits.as!("Ada")?
			fuel = Visits.card!("Order the fuel")?
			done = Visits.column!("Done")?
			move! = |who, board, card, column, before| Test.send!(who, Api.post_b_board_move({ board: board }), { card: card, column: column, before: before })
			itself = move!(ada, "launch", fuel, done, fuel)
			expect itself == Err(Refused(400, "A card can't go before itself."))
			statuses = [
				Visits.status(move!(ada, "launch", "999999", done, "")),
				Visits.status(move!(ada, "launch", fuel, "999999", "")),
				Visits.status(move!(ada, "launch", "x", "y", "")),
				Visits.status(move!(ada, "elsewhere", fuel, done, "")),
				Visits.status(move!("stranger", "launch", fuel, done, "")),
			]
			expect statuses == [404, 404, 404, 404, 401]
			Ok({})
		},
	)

	late_take = Test.define(
		"a take an open card sent before it closed takes nothing, once it has let the lease go; opening it again takes it",
		|| {
			ada = Visits.as!("Ada")?
			card_id = Visits.card!("Weather go/no-go checklist")?
			card = I64.from_str(card_id) ?? 0
			take! = |token| Test.send!(ada, Api.post_b_board_cards_card_lease({ board: "launch", card: card }), { token: token })
			release! = |token| Test.send!(ada, Api.post_b_board_cards_card_lease_release({ board: "launch", card: card }), { token: token })
			leases! = || {
				board = Test.send!(ada, Api.get_b_board({ board: "launch" }), {})?
				Ok(board.leases.keep_if(|each| each.card == card_id))
			}

			# Taken, saved and closed, and the renewal the card sent before it closed comes in last.
			taken = take!("open-1")
			expect Visits.status(taken) == 200
			released = release!("open-1")
			expect released == Ok("released")
			late = take!("open-1")
			expect late == Err(Refused(409, "This card was closed."))
			none = leases!()?
			expect none.is_empty()

			# Opened and closed at once, the release in before the first take.
			early = release!("open-2")
			expect early == Ok("not yours")
			after = take!("open-2")
			expect Visits.status(after) == 409
			still = leases!()?
			expect still.is_empty()

			# Opened again: a new token, and the lease is hers.
			again = take!("open-3")
			expect Visits.status(again) == 200
			hers = leases!()?
			expect hers.len() == 1
			let_go = release!("open-3")
			expect let_go == Ok("released")
			Ok({})
		},
	)

	labels_and_checklist = Test.define(
		"labels, the checklist, archiving and deleting, each said once however often it is sent",
		|| {
			cyd = Visits.as!("Cyd")?
			card_id = Visits.card!("Rehearse the countdown")?
			card = I64.from_str(card_id) ?? 0
			at = |rest| "/api/b/launch/cards/${card_id}${rest}"
			read! = || {
				board = Test.send!(cyd, Api.get_b_board({ board: "launch" }), {})?
				board.cards.find_first(|each| each.id == card_id)
			}
			label! = |label, on| Visits.status(Test.send!(cyd, Api.post_b_board_cards_card_labels({ board: "launch", card: card }), { label: label, on: on }))
			twice = [label!("urgent", Bool.True), label!("urgent", Bool.True)]
			expect twice == [200, 200]
			labelled = read!()?
			expect labelled.labels == ["ops", "urgent"]
			_ = label!("ops", Bool.False)
			unlabelled = read!()?
			expect unlabelled.labels == ["urgent"]
			nope = label!("nope", Bool.True)
			expect nope == 400
			# A yes or no is a JSON boolean (D-038 reads a form's `on=true` by the same type).
			text = Visits.json!(cyd, at("/labels"), "{\"label\":\"urgent\",\"on\":\"true\"}")?
			expect text.status == 400
			# A card's id in the path is a number (`card : I64`, D-092): anything else is a 404 before anything runs.
			not_a_number = Visits.json!(cyd, "/api/b/launch/cards/x/labels", "{\"label\":\"urgent\",\"on\":true}")?
			expect not_a_number.status == 404

			add! = |text_of| Test.send!(cyd, Api.post_b_board_cards_card_checklist({ board: "launch", card: card }), { text: text_of })
			_ = add!("T minus ten")?
			_ = add!("Lift-off")?
			listed = read!()?
			first = listed.checklist.first()?
			second = listed.checklist.get(1)?
			for _ in [1, 2] {
				_ = Test.send!(cyd, Api.post_b_board_cards_card_checklist_tick({ board: "launch", card: card }), { item: first.id, done: Bool.True })?
			}
			_ = Test.send!(cyd, Api.post_b_board_cards_card_checklist_delete({ board: "launch", card: card }), { item: second.id })?
			ticked = read!()?
			expect ticked.checklist == [{ id: first.id, text: "T minus ten", done: Bool.True }]
			blank = add!("  ")
			expect Visits.status(blank) == 400

			save! = |fields| Test.send!(cyd, Api.post_b_board_cards_card({ board: "launch", card: card }), fields)
			untitled = save!({ title: "", description: "", assignee: "", due: "" })
			expect untitled == Err(Refused(400, "A card needs a title."))
			saves = [
				Visits.status(save!({ title: "Rehearse", description: "", assignee: "", due: "next week" })),
				Visits.status(save!({ title: "Rehearse", description: "", assignee: "999999", due: "" })),
			]
			expect saves == [400, 400]

			# Deleting is for archived cards; archived, it is off the board, and can come back.
			delete! = || Test.send!(cyd, Api.post_b_board_cards_card_delete({ board: "launch", card: card }), {})
			archive! = |archived| Test.send!(cyd, Api.post_b_board_cards_card_archive({ board: "launch", card: card }), { archived: archived })
			live = delete!()
			expect Visits.status(live) == 409
			_ = archive!(Bool.True)?
			archived = read!()?
			expect archived.archived
			_ = archive!(Bool.False)?
			restored = read!()?
			expect !restored.archived
			_ = archive!(Bool.True)?
			deleted = delete!()
			expect Visits.status(deleted) == 200
			gone = read!()
			expect gone == Err(NotFound)
			items : List({ id : I64 })
			items = Db.all!("select id from checklist_items where card_id = $1", [Int(card)])?
			expect items.is_empty()
			Ok({})
		},
	)
	without_javascript = Test.define(
		"without JavaScript: the forms post, the board is a page, and a card opens from its address",
		|| {
			bo = Visits.as!("Bo")?
			ideas = Visits.column!("Ideas")?
			paint = Visits.card!("Paint the rocket")?
			page = Visits.page!(bo, "/b/launch")?
			expect page.status == 200
			dom = Dom.parse(page.text())
			expect dom.contains(Named("heading", "Acme Rocket Launch"))
			expect dom.contains(Named("link", "Paint the rocket"))

			added = Visits.post!(bo, "/api/b/launch/cards", [{ name: "column", value: ideas }, { name: "title", value: "Mission patch" }], "/b/launch")?
			expect added.status == 303
			location = added.header("location") ?? ""
			expect location.ends_with("/b/launch")
			expect Visits.flash(added) == { status: 200, body: "\"added\"" }
			back = Visits.followed!(bo, location)?
			expect Dom.parse(back.text()).contains(Named("link", "Mission patch"))
			empty = Visits.post!(bo, "/api/b/launch/cards", [{ name: "column", value: ideas }, { name: "title", value: "" }], "/b/launch")?
			expect Visits.flash(empty) == { status: 400, body: "A card needs a title." }
			# The page it comes back to says why, in the column the card was for, and only there.
			again = Visits.followed!(bo, empty.header("location") ?? "")?
			shown = Dom.parse(again.text())
			column = shown.get(Named("region", "Ideas")).map_err(|missing| Page(missing))?
			why = column.text_of(Role("alert")).map_err(|missing| Page(missing))?
			expect why.contains("A card needs a title.")
			expect shown.count(Role("alert")) == 1
			# A plain form's yes or no, `archived=true`, is read by the endpoint's type (D-038).
			archived = Visits.post!(bo, "/api/b/launch/cards/${paint}/archive", [{ name: "archived", value: "true" }], "/b/launch")?
			expect (archived.status, Visits.flash(archived)) == (303, { status: 200, body: "\"archived\"" })
			restored = Visits.post!(bo, "/api/b/launch/cards/${paint}/archive", [{ name: "archived", value: "false" }], "/b/launch")?
			expect Visits.flash(restored) == { status: 200, body: "\"restored\"" }

			open = Visits.page!(bo, "/b/launch?card=${paint}")?
			card = Dom.parse(open.text())
			headings = card.all(Named("heading", "Paint the rocket")).map(|heading| heading.tag())
			expect headings == ["h2"]
			expect card.get(Label("Title")).map_ok(|title| title.attr("value")) == Ok(Ok("Paint the rocket"))
			expect card.contains(Named("checkbox", "Primer"))

			# A save the server refuses (a day there isn't) comes back with what was typed in the card's
			# form, and why.
			typed = [{ name: "title", value: "Paint the rocket twice" }, { name: "description", value: "A second coat." }, { name: "assignee", value: "" }, { name: "due", value: "2026-00-10" }]
			unsaved = Visits.post!(bo, "/api/b/launch/cards/${paint}", typed, "/b/launch?card=${paint}")?
			expect Visits.flash(unsaved) == { status: 400, body: "A due date looks like 2026-11-30." }
			kept_page = Visits.followed!(bo, unsaved.header("location") ?? "")?
			kept = Dom.parse(kept_page.text())
			expect kept.get(Label("Title")).map_ok(|title| title.attr("value")) == Ok(Ok("Paint the rocket twice"))
			expect kept.get(Label("Description")).map_ok(|description| description.text()) == Ok("A second coat.")

			# So does a column's name.
			unnamed = Visits.post!(bo, "/api/b/launch/columns", [{ name: "name", value: Str.repeat("x", 61) }], "/b/launch")?
			expect Visits.flash(unnamed).status == 400
			column_page = Visits.followed!(bo, unnamed.header("location") ?? "")?
			expect Dom.parse(column_page.text()).get(Label("New column")).map_ok(|name| name.attr("value")) == Ok(Ok(Str.repeat("x", 61)))

			made = Visits.post!(bo, "/api", [{ name: "name", value: "Q1 Roadmap!" }], "/")?
			expect (made.status, made.header("location")) == (303, Ok("/b/q1-roadmap"))
			roadmap = Test.send!(bo, Api.get_b_board({ board: "q1-roadmap" }), {})?
			expect roadmap.columns.map(|each| each.name) == ["To do", "Doing", "Done"]
			_ = Visits.page!(bo, "/")?
			taken = Visits.post!(bo, "/api", [{ name: "name", value: "q1 roadmap" }], "/")?
			expect Visits.flash(taken) == { status: 409, body: "There is a board called that already." }
			nowhere = Visits.page!(bo, "/b/nowhere")?
			expect nowhere.status == 404
			Ok({})
		},
	)

	unread_person = Test.define(
		"a database that can't be read for a moment is a 500, and the session is kept",
		|| {
			ada = Visits.as!("Ada")?
			Db.script!("alter table people rename to people_away")?
			page = Visits.page!(ada, "/b/launch")
			Db.script!("alter table people_away rename to people")?
			expect page.map_ok(|answer| answer.status) == Ok(500)
			after = Visits.page!(ada, "/b/launch")?
			expect after.status == 200
			Ok({})
		},
	)

	rate_limited = Test.define(
		"writes are rate limited for each person: a burst of 60, then one a second",
		|| {
			ideas = Visits.column!("Ideas")?
			_ = Visits.post!("burst", "/api/join", [{ name: "name", value: "Burst" }, { name: "color", value: "#5c940d" }, { name: "then", value: "/" }], "/join")?
			rename = Json.to_str({ column: ideas, name: "Ideas" })
			var $answers = []
			while $answers.len() < 70 {
				answer = Visits.json!("burst", "/api/b/launch/columns/rename", rename)?
				$answers = $answers.append(answer)
			}
			answers = $answers
			statuses = answers.map(|answer| answer.status)
			expect statuses.take_first(60).all(|status| status == 200)
			limited = answers.find_first(|answer| answer.status == 429)?
			wait = limited.header("retry-after") ?? ""
			expect !wait.is_empty() and wait.to_utf8().all(|byte| byte >= '0' and byte <= '9')
			expect limited.header("ratelimit-policy") == Ok("60;w=60")
			# Someone else isn't held up, and reading isn't writing.
			ada = Visits.as!("Ada")?
			hers = Visits.json!(ada, "/api/b/launch/columns/rename", rename)?
			expect hers.status == 200
			read = Test.visit!("burst", "/api/b/launch", { headers: [{ name: "accept", value: "application/json" }] })?
			expect read.status == 200
			Ok({})
		},
	)
}

## Whether `text` is a date: `2026-11-30`.
is_date : Str -> Bool
is_date = |text| {
	bytes = text.to_utf8()
	digit = |byte| byte >= '0' and byte <= '9'
	bytes.len() == 10 and bytes.fold_with_index(Bool.True, |ok, byte, i| ok and (if (i == 4 or i == 7) byte == '-' else digit(byte)))
}

## Whether `text` is a rank (Rank.roc): digits and lower-case letters, not ending in 0.
is_rank : Str -> Bool
is_rank = |text| {
	bytes = text.to_utf8()
	ok = |byte| (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'z')
	match bytes.last() {
		Ok(last) => bytes.all(ok) and last != '0'
		Err(_) => Bool.False
	}
}

expect is_date("2026-11-30")
expect !is_date("next week")
expect is_rank("i") and is_rank("0i") and !is_rank("i0") and !is_rank("") and !is_rank("I")
