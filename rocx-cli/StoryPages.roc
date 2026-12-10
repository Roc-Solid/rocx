## `rocx test --browser`'s half (D-258): each story's page opened in Chromium's headless shell
## (packages/headless), once its test in the server has passed. As the page loads and hydrates, and
## for two frames after, it must hydrate strictly (`window.rocxStrict`: a page that isn't what the
## browser's half renders throws, D-112), and nothing may reach `rocx:error` (D-221) or come to the
## console as an error or a warning: what the page throws, and an error or a warning it logs, which
## is how the engine says what went wrong. What it says after that isn't seen. A page that stops
## answering (a script that never ends) fails in the time a page has, and after any problem the next
## story gets a new tab. Chromium alone, as packages/headless drives no Gecko yet (its PROPOSALS.md,
## 1).
import pf.Time
import headless.Chrome
import headless.Tab
import tools.JsonValue

StoryPages := [].{

	## The browser, and the tab the next story's page is opened in (`Lost`: none could be opened
	## after the last one was closed, and why).
	Open : { chrome : Chrome, tab : [Watching(Tab), Lost(Str)] }

	## How long a page may take to load, and then to hydrate; a call into it that isn't answered in
	## that time means the page stopped answering.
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
		match StoryPages.watching!(chrome) {
			Ok(tab) => Ok({ chrome: chrome, tab: Watching(tab) })
			Err(Failed(why)) => {
				Chrome.close!(chrome)
				Err(Failed(why))
			}
		}
	}

	## A new tab that watches each page it loads, its calls given `wait_ms` to be answered.
	watching! : Chrome => Try(Tab, [Failed(Str)])
	watching! = |chrome| {
		tab = Tab.with_timeout(Chrome.open!(chrome)?, StoryPages.wait_ms)
		match Tab.before_each_document!(tab, StoryPages.watch) {
			Ok({}) => Ok(tab)
			Err(Failed(why)) => {
				Tab.close!(tab)
				Err(Failed(why))
			}
		}
	}

	## The tab closed, and the browser.
	close! : Open => {}
	close! = |open| {
		match open.tab {
			Watching(tab) => Tab.close!(tab)
			Lost(_) => {}
		}
		Chrome.close!(open.chrome)
	}

	## The story's page at `url` opened: what went wrong (`problems!`), and the browser for the next
	## story. After anything went wrong, the tab is closed and a new one opened in its place: a page
	## that stopped answering keeps its tab busy, and one that went wrong may say more later.
	checked! : Open, Str => { problems : List(Str), open : Open }
	checked! = |open, url|
		match open.tab {
			Lost(why) => { problems: ["no tab to open it in: ${why}"], open: open }
			Watching(tab) => {
				problems = StoryPages.problems!(tab, url)
				if problems.is_empty() {
					{ problems: problems, open: open }
				} else {
					Tab.close!(tab)
					next =
						match StoryPages.watching!(open.chrome) {
							Ok(fresh) => Watching(fresh)
							Err(Failed(why)) => Lost(why)
						}
					{ problems: problems, open: { chrome: open.chrome, tab: next } }
				}
			}
		}

	## What went wrong as the page at `url` loaded and hydrated, each said in a line: none when it
	## hydrated strictly and nothing reached `rocx:error` or came to the console as an error or a
	## warning, up to two frames after. A page that doesn't load the runtime (`/rocx/start.js`) has
	## nothing to hydrate: what it threw and logged is all.
	problems! : Tab, Str => List(Str)
	problems! = |tab, url| {
		# What the page before it said as it went.
		_ = Tab.console!(tab)
		match Tab.goto!(tab, url, StoryPages.wait_ms) {
			Ok({}) => {}
			Err(Failed(why)) => return [why]
		}
		hydrates =
			match Tab.eval!(tab, "Boolean(document.querySelector('script[data-rocx][src*=\"rocx/start.js\"]'))") {
				Ok(found) => found == Boolean(Bool.True)
				Err(Failed(why)) => return [why]
			}
		if hydrates {
			match StoryPages.settled!(tab) {
				Ok(Settled) => {}
				Ok(Unready) => return StoryPages.said!(tab).append("it didn't hydrate in ${(StoryPages.wait_ms // 1000).to_str()} s")
				Err(Failed(why)) => return StoryPages.said!(tab).append(why)
			}
		}
		# The effects hydrating held run after it, and a frame or two follow: what they say counts too.
		match Tab.eval!(tab, "new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done({ ready: window.__rocxReady === true, errors: window.__rocxErrors ?? [] }))))") {
			Err(Failed(why)) => StoryPages.said!(tab).append(why)
			Ok(state) => {
				said = StoryPages.said!(tab)
				errors = StoryPages.rocx_errors(state.get("errors") ?? Null)
				ready = state.get("ready") == Ok(Boolean(Bool.True))
				said.concat(errors).concat(if (hydrates and !ready and said.is_empty() and errors.is_empty()) ["it didn't hydrate"] else [])
			}
		}
	}

	## Waits up to `wait_ms` for hydrating to end: ready, or stopped by what went wrong (`Settled`);
	## `Unready` when it hadn't by then.
	settled! : Tab => Try([Settled, Unready], [Failed(Str)])
	settled! = |tab| {
		started = Time.now_ms!()
		while Time.now_ms!() - started < StoryPages.wait_ms {
			match Tab.eval!(tab, "Boolean(window.__rocxReady || window.__rocxThrew || window.__rocxErrors.length > 0)") {
				Ok(ended) if ended == Boolean(Bool.True) => return Ok(Settled)
				Ok(_) => Time.sleep!(25)
				Err(Failed(why)) => return Err(Failed(why))
			}
		}
		Ok(Unready)
	}

	## What the page said on its console since it was last asked, as problems.
	said! : Tab => List(Str)
	said! = |tab| Tab.console!(tab).keep_oks(StoryPages.problem_of)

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
