import Host
import HttpResponse
import Search
import Server

## Requests to other servers over HTTP/1.1, plain or over TLS (`https`, the server's certificate
## checked against the web's certificate authorities): an API, an OAuth server, S3. One effect makes
## them, `Http.fetch!(url, init)`, as JS's `fetch` does; `init` says what isn't a plain GET, each
## field left out has its default, and `{}` is a GET:
##
##     weather = Http.fetch!("${api}/forecast", { query: [{ name: "city", value: city }] })?.json()?
##     Http.fetch!(url, { method: Post, body: Http.json(order) })?
##
## The host makes each request (`server/host/src/client.rs`), the call pausing while it waits, as
## with `Db` and `Tcp`, on a connection kept alive from an earlier request to the same place when
## there is one, and through the proxy `init.proxy` says (the environment's by default). Any status
## is an answer (`Ok`, an `Http.Response`): a 404 or a 500 is the other server's to give, and
## `res.ok` says whether it is a success. An `Err` means there was none: it
## couldn't be reached, TLS failed, or it broke off (`HttpErr`); it didn't answer whole in time
## (`TimedOut`); its body was larger than allowed (`TooLarge`).
##
## Headers are `{ name, value }` records, both ways, as a `Server.Request`'s and a
## `Server.Response`'s are.
Http := [].{

	## A request's method: `Get` unless `init` says otherwise. `Other("PROPFIND")` is any other,
	## sent as written. The same union as a request the app is sent has (`Server.Method`, D-208).
	Method : Server.Method

	## What a request sends: `Empty` (no body: the default), or what `Http.json`, `Http.form`,
	## `Http.plain_text` or `Http.bytes` make of a value, with its `content-type`.
	Body := [Empty, Json(Str), Form(List({ name : Str, value : Str })), PlainText(Str), Bytes(List(U8))]

	## How a request is made (`fetch!`'s `init`), as `fetch`'s `RequestInit` says; any field may be
	## left out:
	##
	## - `method`: `Get`;
	## - `headers`: each `{ name, value }`, sent as given (and a `content-type` given wins over the
	##   body's);
	## - `query`: each `{ name, value }`, percent-encoded, added to the URL's query (after a `&` if
	##   it has one already);
	## - `body`: `Empty`;
	## - `timeout_ms`: how long it may take, from connecting to the last byte of its answer: 30 s
	##   (0: no limit);
	## - `max_bytes`: how large its answer's body may be: 64 MiB (0: any size);
	## - `redirect`: `Follow` one, as `fetch` follows it (a 303 becomes a GET, credentials don't go
	##   to another origin, 20 at most), or `Manual`: the redirect is the answer;
	## - `proxy`: `FromEnv`, the environment's (`HTTPS_PROXY` for an `https` URL, `HTTP_PROXY` for an
	##   `http` one, but not for `localhost`, a loopback address, or a host `NO_PROXY` names);
	##   `Direct`, none; or `Via("http://user:password@proxy.example:3128")`, that one, for any host.
	##
	## A record says some, as `{ method: Delete }`. One kept to build on is an `Http.Init`
	## (`authed : Http.Init`), so a record update can add to it: `{ ..authed, method: Delete }`.
	Init := {
		method : Method ?? Get,
		headers : List({ name : Str, value : Str }) ?? [],
		query : List({ name : Str, value : Str }) ?? [],
		body : Body ?? Empty,
		timeout_ms : U64 ?? 30_000,
		max_bytes : U64 ?? 67_108_864,
		redirect : [Follow, Manual] ?? Follow,
		proxy : [FromEnv, Direct, Via(Str)] ?? FromEnv,
	}

	## What another server answered a request (`fetch!`), read whole, as `fetch`'s `Response` is
	## read: its `status`; `ok`, whether that is a success (2xx); its `headers`, each name in lower
	## case; its `body`; and, from those, `res.header(name)` (the first called `name`, in any case,
	## or `Err(Missing)`), `res.text()` (UTF-8, a byte that isn't one U+FFFD), `res.json()` (as
	## `Json.parse` reads it: `Err(InvalidJson(why))` if it isn't JSON of the type wanted) and
	## `res.bytes()`. `Http.Response.new(status, headers, body)` makes one (a test's). It is the
	## platform's `HttpResponse`, a module of its own: inside `Http`, its `json` and `bytes` would
	## meet `Http.json` and `Http.bytes`.
	##
	##     res = Http.fetch!(url, {})?
	##     if res.ok res.text() else "${res.status.to_str()}: ${res.header("content-type") ?? "?"}"
	Response : HttpResponse

	## Makes a request to `url`, as `init` says (`{}`: a GET, as `fetch(url)` makes), and reads its
	## answer whole: any status is `Ok` (`res.ok` if it is 2xx). `Err(HttpErr(why))` with no answer:
	## no server there, TLS that failed, a URL that isn't `http` or `https`, or a header that can't
	## be sent (a line break in it, or a colon in its name); `Err(TimedOut)`, no whole answer within
	## `timeout_ms`; `Err(TooLarge)`, a body over `max_bytes`.
	##
	##     authed : Http.Init
	##     authed = { headers: [{ name: "authorization", value: "Bearer ${token}" }] }
	##     res = Http.fetch!("${api}/notes/${id}", { ..authed, method: Delete })?
	fetch! : Str, Init => Try(Response, [HttpErr(Str), TimedOut, TooLarge])
	fetch! = |url, init|
		match prepared(url, init) {
			Err(why) => Err(HttpErr(why))
			Ok(out) =>
				match Host.http_send!(out.method, out.url, out.headers, out.body, init.timeout_ms, init.max_bytes, out.follow, out.via) {
					Ok(answer) => Ok(HttpResponse.new(answer.status, parsed(answer.headers), answer.body))
					Err(why) => Err(failed(why))
				}
		}

	## What `fetch_chunks!` hands its step: the answer's head first (an `Http.Response`, its status
	## and headers, its body empty), then each chunk of its body, as it comes.
	Received : [Head(Response), Chunk(List(U8))]

	## Makes a request as `fetch!` does, and hands its answer to `step!` as it comes, rather than
	## whole: its head (`Head(res)`), then each chunk of its body (`Chunk(bytes)`), each with what
	## `step!` answered last (`start` first). What it answers after the last chunk is the result.
	## An `Err` from `step!` ends the request there, its connection closed (`Err(Stopped(why))`).
	## For a body too large to hold, or one to pass on as it comes (a model's answer, word by word,
	## to a stream of events): no chunk is kept after `step!` has it.
	##
	##     lines = Http.fetch_chunks!(url, { max_bytes: 0, timeout_ms: 0 }, 0, |count, received|
	##         match received {
	##             Head(res) => if (res.ok) Ok(count) else Err(Status(res.status))
	##             Chunk(bytes) => Ok(count + bytes.count_if(|byte| byte == '\n'))
	##         })?
	##
	## `timeout_ms` runs from the request to the body's last byte, and `max_bytes` counts every
	## chunk: `0` for either is no limit, as a stream that runs long wants. The errors are
	## `fetch!`'s, and `Stopped`.
	fetch_chunks! : Str, Init, state, (state, Received => Try(state, err)) => Try(state, [HttpErr(Str), TimedOut, TooLarge, Stopped(err)])
	fetch_chunks! = |url, init, start, step!|
		match prepared(url, init) {
			Err(why) => Err(HttpErr(why))
			Ok(out) =>
				match Host.http_open!(out.method, out.url, out.headers, out.body, init.timeout_ms, init.max_bytes, out.follow, out.via) {
					Err(why) => Err(failed(why))
					Ok(opened) => {
						(first, rest) =
							match opened.split_first("\n") {
								Ok({ before, after }) => (before, after)
								Err(_) => (opened, "")
							}
						(id, status) =
							match first.split_first(" ") {
								Ok({ before, after }) => (U64.from_str(before) ?? 0, U16.from_str(after) ?? 0)
								Err(_) => (0, 0)
							}
						match step!(start, Head(HttpResponse.new(status, parsed(rest), []))) {
							Ok(state) => chunks!(id, state, step!)
							Err(why) => {
								Host.http_close!(id)
								Err(Stopped(why))
							}
						}
					}
				}
		}

	## `value` as JSON (`Json.to_str`), `content-type: application/json`: `{ method: Post, body:
	## Http.json(order) }`.
	json : a -> Body where [a.Json.Encodable([])]
	json = |value| Json(Json.to_str(value))

	## A form's fields, each `{ name, value }` percent-encoded, `content-type:
	## application/x-www-form-urlencoded`: what OAuth's token endpoints take.
	##
	##     body: Http.form([{ name: "grant_type", value: "refresh_token" }, { name: "refresh_token", value: token }])
	form : List({ name : Str, value : Str }) -> Body
	form = |fields| Form(fields)

	## Text, UTF-8, `content-type: text/plain; charset=utf-8`.
	plain_text : Str -> Body
	plain_text = |said| PlainText(said)

	## Bytes as they are, with no `content-type` (as `fetch` sends a `Uint8Array`): a header says
	## one, as `{ headers: [{ name: "content-type", value: "image/png" }], body: Http.bytes(png) }`.
	bytes : List(U8) -> Body
	bytes = |data| Bytes(data)
}

