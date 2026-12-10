## An app's tests that do things (D-218): each a function that sends requests, reads the database,
## and checks what came back with Roc's own inline `expect`s, run by `rocx test` in the app's
## server as it is built for `rocx dev`. A test is defined at the top of a module's block, as a job
## is, and rocx lists every one the app's modules define (`App.tests`):
##
##     Notes := [].{
##         adds_a_note = Test.define("a note posted is listed", || {
##             posted = Api.post_notes({}).send!({ body: "milk" })?
##             expect posted.body == "milk"
##             page = Test.fetch!("/", {})?
##             expect page.status == 200
##             expect page.text().contains("milk")
##             Ok({})
##         })
##     }
##
## A top-level `expect` is pure, so `roc test` (and `rocx test` before these) runs it without a
## server; one inside a test's body runs each time the test does, and a test passes when none of
## its `expect`s failed and it returned `Ok`. An `Err` fails it, shown as Roc shows a value
## (`Str.inspect`); a crash fails it too, and the next test runs. An endpoint the test sends
## (`Api.x(p).send!(arg)`, `read!`) is answered in-process, by its route, behind its middleware, as
## a handler's call is; `Test.fetch!` asks the server itself over HTTP, for what only a browser's
## request gets (a page rendered, a static file, headers and cookies).
##
## `rocx test [dir]` builds the app as `rocx dev` does, starts its server with `--dev --test` on a
## database of its own (a new SQLite file, for a SQLite or Turso app; `DATABASE_URL` for a Postgres
## one), and runs the tests one by one, in the order rocx found them, each a request of its own to
## `/__rocx/test/<n>`. They share that database, so a later test sees what an earlier one did.
import Endpoint
import Host
import Http
import Kv
import Plugin
import Server

