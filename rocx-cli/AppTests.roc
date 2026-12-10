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
import Build
import Fs
import Problem
import Remap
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

	## The app, its server started: where the server listens, and the app's `.roc` files, where a
	## false `expect` is looked for (listed once, outside the build's output, `Build.is_output`).
	Started : { url : Str, modules : List(Str) }

	## What the server said failed in a test, and how many times it said it (an `expect` in a loop).
	Failure : { said : Str, times : U64 }

	## A false `expect`, as the server reports it (the compiler's words): the file of the module the
	## compiler names (`Badge.roc`), the line there, the column (in bytes, from 1) where `expect`
	## starts, and the condition, each run of whitespace one space, cut at 120 bytes with `...`.
	FalseExpect : { file : Str, line : U64, column : U64, condition : Str }

	## A file that may be the module the compiler names, and its line where the `expect` would be.
	Candidate : { path : Str, line : Str }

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
					modules = Fs.files!(job.dir, ".roc", Build.is_output)
					tested = AppTests.tested!({ url, modules }, listed, job.browser)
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
	tested! : Started, List(Listed), [Chromium(Str), Off] => Try(Counts, [NoBrowser(Str)])
	tested! = |started, listed, browser| {
		stories = listed.any(|test| AppTests.is_story(test.page))
		match browser {
			Chromium(binary) if stories => {
				_ = Stdout.line!(Term.dim(Term.styled!(), "Each story's page in Chromium too (${binary})"))
				match StoryPages.open!(binary) {
					Ok(open) => {
						ran = AppTests.each!(started, listed, Opened(open))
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
				Ok(AppTests.each!(started, listed, Closed).counts)
			}
			Off => Ok(AppTests.each!(started, listed, Closed).counts)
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
	each! : Started, List(Listed), [Opened(StoryPages.Open), Closed] => { counts : Counts, browser : [Opened(StoryPages.Open), Closed] }
	each! = |started, listed, browser| {
		styled = Term.styled!()
		var $counts = { passed: 0, failed: 0 }
		var $browser = browser
		var $n = 0
		for test in listed {
			name = test.name
			n = $n
			$n = $n + 1
			began = Time.now_ms!()
			served = AppTests.ran!(started, n)
			problems =
				match ($browser, test.page) {
					(Opened(open), Story(path)) if served.is_empty() => {
						checked = StoryPages.checked!(open, "${started.url}${path}")
						$browser = Opened(checked.open)
						checked.problems.map(|problem| "in Chromium: ${problem}")
					}
					_ => served
				}
			took = Term.dim(styled, Term.took(Time.now_ms!() - began))
			if problems.is_empty() {
				_ = Stdout.line!("  ${Term.green(styled, "✓")} ${name} ${took}")
				$counts = { ..$counts, passed: $counts.passed + 1 }
			} else {
				_ = Stdout.line!("  ${Term.red(styled, "✗")} ${name} ${took}")
				for problem in problems {
					_ = Stdout.line!("      ${problem.replace_each("\n", "\n      ")}")
				}
				$counts = { ..$counts, failed: $counts.failed + 1 }
			}
		}
		{ counts: $counts, browser: $browser }
	}

	## The n-th test run: what failed in it (its `expect`s, each placed in the app's files and said
	## once with how many times it failed, its `Err`, a crash); none when it passed.
	ran! : Started, U64 => List(Str)
	ran! = |started, n|
		match Http.post!("${started.url}/__rocx/test/${n.to_str()}", [], []) {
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
							failed = Value.items(Value.field(said, "failed")).map(|each| Value.str_or(each, "expect failed"))
							var $placed = []
							for failure in AppTests.grouped(failed) {
								$placed = $placed.append(AppTests.placed!(started, failure))
							}
							$placed.concat(if (error.is_empty()) [] else [error])
						}
					}
				}
		}

	## The failures said alike, each once with how many times it was said, in the order each was
	## first said: an `expect` in a loop that is false 500 times is one report.
	grouped : List(Str) -> List(Failure)
	grouped = |said| {
		var $groups = []
		for each in said {
			$groups =
				match $groups.find_first_index(|group| group.said == each) {
					Ok(i) => $groups.update(i, |group| { ..group, times: group.times + 1 }) ?? $groups
					Err(NotFound) => $groups.append({ said: each, times: 1 })
				}
		}
		$groups
	}

	## A false `expect` as the server reports it (`expect failed at Badge.roc:14:3:
	## page.contains("Old")`: the compiler names the module alone), said as `rocx check` says a
	## problem (`Problem`): its file from the working directory, the `.rocx` one when the module was
	## written from one (its lines kept), its line and column, and the line with a caret under it.
	## Anything else, and an `expect` that isn't in exactly one of the app's modules of that name
	## (`chosen`), is said as it came. Either ends with how many times it was said, when more than
	## once (`(×500)`).
	placed! : Started, Failure => Str
	placed! = |started, failure| {
		times = if (failure.times > 1) " (×${failure.times.to_str()})" else ""
		match AppTests.false_expect(failure.said) {
			Err(NotAnExpect) => "${failure.said}${times}"
			Ok(expect_at) =>
				match AppTests.module_of!(started.modules, expect_at) {
					Err(NotFound) => "${failure.said}${times}"
					Ok(found) => {
						cwd = Fs.cwd!()
						column = AppTests.units_column(found.line, expect_at.column)
						place =
							match Remap.entry!(found.path, cwd) {
								Some(entry) => {
									source = entry.source.get(expect_at.line - 1) ?? ""
									# The same code on the .rocx line: `expect`, 6 units wide.
									{ file: Fs.resolve(cwd, [entry.rocx]), column: Remap.map_column(found.line, source, column.to_i64_wrap(), 6).to_u64_wrap() }
								}
								None => { file: found.path, column }
							}
						Problem.said!(Problem.error(Path(place.file), Spot({ line: expect_at.line, column: place.column }), "expect failed: ${expect_at.condition}${times}"), cwd)
					}
				}
		}
	}

	## The server's report of a false `expect` (`expect failed at Badge.roc:14:3: …`, the compiler's
	## words) read once, here; `NotAnExpect` for any other text, and for one with no place
	## (`expect failed: x`).
	false_expect : Str -> Try(FalseExpect, [NotAnExpect])
	false_expect = |said| {
		lead = "expect failed at "
		if !said.starts_with(lead) {
			return Err(NotAnExpect)
		}
		match said.drop_prefix(lead).split_first(": ") {
			Ok({ before: at, after: condition }) =>
				match at.split_on(":") {
					[file, line, column] if file.ends_with(".roc") =>
						match (U64.from_str(line), U64.from_str(column)) {
							(Ok(number), Ok(at_column)) if number > 0 and at_column > 0 => Ok({ file, line: number, column: at_column, condition })
							_ => Err(NotAnExpect)
						}
					_ => Err(NotAnExpect)
				}
			Err(NotFound) => Err(NotAnExpect)
		}
	}

	## The module the compiler names among the app's (`Badge.roc`, beside its `Badge.rocx`, or a
	## package's in Generated/), with its line where the `expect` is: the one `chosen` of those so
	## named.
	module_of! : List(Str), FalseExpect => Try(Candidate, [NotFound])
	module_of! = |modules, expect_at| {
		var $named = []
		for path in modules {
			if path.ends_with("/${expect_at.file}") {
				$named = $named.append({ path, line: Text.lines(Fs.read_or_empty!(path)).get(expect_at.line - 1) ?? "" })
			}
		}
		AppTests.chosen($named, expect_at)
	}

	## Of the files named as the module the compiler names, the one whose line is where it says the
	## false `expect` is (`is_there`); none when no file is, or more than one could be (an `expect`
	## in a module outside the app, a package's, can't be placed in one of the app's of that name).
	chosen : List(Candidate), FalseExpect -> Try(Candidate, [NotFound])
	chosen = |named, expect_at|
		match named.keep_if(|each| AppTests.is_there(each.line, expect_at)) {
			[one] => Ok(one)
			_ => Err(NotFound)
		}

	## Whether `line` is where the compiler says a false `expect` is: `expect` at its byte column, a
	## word of its own (then a space, a tab, `(` or the line's end), and after it the condition, both
	## written as the compiler writes a condition (each run of whitespace one space; a trailing `...`
	## of a cut one dropped). One starts with the other: a condition over several lines has only its
	## start on this line, and code may follow one that ends on it.
	is_there : Str, FalseExpect -> Bool
	is_there = |line, expect_at| {
		bytes = line.to_utf8()
		at = expect_at.column - 1
		word_ends =
			match bytes.get(at + 6) {
				Err(OutOfBounds) => Bool.True
				Ok(byte) => byte == ' ' or byte == '\t' or byte == '(' or byte == '\r'
			}
		if Text.slice(bytes, at, at + 6) != "expect".to_utf8() or !word_ends {
			return Bool.False
		}
		condition = AppTests.one_spaced(expect_at.condition.drop_suffix("..."))
		rest = AppTests.one_spaced(Text.rest(bytes, at + 6))
		alike = |code| code.starts_with(condition) or condition.starts_with(code)
		# `expect (a == b)`: the condition may be what is inside.
		alike(rest) or (rest.starts_with("(") and alike(rest.drop_prefix("(")))
	}

	## Text as the compiler quotes a condition: each run of spaces, tabs and line ends one space, and
	## none at either end.
	one_spaced : Str -> Str
	one_spaced = |text| {
		var $out = []
		var $in_space = Bool.False
		for byte in text.to_utf8() {
			if byte == ' ' or byte == '\t' or byte == '\r' or byte == '\n' {
				$in_space = Bool.True
			} else {
				if $in_space and !$out.is_empty() {
					$out = $out.append(' ')
				}
				$in_space = Bool.False
				$out = $out.append(byte)
			}
		}
		Str.from_utf8_lossy($out)
	}

	## The compiler's byte column on `line` as a column in UTF-16 units, as `Remap` and `Problem`
	## count them.
	units_column : Str, U64 -> U64
	units_column = |line, column| Text.utf16_units(Text.slice(line.to_utf8(), 0, column - 1)) + 1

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

expect AppTests.false_expect("expect failed at Badge.roc:14:3: page.contains(\"Old\")") == Ok({ file: "Badge.roc", line: 14, column: 3, condition: "page.contains(\"Old\")" })
expect AppTests.false_expect("expect failed at Pages.roc:6:3: a: b") == Ok({ file: "Pages.roc", line: 6, column: 3, condition: "a: b" })
expect AppTests.false_expect("returned Err: NotFound") == Err(NotAnExpect)
expect AppTests.false_expect("expect failed at somewhere: x") == Err(NotAnExpect)
expect AppTests.false_expect("expect failed: x") == Err(NotAnExpect)

expect AppTests.grouped(["a", "b", "a", "a"]) == [{ said: "a", times: 3 }, { said: "b", times: 1 }]
expect AppTests.one_spaced("  a ==\n\t\tb  ") == "a == b"
# The compiler counts bytes: Zażółć is 6 characters in 10 bytes.
expect AppTests.units_column("\t<story name=\"Zażółć\" test={|page| expect x}>", 40) == 36

# One file of the name, with the `expect` where the compiler says: it.
expect {
	at = { file: "Badge.roc", line: 14, column: 3, condition: "page.contains(\"Old\")" }
	badge = { path: "/app/components/Badge.roc", line: "\t\texpect page.contains(\"Old\")" }
	AppTests.chosen([badge], at) == Ok(badge)
}

# One file of the name, its line not the `expect` (a package's module of the same name, outside the
# app, has it): none, so the report is said as it came.
expect {
	at = { file: "Badge.roc", line: 14, column: 3, condition: "page.contains(\"Old\")" }
	decoys = [
		{ path: "/app/Badge.roc", line: "\t\texpected = page.contains(\"Old\")" },
		{ path: "/app/test/Badge.roc", line: "\tfront = Test.define(\"expected 404\", || {" },
		{ path: "/app/lib/Badge.roc", line: "\t\t\texpect page.contains(\"Old\")" },
		{ path: "/app/old/Badge.roc", line: "\t\texpect page.contains(\"New\")" },
	]
	decoys.all(|decoy| AppTests.chosen([decoy], at) == Err(NotFound)) and AppTests.chosen([], at) == Err(NotFound)
}

# Two files of the name with an `expect` on that line: the one whose condition it is.
expect {
	at = { file: "Badge.roc", line: 14, column: 3, condition: "page.contains(\"Old\")" }
	draft = { path: "/app/stories/Badge.roc", line: "\t\texpect page.contains(\"New\")" }
	badge = { path: "/app/components/Badge.roc", line: "\t\texpect page.contains(\"Old\")" }
	AppTests.chosen([draft, badge], at) == Ok(badge) and AppTests.chosen([badge, badge], at) == Err(NotFound)
}

# A condition over several lines, written with tabs and two spaces: its start on the line.
expect {
	at = { file: "Pages.roc", line: 6, column: 3, condition: "page.status == 200 and page.contains(\"Old\")" }
	spread = { path: "/app/test/Pages.roc", line: "\t\texpect  page.status ==\t200 and" }
	other = { path: "/app/Pages.roc", line: "\t\texpect page.status == 404" }
	AppTests.chosen([other, spread], at) == Ok(spread)
}

# A condition the compiler cut at 120 bytes, with `...`; and one in parentheses, code after it.
expect {
	long = Str.repeat("a == a and ", 12)
	cut = { file: "Long.roc", line: 2, column: 2, condition: "${Str.from_utf8_lossy(long.to_utf8().take_first(120))}..." }
	parenthesised = { file: "Long.roc", line: 2, column: 2, condition: "a == b" }
	AppTests.is_there("\texpect ${long}b", cut) and AppTests.is_there("\texpect(a == b), next", parenthesised)
}
