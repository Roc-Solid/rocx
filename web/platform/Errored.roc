import Html
import Server

## `<Errored fallback={|failure, retry!| …}>…</Errored>`: when something inside fails, the fallback,
## given what failed (`Failure`) and a handler that tries again.
Errored := [].{

	## What failed inside an `<Errored>`, a value to match:
	##
	## - `Refused`: a read the server answered with something other than 200
	##   (`Endpoint.read!`'s, `Api.get_note({ id: id }).read!()`): its method and URL, the status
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

	## A failure as the runtime carries it to the boundary (`Host.fail!`): a refusal as lines
	## (`refused`, its method, its status, its URL, then why, which may go on over more lines),
	## anything else as its text, as the runtime's own failures are. Lines rather than JSON (D-231):
	## reading them back (`of`) takes no JSON decoder, which every app's wasm would carry, since every
	## page is inside the root's `<Errored>`.
	wire : Failure -> Str
	wire = |failure|
		match failure {
			Refused(refused) => "refused\n${Server.method_name(refused.method)}\n${refused.status.to_str()}\n${refused.url}\n${refused.why}"
			Failed(why) => why
		}

	## A failure as the runtime hands it to a fallback (`Host.problem!`), from `wire`: a refusal's
	## lines, or anything else's text (one that only begins as a refusal's does is that text).
	of : Str -> Failure
	of = |said|
		match said.split_first("\n") {
			Ok({ before: "refused", after: rest }) =>
				match rest.split_first("\n") {
					Ok({ before: method, after: more }) =>
						match more.split_first("\n") {
							Ok({ before: status, after: last }) =>
								match (Errored.status_of(status), last.split_first("\n")) {
									(Ok(code), Ok({ before: url, after: why })) => Refused({ method: Server.method_of(method), url, status: code, why })
									_ => Failed(said)
								}
							Err(_) => Failed(said)
						}
					Err(_) => Failed(said)
				}
			_ => Failed(said)
		}

	## A status as `wire` writes it: one to three digits, read by hand (a `U16.from_str` would bring
	## the builtins' number parser into every app's wasm).
	status_of : Str -> Try(U16, [NotStatus])
	status_of = |written| {
		bytes = written.to_utf8()
		if bytes.is_empty() or bytes.len() > 3 {
			return Err(NotStatus)
		}
		var $code = 0.U16
		for byte in bytes {
			if byte < '0' or byte > '9' {
				return Err(NotStatus)
			}
			$code = $code * 10 + (byte - '0').to_u16()
		}
		Ok($code)
	}
}

expect {
	failure = Refused({ method: Get, url: "/api/notes/9", status: 404, why: "Not found: \"9\"" })
	Errored.of(Errored.wire(failure)) == failure and Errored.text(failure) == "GET /api/notes/9: 404: Not found: \"9\""
}
expect Errored.of("nothing above provides Generated/Route_BrokenPage.missing") == Failed("nothing above provides Generated/Route_BrokenPage.missing")
expect Errored.of("refused\nGET\nfour\n/x\nwhy") == Failed("refused\nGET\nfour\n/x\nwhy")
expect Errored.of("refused\nGET\n404") == Failed("refused\nGET\n404")
expect {
	failure = Refused({ method: Post, url: "/api/notes", status: 422, why: "Title: required\nBody: too long" })
	Errored.of(Errored.wire(failure)) == failure
}
expect Errored.wire(Refused({ method: Get, url: "/api/notes/9", status: 404, why: "Not found" })) == "refused\nGET\n404\n/api/notes/9\nNot found"
expect Errored.status_of("404") == Ok(404) and Errored.status_of("") == Err(NotStatus) and Errored.status_of("1000") == Err(NotStatus) and Errored.status_of("4a4") == Err(NotStatus)
expect Errored.wire(Failed("a crash")) == "a crash"
expect Errored.of("") == Failed("")
