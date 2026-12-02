import Html
import Server

## `<Errored fallback={|failure, retry!| …}>…</Errored>`: when something inside fails, the fallback,
## given what failed (`Failure`) and a handler that tries again.
Errored := [].{

	## What failed inside an `<Errored>`, a value to match:
	##
	## - `Refused`: a read the server answered with something other than 200
	##   (`Endpoint.read!`'s, `Api.get_note({ id }).read!()`): its method and URL, the status
	##   (404 for a note that isn't there, 403, 500…) and why, the answer's text.
	## - `Failed`: anything else, as text: no answer at all (offline), an answer that isn't the
	##   type, a failure of the page's own (a context nothing provides, a crash).
	##
	##     <Errored fallback={|failure, retry!|
	##         match failure {
	##             Refused({ status: 404, .. }) => <p>No such note.</p>
	##             _ => <p>{Errored.text(failure)} <button on:click={retry!}>Try again</button></p>
	##         }}>
	##
	## The app's root `<Errored>` (rocx writes it) answers its error page with the refusal's status
	## when it is a 4xx, so a page whose data isn't there is a 404, as a path no page has is; else
	## 500.
	Failure : [Refused({ method : Server.Method, url : Str, status : U16, why : Str }), Failed(Str)]

	## What `<Errored>` is: its children, or, once something inside fails, the fallback, given what
	## failed and a handler that renders the children again.
	view! : { fallback : Failure, (() => {}) -> Html, children : List(Html) } => Html
	view! = |{ fallback, children }| Html.errored(|problem, retry!| fallback(Errored.of(problem), retry!), children)

	## A failure as text, for a person or a log line: a refusal as `GET /notes/9: 404: Not found`,
	## anything else as it was said.
	text : Failure -> Str
	text = |failure|
		match failure {
			Refused(refused) => "${Server.method_name(refused.method)} ${refused.url}: ${refused.status.to_str()}: ${refused.why}"
			Failed(why) => why
		}

	## A failure as the runtime carries it to the boundary (`Host.fail!`): a refusal as JSON
	## (`{"refused":{…}}`), anything else as its text, as the runtime's own failures are.
	wire : Failure -> Str
	wire = |failure|
		match failure {
			Refused(refused) => Json.to_str({ refused: { method: Server.method_name(refused.method), url: refused.url, status: refused.status, why: refused.why } })
			Failed(why) => why
		}

	## A failure as the runtime hands it to a fallback (`Host.problem!`), from `wire`: a refusal's
	## JSON, or anything else's text.
	of : Str -> Failure
	of = |said|
		if said.starts_with("{\"refused\":") {
			parsed : Try({ refused : { method : Str, url : Str, status : U16, why : Str } }, [InvalidJson(Str)])
			parsed = Json.parse(said)
			match parsed {
				Ok({ refused }) => Refused({ method: Server.method_of(refused.method), url: refused.url, status: refused.status, why: refused.why })
				Err(_) => Failed(said)
			}
		} else {
			Failed(said)
		}
}

expect {
	failure = Refused({ method: Get, url: "/api/notes/9", status: 404, why: "Not found: \"9\"" })
	Errored.of(Errored.wire(failure)) == failure and Errored.text(failure) == "GET /api/notes/9: 404: Not found: \"9\""
}
expect Errored.of("nothing above provides Generated/BrokenPage.missing") == Failed("nothing above provides Generated/BrokenPage.missing")
expect Errored.of("{\"refused\": broken") == Failed("{\"refused\": broken")
expect Errored.wire(Failed("a crash")) == "a crash"
expect Errored.of("") == Failed("")