## What the host is asked to send for `url` and `init`: the method, the URL with its query, the
## headers (a `name: value` a line, the body's `content-type` added unless one is given), the body,
## whether a redirect is followed, and the proxy (`env`, `direct`, `via <url>`); or why it can't be.
prepared : Str, Http.Init -> Try({ method : Str, url : Str, headers : Str, body : List(U8), follow : Bool, via : Str }, Str)
prepared = |url, init| {
	(content_type, payload) = sent(init.body)
	given = init.headers
	headers = if (content_type.is_empty() or given.any(|each| each.name.with_ascii_lowercased() == "content-type")) given else given.append({ name: "content-type", value: content_type })
	follow =
		match init.redirect {
			Follow => Bool.True
			Manual => Bool.False
		}
	via =
		match init.proxy {
			FromEnv => "env"
			Direct => "direct"
			Via(proxy_url) => "via ${proxy_url}"
		}
	lines = header_lines(headers)?
	Ok({ method: Server.method_name(init.method), url: with_query(url, init.query), headers: lines, body: payload, follow, via })
}

## Why the host had no answer, as `fetch!` says it: the host's code, as a tag (D-207).
failed : { code : U8, why : Str } -> [HttpErr(Str), TimedOut, TooLarge, ..others]
failed = |{ code, why }|
	match code {
		1 => TimedOut
		2 => TooLarge
		_ => HttpErr(why)
	}

