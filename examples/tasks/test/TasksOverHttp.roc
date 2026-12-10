## The app over HTTP (`rocx test examples/tasks`), as people use it: pages, plain forms, the
## runtime's posts, the endpoints as JSON, and the database. Each test that changes things makes a
## list of its own first (`Browsing.new_list!`), so the tests don't lean on each other. What only a
## browser can show (the browser tests), and the server's log, stay in test/tasks.test.mjs.
import pf.Db
import pf.Test
import auth.Rules
import crypto.Uuid
import testing.Dom
import ../Generated/Api
import Browsing
import "../migrations/0002_seed.sql" as seed : Str

TasksOverHttp := [].{

	front_page = Test.define(
		"the front page shows the seeded lists, with their counts",
		|| {
			page = Browsing.page!("visitor", "/")?
			expect page.status == 200
			dom = Dom.parse(page.text())
			# Dom has no heading level: the heading named so is an <h1>.
			heading = dom.get(Named("heading", "Your team's lists"))?
			expect heading.tag() == "h1"
			cards = dom.get(Named("list", "Lists"))?
			expect cards.text().contains("Website relaunch")
			expect cards.text().contains("4 open · 1 done")
			# The layout's lists, down the side, from GET /api/team.
			_ = dom.get(Named("navigation", "Lists"))?
			_ = dom.get(Named("link", "Office move 3 open"))?
			# Its icon, an SVG in a data: URL, as the layout wrote it (Html allows one in <link href>).
			expect page.text().contains("<link rel=\"icon\" type=\"image/svg+xml\" href=\"data:image/svg+xml,%3Csvg ")
			icon = dom.all(Tag("link")).find_first(|link| link.attr("rel") == Ok("icon")) ?? Dom.parse("")
			href = icon.attr("href") ?? ""
			expect href.starts_with("data:image/svg+xml,%3Csvg ") and href.ends_with("%3C/svg%3E")
			Ok({})
		},
	)

	a_list = Test.define(
		"a list shows its tasks in order, each due day and person, and the open count",
		|| {
			page = Browsing.page!("visitor", "/lists/1")?
			expect page.status == 200
			dom = Dom.parse(page.text())
			heading = dom.get(Named("heading", "Website relaunch"))?
			expect heading.tag() == "h1"
			_ = dom.get(Text("4 open"))?
			done = dom.get(Named("checkbox", "Pick the hero photo"))?
			expect done.attr("aria-checked") == Ok("true")
			_ = dom.get(Named("img", "Jun Park"))?
			_ = dom.get(Text("Tomorrow"))?
			# Dom has no text pattern: a text that starts "Overdue · ", somewhere on the page.
			expect dom.text().contains("Overdue · ")
			# Its data is its own URL's, as JSON.
			sheet = Test.send!("visitor", Api.get_lists_id({ id: 1 }), {})?
			expect sheet.name == "Website relaunch"
			expect sheet.tasks.map(|task| task.title) == ["Write the launch announcement", "Proofread the pricing page", "Redirect the old blog URLs", "Pick the hero photo", "Check every page on a phone"]
			# A null due day or assignee (Db.Nullable) is "" in the JSON.
			expect sheet.tasks.get(4).map_ok(|task| task.assignee) == Ok("")
			expect sheet.tasks.get(3).map_ok(|task| task.due) == Ok("")
			Ok({})
		},
	)

	filters = Test.define(
		"the filters are links, and the counts beside them follow the tasks",
		|| {
			done = Browsing.titles!("filters", 1.I64, "?show=done")?
			expect done == ["Pick the hero photo"]
			open = Browsing.titles!("filters", 1.I64, "?show=open")?
			expect open.len() == 4
			page = Browsing.page!("filters", "/lists/1?show=open")?
			dom = Dom.parse(page.text())
			open_link = dom.get(Named("link", "Open 4"))?
			expect open_link.attr("aria-current") == Ok("page")
			all_link = dom.get(Named("link", "All 5"))?
			expect all_link.attr("href") == Ok("/lists/1")
			# "Mine" asks who you are, until you say.
			mine = Browsing.page!("filters", "/lists/1?show=mine")?
			_ = Dom.parse(mine.text()).get(Text("Say who you are (at the top) to see your tasks."))?
			Ok({})
		},
	)

	not_there = Test.define(
		"a list or a task that isn't there is a 404: the app's error page, as a path no page has is",
		|| {
			for path in ["/lists/999", "/lists/nope", "/tasks/999", "/tasks/nope"] {
				missing = Browsing.page!("visitor", path)?
				expect missing.status == 404
				dom = Dom.parse(missing.text())
				_ = dom.get(Named("heading", "There's nothing here"))?
				back = dom.get(Named("link", "Back to your lists"))?
				expect back.attr("href") == Ok("/")
			}
			nowhere = Browsing.page!("visitor", "/no/such/page")?
			expect nowhere.status == 404
			read = Browsing.read!("visitor", "/api/lists/999")?
			expect read.status == 404
			Ok({})
		},
	)

	adding = Test.define(
		"adding a task without JavaScript: a plain form, a 303 back, and it is on the list",
		|| {
			id = Browsing.new_list!("adding", "Groceries")?
			at = "/lists/${id.to_str()}"
			_ = Browsing.page!("adding", at)?
			added = Browsing.post!("adding", at, "/api${at}", [{ name: "title", value: "  Buy   milk " }, { name: "due", value: "2030-01-15" }, { name: "assignee", value: "mila" }])?
			expect added.status == 303
			expect Browsing.location(added).split_on("?").first() == Ok(at)
			page = Browsing.follow!("adding", added)?
			dom = Dom.parse(page.text())
			_ = dom.get(Named("checkbox", "Buy milk"))?
			# The form starts afresh: what an accepted post typed doesn't come back into it.
			box = dom.get(Label("New task"))?
			expect box.attr("value") == Ok("")
			_ = dom.get(Named("img", "Mila Novak"))?
			_ = dom.get(Text("Jan 15, 2030"))?
			row : { title : Str, due : Db.Nullable(Str), assignee : Db.Nullable(Str), done : Bool, position : I64 }
			row = Browsing.one!("select title, due, assignee, done, position from tasks where list_id = $1", [Int(id)])?
			expect row == { title: "Buy milk", due: Some("2030-01-15"), assignee: Some("mila"), done: Bool.False, position: 0 }
			# A plain form sends no key: the server makes one, a random UUID, as the page does.
			keyed : { key : Str }
			keyed = Browsing.one!("select key from tasks where list_id = $1", [Int(id)])?
			expect Uuid.is_uuid(keyed.key)
			# Left empty, the optional fields are null in the database.
			bread_id = Browsing.add_task!("adding", id, "Bread", [])?
			bread : { due : Db.Nullable(Str), assignee : Db.Nullable(Str), position : I64 }
			bread = Browsing.one!("select due, assignee, position from tasks where id = $1", [Int(bread_id)])?
			expect bread == { due: Null, assignee: Null, position: 1 }
			Ok({})
		},
	)

	refused_with_issues = Test.define(
		"a task the form refuses comes back with its issues in place, and what was typed",
		|| {
			id = Browsing.new_list!("refusals", "Refusals")?
			at = "/lists/${id.to_str()}"
			_ = Browsing.page!("refusals", at)?
			posted = Browsing.post!("refusals", at, "/api${at}", [{ name: "title", value: "   " }, { name: "due", value: "2026-02-30" }, { name: "assignee", value: "" }])?
			expect posted.status == 303
			flash = Browsing.flash(posted)?
			expect flash.status == 422
			page = Browsing.follow!("refusals", posted)?
			dom = Dom.parse(page.text())
			title = dom.get(Label("New task"))?
			expect title.attr("aria-invalid") == Ok("true")
			_ = dom.get(Text("Fill this in"))?
			due = dom.get(Label("Due"))?
			expect due.attr("value") == Ok("2026-02-30")
			expect due.attr("aria-invalid") == Ok("true")
			# And nothing was added.
			rows : List({ id : I64 })
			rows = Db.all!("select id from tasks where list_id = $1", [Int(id)])?
			expect rows.is_empty()
			# Someone not on the team is refused by the endpoint, which knows the team.
			nobody = Browsing.submit!("refusals", "/api${at}", [{ name: "title", value: "Hire someone" }, { name: "due", value: "" }, { name: "assignee", value: "zed" }])?
			expect nobody.status == 422
			expect nobody.text().contains("Choose someone on the team")
			# A form's issues are JSON, and say so (D-093).
			expect nobody.header("content-type") == Ok("application/json")
			Ok({})
		},
	)

	as_json = Test.define(
		"a task's body is checked by its form whatever it comes as (D-093): JSON is read by the same rules, and refused with the same issues, as JSON",
		|| {
			id = Browsing.new_list!("script", "From a script")?
			at = "/api/lists/${id.to_str()}"
			_ = Browsing.page!("script", "/lists/${id.to_str()}")?
			added = Browsing.json!("script", at, "{\"title\":\"  Call   the  printer \",\"due\":\"2030-03-01\"}")?
			expect added.status == 200
			task_id : I64
			task_id = added.json()?
			row : { title : Str, due : Db.Nullable(Str), assignee : Db.Nullable(Str) }
			row = Browsing.one!("select title, due, assignee from tasks where id = $1", [Int(task_id)])?
			# Trimmed and collapsed by the form's rules, an assignee left out none.
			expect row == { title: "Call the printer", due: Some("2030-03-01"), assignee: Null }
			refused = Browsing.json!("script", at, "{\"title\":\" \",\"due\":\"2030-02-30\",\"assignee\":\"mila\"}")?
			expect refused.status == 422
			expect refused.header("content-type") == Ok("application/json")
			issues : List({ field : Str, message : Str })
			issues = refused.json()?
			expect issues.map(|issue| (issue.field, issue.message)) == [("title", "Fill this in"), ("due", "Enter a date, like 2026-01-31")]
			# What a form can't say: a record inside a field is a 400, before the rules.
			nested = Browsing.json!("script", at, "{\"title\":{\"text\":\"x\"}}")?
			expect nested.status == 400
			# The new list's name is checked so too.
			unnamed = Browsing.json!("script", "/api", "{\"name\":\"  \"}")?
			expect unnamed.status == 422
			unnamed_issues : List({ field : Str, message : Str })
			unnamed_issues = unnamed.json()?
			expect unnamed_issues.map(|issue| (issue.field, issue.message)) == [("name", "Fill this in")]
			Ok({})
		},
	)

	as_the_page_adds = Test.define(
		"a task the page adds is sent as its form's fields, written by its form (D-249), with the key the page showed it by: kept, and an add sent twice adds once",
		|| {
			id = Browsing.new_list!("guessing", "Guessed")?
			_ = Browsing.page!("guessing", "/lists/${id.to_str()}")?
			key = "0b7c1e7a-3f4d-4a52-9d1e-6f0a2b3c4d5e"
			towels = { title: "  Fold   the  towels ", due: Err(Missing), assignee: Ok("jun"), key: Ok(key) }
			first = Test.send!("guessing", Api.post_lists_id({ id: id }), towels)?
			again = Test.send!("guessing", Api.post_lists_id({ id: id }), towels)?
			expect again == first
			rows : List({ id : I64, key : Str, title : Str, assignee : Db.Nullable(Str) })
			rows = Db.all!("select id, key, title, assignee from tasks where list_id = $1", [Int(id)])?
			expect rows == [{ id: first, key: key, title: "Fold the towels", assignee: Some("jun") }]
			# The list answers it with that key: the row the page guessed is the server's.
			sheet = Test.send!("guessing", Api.get_lists_id({ id: id }), {})?
			expect sheet.tasks.map(|task| task.key) == [key]
			# Refused by the same form, its fields named as the form's.
			refused = Test.send!("guessing", Api.post_lists_id({ id: id }), { title: " ", due: Err(Missing), assignee: Err(Missing), key: Ok("a1c2e3f4-0000-4000-8000-000000000001") })
			expect
				match refused {
					Err(Refused(422, why)) => why.contains("Fill this in")
					_ => Bool.False
				}
			# A key that isn't a UUID, as an old task's (`task-<id>`), is refused: it could be another
			# task's, which the add would answer in its place.
			taken = Test.send!("guessing", Api.post_lists_id({ id: id }), { ..towels, title: "Iron the shirts", key: Ok("task-${first.to_str()}") })
			expect
				match taken {
					Err(Refused(422, why)) => why.contains("Name a new task by a UUID")
					_ => Bool.False
				}
			left : List({ id : I64 })
			left = Db.all!("select id from tasks where list_id = $1", [Int(id)])?
			expect left.len() == 1
			Ok({})
		},
	)

	completing = Test.define(
		"completing a task without JavaScript: its box is a form, and the list comes back with it done",
		|| {
			id = Browsing.new_list!("chores", "Chores")?
			task = Browsing.add_task!("chores", id, "Water the plants", [])?
			from = "/lists/${id.to_str()}?show=open"
			_ = Browsing.page!("chores", from)?
			toggle = |done| [{ name: "id", value: task.to_str() }, { name: "done", value: done }]
			ticked = Browsing.post!("chores", from, "/api/tasks/toggle", toggle("true"))?
			expect ticked.status == 303
			# Back to the page it came from, filter and all.
			expect Browsing.location(ticked).split_first("?").map_ok(|parts| parts.after) == Ok("show=open")
			page = Browsing.follow!("chores", ticked)?
			_ = Dom.parse(page.text()).get(Text("All done"))?
			whole = Browsing.page!("chores", "/lists/${id.to_str()}")?
			box = Dom.parse(whole.text()).get(Named("checkbox", "Water the plants"))?
			expect box.attr("aria-checked") == Ok("true")
			# The runtime's post of the same form gets JSON, and the page stays.
			again = Browsing.submit!("chores", "/api/tasks/toggle", toggle("false"))?
			expect again.status == 200
			done : { done : Bool }
			done = Browsing.one!("select done from tasks where id = $1", [Int(task)])?
			expect done.done == Bool.False
			# A toggle says where it ends up, so sending it twice is sending it once.
			_ = Browsing.submit!("chores", "/api/tasks/toggle", toggle("false"))?
			twice : { done : Bool }
			twice = Browsing.one!("select done from tasks where id = $1", [Int(task)])?
			expect twice.done == Bool.False
			missing = Browsing.submit!("chores", "/api/tasks/toggle", [{ name: "id", value: "999999" }, { name: "done", value: "true" }])?
			expect missing.status == 404
			Ok({})
		},
	)

	moving = Test.define(
		"moving tasks: up and down with forms, anywhere as JSON, the same way the page shows it",
		|| {
			id = Browsing.new_list!("order", "Order")?
			a = Browsing.add_task!("order", id, "A", [])?
			_ = Browsing.add_task!("order", id, "B", [])?
			c = Browsing.add_task!("order", id, "C", [])?
			start = Browsing.titles!("order", id, "")?
			expect start == ["A", "B", "C"]
			# C's "Move up" button posts its place: just before B.
			at = "/lists/${id.to_str()}"
			page = Browsing.page!("order", at)?
			dom = Dom.parse(page.text())
			up = dom.get(Named("button", "Move up: C"))?
			expect up.attr("value") == Ok("1")
			top = dom.get(Named("button", "Move up: A"))?
			expect top.attr("disabled") == Ok("")
			moved = Browsing.post!("order", at, "/api/tasks/move", [{ name: "id", value: c.to_str() }, { name: "to", value: up.attr("value") ?? "" }])?
			expect moved.status == 303
			after_up = Browsing.titles!("order", id, "")?
			expect after_up == ["A", "C", "B"]
			# A drop sends the same record as JSON (an action).
			dropped = Browsing.json!("order", "/api/tasks/move", "{\"id\":${a.to_str()},\"to\":2}")?
			expect dropped.status == 200
			after_drop = Browsing.titles!("order", id, "")?
			expect after_drop == ["C", "B", "A"]
			rows : List({ title : Str, position : I64 })
			rows = Db.all!("select title, position from tasks where list_id = $1 order by position", [Int(id)])?
			expect rows == [{ title: "C", position: 0 }, { title: "B", position: 1 }, { title: "A", position: 2 }]
			Ok({})
		},
	)

	deleting = Test.define(
		"deleting: from the list, the page comes back without it; from its page, back to the list",
		|| {
			id = Browsing.new_list!("deletions", "Deletions")?
			first = Browsing.add_task!("deletions", id, "Old idea", [])?
			second = Browsing.add_task!("deletions", id, "Older idea", [])?
			removed = Browsing.submit!("deletions", "/api/tasks/delete", [{ name: "id", value: first.to_str() }])?
			list_id : I64
			list_id = removed.json()?
			expect list_id == id
			_ = Browsing.page!("deletions", "/tasks/${second.to_str()}")?
			gone = Browsing.post!("deletions", "/tasks/${second.to_str()}", "/api/tasks/delete", [{ name: "id", value: second.to_str() }])?
			expect gone.status == 303
			expect Browsing.location(gone) == "/lists/${id.to_str()}"
			back = Browsing.follow!("deletions", gone)?
			_ = Dom.parse(back.text()).get(Text("Nothing on this list yet. Add the first task below."))?
			# Gone already is no problem: a delete sent twice deletes once.
			twice = Browsing.submit!("deletions", "/api/tasks/delete", [{ name: "id", value: second.to_str() }])?
			expect twice.status == 200
			Ok({})
		},
	)

	editing = Test.define(
		"a task's page edits everything about it, and shows a refusal's issues under their fields",
		|| {
			id = Browsing.new_list!("edits", "Edits")?
			task = Browsing.add_task!("edits", id, "Plan the party", [{ name: "due", value: "2030-03-01" }, { name: "assignee", value: "jun" }])?
			at = "/tasks/${task.to_str()}"
			page = Browsing.page!("edits", at)?
			dom = Dom.parse(page.text())
			title = dom.get(Label("Title"))?
			expect title.attr("value") == Ok("Plan the party")
			due = dom.get(Label("Due"))?
			expect due.attr("value") == Ok("2030-03-01")
			jun = dom.get(Named("option", "Jun Park"))?
			expect jun.attr("selected") == Ok("")
			# Refused: back to the page, with what was typed and why.
			fields = |title_typed, notes, extra| [{ name: "title", value: title_typed }, { name: "notes", value: notes }].concat(extra)
			refused = Browsing.post!("edits", at, "/api${at}", fields("", "Cake!", [{ name: "due", value: "2030-03-01" }, { name: "assignee", value: "jun" }]))?
			expect refused.status == 303
			back = Browsing.follow!("edits", refused)?
			back_dom = Dom.parse(back.text())
			back_title = back_dom.get(Label("Title"))?
			expect back_title.attr("aria-invalid") == Ok("true")
			_ = back_dom.get(Text("Fill this in"))?
			notes = back_dom.get(Label("Notes"))?
			expect notes.text() == "Cake!"
			_ = back_dom.get(Role("alert"))?
			# Saved: the optional fields left empty are null, the box ticked is done, and back to the list.
			saved = Browsing.post!("edits", at, "/api${at}", fields("Plan the party", "Cake!", [{ name: "due", value: "" }, { name: "assignee", value: "" }, { name: "done", value: "on" }]))?
			expect saved.status == 303
			expect Browsing.location(saved) == "/lists/${id.to_str()}"
			row : { notes : Str, due : Db.Nullable(Str), assignee : Db.Nullable(Str), done : Bool }
			row = Browsing.one!("select notes, due, assignee, done from tasks where id = $1", [Int(task)])?
			expect row == { notes: "Cake!", due: Null, assignee: Null, done: Bool.True }
			# With the runtime, the redirect comes back for it to follow.
			runtime = Browsing.submit!("edits", "/api${at}", fields("Plan the party", "", [{ name: "due", value: "" }, { name: "assignee", value: "" }]))?
			expect runtime.header("x-rocx-redirect") == Ok("/lists/${id.to_str()}")
			Ok({})
		},
	)

	who_are_you = Test.define(
		"who are you: a session, your name at the top, your tasks under Mine, and new tasks yours",
		|| {
			_ = Browsing.page!("someone", "/me")?
			chosen = Browsing.post!("someone", "/me", "/api/me", [{ name: "person", value: "avery" }])?
			expect chosen.status == 303
			# The cookie holds a random token; who it is stays on the server, as the session's user
			# (packages/auth keeps the token's SHA-256: its `Rules.hash`).
			token = Browsing.session!("someone")
			expect token.to_utf8().len() == 43 and token.to_utf8().all(|c| (c >= 'A' and c <= 'Z') or (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '-' or c == '_')
			sessions : List({ user_id : Str })
			sessions = Db.all!("select user_id from auth_sessions where id = $1", [Text(Rules.hash(token))])?
			expect sessions == [{ user_id: "avery" }]
			home = Browsing.follow!("someone", chosen)?
			home_dom = Dom.parse(home.text())
			hello = home_dom.get(Named("heading", "Hello, Avery"))?
			expect hello.tag() == "h1"
			_ = home_dom.get(Named("link", "Avery Stone Avery"))?
			mine = Browsing.titles!("someone", 1.I64, "?show=mine")?
			expect mine == ["Write the launch announcement"]
			list = Browsing.page!("someone", "/lists/2")?
			avery = Dom.parse(list.text()).get(Named("option", "Avery Stone"))?
			expect avery.attr("selected") == Ok("")
			# A cookie that names someone is nobody: only a session's token says who you are.
			nobody! = |cookie| {
				page = Test.fetch!("/", { headers: [{ name: "accept", value: "text/html" }, { name: "cookie", value: cookie }], redirect: Manual })?
				Ok(Dom.parse(page.text()).contains(Named("heading", "Your team's lists")))
			}
			forged = nobody!("${Browsing.session_cookie}=avery; acme-person=avery")?
			expect forged
			# Picking someone else ends the session you had: its token is nobody's now.
			_ = Browsing.page!("someone", "/me")?
			_ = Browsing.post!("someone", "/me", "/api/me", [{ name: "person", value: "jun" }])?
			other = Browsing.session!("someone")
			expect other != token
			jun = Browsing.page!("someone", "/")?
			_ = Dom.parse(jun.text()).get(Named("heading", "Hello, Jun"))?
			stale = nobody!("${Browsing.session_cookie}=${token}")?
			expect stale
			# Someone not on the team is refused, and you stay who you were; "I'd rather not say" forgets you.
			_ = Browsing.page!("someone", "/me")?
			refused = Browsing.post!("someone", "/me", "/api/me", [{ name: "person", value: "zed" }])?
			flash = Browsing.flash(refused)?
			expect flash.status == 400
			why = Browsing.follow!("someone", refused)?
			_ = Dom.parse(why.text()).get(Text("Pick someone on the team."))?
			still = Browsing.page!("someone", "/")?
			_ = Dom.parse(still.text()).get(Named("heading", "Hello, Jun"))?
			kept = Browsing.session!("someone")
			_ = Browsing.post!("someone", "/me", "/api/me", [{ name: "person", value: "" }])?
			forgotten = Browsing.session!("someone")
			expect forgotten == ""
			ended : List({ user_id : Str })
			ended = Db.all!("select user_id from auth_sessions where id = $1", [Text(Rules.hash(kept))])?
			expect ended == []
			Ok({})
		},
	)

	seeding = Test.define(
		"seeding is idempotent: running the seed again changes nothing",
		|| {
			counts! = || {
				counted : { people : I64, lists : I64, tasks : I64 }
				counted = Browsing.one!("select (select count(*) from people) as people, (select count(*) from lists) as lists, (select count(*) from tasks) as tasks", [])?
				Ok(counted)
			}
			before = counts!()?
			# The seed is several statements, which `Db.script!` runs.
			Db.script!(seed)?
			after = counts!()?
			expect after == before
			migrations : List({ name : Str })
			migrations = Db.all!("select name from rocx_migrations where name like '0%' order by name", [])?
			expect migrations == [{ name: "0001_tables.sql" }, { name: "0002_seed.sql" }, { name: "0003_task_keys.sql" }]
			Ok({})
		},
	)
}
