## What the notes tests share: the ways in, and how a browser without JavaScript, the page's
## runtime and a script with a token each ask the server (`Test.visit!`, as a browser named for
## the person: `"ada"`, `"cyd"`). Signing in is through the mailed link (packages/auth's plugin), as
## a person does: the link is read from the dev mailbox (`/__rocx/mail.json`, the server runs with
## `--dev`). Personal access tokens are made in Settings, as an AI client's are.
import pf.Db
import pf.Http
import pf.Server
import pf.Test
import crypto.Base64
import crypto.Sha256
import ../Generated/Api

Visitor := [].{

	## A message in the dev mailbox (packages/email's `Mailbox`), the fields the tests read.
	Mail : { to : Str, subject : Str, text : Str }

	## The flash a plain form's post came back with, as the server says it under `--dev`
	## (`x-rocx-flash`): the endpoint's URL, and its result (200, its JSON) or refusal (its status,
	## and why).
	Flash : { url : Str, status : U16, body : Str }

	## The session cookie's name (packages/auth's, as main.roc names it).
	session_cookie : Str
	session_cookie = "notes_session"

	## Where the plugin sends a link that doesn't sign in: the sign-in page, saying why.
	link_refused : Str
	link_refused = "/sign-in?error=link"

	## A page, as a browser asks for one (`accept: text/html`); a redirect is the answer.
	page! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "text/html" }], redirect: Manual })

	## Where a redirect goes, as a browser follows it.
	follow! = |who, answer| Visitor.page!(who, answer.header("location") ?? "")

	## A form posted from the page at `from`, as a browser without the runtime posts it (urlencoded,
	## `accept: text/html`): an endpoint answers it by going back to that page with a flash, a 303.
	post! = |who, from, path, fields| {
		headers = [{ name: "accept", value: "text/html,application/xhtml+xml,*/*;q=0.8" }, { name: "referer", value: "${Test.url!()}${from}" }]
		Test.visit!(who, path, { method: Post, headers, body: Http.form(fields), redirect: Manual })
	}

	## A form as the runtime sends it once the page has hydrated (`x-rocx-submission`): the
	## endpoint's result or refusal comes back as it is, and its own redirect as `x-rocx-redirect`.
	submit! = |who, path, fields| {
		headers = [{ name: "accept", value: "application/json" }, { name: "x-rocx-submission", value: "1" }]
		Test.visit!(who, path, { method: Post, headers, body: Http.form(fields), redirect: Manual })
	}

	## JSON sent to an endpoint as the browser `who` sends it (`body` as JSON's text; "" for none).
	json! = |who, method, path, body| Test.visit!(who, path, { method, headers: Visitor.json_headers, body: Visitor.body_of(body), redirect: Manual })

	## A GET endpoint read as a page reads it (`accept: application/json`, with the cookies).
	read! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "application/json" }], redirect: Manual })

	## The titles of the notes a notebook's endpoint (`/api`, and its query) answers, in its order.
	titles! = |who, path| {
		answer = Visitor.read!(who, path)?
		home : { notes : List({ title : Str }) }
		home = answer.json()?
		Ok(home.notes.map(|note| note.title))
	}

	## The flash `answer` says it kept.
	flash : Http.Response -> Try(Visitor.Flash, [Missing, InvalidJson(Str)])
	flash = |answer| Json.parse(Server.decode_segment(answer.header("x-rocx-flash")?))

	## Whether the browser `who` holds a session.
	signed_in! : Str => Bool
	signed_in! = |who| Test.cookies!(who).any(|each| each.name == Visitor.session_cookie)

	## The session cookie's value the browser `who` holds ("" for none).
	session! : Str => Str
	session! = |who| Test.cookies!(who).find_first(|each| each.name == Visitor.session_cookie).map_ok(|each| each.value) ?? ""

	## Every message in the dev mailbox, oldest first.
	mail! = || {
		answer = Test.fetch!("/__rocx/mail.json", {})?
		mail : List(Visitor.Mail)
		mail = answer.json()?
		Ok(mail)
	}

	## The sign-in link the app last mailed `email`, after the first `after` messages: its path. The
	## server's public URL is where it listens (rocx test sets no `PUBLIC_URL`), so the link's origin
	## is `Test.url!()`: never a Host a request names.
	mailed_link! = |email, after| {
		mail = Visitor.mail!()?
		sent = mail.drop_first(after).keep_if(|each| each.to == email and each.subject == "Your sign-in link for Notes")
		message = sent.last()?
		links = message.text.split_on("\n").keep_if(|line| line.starts_with("http://") or line.starts_with("https://"))
		expect links.len() == 1
		link = links.first()?
		here = Test.url!()
		expect link.starts_with("${here}/")
		Ok(link.drop_prefix(here))
	}

	## The token in a mailed link's path.
	token_of : Str -> Str
	token_of = |link|
		match link.split_first("token=") {
			Ok({ after, .. }) => after.split_on("&").first() ?? ""
			Err(_) => ""
		}

	## How packages/auth keeps a link's or a session's token: its SHA-256, in Base64 for URLs.
	kept : Str -> Str
	kept = |token| Base64.url_encode(Sha256.hash(token.to_utf8()))

	## The browser `who` signed in as `email`, the way a person signs in: the form, the mail, the
	## link, the button (a plain form, posting the token to packages/auth's /auth/link).
	sign_in! = |who, email| {
		before = Visitor.mail!()?.len()
		_ = Visitor.page!(who, "/sign-in")?
		asked = Visitor.post!(who, "/sign-in", "/api/sign-in", [{ name: "email", value: email }, { name: "then", value: "/" }])?
		expect asked.status == 303
		link = Visitor.mailed_link!(email, before)?
		landing = Visitor.page!(who, link)?
		expect landing.status == 200
		used = Visitor.post!(who, link, "/auth/link", [{ name: "token", value: Visitor.token_of(link) }])?
		expect used.status == 303
		signed_in = Visitor.signed_in!(who)
		expect signed_in
		Ok({})
	}

	## Ada, signed in once for every test: her browser keeps its session between them. Signing in
	## mails a link, and an address gets five an hour.
	ada! = || Visitor.once!("ada", "ada@example.com")

	## Bo, signed in once, as Ada is.
	bo! = || Visitor.once!("bo", "bo@example.com")

	once! = |who, email| if (Visitor.signed_in!(who)) Ok({}) else Visitor.sign_in!(who, email)

	## A personal access token the browser `who` makes in Settings (`write`: the box "It may write
	## too" ticked or not): the token.
	make_token! = |who, name, write| {
		made = Test.send!(who, Api.post_settings({}), { name: name, write: write })?
		Ok(made.token)
	}

	## Whether `token` has a personal access token's shape: `acme_pat_`, then 43 characters of Base64
	## for URLs.
	is_token : Str -> Bool
	is_token = |token| {
		rest = token.drop_prefix("acme_pat_").to_utf8()
		token.starts_with("acme_pat_") and rest.len() == 43 and rest.all(|c| (c >= 'A' and c <= 'Z') or (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '-' or c == '_')
	}

	## `text` with its last character (ASCII) changed to `last`.
	with_last : Str, Str -> Str
	with_last = |text, last| {
		bytes = text.to_utf8()
		Str.from_utf8_lossy(bytes.drop_last(1)).concat(last)
	}

	## A request with `token` as a bearer token, as an AI client or a script sends it (`body` as
	## JSON's text; "" for none).
	bearer! = |token, method, path, body| {
		headers = Visitor.json_headers.append({ name: "authorization", value: "Bearer ${token}" })
		Test.fetch!(path, { method, headers, body: Visitor.body_of(body), redirect: Manual })
	}

	## One row of a query (`Db.one!`), with none an `Err(NoRow)` (not `NotFound`, which a page's
	## query has with what it found instead).
	one! = |sql, params|
		match Db.one!(sql, params) {
			Ok(row) => Ok(row)
			Err(NotFound) => Err(NoRow(sql))
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}

	## What a `select count(*) as n …` counts.
	count! : Str, List(Db.Value) => Try(I64, [NoRow(Str), DbErr(Str), BadRow(Str)])
	count! = |sql, params| {
		row : { n : I64 }
		row = Visitor.one!(sql, params)?
		Ok(row.n)
	}

	## The ids of someone's notes, by title.
	note_ids! = |email| {
		rows : List({ title : Str, id : I64 })
		rows = Db.all!("select n.title, n.id from notes n join people p on p.id = n.person_id where p.email = $1", [Text(email)])?
		Ok(rows)
	}

	## The id of the note called `title` among `rows` (`note_ids!`'s).
	id_of : List({ title : Str, id : I64 }), Str -> I64
	id_of = |rows, title| rows.find_first(|row| row.title == title).map_ok(|row| row.id) ?? 0

	json_headers : List({ name : Str, value : Str })
	json_headers = [{ name: "content-type", value: "application/json" }, { name: "accept", value: "application/json" }]

	body_of : Str -> Http.Body
	body_of = |text| if (text.is_empty()) Empty else Http.plain_text(text)
}