## The rest of a body kept as `id`, a chunk at a time, to `step!`.
chunks! : U64, state, (state, Http.Received => Try(state, err)) => Try(state, [HttpErr(Str), TimedOut, TooLarge, Stopped(err)])
chunks! = |id, state, step!|
	match Host.http_read!(id) {
		Err(why) => Err(failed(why))
		Ok(chunk) =>
			if chunk.is_empty() {
				Ok(state)
			} else {
				match step!(state, Chunk(chunk)) {
					Ok(next) => chunks!(id, next, step!)
					Err(why) => {
						Host.http_close!(id)
						Err(Stopped(why))
					}
				}
			}
	}

## What a body sends: its `content-type` ("": none) and its bytes.
sent : Http.Body -> (Str, List(U8))
sent = |body|
	match body {
		Empty => ("", [])
		Json(json_text) => ("application/json", json_text.to_utf8())
		Form(fields) => ("application/x-www-form-urlencoded", encoded(fields).to_utf8())
		PlainText(said) => ("text/plain; charset=utf-8", said.to_utf8())
		Bytes(data) => ("", data)
	}

## Names and values as a query or a form writes them: `name=value`, each percent-encoded, joined by `&`
## (`Search.text`, the platform's one encoder).
encoded : List({ name : Str, value : Str }) -> Str
encoded = |pairs| Search.text(pairs)