Test := [].{

	## A test: its name, what it runs (`Test.define`), and for a story's (`Test.story`) the path of
	## its page, which `rocx test --browser` opens in Chromium too (D-258).
	Defined : { name : Str, run! : () => Try({}, Str), page : [Story(Str), None] }

	## A test called `name`, which runs `run!` (`|| { …; Ok({}) }`): its inline `expect`s, and its
	## `Err` if it returns one (said as `returned Err: …`), are what fails it. Define it at the top of
	## a module's block (`name = Test.define(…)`), so rocx finds it and lists it in `App.tests`.
	define : Str, (() => Try({}, err)) -> Defined
	define = |name, body!| {
		name,
		run!: ||
			match body!() {
				Ok({}) => Ok({})
				Err(why) => Err("returned Err: ${Str.inspect(why)}")
			},
		page: None,
	}

	## Where the server is reached from this machine (`http://127.0.0.1:4123`): what a page's URL
	## starts with, as a `referer` or an `origin` says it.
	url! : () => Str
	url! = || Host.setting!("listening_url")

	## The app itself at `path` (`/notes?tag=home`), over HTTP, from the server's own address: what a
	## browser's request gets, as `Http.fetch!` answers it (`init` as there: `{}` is a GET).
	fetch! : Str, Http.Init => Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])
	fetch! = |path, init| Http.fetch!("${Test.url!()}${path}", init)

	## The app at `path` over HTTP as a browser named `who` asks it (`"ada"`; any name): with the
	## cookies that browser was given so far, which keeps the ones the answer sets (each name its
	## own: a test's browsers don't share them), and, for a change (POST, PUT, PATCH, DELETE), the
	## app's own `origin`, as a browser's page sends. A redirect is followed as a browser follows it
	## (a GET of where it points, its cookies kept on the way), unless `init` says `redirect: Manual`.
	visit! : Str, Str, Http.Init => Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])
	visit! = |who, path, init| {
		answer = Test.once!(who, path, { ..init, redirect: Manual })?
		moved = answer.status == 301 or answer.status == 302 or answer.status == 303 or answer.status == 307 or answer.status == 308
		if moved and init.redirect == Follow {
			match answer.header("location") {
				Ok(to) => Test.visit!(who, Test.own_path!(to), {})
				Err(Missing) => Ok(answer)
			}
		} else {
			Ok(answer)
		}
	}

	## One of the app's endpoints (`Api.post_notes({})`), sent with `arg` over HTTP as the browser
	## named `who` sends it (its cookies, `visit!`'s): its result, or its refusal, as `send!` reads
	## an answer. What a signed-in person's call needs, which an in-process `send!` (the test's own
	## request's, with no cookies) doesn't have.
	send! : Str, Endpoint(context, arg, result), arg => Try(result, Server.Problem)
		where [arg.Json.Encodable(e), result.Json.Parseable([InvalidJson(Str)])]
	send! = |who, endpoint, arg| {
		request = Endpoint.to_request!(endpoint, arg)
		sent = Test.visit!(who, request.url, { method: Server.method_of(request.method), headers: request.headers, body: if (request.body.is_empty()) Empty else Http.plain_text(request.body) })
		answered =
			match sent {
				Ok(answer) => Ok({ status: answer.status, headers: answer.headers, body: answer.text() })
				Err(HttpErr(why)) => Err(HttpErr(why))
				Err(TimedOut) => Err(HttpErr("timed out"))
				Err(TooLarge) => Err(HttpErr("its answer was too large"))
			}
		Endpoint.answer(endpoint, answered)
	}

	## The cookies the browser named `who` has now, each `{ name, value }`.
	cookies! : Str => List({ name : Str, value : Str })
	cookies! = |who| {
		kept : Try(List({ name : Str, value : Str }), _)
		kept = Kv.get!(Test.jar_key(who))
		kept ?? []
	}

	## Gives the browser named `who` the cookies a response sets (its `set-cookie` headers), as if it
	## had come to that browser: a session a test starts in the server itself (`Auth.sign_in!`'s
	## answer), say.
	keep! : Str, Server.Response => {}
	keep! = |who, response| {
		set = response.headers.keep_if(|each| each.name.with_ascii_lowercased() == "set-cookie").map(|each| each.value)
		Kv.set!(Test.jar_key(who), Test.with_set(Test.cookies!(who), set), {})
	}

	## One request of `visit!`'s, its redirect not followed: the browser's cookies sent, and the
	## ones the answer sets kept.
	once! : Str, Str, Http.Init => Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])
	once! = |who, path, init| {
		jar = Test.cookies!(who)
		cookie = if (jar.is_empty()) [] else [{ name: "cookie", value: Str.join_with(jar.map(|each| "${each.name}=${each.value}"), "; ") }]
		origin = if (init.method == Get or init.method == Head) [] else [{ name: "origin", value: Host.setting!("listening_url") }]
		given = |name| init.headers.any(|each| each.name.with_ascii_lowercased() == name)
		added = cookie.concat(origin).keep_if(|each| !given(each.name))
		answer = Test.fetch!(path, { ..init, headers: init.headers.concat(added) })?
		set = answer.headers.keep_if(|each| each.name == "set-cookie").map(|each| each.value)
		if !set.is_empty() {
			Kv.set!(Test.jar_key(who), Test.with_set(jar, set), {})
		}
		Ok(answer)
	}

	## A cookie jar after an answer's `set-cookie`s: each named one replaced, and one set to expire
	## (`Max-Age=0`, or empty) let go of.
	with_set : List({ name : Str, value : Str }), List(Str) -> List({ name : Str, value : Str })
	with_set = |jar, set|
		set.fold(
			jar,
			|so_far, line| {
				parts = line.split_on(";").map(|part| part.trim())
				pair = parts.first() ?? ""
				match pair.split_first("=") {
					Ok({ before, after }) => {
						name = before.trim()
						gone = after.is_empty() or parts.drop_first(1).any(|part| part.with_ascii_lowercased() == "max-age=0")
						kept = so_far.keep_if(|each| each.name != name)
						if (gone) kept else kept.append({ name, value: after })
					}
					Err(_) => so_far
				}
			},
		)

	## Where the browser named `who` keeps its cookies (the server's memory, `Kv`).
	jar_key : Str -> Str
	jar_key = |who| "rocx:test:cookies:${who}"

	## A `location` as a path of the app's: one that names the server itself loses its origin.
	own_path! : Str => Str
	own_path! = |to| {
		here = Host.setting!("listening_url")
		if (to.starts_with(here)) to.drop_prefix(here) else to
	}

	## A story as a test (D-224), which rocx writes for each of a dev build's stories: its page,
	## at `path` (`/__rocx/stories/<id>`), asked of the server itself as a browser first asks for
	## it. It fails, saying why in words:
	##
	## - when the answer is a 5xx: the story crashed or failed as the server rendered it (the answer
	##   says why under `--dev`);
	## - when its own part isn't on the page: something in it failed (a read refused with a 404,
	##   say), and a boundary around it (the app's error page, say) shows in its place;
	## - on each `expect` of `check` that is false: the story's `test`, given the story's own part of
	##   the page's HTML (`<story name="Tip" test={|page| { expect … }}>`, D-258), what is between
	##   its comments (`Test.story_part`), without the app's layout around it.
	##
	## Any other status passes: a 404 a "not found" story sets with `<HttpStatusCode code={404} />`
	## in its own part, say.
	story : Str, Str, (Str -> {}) -> Defined
	story = |name, path, check| {
		name,
		run!: ||
			match Test.fetch!(path, { headers: [{ name: "accept", value: "text/html" }] }) {
				Err(why) => Err("its page couldn't be asked for: ${Str.inspect(why)}")
				Ok(page) =>
					if page.status >= 500 {
						Err("its page failed as the server rendered it (${page.status.to_str()}): ${Test.said(page.text())}")
					} else {
						match Test.story_part(page.text()) {
							Ok(shown) => {
								check(shown)
								Ok({})
							}
							Err(NoPart) => Err("it isn't on its page (${page.status.to_str()}): something in it failed, and a boundary around it shows in its place: ${Test.said(page.text())}")
						}
					}
			},
		page: Story(path),
	}

	## A story's own part of its page's HTML: what is between the comments the server writes around
	## it (`<!--story-->…<!--/story-->`, `Html.story`), up to the first that closes it (what follows,
	## as the page's data, may hold the same text); `NoPart` when there are none.
	story_part : Str -> Try(Str, [NoPart])
	story_part = |html|
		match html.split_first("<!--story-->") {
			Ok({ after, .. }) =>
				match after.split_first("<!--/story-->") {
					Ok({ before, .. }) => Ok(before)
					Err(NotFound) => Err(NoPart)
				}
			Err(NotFound) => Err(NoPart)
		}

	## What a page that failed says, without its markup, its scripts and styles (the page's data),
	## and no longer than a few lines.
	said : Str -> Str
	said = |html| {
		var $text = []
		var $in_tag = Bool.False
		for byte in Test.unscripted(html).to_utf8() {
			if byte == '<' {
				$in_tag = Bool.True
				$text = $text.append(' ')
			} else if byte == '>' {
				$in_tag = Bool.False
			} else if !$in_tag {
				$text = $text.append(byte)
			}
		}
		words = Str.from_utf8_lossy($text).split_on(" ").map(|word| word.trim()).keep_if(|word| !word.is_empty())
		shown = Str.join_with(words, " ")
		if shown.to_utf8().len() > 400 {
			Str.from_utf8_lossy(shown.to_utf8().take_first(400)).concat("…")
		} else {
			shown
		}
	}

	## HTML without its `<script>` and `<style>` elements.
	unscripted : Str -> Str
	unscripted = |html| {
		var $left = html
		var $kept = ""
		var $more = Bool.True
		while $more {
			match Test.first_opened($left) {
				Ok({ before, tag, after }) => {
					$kept = $kept.concat(before)
					$left =
						match after.split_first("</${tag}>") {
							Ok({ after: rest, .. }) => rest
							Err(NotFound) => ""
						}
				}
				Err(NotFound) => {
					$kept = $kept.concat($left)
					$more = Bool.False
				}
			}
		}
		$kept
	}

	## Where the first `<script` or `<style` element opens: what is before it, its tag and the rest.
	first_opened : Str -> Try({ before : Str, tag : Str, after : Str }, [NotFound])
	first_opened = |html| {
		opened = |tag|
			match html.split_first("<${tag}") {
				Ok({ before, after }) => Ok({ before, tag, after })
				Err(NotFound) => Err(NotFound)
			}
		match (opened("script"), opened("style")) {
			(Ok(script), Ok(style)) => Ok(if (script.before.to_utf8().len() <= style.before.to_utf8().len()) script else style)
			(Ok(script), Err(NotFound)) => Ok(script)
			(Err(NotFound), found) => found
		}
	}

	## The plugin that answers `rocx test` under `--test` (rocx adds it to an app with tests, in a
	## dev build): `GET /__rocx/test` lists the tests, `POST /__rocx/test/<n>` runs the n-th.
	plugin : List(Defined) -> Plugin.Value(context)
	plugin = |tests| {
		name: "test",
		early: [
			{ method: Get, path: "/__rocx/test", under: [Test], answer!: |_| Test.json(200, Test.listed(tests)) },
			{ method: Post, path: "/__rocx/test/[n]", under: [Test], answer!: |request| Test.ran!(tests, request) },
		],
	}

	## The tests' names, as JSON, and a story's page (`""` for another test):
	## `[{"name":"…","story":"/__rocx/stories/…"}, …]`.
	listed : List(Defined) -> Str
	listed = |tests|
		Json.to_str(
			tests.map(
				|test| {
					name: test.name,
					story: match test.page {
						Story(path) => path
						None => ""
					},
				},
			),
		)

	## Runs the test the request's path numbers, from 0: what it came to, as JSON
	## (`{"name","failed","error"}`: the `expect`s that failed, and what else failed it, in words, or
	## "": a test's `Err`, `returned Err: …`, or why a story did).
	ran! : List(Defined), Server.Request => Server.Response
	ran! = |tests, request| {
		wanted = U64.from_str(request.path.split_on("/").last() ?? "")
		match wanted {
			Err(_) => Test.json(400, Json.to_str({ error: "a test's number, from 0: POST /__rocx/test/0" }))
			Ok(n) =>
				match tests.get(n) {
					Err(_) => Test.json(404, Json.to_str({ error: "no test ${n.to_str()}: there are ${tests.len().to_str()}" }))
					Ok(test) => {
						# What failed before it (the request's own) isn't the test's.
						_ = Host.expects_failed!({})
						ran = (test.run!)()
						failed : List(Str)
						failed = Json.parse(Host.expects_failed!({})) ?? []
						error =
							match ran {
								Ok({}) => ""
								Err(why) => why
							}
						Test.json(200, Json.to_str({ name: test.name, failed, error }))
					}
				}
		}
	}

	## A JSON answer.
	json : U16, Str -> Server.Response
	json = |status, body| Server.response({ status, type: "application/json", body: Text(body) })
}

