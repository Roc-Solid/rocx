## What the board's tests share: a browser without JavaScript posting a form, a page's runtime
## posting JSON, someone joined as one of the people, the flash a post left, and the seeded board's
## cards and columns by title and name.
import pf.Db
import pf.Http
import pf.Server
import pf.Test
import ../Board

Visits := [].{

	## The result of asking `who` for `path`, or why there was none.
	Asked : Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])

	## A page, as a browser asks it (`accept: text/html`), its redirect not followed.
	page! : Str, Str => Visits.Asked
	page! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "text/html" }], redirect: Manual })

	## A page, as a browser asks it, its redirects followed.
	followed! : Str, Str => Visits.Asked
	followed! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "text/html" }] })

	## A form posted from the page `from` (a path), as a browser without the runtime posts it
	## (urlencoded, `accept: text/html`): an endpoint answers it by going back to that page with a
	## flash, a 303, not followed.
	post! : Str, Str, List((Str, Str)), Str => Visits.Asked
	post! = |who, path, fields, from| {
		headers = [
			{ name: "accept", value: "text/html" },
			{ name: "content-type", value: "application/x-www-form-urlencoded" },
			{ name: "referer", value: "${Test.url!()}${from}" },
		]
		Test.visit!(who, path, { method: Post, headers, body: Http.plain_text(Visits.form(fields)), redirect: Manual })
	}

	## JSON posted as a page's runtime posts it, `body` as it is: for what a typed `Test.send!`
	## can't send (a field of the wrong type), or an answer's headers.
	json! : Str, Str, Str => Visits.Asked
	json! = |who, path, body| {
		headers = [{ name: "accept", value: "application/json" }, { name: "content-type", value: "application/json" }]
		Test.visit!(who, path, { method: Post, headers, body: Http.plain_text(body), redirect: Manual })
	}

	## Fields as a form sends them: `name=value&…`, each `%XX` encoded.
	form : List((Str, Str)) -> Str
	form = |fields| Str.join_with(fields.map(|(name, value)| "${Server.encode_segment(name)}=${Server.encode_segment(value)}"), "&")

	## What the flash a post kept says (`x-rocx-flash`, under `--dev`): its status and body.
	flash : Http.Response -> { status : U16, body : Str }
	flash = |answer| {
		told : Try({ status : U16, body : Str }, _)
		told = Json.parse(Server.decode_segment(answer.header("x-rocx-flash") ?? ""))
		told ?? { status: 0, body: "" }
	}

	## The status an endpoint's call came to: 200 for its result, else its refusal's.
	status : Try(a, Server.Problem) -> U16
	status = |sent|
		match sent {
			Ok(_) => 200
			Err(Refused(code, _)) => code
			Err(HttpErr(_)) => 0
			Err(BadAnswer(_)) => 0
		}

	## The browser `name` (one of the people), joined as them: their name and the colour they have,
	## so nothing about them changes, which starts their session (packages/auth's `board_session`).
	as! : Str => Try(Str, [NotJoined(Str), NotFound, DbErr(Str), BadRow(Str), HttpErr(Str), TimedOut, TooLarge])
	as! = |name| {
		person : { color : Str }
		person = Db.one!("select color from people where name = $1", [Text(name)])?
		joined = Visits.post!(name, "/api/join", [("name", name), ("color", person.color), ("then", "/")], "/join")?
		has_session = Test.cookies!(name).any(|each| each.name == "board_session")
		if (joined.status == 303 and has_session) Ok(name) else Err(NotJoined("${name} couldn't join: ${joined.status.to_str()}"))
	}

	## The id of the seeded board's card called `title`.
	card! : Str => Try(Str, [NotFound, DbErr(Str), BadRow(Str)])
	card! = |title| {
		row : { id : Str }
		row = Db.one!("select cast(c.id as text) as id from cards c join boards b on b.id = c.board_id where b.slug = 'launch' and c.title = $1 order by c.id limit 1", [Text(title)])?
		Ok(row.id)
	}

	## The id of the seeded board's column called `name`.
	column! : Str => Try(Str, [NotFound, DbErr(Str), BadRow(Str)])
	column! = |name| {
		row : { id : Str }
		row = Db.one!("select cast(c.id as text) as id from columns c join boards b on b.id = c.board_id where b.slug = 'launch' and c.name = $1 order by c.id limit 1", [Text(name)])?
		Ok(row.id)
	}

	## A column's card titles, top to bottom, as the board shows them.
	titles : Board.Data, Str -> List(Str)
	titles = |board, column| Board.column_cards(board.cards, column).map(|card| card.title)
}
