import pf.Endpoint
import pf.Channel

## The navigation app's endpoints, as the browser's copy has them (a method and a URL): the tests
## (web/test/navigation.test.mjs) answer them.
Api := [].{

	## GET /api/say/<word>: what the server says of a word.
	say! : Str => Str
	say! = |word| Endpoint.remote("GET", "/api/say/${word}").read!()

	## GET /api/wait: answered slowly, for a handler that waits for it before it navigates.
	wait! : {} => Str
	wait! = |{}| Endpoint.remote("GET", "/api/wait").read!()

	## POST /api/leave: an action whose answer sends the visitor elsewhere (`x-rocx-redirect`).
	leave : {} -> Endpoint({}, Str, Str)
	leave = |{}| Endpoint.remote("POST", "/api/leave")

	## POST /api/poke: an action whose result (200) has the page's reads read again.
	poke : {} -> Endpoint({}, Str, Str)
	poke = |{}| Endpoint.remote("POST", "/api/poke")

	## POST /api/drafts: a draft, saved; a form whose submission the drafts page reads, emptied once
	## it succeeds (D-122).
	draft : {} -> Endpoint({}, { note : Str }, Str)
	draft = |{}| Endpoint.remote("POST", "/api/drafts")

	## POST /api/drafts/kept: a draft, saved, from a form that keeps what was typed
	## (`data-rocx-keep`).
	kept : {} -> Endpoint({}, { note : Str }, Str)
	kept = |{}| Endpoint.remote("POST", "/api/drafts/kept")

	## The channel at /news/nav: what page A hears while it is there.
	news : {} -> Endpoint({}, {}, Channel(Str, Str, Str))
	news = |{}| Endpoint.remote("CHANNEL", "/news/nav")
}
