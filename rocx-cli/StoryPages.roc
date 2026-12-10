## `rocx test --browser`'s half (D-258): each story's page opened in Chromium's headless shell
## (packages/headless), once its test in the server has passed. The page must hydrate strictly
## (`window.rocxStrict`: a page that isn't what the browser's half renders throws, D-112), and
## nothing may reach `rocx:error` (D-221) or the console: what the page throws, and an error or a
## warning it logs, which is how the engine says what went wrong. Chromium alone, as packages/headless
## drives no Gecko yet (its PROPOSALS.md, 1).
import headless.Chrome
import headless.Tab
import tools.JsonValue

StoryPages := [].{

	## The browser, and the tab each story's page is opened in, one after another.
	Open : { chrome : Chrome, tab : Tab }

	## How long a page may take to load, and then to hydrate.
	wait_ms : U64
	wait_ms = 10_000

	## What the tab runs in each page before the page's own scripts: strict hydration, and
	## `rocx:ready`, each `rocx:error`, and a throw nothing caught noted for `problems!` to read.
	watch : Str
	watch =
		\\window.rocxStrict = true;
		\\window.__rocxErrors = [];
		\\document.addEventListener("rocx:ready", () => { window.__rocxReady = true; });
		\\document.addEventListener("rocx:error", (event) => { window.__rocxErrors.push(event.detail ?? {}); });
		\\addEventListener("error", () => { window.__rocxThrew = true; });
		\\addEventListener("unhandledrejection", () => { window.__rocxThrew = true; });

	## Chromium (`binary`, `Chrome.find!`'s) started, and a tab opened that watches each page.
	open! : Str => Try(Open, [Failed(Str)])
	open! = |binary| {
		chrome =
			match Chrome.launch!(binary) {
				Ok(launched) => launched
				Err(CantLaunch(why)) => return Err(Failed(why))
			}
		watched =
			match Chrome.open!(chrome) {
				Ok(tab) => Tab.before_each_document!(tab, StoryPages.watch).map_ok(|{}| tab)
				Err(Failed(why)) => Err(Failed(why))
			}
		match watched {
			Ok(tab) => Ok({ chrome, tab })
			Err(Failed(why)) => {
				Chrome.close!(chrome)
				Err(Failed(why))
			}
		}
	}

	## The tab closed, and the browser.
	close! : Open => {}
	close! = |open| {
		Tab.close!(open.tab)
		Chrome.close!(open.chrome)
	}

	## What went wrong as the page at `url` loaded and hydrated, each said in a line: none when it
	## hydrated strictly and nothing reached `rocx:error` or the console. A page that doesn't load the
	## runtime (`/rocx/start.js`) has nothing to hydrate: what it threw and logged is all.
	problems! : Tab, Str => List(Str)
	problems! = |tab, url| {
		# What the page before it said as it went.
		_ = Tab.console!(tab)
		match Tab.goto!(tab, url, StoryPages.wait_ms) {
			Ok({}) => {}
			Err(Failed(why)) => return [why]
		}
		hydrates = Tab.eval!(tab, "Boolean(document.querySelector('script[data-rocx][src*=\"rocx/start.js\"]'))") == Ok(Boolean(Bool.True))
		waited =
			if hydrates {
				Tab.wait!(tab, "window.__rocxReady || window.__rocxThrew || window.__rocxErrors.length > 0", StoryPages.wait_ms)
			} else {
				Ok({})
			}
		# The effects hydrating held run after it, and a frame or two follow: what they say counts too.
		_ = Tab.eval!(tab, "new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done(true))))")
		said = Tab.console!(tab).keep_oks(StoryPages.problem_of)
		errors = StoryPages.rocx_errors(Tab.eval!(tab, "window.__rocxErrors ?? []") ?? Null)
		ready = Tab.eval!(tab, "window.__rocxReady === true") == Ok(Boolean(Bool.True))
		unready =
			if hydrates and !ready and said.is_empty() and errors.is_empty() {
				match waited {
					Ok({}) => ["it didn't hydrate"]
					Err(Failed(why)) => ["it didn't hydrate in ${(StoryPages.wait_ms // 1000).to_str()} s (${why})"]
				}
			} else {
				[]
			}
		said.concat(errors).concat(unready)
	}

	## What the console said, as a problem: what the page threw (its first line: the stack after it is
	## the engine's), or an error or a warning it logged; `Fine` for anything else it logged.
	problem_of : Tab.Said -> Try(Str, [Fine])
	problem_of = |said|
		match said {
			Threw(why) => Ok("threw ${StoryPages.first_line(why)}")
			Logged(Error, text) => Ok("logged an error: ${text}")
			Logged(Warning, text) => Ok("logged a warning: ${text}")
			Logged(Info, _) => Err(Fine)
			Logged(Log, _) => Err(Fine)
			Logged(Debug, _) => Err(Fine)
		}

	## What reached `rocx:error` (D-221), each `{ kind, message }` the page noted, as a problem.
	rocx_errors : JsonValue -> List(Str)
	rocx_errors = |noted|
		match noted {
			Array(details) =>
				details.map(
					|detail| {
						text = |key|
							match detail.get(key) {
								Ok(String(value)) => value
								_ => ""
							}
						"rocx:error (${text("kind")}): ${text("message")}"
					},
				)
			_ => []
		}

	## The first line of a text.
	first_line : Str -> Str
	first_line = |text|
		match text.split_first("\n") {
			Ok({ before, .. }) => before
			Err(NotFound) => text
		}
}

expect StoryPages.problem_of(Threw("Error: rocx: the page isn't what the app renders (expected <p>)\n    at hydrate (engine.js:1:2)")) == Ok("threw Error: rocx: the page isn't what the app renders (expected <p>)")
expect StoryPages.problem_of(Logged(Warning, "rocx: <img src> can't be set")) == Ok("logged a warning: rocx: <img src> can't be set")
expect StoryPages.problem_of(Logged(Log, "hello")) == Err(Fine)
expect StoryPages.rocx_errors(Array([Object([{ name: "kind", value: String("crash") }, { name: "message", value: String("no label") }])])) == ["rocx:error (crash): no label"]
expect StoryPages.rocx_errors(Null) == []
