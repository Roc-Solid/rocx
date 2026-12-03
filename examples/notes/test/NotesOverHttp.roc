## Notes over HTTP (`rocx test examples/notes`), as a browser without JavaScript, as the page's
## runtime and as a script with a token ask it: signing in by the mailed link (packages/auth's
## plugin: once, and not after it expires), sessions, the seed, notes through the pages' forms and
## the JSON API, search, tokens (shown once, kept as a hash, read-only, revoked), one person never
## reaching another's notes, and the limit on sign-in mail. Each test signs in people of its own,
## or Ada and Bo once for all (`Visitor.ada!`), so they don't lean on each other's order. Ten
## appends at once stay in test/http.test.mjs: a test here sends one request at a time.
import pf.Db
import pf.Test
import pf.Time
import testing.Dom
import tools.JsonValue
import crypto.Base64
import crypto.Sha256
import ../Generated/Api
import Visitor
import "../migrations/0002_seed.sql" as seed : Str

NotesOverHttp := [].{

	signed_out = Test.define(
		"signed out, a page sends you to sign in, and the API and MCP refuse",
		|| {
			page = Visitor.page!("visitor", "/notes/1?x=1")?
			expect page.status == 303
			expect page.header("location") == Ok("/sign-in?then=%2Fnotes%2F1%3Fx%3D1")
			api = Visitor.json!("visitor", Get, "/api/notes", "")?
			expect api.status == 401
			expect (api.header("www-authenticate") ?? "").starts_with("Bearer")
			mcp = Visitor.json!("visitor", Post, "/mcp", "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}")?
			expect mcp.status == 401
			# A cookie the server didn't make is no session, however much it looks like one (a token's
			# shape: 43 characters of Base64 for URLs).
			forged = "${Visitor.session_cookie}=${Base64.url_encode("a forged session token, 32 bytes".to_utf8())}"
			forger = Test.fetch!("/", { headers: [{ name: "accept", value: "text/html" }, { name: "cookie", value: forged }], redirect: Manual })?
			expect forger.status == 303
			Ok({})
		},
	)

	signing_in = Test.define(
		"signing in: the form, the mailed link, a button that uses it, and back where you were going",
		|| {
			page = Visitor.page!("cyd", "/sign-in?then=%2Fsettings")?
			dom = Dom.parse(page.text())
			_ = dom.get(Named("heading", "Sign in"))?
			_ = dom.get(Label("Email address"))?
			before = Visitor.mail!()?.len()

			# Without JavaScript: the form posts, and comes back to the page, which says where the link went.
			asked = Visitor.post!("cyd", "/sign-in?then=%2Fsettings", "/api/sign-in", [{ name: "email", value: "  Cyd@Example.com " }, { name: "then", value: "/settings" }])?
			expect asked.status == 303
			flash = Visitor.flash(asked)?
			expect flash.status == 200
			sent : { sent : Str }
			sent = Json.parse(flash.body)?
			expect sent == { sent: "cyd@example.com" }
			inbox = Visitor.follow!("cyd", asked)?
			_ = Dom.parse(inbox.text()).get(Named("heading", "Check your inbox"))?

			# The mail has one link, to the public URL; opening it signs nobody in by itself. (No
			# PUBLIC_URL is set under rocx test: the public URL is where the server listens.)
			link = Visitor.mailed_link!("cyd@example.com", before)?
			landing = Visitor.page!("cyd", link)?
			expect landing.status == 200
			_ = Dom.parse(landing.text()).get(Text("cyd@example.com"))?
			not_yet = Visitor.signed_in!("cyd")
			expect !not_yet

			# The button does (a plain form, posting to packages/auth's /auth/link), and goes on to where
			# the person was going.
			token = Visitor.token_of(link)
			used = Visitor.post!("cyd", link, "/auth/link", [{ name: "token", value: token }])?
			expect used.status == 303
			expect used.header("location") == Ok("/settings")
			cookie = used.headers.find_first(|each| each.name == "set-cookie" and each.value.starts_with("${Visitor.session_cookie}=")).map_ok(|each| each.value) ?? ""
			for part in ["${Visitor.session_cookie}=", "Max-Age=2592000", "HttpOnly", "SameSite=Lax"] {
				expect cookie.contains(part)
			}
			settings = Test.send!("cyd", Api.get_settings({}), {})?
			expect settings.email == "cyd@example.com"

			# Someone new starts with a note of welcome.
			home = Test.send!("cyd", Api.get_api({}), {})?
			expect home.notes.map(|note| note.title) == ["Welcome to Notes"]

			# The database keeps no token itself: the session's row has its hash, and the link, used, is gone.
			session = Visitor.session!("cyd")
			rows : List({ id : Str })
			rows = Db.all!("select id from auth_sessions", [])?
			sessions = rows.map(|row| row.id)
			expect sessions.contains(Visitor.kept(session)) and !sessions.contains(session)
			links = Visitor.count!("select count(*) as n from auth_links where email = 'cyd@example.com'", [])?
			expect links == 0
			people = Visitor.count!("select count(*) as n from people where email = 'cyd@example.com'", [])?
			expect people == 1
			Ok({})
		},
	)

	link_once = Test.define(
		"a link works once: used again, or by someone else, it is refused",
		|| {
			before = Visitor.mail!()?.len()
			_ = Visitor.page!("dee", "/sign-in")?
			_ = Visitor.post!("dee", "/sign-in", "/api/sign-in", [{ name: "email", value: "dee@example.com" }, { name: "then", value: "/" }])?
			link = Visitor.mailed_link!("dee@example.com", before)?
			token = Visitor.token_of(link)
			first = Visitor.post!("dee", link, "/auth/link", [{ name: "token", value: token }])?
			expect first.status == 303

			page = Visitor.page!("dee-again", link)?
			_ = Dom.parse(page.text()).get(Named("heading", "This link has expired"))?
			# The page's endpoint says so (410), and the plugin sends the button's post back to the
			# sign-in page, which says why.
			read = Visitor.json!("dee-again", Get, "/api/sign-in/link?token=${token}", "")?
			expect read.status == 410
			reused = Visitor.post!("dee-again", link, "/auth/link", [{ name: "token", value: token }])?
			expect reused.status == 303
			expect reused.header("location") == Ok(Visitor.link_refused)
			signed_in = Visitor.signed_in!("dee-again")
			expect !signed_in
			back = Visitor.follow!("dee-again", reused)?
			said = Dom.parse(back.text()).text_of(Role("alert"))?
			expect said == "That sign-in link has been used or has expired. Ask for another."
			# A token never mailed, or not a token at all.
			for made in [Str.repeat("x", 43), ""] {
				refused = Visitor.post!("dee-again", link, "/auth/link", [{ name: "token", value: made }])?
				expect (refused.status, refused.header("location")) == (303, Ok(Visitor.link_refused))
			}
			still_out = Visitor.signed_in!("dee-again")
			expect !still_out
			Ok({})
		},
	)

	link_expires = Test.define(
		"a link expires: past its time it signs nobody in",
		|| {
			before = Visitor.mail!()?.len()
			_ = Visitor.page!("eve", "/sign-in")?
			_ = Visitor.post!("eve", "/sign-in", "/api/sign-in", [{ name: "email", value: "eve@example.com" }, { name: "then", value: "/" }])?
			link = Visitor.mailed_link!("eve@example.com", before)?
			query = link.split_first("?").map_ok(|parts| parts.after) ?? ""
			read = Visitor.read!("eve", "/api/sign-in/link?${query}")?
			whose : { email : Str }
			whose = read.json()?
			expect whose.email == "eve@example.com"
			# Its time up: aged in the database, rather than waited out (a link lasts 15 minutes).
			_ = Db.run!("update auth_links set expires_at = 0 where id = $1", [Text(Visitor.kept(Visitor.token_of(link)))])?
			page = Visitor.page!("eve", link)?
			_ = Dom.parse(page.text()).get(Named("heading", "This link has expired"))?
			used = Visitor.post!("eve", link, "/auth/link", [{ name: "token", value: Visitor.token_of(link) }])?
			expect (used.status, used.header("location")) == (303, Ok(Visitor.link_refused))
			signed_in = Visitor.signed_in!("eve")
			expect !signed_in
			Ok({})
		},
	)

	sign_in_failed = Test.define(
		"a sign-in that didn't work comes back to the sign-in page, which says why",
		|| {
			for (query, why) in [
				("error=link", "That sign-in link has been used or has expired. Ask for another."),
				("error=refused&reason=Not%20this%20one.", "Not this one."),
				("error=unavailable", "Signing in didn't work just now. Try again in a minute."),
			] {
				page = Visitor.page!("visitor", "/sign-in?${query}")?
				said = Dom.parse(page.text()).text_of(Role("alert"))?
				expect said == why
			}
			plain = Visitor.page!("visitor", "/sign-in")?
			expect !Dom.parse(plain.text()).contains(Role("alert"))

			# A session whose person isn't there is ended, and the browser sent to sign in.
			token = Base64.url_encode("a session token nobody was given".to_utf8())
			now = Time.now_millis!()
			_ = Db.run!("insert into auth_sessions (id, user_id, created_at, expires_at) values ($1, $2, $3, $4)", [Text(Visitor.kept(token)), Text("99999999"), Int(now), Int(now + 3_600_000)])?
			page = Test.fetch!("/", { headers: [{ name: "accept", value: "text/html" }, { name: "cookie", value: "${Visitor.session_cookie}=${token}" }], redirect: Manual })?
			expect (page.status, page.header("location")) == (303, Ok("/sign-in?then=%2F"))
			# Its cookie let go of (Test.fetch! keeps no cookies: the answer's set-cookie says so).
			ended = page.headers.any(|each| each.name == "set-cookie" and each.value.starts_with("${Visitor.session_cookie}=") and (each.value.starts_with("${Visitor.session_cookie}=;") or each.value.contains("Max-Age=0")))
			expect ended
			left = Visitor.count!("select count(*) as n from auth_sessions where id = $1", [Text(Visitor.kept(token))])?
			expect left == 0
			Ok({})
		},
	)

	not_an_address = Test.define(
		"an address that isn't one is refused, and nothing is mailed",
		|| {
			before = Visitor.mail!()?.len()
			_ = Visitor.page!("visitor", "/sign-in")?
			posted = Visitor.post!("visitor", "/sign-in", "/api/sign-in", [{ name: "email", value: "not an address" }, { name: "then", value: "/" }])?
			flash = Visitor.flash(posted)?
			expect (flash.status, flash.body) == (400, "That doesn't look like an email address.")
			after = Visitor.mail!()?.len()
			expect after == before
			Ok({})
		},
	)

	signing_out = Test.define(
		"signing out, and signing out everywhere",
		|| {
			Visitor.sign_in!("fay-here", "fay@example.com")?
			Visitor.sign_in!("fay-there", "fay@example.com")?
			here = Visitor.page!("fay-here", "/")?
			expect here.status == 200

			# The bar's button: a plain form to packages/auth's route, on to the sign-in page.
			out = Visitor.post!("fay-here", "/", "/auth/sign-out", [{ name: "then", value: "/sign-in" }])?
			expect out.status == 303
			expect out.header("location") == Ok("/sign-in")
			still = Visitor.signed_in!("fay-here")
			expect !still
			# Signing out here leaves the other browser signed in.
			there = Visitor.page!("fay-there", "/")?
			expect there.status == 200

			Visitor.sign_in!("fay-elsewhere", "fay@example.com")?
			_ = Visitor.page!("fay-elsewhere", "/settings")?
			everywhere = Visitor.post!("fay-elsewhere", "/settings", "/api/settings/everywhere", [])?
			expect everywhere.status == 303
			# Every browser is signed out.
			gone = Visitor.page!("fay-there", "/")?
			expect gone.status == 303
			# Signing in again works.
			Visitor.sign_in!("fay-again", "fay@example.com")?
			again = Visitor.page!("fay-again", "/")?
			expect again.status == 200
			Ok({})
		},
	)

	the_seed = Test.define(
		"the seed: Ada's notes, pinned first, and running it again adds nothing",
		|| {
			Visitor.ada!()?
			home = Test.send!("ada", Api.get_api({}), {})?
			expect home.email == "ada@example.com"
			expect home.notes.take_first(2).map(|note| (note.title, note.pinned)) == [("Trip to the coast", Bool.True), ("Launch week plan", Bool.True)]
			expect home.notes.len() == 7
			expect home.tags.take_first(2) == [{ name: "rocket", count: 2 }, { name: "work", count: 2 }]
			archived = Visitor.titles!("ada", "/api?archived=true")?
			expect archived == ["Old flat: things to sort"]
			rocket = Visitor.titles!("ada", "/api?tag=rocket")?
			expect rocket == ["Launch week plan", "Countdown script"]

			# The seed is several statements, which `Db.script!` runs.
			Db.script!(seed)?
			counts : { people : I64, notes : I64 }
			counts = Visitor.one!("select (select count(*) from people where email in ('ada@example.com', 'bo@example.com')) as people, (select count(*) from notes n join people p on p.id = n.person_id where p.email = 'ada@example.com') as notes", [])?
			expect counts == { people: 2, notes: 8 }
			Ok({})
		},
	)

	note_through_forms = Test.define(
		"a note through the pages' forms, without JavaScript: written, refused, edited, pinned, archived, deleted",
		|| {
			Visitor.ada!()?
			form = |title, body, tags| [{ name: "title", value: title }, { name: "body", value: body }, { name: "tags", value: tags }]
			_ = Visitor.page!("ada", "/new")?
			refused = Visitor.post!("ada", "/new", "/api/new", form("  ", "x", ""))?
			expect refused.status == 303
			why = Visitor.flash(refused)?
			expect (why.status, why.body) == (400, "A note needs a title.")
			tags = Visitor.post!("ada", "/new", "/api/new", form("Tags", "", "two words!"))?
			bad_tags = Visitor.flash(tags)?
			expect bad_tags.status == 400

			made = Visitor.post!("ada", "/new", "/api/new", form("Garden plan", "Plant **tulips** in October.", "Home, garden #spring"))?
			expect made.status == 303
			location = made.header("location") ?? ""
			id = I64.from_str(location.split_on("/").last() ?? "") ?? 0
			expect location == "/notes/${id.to_str()}"
			page = Visitor.follow!("ada", made)?
			dom = Dom.parse(page.text())
			# Dom has no heading level: the heading named so is an <h1>.
			heading = dom.get(Named("heading", "Garden plan"))?
			expect heading.tag() == "h1"
			tulips = dom.get(Text("tulips"))?
			expect tulips.tag() == "strong"
			note = Test.send!("ada", Api.get_notes_id({ id: id }), {})?
			expect (note.body, note.tags, note.pinned, note.archived) == ("Plant **tulips** in October.", ["home", "garden", "spring"], Bool.False, Bool.False)

			editor = Visitor.page!("ada", "/notes/${id.to_str()}/edit")?
			tags_box = Dom.parse(editor.text()).get(Label("Tags"))?
			expect tags_box.attr("value") == Ok("home, garden, spring")
			saved = Visitor.post!("ada", "/notes/${id.to_str()}/edit", "/api/notes/${id.to_str()}/edit", form("Garden plan", "Plant tulips in October.\n\n- [ ] Buy bulbs", "home"))?
			expect saved.header("location") == Ok("/notes/${id.to_str()}")
			edited = Test.send!("ada", Api.get_notes_id({ id: id }), {})?
			expect (edited.body, edited.tags) == ("Plant tulips in October.\n\n- [ ] Buy bulbs", ["home"])

			# The note's buttons: each comes back to its page.
			at = "/notes/${id.to_str()}"
			action = |name| [{ name: "action", value: name }]
			_ = Visitor.page!("ada", at)?
			pinned = Visitor.post!("ada", at, "/api/notes/${id.to_str()}", action("pin"))?
			expect pinned.status == 303
			pin_flash = Visitor.flash(pinned)?
			expect pin_flash.status == 200
			first = Visitor.titles!("ada", "/api")?
			expect first.first() == Ok("Garden plan")
			delete_first = Visitor.post!("ada", at, "/api/notes/${id.to_str()}", action("delete"))?
			expect delete_first.status == 303
			not_yet = Visitor.flash(delete_first)?
			expect (not_yet.status, not_yet.body) == (409, "Archive a note before deleting it.")
			_ = Visitor.post!("ada", at, "/api/notes/${id.to_str()}", action("archive"))?
			archived = Test.send!("ada", Api.get_notes_id({ id: id }), {})?
			# An archived note isn't pinned.
			expect (archived.archived, archived.pinned) == (Bool.True, Bool.False)
			listed = Test.send!("ada", Api.get_api({}), {})?
			expect !listed.notes.any(|each| each.id == id)
			in_archive = Visitor.read!("ada", "/api?archived=true")?
			archive : { notes : List({ id : I64 }) }
			archive = in_archive.json()?
			expect archive.notes.any(|each| each.id == id)

			# With the runtime, a button's form gets the note back, and the page stays.
			restored = Visitor.submit!("ada", "/api/notes/${id.to_str()}", action("restore"))?
			expect restored.status == 200
			back : { archived : Bool }
			back = restored.json()?
			expect back.archived == Bool.False
			_ = Visitor.submit!("ada", "/api/notes/${id.to_str()}", action("archive"))?
			gone = Visitor.post!("ada", at, "/api/notes/${id.to_str()}", action("delete"))?
			expect gone.header("location") == Ok("/?archived=true")
			missing = Visitor.page!("ada", at)?
			expect missing.status == 404
			Ok({})
		},
	)

	search = Test.define(
		"search: words, phrases, -without, #tags, the matches marked, archived notes too",
		|| {
			Visitor.ada!()?
			titles = |found| found.map(|note| note.title)
			quoted = |note| note.snippet.map(|piece| piece.text) |> Str.join_with("")

			launch = Test.send!("ada", Api.post_search({}), { query: "launch" })?
			expect titles(launch) == ["Launch week plan", "One-to-one with Bo"]
			second = launch.get(1)?
			expect second.snippet.keep_if(|piece| piece.hit).map(|piece| piece.text) == ["launch"]
			expect quoted(second).contains("How the launch rehearsal")

			# Stemming: "rehearsals" finds "rehearsal".
			for (query, found) in [
				("rehearsals", ["One-to-one with Bo"]),
				("\"stretch and folds\"", ["Sourdough schedule"]),
				("launch -rehearsal", ["Launch week plan"]),
				("launch #meetings", ["One-to-one with Bo"]),
				("#kitchen", ["Sourdough schedule"]),
			] {
				answer = Test.send!("ada", Api.post_search({}), { query: query })?
				expect titles(answer) == found
			}
			archived = Test.send!("ada", Api.post_search({}), { query: "deposit" })?
			expect archived.map(|note| (note.title, note.archived)) == [("Old flat: things to sort", Bool.True)]
			nothing = Test.send!("ada", Api.post_search({}), { query: "zeppelin" })?
			expect nothing.is_empty()
			# Markdown's marks aren't in what is quoted.
			radios = Test.send!("ada", Api.post_search({}), { query: "radios" })?
			radio = radios.first()?
			expect !quoted(radio).contains("- [")

			# The page: the search box keeps the words, and each match is marked.
			page = Visitor.page!("ada", "/?q=launch")?
			dom = Dom.parse(page.text())
			box = dom.get(Named("searchbox", "Search your notes"))?
			expect box.attr("value") == Ok("launch")
			expect dom.all(Tag("mark")).any(|mark| mark.text() == "launch")
			status = dom.text_of(Role("status"))?
			expect status == "2 notes for “launch”"
			none = Visitor.page!("ada", "/?q=zeppelin")?
			_ = Dom.parse(none.text()).get(Text("Nothing matches “zeppelin”."))?
			Ok({})
		},
	)

	json_api = Test.define(
		"the JSON API, with a personal access token: every operation, and what is refused",
		|| {
			Visitor.ada!()?
			token = Visitor.make_token!("ada", "Script", Bool.True)?
			expect Visitor.is_token(token)
			api! = |method, path, body| Visitor.bearer!(token, method, path, body)
			me_answer = api!(Get, "/api/me", "")?
			me : { email : Str, read_only : Bool }
			me = me_answer.json()?
			expect me == { email: "ada@example.com", read_only: Bool.False }

			made = api!(Post, "/api/notes", "{\"title\":\"From a script\",\"body\":\"One\",\"tags\":[\"Scripts\"]}")?
			expect made.status == 200
			note : { id : I64, title : Str, tags : List(Str) }
			note = made.json()?
			id = note.id
			at = "/api/notes/${id.to_str()}"
			expect (note.title, note.tags) == ("From a script", ["scripts"])
			read = api!(Get, at, "")?
			one : { body : Str }
			one = read.json()?
			expect one.body == "One"

			appended = api!(Post, "${at}/append", "{\"text\":\"Two\"}")?
			two : { body : Str }
			two = appended.json()?
			expect two.body == "One\n\nTwo"
			# Ten appends at once, each landing: test/http.test.mjs (a test here sends one at a time).

			tagged = api!(Put, "${at}/tags", "{\"tags\":[\"a\",\"#B\",\"a\"]}")?
			tags : { tags : List(Str) }
			tags = tagged.json()?
			expect tags.tags == ["a", "b"]
			archiving = api!(Put, "${at}/archived", "{\"archived\":true}")?
			archived : { archived : Bool }
			archived = archiving.json()?
			expect archived.archived
			for path in ["/api/notes?archived=true", "/api/notes?tag=a&tag=b&archived=true"] {
				listed = api!(Get, path, "")?
				notes : List({ id : I64 })
				notes = listed.json()?
				expect notes.any(|each| each.id == id)
			}
			replacing = api!(Put, at, "{\"title\":\"Renamed\",\"body\":\"Fresh\",\"tags\":[]}")?
			replaced : { title : Str, body : Str, tags : List(Str) }
			replaced = replacing.json()?
			expect replaced == { title: "Renamed", body: "Fresh", tags: [] }

			# What is refused, and why.
			refused! = |method, path, body| api!(method, path, body).map_ok(|answer| (answer.status, answer.text()))
			untitled = refused!(Post, "/api/notes", "{\"title\":\"\",\"body\":\"\",\"tags\":[]}")?
			expect untitled == (400, "A note needs a title.")
			long = refused!(Post, "/api/notes", "{\"title\":\"${Str.repeat("x", 201)}\",\"body\":\"\",\"tags\":[]}")?
			expect long == (400, "A title is 200 characters at most.")
			blank = refused!(Post, "${at}/append", "{\"text\":\"  \"}")?
			expect blank == (400, "There is nothing to add.")
			spaced = refused!(Put, "${at}/tags", "{\"tags\":[\"no spaces please\"]}")?
			expect spaced.0 == 400
			# Every field is asked for.
			no_body = refused!(Post, "/api/notes", "{\"title\":\"No body\"}")?
			expect no_body.0 == 400
			for path in ["/api/notes/99999999", "/api/notes/abc"] {
				missing = refused!(Get, path, "")?
				expect missing.0 == 404
			}

			# Deleting takes two steps in the API too: an archived note only.
			brought_back = refused!(Put, "${at}/archived", "{\"archived\":false}")?
			expect brought_back.0 == 200
			first_delete = refused!(Delete, at, "")?
			expect first_delete == (409, "Archive a note before deleting it.")
			still_there = refused!(Get, at, "")?
			expect still_there.0 == 200
			_ = api!(Put, "${at}/archived", "{\"archived\":true}")?
			deleting = api!(Delete, at, "")?
			deleted : { deleted : I64 }
			deleted = deleting.json()?
			expect deleted == { deleted: id }
			after = refused!(Get, at, "")?
			expect after.0 == 404

			# A token that isn't one, or one revoked.
			nope = Visitor.bearer!("acme_pat_nope", Get, "/api/me", "")?
			expect nope.status == 401
			last = if (token.ends_with("A")) "B" else "A"
			changed = Visitor.bearer!(Visitor.with_last(token, last), Get, "/api/me", "")?
			expect changed.status == 401
			Ok({})
		},
	)

	tokens = Test.define(
		"tokens: shown once, kept only as a hash, listed with their last use, read-only, revoked",
		|| {
			Visitor.ada!()?
			token = Visitor.make_token!("ada", "Reader", Bool.False)?
			hash = Sha256.hex(token.to_utf8())
			row : { name : Str, hash : Str, hint : Str, read_only : Bool }
			row = Visitor.one!("select name, hash, hint, read_only from tokens where hash = $1", [Text(hash)])?
			hint = Str.from_utf8_lossy(token.to_utf8().take_last(4))
			expect row == { name: "Reader", hash, hint, read_only: Bool.True }
			# No token is in the database: none of its text columns holds the token's secret part.
			everything : List({ name : Str, hash : Str, hint : Str, created : Str, used : Str })
			everything = Db.all!("select name, hash, hint, cast(created_at as text) as created, coalesce(cast(last_used_at as text), '') as used from tokens", [])?
			secret = Str.from_utf8_lossy(token.drop_prefix("acme_pat_").to_utf8().drop_last(4))
			expect !Json.to_str(everything).contains(secret)

			reader_of! = || {
				settings = Test.send!("ada", Api.get_settings({}), {})?
				Ok((settings, settings.tokens.find_first(|each| each.name == "Reader").map_err(|_| NoToken("Reader"))))
			}
			(settings, first) = reader_of!()?
			listed = first?
			expect (listed.read_only, listed.last_used, listed.hint) == (Bool.True, "", hint)
			# The list never has the token.
			expect !Json.to_str(settings).contains(token)

			# Read-only: it reads, and every write is refused, saying why.
			reads = Visitor.bearer!(token, Get, "/api/notes", "")?
			notes : List({ id : I64 })
			notes = reads.json()?
			expect !notes.is_empty()
			write = Visitor.bearer!(token, Post, "/api/notes", "{\"title\":\"Nope\",\"body\":\"\",\"tags\":[]}")?
			expect (write.status, write.text()) == (403, "This token can only read. Make one that may write in Settings.")
			shed = Visitor.id_of(Visitor.note_ids!("ada@example.com")?, "Shed ideas")
			append = Visitor.bearer!(token, Post, "/api/notes/${shed.to_str()}/append", "{\"text\":\"x\"}")?
			expect append.status == 403
			delete = Visitor.bearer!(token, Delete, "/api/notes/${shed.to_str()}", "")?
			expect delete.status == 403

			(_, used) = reader_of!()?
			used_listed = used?
			stamp = used_listed.last_used.to_utf8()
			expect stamp.len() > 11 and stamp.get(4) == Ok('-') and stamp.get(7) == Ok('-') and stamp.get(10) == Ok('T')
			page = Visitor.page!("ada", "/settings")?
			_ = Dom.parse(page.text()).get(Named("button", "Revoke Reader"))?

			# Without JavaScript, a new token comes back to the page in its flash, and is shown there once.
			shown = Visitor.post!("ada", "/settings", "/api/settings", [{ name: "name", value: "Laptop" }, { name: "write", value: "on" }])?
			expect shown.status == 303
			flash = Visitor.flash(shown)?
			fresh_made : { token : Str }
			fresh_made = Json.parse(flash.body)?
			fresh = fresh_made.token
			landed = Visitor.follow!("ada", shown)?
			box = Dom.parse(landed.text()).get(Label("Your new token"))?
			expect box.attr("value") == Ok(fresh)
			# Once only: the next page hasn't it.
			next = Visitor.page!("ada", "/settings")?
			expect !next.text().contains(fresh)
			unnamed = Visitor.post!("ada", "/settings", "/api/settings", [{ name: "name", value: " " }])?
			unnamed_flash = Visitor.flash(unnamed)?
			expect (unnamed_flash.status, unnamed_flash.body) == (400, "Give the token a name, to know it by later.")

			# Revoked: gone, and refused from then on.
			_ = Visitor.page!("ada", "/settings")?
			(_, to_revoke) = reader_of!()?
			id = to_revoke?.id
			revoked = Visitor.post!("ada", "/settings", "/api/settings/revoke", [{ name: "id", value: id.to_str() }])?
			expect revoked.status == 303
			refused = Visitor.bearer!(token, Get, "/api/notes", "")?
			expect refused.status == 401
			(after, _) = reader_of!()?
			expect !after.tokens.any(|each| each.name == "Reader")
			Ok({})
		},
	)

	isolation = Test.define(
		"one person never reaches another's notes: not on a page, not in the API, not with a token",
		|| {
			Visitor.ada!()?
			Visitor.bo!()?
			theirs = Visitor.id_of(Visitor.note_ids!("bo@example.com")?, "Telemetry dashboard")
			at = "/api/notes/${theirs.to_str()}"

			# Pages and their endpoints: as if the note weren't there.
			for path in ["/notes/${theirs.to_str()}", "/notes/${theirs.to_str()}/edit", "/notes/99999999", "/notes/99999999/edit"] {
				missing = Visitor.page!("ada", path)?
				expect missing.status == 404
				dom = Dom.parse(missing.text())
				_ = dom.get(Named("heading", "There's no page here"))?
				_ = dom.get(Text("The note may have been deleted, or the address is wrong."))?
			}
			read = Test.send!("ada", Api.get_notes_id({ id: theirs }), {})
			refused =
				match read {
					Err(Refused(status, _)) => status
					_ => 0
				}
			expect refused == 404
			_ = Visitor.page!("ada", "/")?
			archived = Visitor.post!("ada", "/", at, [{ name: "action", value: "archive" }])?
			archived_flash = Visitor.flash(archived)?
			expect archived_flash.status == 404
			edited = Visitor.post!("ada", "/", "${at}/edit", [{ name: "title", value: "Mine now" }, { name: "body", value: "" }, { name: "tags", value: "" }])?
			edited_flash = Visitor.flash(edited)?
			expect edited_flash.status == 404
			home = Test.send!("ada", Api.get_api({}), {})?
			expect !home.notes.any(|note| note.id == theirs)

			# Search: Ada's own note mentions the telemetry dashboard; Bo's isn't found.
			found = Test.send!("ada", Api.post_search({}), { query: "telemetry" })?
			expect found.map(|note| note.title) == ["One-to-one with Bo"]
			expect !home.tags.any(|tag| tag.name == "climbing")

			# The API, with Ada's token.
			token = Visitor.make_token!("ada", "Isolation", Bool.True)?
			for (method, path, body) in [
				(Get, at, ""),
				(Put, at, "{\"title\":\"x\",\"body\":\"\",\"tags\":[]}"),
				(Delete, at, ""),
				(Post, "${at}/append", "{\"text\":\"hi\"}"),
				(Put, "${at}/tags", "{\"tags\":[]}"),
				(Put, "${at}/archived", "{\"archived\":true}"),
			] {
				answer = Visitor.bearer!(token, method, path, body)?
				expect answer.status == 404
			}
			# Nor one of Bo's tokens.
			bos_token = Visitor.make_token!("bo", "Bo's", Bool.True)?
			bos_row : { id : I64 }
			bos_row = Visitor.one!("select id from tokens where hash = $1", [Text(Sha256.hex(bos_token.to_utf8()))])?
			_ = Visitor.page!("ada", "/settings")?
			revoke = Visitor.post!("ada", "/settings", "/api/settings/revoke", [{ name: "id", value: bos_row.id.to_str() }])?
			revoke_flash = Visitor.flash(revoke)?
			expect revoke_flash.status == 404
			bos_me = Visitor.bearer!(bos_token, Get, "/api/me", "")?
			me : { email : Str }
			me = bos_me.json()?
			expect me.email == "bo@example.com"

			# Bo's note is as it was.
			row : { title : Str, body : Str, archived : Bool }
			row = Visitor.one!("select title, body, archived from notes where id = $1", [Int(theirs)])?
			expect (row.title, row.archived) == ("Telemetry dashboard", Bool.False)
			expect !row.body.contains("hi")
			Ok({})
		},
	)

	openapi = Test.define(
		"the JSON API's OpenAPI document, and Scalar to read it",
		|| {
			answer = Visitor.read!("visitor", "/openapi.json")?
			expect answer.status == 200
			document = JsonValue.parse(answer.text())?
			paths = document.get("paths")?
			for path in ["/api/notes", "/api/notes/{id}", "/api/notes/{id}/append", "/api/notes/{id}/tags", "/api/notes/{id}/archived", "/api/search", "/api/me"] {
				expect paths.get(path).is_ok()
			}
			description = paths.get("/api/search")?.get("post")?.get("description")?.to_text()?
			expect description.contains("best first")
			page = Visitor.page!("visitor", "/openapi.html")?
			expect page.status == 200
			# guard's CSP would refuse Scalar. Under --dev (rocx test's) guard sends it report-only, so
			# that is the header to look for.
			csp = "content-security-policy-report-only"
			expect page.header(csp) == Err(Missing)
			sign_in = Visitor.page!("visitor", "/sign-in")?
			expect sign_in.header(csp).is_ok()
			Ok({})
		},
	)

	mail_limit = Test.define(
		"sign-in mail is limited for each address: five, then a refusal (a plain form's on its page)",
		|| {
			_ = Visitor.page!("gus", "/sign-in")?
			ask = |email| [{ name: "email", value: email }, { name: "then", value: "/" }]
			for _ in [1, 2, 3, 4, 5] {
				sent = Visitor.submit!("gus", "/api/sign-in", ask("gus@example.com"))?
				expect sent.status == 200
			}
			limited = Visitor.submit!("gus", "/api/sign-in", ask("GUS@example.com"))?
			expect limited.status == 429
			expect (limited.header("retry-after") ?? "").to_utf8().all(|c| c >= '0' and c <= '9') and limited.header("retry-after").is_ok()
			# Without JavaScript the form goes back to its page, as any refusal does: the 429 and when to
			# try again under the form, the address typed still in it.
			_ = Visitor.page!("gus", "/sign-in")?
			posted = Visitor.post!("gus", "/sign-in", "/api/sign-in", ask("gus@example.com"))?
			expect posted.status == 303
			flash = Visitor.flash(posted)?
			expect flash.status == 429
			back = Visitor.follow!("gus", posted)?
			dom = Dom.parse(back.text())
			alert = dom.text_of(Role("alert"))?
			seconds = alert.drop_prefix("Too many requests: try again in ").drop_suffix(" s.")
			expect alert.starts_with("Too many requests: try again in ") and alert.ends_with(" s.") and U64.from_str(seconds).is_ok()
			box = dom.get(Label("Email address"))?
			expect box.attr("value") == Ok("gus@example.com")
			# Another address isn't counted with it.
			hal = Visitor.submit!("gus", "/api/sign-in", ask("hal@example.com"))?
			expect hal.status == 200
			mail = Visitor.mail!()?
			expect mail.count_if(|message| message.to == "gus@example.com") == 5
			Ok({})
		},
	)
}