expect Test.with_set([], ["session=abc; Path=/; HttpOnly"]) == [{ name: "session", value: "abc" }]
expect Test.with_set([{ name: "session", value: "abc" }, { name: "theme", value: "dark" }], ["session=xyz; Path=/"]) == [{ name: "theme", value: "dark" }, { name: "session", value: "xyz" }]
expect Test.with_set([{ name: "session", value: "abc" }], ["session=; Max-Age=0"]) == []
expect Test.with_set([{ name: "session", value: "abc" }], ["session=abc; max-age=0; Path=/"]) == []
expect Test.with_set([{ name: "a", value: "1" }], ["not a cookie"]) == [{ name: "a", value: "1" }]
expect Test.listed([]) == "[]"
expect Test.story_part("<body><header>Acme</header><!--story--><p>Tip</p><!--/story--></body>") == Ok("<p>Tip</p>")
expect Test.story_part("<body><!--story--><p>Tip</p><!--/story--><script type=\"application/json\">[\"<!--/story-->\"]</script></body>") == Ok("<p>Tip</p>")
expect Test.said("<title>Acme</title><body><p>Not found</p><script type=\"application/json\">[\"GET /api/note\"]</script><style>p { color: red }</style> <em>Again</em></body>") == "Acme Not found Again"
expect Test.story_part("<body><!--errored:failed--><p>Broken</p><!--/errored--></body>") == Err(NoPart)
expect Test.listed([Test.story("Tip", "/__rocx/stories/Tip", |_| {}), Test.define("plain", || Ok({}))]) == "[{\"name\":\"Tip\",\"story\":\"/__rocx/stories/Tip\"},{\"name\":\"plain\",\"story\":\"\"}]"