## `url` with `pairs` added to its query: after a `?`, or a `&` if it has a query already, and
## before its fragment.
with_query : Str, List({ name : Str, value : Str }) -> Str
with_query = |url, pairs|
	if pairs.is_empty() {
		url
	} else {
		(before, fragment) =
			match url.split_first("#") {
				Ok({ before: start, after }) => (start, "#${after}")
				Err(_) => (url, "")
			}
		joined =
			if !before.contains("?") {
				"${before}?${encoded(pairs)}"
			} else if before.ends_with("?") or before.ends_with("&") {
				"${before}${encoded(pairs)}"
			} else {
				"${before}&${encoded(pairs)}"
			}
		"${joined}${fragment}"
	}

## The headers as the host takes them, a `name: value` a line; a line break in one would make
## another, so it is refused.
header_lines : List({ name : Str, value : Str }) -> Try(Str, Str)
header_lines = |headers| {
	breaks = |said| said.contains("\n") or said.contains("\r")
	match headers.find_first(|each| breaks(each.name) or breaks(each.value) or each.name.contains(":")) {
		Ok(bad) => Err("the header ${Json.to_str(bad.name)} has a line break or a colon in it")
		Err(_) => Ok(Str.join_with(headers.map(|each| "${each.name}: ${each.value}"), "\n"))
	}
}

## The answer's headers, from the host's `name: value` lines.
parsed : Str -> List({ name : Str, value : Str })
parsed = |lines|
	lines.split_on("\n").keep_if(|line| !line.is_empty()).map(
		|line|
			match line.split_first(": ") {
				Ok({ before, after }) => { name: before, value: after }
				Err(_) => { name: line, value: "" }
			},
	)

expect with_query("https://example.com/a", []) == "https://example.com/a"
expect with_query("https://example.com/forecast", [{ name: "city", value: "São Paulo" }, { name: "days", value: "3" }]) == "https://example.com/forecast?city=S%C3%A3o%20Paulo&days=3"
expect with_query("https://example.com/a?b=1", [{ name: "c", value: "a&b=c" }]) == "https://example.com/a?b=1&c=a%26b%3Dc"
expect with_query("https://example.com/a?", [{ name: "c", value: "1" }]) == "https://example.com/a?c=1"
expect with_query("https://example.com/a?b=1&", [{ name: "c", value: "1" }]) == "https://example.com/a?b=1&c=1"
expect with_query("https://example.com/a#top", [{ name: "c", value: "1" }]) == "https://example.com/a?c=1#top"
expect with_query("https://example.com/a?b=1#top", [{ name: "c", value: "1" }]) == "https://example.com/a?b=1&c=1#top"
expect sent(Http.json({ a: 1.U8, b: "x" })) == ("application/json", "{\"a\":1,\"b\":\"x\"}".to_utf8())
expect sent(Http.form([{ name: "grant_type", value: "authorization_code" }, { name: "code", value: "a b&c" }])) == ("application/x-www-form-urlencoded", "grant_type=authorization_code&code=a%20b%26c".to_utf8())
expect sent(Http.plain_text("héllo")) == ("text/plain; charset=utf-8", "héllo".to_utf8())
expect sent(Http.bytes([0, 255])) == ("", [0, 255])
expect sent(Empty) == ("", [])
expect Server.method_name(Delete) == "DELETE"
expect Server.method_name(Other("PROPFIND")) == "PROPFIND"
expect header_lines([{ name: "a", value: "1" }, { name: "b", value: "2" }]) == Ok("a: 1\nb: 2")
expect header_lines([{ name: "a", value: "1\r\nx-injected: yes" }]).is_err()
expect header_lines([{ name: "a:b", value: "1" }]).is_err()
expect parsed("content-type: text/plain\nx-empty: ") == [{ name: "content-type", value: "text/plain" }, { name: "x-empty", value: "" }]
