## What the tasks tests share: how a browser without JavaScript, the page's runtime and a script
## each ask the server (`Test.visit!`, as a browser named for the test, which keeps its cookies),
## and the lists and tasks a test makes of its own first, so the tests don't lean on each other.
import pf.Db
import pf.Http
import pf.Server
import pf.Test
import testing.Dom

Browsing := [].{

	## The flash a plain form's post came back with, as the server says it under `--dev`
	## (`x-rocx-flash`): the endpoint's URL, and its result (200, its JSON) or refusal (its status,
	## and why).
	Flash : { url : Str, status : U16, body : Str }

	## The session cookie's name (packages/auth's, as main.roc names it).
	session_cookie : Str
	session_cookie = "tasks_session"

	## A page, as a browser asks for one (`accept: text/html`); a redirect is the answer.
	page! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "text/html" }], redirect: Manual })

	## Where a redirect goes, as a browser follows it.
	follow! = |who, answer| Browsing.page!(who, Browsing.location(answer))

	## Where a redirect goes, as a path of the app's.
	location : Http.Response -> Str
	location = |answer| answer.header("location") ?? ""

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

	## JSON (its text) posted to an endpoint as the browser `who` sends it.
	json! = |who, path, body| {
		headers = [{ name: "content-type", value: "application/json" }, { name: "accept", value: "application/json" }]
		Test.visit!(who, path, { method: Post, headers, body: Http.plain_text(body), redirect: Manual })
	}

	## A GET endpoint read as a page reads it (`accept: application/json`, with the cookies).
	read! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "application/json" }], redirect: Manual })

	## The flash `answer` says it kept.
	flash : Http.Response -> Try(Browsing.Flash, [Missing, InvalidJson(Str)])
	flash = |answer| Json.parse(Server.decode_segment(answer.header("x-rocx-flash")?))

	## The session cookie's value the browser `who` holds ("" for none).
	session! : Str => Str
	session! = |who| Test.cookies!(who).find_first(|each| each.name == Browsing.session_cookie).map_ok(|each| each.value) ?? ""

	## A list of the test's own, made with the front page's form, as a browser without JavaScript
	## would: its id.
	new_list! = |who, name| {
		_ = Browsing.page!(who, "/")?
		made = Browsing.post!(who, "/", "/api", [{ name: "name", value: name }])?
		expect made.status == 303
		at = Browsing.location(made)
		id = I64.from_str(at.drop_prefix("/lists/")) ?? 0
		# A new list's page.
		expect at == "/lists/${id.to_str()}" and id > 0
		Ok(id)
	}

	## A task added to the list `id` with its form, without JavaScript (`due` and `assignee` empty
	## unless `fields` says them): its id, from the database.
	add_task! = |who, id, title, fields| {
		at = "/lists/${id.to_str()}"
		_ = Browsing.page!(who, at)?
		given = |name| fields.any(|field| field.name == name)
		empty = ["due", "assignee"].keep_if(|name| !given(name)).map(|name| { name, value: "" })
		added = Browsing.post!(who, at, "/api${at}", [{ name: "title", value: title }].concat(fields).concat(empty))?
		expect added.status == 303
		row : { id : I64 }
		row = Browsing.one!("select id from tasks where list_id = $1 and title = $2", [Int(id), Text(title)])?
		Ok(row.id)
	}

	## The titles on the list `id`, in its order, as its page shows them (`query` after its path):
	## each task's box is named by its title.
	titles! = |who, id, query| {
		page = Browsing.page!(who, "/lists/${id.to_str()}${query}")?
		Ok(Dom.parse(page.text()).roles().keep_if(|each| each.role == "checkbox").map(|each| each.name))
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
}
