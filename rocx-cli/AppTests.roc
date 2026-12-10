## `rocx test`'s tests that do things (D-218): the app's `Test.define`s, which rocx build lists in
## Generated/App (`App.tests`) for a dev build, run in the app's own server. The server is built as
## `rocx dev` builds it, started with `--dev --test` on a free port, its output in
## `build/rocx-test/server.log`, on a database of its own: a new SQLite (or Turso) file in `build/rocx-test/`,
## or, for a Postgres app, `DATABASE_URL` as it is. Then each test is one request of its own
## (`POST /__rocx/test/<n>`), in the order rocx found them, and what it came to is said as it comes.
## The tests share that database, as a later request would. With `--browser` (D-258), a story's page
## is then opened in Chromium too (`StoryPages`).
import pf.Child
import pf.Cmd
import pf.Events
import pf.Http
import pf.Stdout
import pf.Time
import Fs
import StoryPages
import Term
import Text
import Value

AppTests := [].{

	## What `rocx test` runs the tests with: the app's directory, its server as built, the
	## directories it serves files from, the database it is on (`Sqlite`, `Turso` or `Postgres`,
	## from its main.roc), the server's other options (its `.env`), and whether each story's page
	## is opened in Chromium too (`--browser`: the headless shell `Chrome.find!` found).
	Run : { dir : Str, server : Str, statics : List(Str), database : [Sqlite, Turso, Postgres], flags : List(Str), browser : [Chromium(Str), Off] }

	## A test as the server lists it: its name, and for a story's, its page's path.
	Listed : { name : Str, page : [Story(Str), None] }

	## How many passed and failed.
	Counts : { passed : U64, failed : U64 }

	## Whether the app's Generated/App lists tests (a dev build's `App.tests`).
	listed! : Str => Bool
	listed! = |dir| Fs.read_or_empty!(Fs.join([dir, "Generated", "App.roc"])).contains("\n\ttests = [")

	## The tests run, each said as it ends: how many passed and failed, or why they couldn't run.
	run! : Run => Try(Counts, [Failed(Str)])
	run! = |job| {
		# Not build/test, which packages/testing's buildForTests writes for the app's Node tests.
		work = Fs.join([job.dir, "build", "rocx-test"])
		Fs.delete_all!(work)
		Fs.make_dirs!(work)
		log = Fs.join([work, "server.log"])
		database =
			match job.database {
				Sqlite => ["--database-url", "sqlite:${Fs.join([work, "app.db"])}"]
				Turso => ["--database-url", "turso:${Fs.join([work, "app.db"])}"]
				Postgres => []
			}
		port =
			match Http.free_port!() {
				Ok(free) => free.to_str()
				Err(NoPort(why)) => return Err(Failed("no free port for the app's server: ${why}"))
			}
		statics = job.statics.join_map(|each| ["--static", each])
		# Started where its files go (data/, a SQLite app's other files), not in the app's folder.
		child =
			match Cmd.new(job.server).args(["--port", port, "--dev", "--test"].concat(database).concat(statics).concat(job.flags)).cwd(work).env("ROCX_LOG", "pretty").log(log).spawn!() {
				Ok(started) => started
				Err(CantStart(why)) => return Err(Failed("the app's server: ${why}"))
			}
		url = "http://127.0.0.1:${port}"
		ran =
			match AppTests.listening!(child, url) {
				Ok(listed) => {
					tested = AppTests.tested!(url, listed, job.browser)
					AppTests.stop!(child)
					match tested {
						Ok(counts) => Ok(counts)
						Err(NoBrowser(why)) => Err(NoBrowser(why))
					}
				}
				Err(Ended(why)) => Err(Failed(why))
				Err(Failed(why)) => {
					AppTests.stop!(child)
					Err(Failed(why))
				}
			}
		match ran {
			Ok(counts) => Ok(counts)
			# Not the server's to say why.
			Err(NoBrowser(why)) => Err(Failed(why))
			Err(Failed(why)) => {
				said = Text.lines(Fs.read_or_empty!(log)).keep_if(|line| !Text.trim(line).is_empty())
				Err(Failed(if (said.is_empty()) why else "${why}\nThe app's server said (${log}):\n${Str.join_with(said.drop_first(if (said.len() > 40) said.len() - 40 else 0), "\n")}"))
			}
		}
	}

	## The tests run, with Chromium when `browser` asks for it and a story is listed: started first, and
	## closed once they have run.
	tested! : Str, List(Listed), [Chromium(Str), Off] => Try(Counts, [NoBrowser(Str)])
	tested! = |url, listed, browser| {
		stories = listed.any(|test| AppTests.is_story(test.page))
		match browser {
			Chromium(binary) if stories => {
				_ = Stdout.line!(Term.dim(Term.styled!(), "Each story's page in Chromium too (${binary})"))
				match StoryPages.open!(binary) {
					Ok(open) => {
						ran = AppTests.each!(url, listed, Opened(open))
						match ran.browser {
							Opened(last) => StoryPages.close!(last)
							Closed => {}
						}
						Ok(ran.counts)
					}
					Err(Failed(why)) => Err(NoBrowser("Chromium didn't start: ${why}"))
				}
			}
			Chromium(_) => {
				AppTests.no_stories!()
				Ok(AppTests.each!(url, listed, Closed).counts)
			}
			Off => Ok(AppTests.each!(url, listed, Closed).counts)
		}
	}

	## Said when `--browser` has no story to open.
	no_stories! : () => {}
	no_stories! = || {
		_ = Stdout.line!(Term.dim(Term.styled!(), "No story to open in Chromium: the app has none"))
		{}
	}

	## Whether a test is a story's.
	is_story : [Story(Str), None] -> Bool
	is_story = |page|
		match page {
			Story(_) => Bool.True
			None => Bool.False
		}

	## Each test run in turn, said as it ends: a story's page opened in the browser after its test in
	## the server passed, when there is one (`Opened`), what went wrong there said after `in Chromium`.
	## What they came to, and the browser as it is after them, for the caller to close (a story that
	## went wrong in it leaves a new tab).
	each! : Str, List(Listed), [Opened(StoryPages.Open), Closed] => { counts : Counts, browser : [Opened(StoryPages.Open), Closed] }
	each! = |url, listed, browser| {
		styled = Term.styled!()
		var $counts = { passed: 0, failed: 0 }
		var $browser = browser
		var $n = 0
		for test in listed {
			name = test.name
			n = $n
			$n = $n + 1
			started = Time.now_ms!()
			served = AppTests.ran!(url, n)
			problems =
				match ($browser, test.page) {
					(Opened(open), Story(path)) if served.is_empty() => {
						checked = StoryPages.checked!(open, "${url}${path}")
						$browser = Opened(checked.open)
						checked.problems.map(|problem| "in Chromium: ${problem}")
					}
					_ => served
				}
			took = Term.dim(styled, Term.took(Time.now_ms!() - started))
			if problems.is_empty() {
				_ = Stdout.line!("  ${Term.green(styled, "✓")} ${name} ${took}")
				$counts = { ..$counts, passed: $counts.passed + 1 }
			} else {
				_ = Stdout.line!("  ${Term.red(styled, "✗")} ${name} ${took}")
				for problem in problems {
					_ = Stdout.line!("      ${problem}")
				}
				$counts = { ..$counts, failed: $counts.failed + 1 }
			}
		}
		{ counts: $counts, browser: $browser }
	}

	## The n-th test run: what failed in it (its `expect`s, its `Err`, a crash); none when it passed.
	ran! : Str, U64 => List(Str)
	ran! = |url, n|
		match Http.post!("${url}/__rocx/test/${n.to_str()}", [], []) {
			Err(CantPost(why)) => [why]
			Ok(answer) =>
				if answer.status != 200 {
					# A crash: the server answers 500 with why, under --dev.
					why = Text.trim(Str.from_utf8_lossy(answer.body))
					["crashed (${answer.status.to_str()}): ${if (why.is_empty()) "the server's log says why" else why}"]
				} else {
					match Value.parse(Str.from_utf8_lossy(answer.body)) {
						Err(BadJson(why)) => ["its answer isn't JSON: ${why}"]
						Ok(said) => {
							error = Value.str_or(Value.field(said, "error"), "")
							Value.items(Value.field(said, "failed")).map(|each| Value.str_or(each, "expect failed")).concat(if (error.is_empty()) [] else [error])
						}
					}
				}
		}

	## Waits until the server answers `GET /__rocx/test` (up to a minute): the tests, in order, each
	## its name and a story's page (`"story"`, `""` for another test). `Ended` when the server ended
	## first.
	listening! : Child, Str => Try(List(Listed), [Ended(Str), Failed(Str)])
	listening! = |child, url| {
		started = Time.now_ms!()
		while Time.now_ms!() - started < 60_000 {
			match Http.get!("${url}/__rocx/test", []) {
				Ok(answer) if answer.status == 200 =>
					return match Value.parse(Str.from_utf8_lossy(answer.body)) {
						Ok(listed) => Ok(Value.items(listed).map(AppTests.listed_of))
						Err(BadJson(why)) => Err(Failed("GET /__rocx/test: ${why}"))
					}
				Ok(answer) => return Err(Failed("GET /__rocx/test answered ${answer.status.to_str()}: is the server one rocx built with tests?"))
				Err(_) => {}
			}
			match Events.next!(50) {
				Exited(id, code) if id == child.id() => return Err(Ended("the app's server ended (exit ${code.to_str()}) before it listened"))
				Signal(_) => return Err(Failed("stopped"))
				_ => {}
			}
		}
		Err(Failed("the app's server didn't listen within a minute"))
	}

	## A test as `GET /__rocx/test` lists it.
	listed_of : Value -> Listed
	listed_of = |each| {
		page = Value.str_or(Value.field(each, "story"), "")
		{ name: Value.str_or(Value.field(each, "name"), ""), page: if (page.is_empty()) None else Story(page) }
	}

	## SIGTERM, then up to ten seconds for it to end, then SIGKILL.
	stop! : Child => {}
	stop! = |child| {
		Child.terminate!(child)
		started = Time.now_ms!()
		while Time.now_ms!() - started < 10_000 {
			match Events.next!(100) {
				Exited(id, _) if id == child.id() => return {}
				_ => {}
			}
		}
		Child.kill!(child)
	}
}
