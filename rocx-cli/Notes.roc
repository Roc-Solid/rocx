import pf.Cmd
import pf.Stderr
import pf.Stdout
import Text

## A release's notes (D-187), made from what changed between two commits of this repository: what an
## app may still have that rocx refuses now, each with what to write instead, and the decisions
## DECISIONS.md gained. What is gone is read from rocx's own messages, as each commit has them:
## each rule's message in `rocx-cli/Retired.roc` (a string that cites a decision, `(D-170)`), each
## string of `rocx-cli/Transpile.roc` that cites one and says what is gone or what it is now, and
## each command `rocx-cli/main.roc` says is gone (`retired!("rocx lint", …)`). A message the newer
## commit has and the older one doesn't is listed, in the newer one's order. A decision is a
## `## D-nnn` heading of DECISIONS.md the newer commit has and the older one doesn't, linked to its
## line in the file at the newer commit: GitHub shows a file that large as its source, so a line is
## what a link can point at.
##
## Written as Markdown for a release on GitHub (`rocx release-notes`, which the release workflow
## runs), and as a module for the docs site (`rocx site prepare`: site/Generated/Version.roc), which
## also says which release the site's tree is, or how many commits after one it is (`git describe`
## of the nearest release tag).
Notes := [].{

	## A decision: its number (`D-170`), its title as DECISIONS.md writes it (Markdown, code in
	## backticks), and the line its heading is on (from 1).
	Decision : { id : Str, title : Str, line : U64 }

	## What changed between two commits: the version they make (`2026.12.05`), the older commit and
	## the newer one as links name them (a tag, else the whole commit), how many commits the newer
	## has that the older doesn't, what is gone and the decisions made.
	Changes : { version : Str, from : Str, to : Str, commits : U64, gone : List(Str), decisions : List(Notes.Decision) }

	## Where the repository is, for links.
	repository : Str
	repository = "https://github.com/Roc-Solid/rocx"

	## The sentence every release's notes start with (all they said before D-187): how to install it.
	installing : Str -> Str
	installing = |version| "Roc Solid's rocx ${version}. Install: `curl -fsSL https://github.com/Roc-Solid/rocx/releases/latest/download/install.sh | sh` (this version: `| sh -s -- ${version}`). The archives' SHA-256s are in SHA256SUMS and in install.sh."

	## A release's page on GitHub, with its notes.
	release_page : Str -> Str
	release_page = |version| "${Notes.repository}/releases/tag/v${version}"

	## A commit, or a tag, as a reader is shown it: a release tag's version (`2026.11.29` for
	## `v2026.11.29`), else its first ten characters (a commit).
	shown : Str -> Str
	shown = |name|
		if name.starts_with("v") and Text.is_digit(Text.at(name.to_utf8(), 1)) {
			name.drop_prefix("v")
		} else {
			Text.cut(name.to_utf8(), 0, 10)
		}

	## The notes, as Markdown for a release on GitHub: the sentence that says how to install it, what
	## the commits since the release before changed for an app, and the decisions made.
	markdown : Notes.Changes -> Str
	markdown = |changes| {
		since = Notes.shown(changes.from)
		commits = if (changes.commits == 1) "the commit" else "the ${changes.commits.to_str()} commits"
		gone_lines =
			if changes.gone.is_empty() {
				["Nothing an app writes was taken away."]
			} else {
				changes.gone.map(|said| "- ${escaped(said)}")
			}
		decision_lines =
			if changes.decisions.is_empty() {
				["No decisions were made."]
			} else {
				["Each is in DECISIONS.md as this version has it (every archive has the file).", ""].concat(changes.decisions.map(|decision| "- [${decision.id}](${Notes.decision_url(changes.to, decision.line)}) ${decision.title}"))
			}
		lines =
			[
				Notes.installing(changes.version),
				"",
				"What changed in ${commits} after ${since} ([the commits](${Notes.repository}/compare/${changes.from}...${changes.to})). `rocx upgrade ${changes.version}` moves an app onto this version; then `rocx check` says, at each line, what the app still has that is gone, and what to write instead: the first list below.",
				"",
				"## Removed or changed: what to write instead",
				"",
			]
				.concat(gone_lines)
				.concat(["", "## Decisions", ""])
				.concat(decision_lines)
		"${Str.join_with(lines, "\n")}\n"
	}

	## A decision's heading, at `line` of DECISIONS.md as commit or tag `at` has it, on GitHub (as
	## its source: `plain=1`).
	decision_url : Str, U64 -> Str
	decision_url = |at, line| "${Notes.repository}/blob/${at}/DECISIONS.md?plain=1#L${line.to_str()}"

	## What a module of rocx's says is gone, as a commit has it (its text, "" when it has none):
	## `Retired.roc`'s messages, the transpiler's, and the commands that are gone.
	gone : { retired : Str, transpile : Str, main : Str } -> List(Str)
	gone = |texts| retired_messages(texts.retired).concat(gone_messages(texts.transpile)).concat(retired_commands(texts.main))

	## The decisions in DECISIONS.md's text, in its order.
	decisions : Str -> List(Notes.Decision)
	decisions = |text| {
		var $found = []
		var $line = 0
		for each in Text.lines(text) {
			$line = $line + 1
			if each.starts_with("## D-") {
				heading = each.drop_prefix("## ")
				match heading.split_first(" ") {
					Ok({ before, after }) if Text.all_of(before.drop_prefix("D-"), Text.is_digit) and !before.drop_prefix("D-").is_empty() => {
						$found = $found.append({ id: before, title: Text.trim(after), line: $line })
					}
					_ => {}
				}
			}
		}
		$found
	}

	## What `new` has that `old` doesn't, in `new`'s order, each once.
	added : List(Str), List(Str) -> List(Str)
	added = |old, new| Text.unique(new.keep_if(|each| !old.contains(each)))

	## The decisions `new` has that `old` doesn't (by number), in `new`'s order.
	added_decisions : List(Notes.Decision), List(Notes.Decision) -> List(Notes.Decision)
	added_decisions = |old, new| new.keep_if(|decision| !old.any(|before| before.id == decision.id))

	## What the docs site's bar says of the tree it was built from: the release it is (`rocx
	## 2026.11.29`), or how many commits after the release it is (`master, 114 changes after
	## 2026.11.29`); "version unknown" when git couldn't say (`release` "").
	stamp : Str, U64 -> Str
	stamp = |release, after|
		if release.is_empty() {
			"version unknown"
		} else if after == 0 {
			"rocx ${release}"
		} else {
			"master, ${after.to_str()} ${if (after == 1) "change" else "changes"} after ${release}"
		}

	## The release and how many commits after it, from what `git describe --tags --long` says
	## (`v2026.11.29-114-g07dd335`); `release` "" when it isn't that.
	described : Str -> { release : Str, after : U64 }
	described = |said| {
		none = { release: "", after: 0 }
		parts = Text.trim(said).split_on("-")
		n = parts.len()
		if n < 3 {
			return none
		}
		tag = Str.join_with(parts.take_first(n - 2), "-")
		count = parts.get(n - 2) ?? ""
		hash = parts.get(n - 1) ?? ""
		if !(tag.starts_with("v") and hash.starts_with("g") and Text.all_of(count, Text.is_digit) and !count.is_empty()) {
			return none
		}
		match U64.from_str(count) {
			Ok(after) => { release: tag.drop_prefix("v"), after: after }
			Err(_) => none
		}
	}

	## site/Generated/Version.roc: where the tree the site is built from is (`release`, `after`, as
	## `place!` found them), and what changed since that release (`changes`; none when the tree is the
	## release, or git couldn't say).
	module_text : { release : Str, after : U64 }, Notes.Changes -> Str
	module_text = |at, changes| {
		q = Text.roc_string
		notes = if (at.release.is_empty()) "" else Notes.release_page(at.release)
		compare = if (at.release.is_empty() or at.after == 0 or changes.to.is_empty()) "" else "${Notes.repository}/compare/${changes.from}...${changes.to}"
		decision = |each| "\t\t{ id: ${q(each.id)}, title: ${q(each.title)}, url: ${q(Notes.decision_url(changes.to, each.line))} },"
		lines =
			[
				"## Written by `rocx site prepare` (rocx-cli/Notes.roc) from git: the release this site's tree is,",
				"## or comes after, and what changed since it, as `rocx release-notes` writes a release's notes.",
				"## Every build writes it again.",
				"Version := [].{",
				"\t## A decision made since the release: its number, its title (Markdown: code in backticks), and",
				"\t## where its heading is in DECISIONS.md at the tree's commit, on GitHub.",
				"\tDecision : { id : Str, title : Str, url : Str }",
				"",
				"\t## The release the tree is, or comes after (`2026.11.29`); \"\" when git couldn't say.",
				"\trelease : Str",
				"\trelease = ${q(at.release)}",
				"",
				"\t## How many commits after the release the tree is: 0 when it is the release.",
				"\tafter : U64",
				"\tafter = ${at.after.to_str()}",
				"",
				"\t## What the bar says: the release, how many changes after it, or that it isn't known.",
				"\tstamp : Str",
				"\tstamp = ${q(Notes.stamp(at.release, at.after))}",
				"",
				"\t## The release's page on GitHub, with its notes (\"\" with no release).",
				"\tnotes : Str",
				"\tnotes = ${q(notes)}",
				"",
				"\t## The commits since the release, compared on GitHub (\"\" when there are none).",
				"\tcompare : Str",
				"\tcompare = ${q(compare)}",
				"",
				"\t## What an app may still have from the release that rocx refuses now, each with what to write",
				"\t## instead.",
				"\tgone : List(Str)",
				"\tgone = [",
			]
				.concat(changes.gone.map(|said| "\t\t${q(said)},"))
				.concat(["\t]", "", "\t## The decisions made since the release, in order.", "\tdecisions : List(Decision)", "\tdecisions = ["])
				.concat(changes.decisions.map(decision))
				.concat(["\t]", "}", ""])
		Str.join_with(lines, "\n")
	}

	# ---- From git ----

	## git, in `root`, given `args`: what it wrote, or why it couldn't (no git, or its error).
	git! : Str, List(Str) => Try(Str, [Failed(Str)])
	git! = |root, args|
		match Cmd.new("git").args(["-C", root].concat(args)).output!() {
			Ok(ran) if ran.code == 0 => Ok(ran.stdout)
			Ok(ran) => Err(Failed("git ${Str.join_with(args, " ")}: ${Text.trim(ran.stderr)}"))
			Err(CantStart(why)) => Err(Failed("can't run git: ${why}"))
		}

	## The commit `name` (a tag, a branch, a commit) is, whole.
	commit_of! : Str, Str => Try(Str, [Failed(Str)])
	commit_of! = |root, name|
		match Notes.git!(root, ["rev-parse", "--verify", "--quiet", "${name}^{commit}"]) {
			Ok(said) => Ok(Text.trim(said))
			Err(_) => Err(Failed("no commit ${name} in ${root}'s history (git fetch --tags, or a checkout with its history)"))
		}

	## How a link names `name`: as itself when it is a tag, exactly (a release's), else as its commit,
	## whole (`v2026.11.29~3` is a commit).
	link_name! : Str, Str, Str => Str
	link_name! = |root, name, commit|
		match Notes.git!(root, ["show-ref", "--verify", "--quiet", "refs/tags/${name}"]) {
			Ok(_) => name
			Err(_) => commit
		}

	## A file's text at `commit`: "" when the commit has no such file.
	file_at! : Str, Str, Str => Str
	file_at! = |root, commit, path| Notes.git!(root, ["show", "${commit}:${path}"]) ?? ""

	## What changed from `from` to `to` (each a tag, a branch or a commit) in the clone at `root`,
	## for `version`.
	gather! : Str, { version : Str, from : Str, to : Str } => Try(Notes.Changes, [Failed(Str)])
	gather! = |root, asked| {
		old = Notes.commit_of!(root, asked.from)?
		new = Notes.commit_of!(root, asked.to)?
		commits = U64.from_str(Text.trim(Notes.git!(root, ["rev-list", "--count", "${old}..${new}"])?)) ?? 0
		gone_at! = |commit| Notes.gone({ retired: Notes.file_at!(root, commit, "rocx-cli/Retired.roc"), transpile: Notes.file_at!(root, commit, "rocx-cli/Transpile.roc"), main: Notes.file_at!(root, commit, "rocx-cli/main.roc") })
		was = gone_at!(old)
		now = gone_at!(new)
		decided = Notes.decisions(Notes.file_at!(root, old, "DECISIONS.md"))
		deciding = Notes.decisions(Notes.file_at!(root, new, "DECISIONS.md"))
		Ok({
			version: asked.version,
			from: Notes.link_name!(root, asked.from, old),
			to: Notes.link_name!(root, asked.to, new),
			commits,
			gone: Notes.added(was, now),
			decisions: Notes.added_decisions(decided, deciding),
		})
	}

	## Where the tree at `root` is: the release it is, or comes after, and how many commits after it
	## (`git describe` of the nearest tag that names a release, `v…`); `release` "" when git can't say
	## (no git, a checkout without its history or its tags).
	place! : Str => { release : Str, after : U64 }
	place! = |root|
		match Notes.git!(root, ["describe", "--tags", "--long", "--match", "v[0-9]*", "HEAD"]) {
			Ok(said) => Notes.described(said)
			Err(_) => { release: "", after: 0 }
		}

	## site/Generated/Version.roc for the tree at `root`: where it is, and what changed since its
	## release. Never fails: what git can't say is left out (`stamp`'s "version unknown").
	site_module! : Str => Str
	site_module! = |root| {
		at = Notes.place!(root)
		none = { version: "", from: "", to: "", commits: 0, gone: [], decisions: [] }
		changes =
			if at.release.is_empty() or at.after == 0 {
				none
			} else {
				Notes.gather!(root, { version: "", from: "v${at.release}", to: "HEAD" }) ?? none
			}
		Notes.module_text(at, changes)
	}

	## `rocx release-notes [--version <v>] [--from <tag>] [--to <ref>]` (the words after it), in the
	## clone at `root`: a release's notes, as Markdown, on standard output. `--to` is HEAD unless given,
	## `--version` the tag `--to` names (`v2026.12.05`) unless given; with no `--from` (or an empty
	## one: the first release), the sentence that says how to install it, alone.
	run! : Str, List(Str) => Try({}, [Exit(I32)])
	run! = |root, words| {
		usage = "usage: rocx release-notes [--version <version>] [--from <previous tag>] [--to <tag or commit>]"
		var $version = ""
		var $from = ""
		var $to = "HEAD"
		var $i = 0
		while $i < words.len() {
			word = words.get($i) ?? ""
			given = words.get($i + 1) ?? ""
			if $i + 1 >= words.len() {
				_ = Stderr.line!(usage)
				return Err(Exit(2))
			} else if word == "--version" {
				$version = given
			} else if word == "--from" {
				$from = given
			} else if word == "--to" and !given.is_empty() {
				$to = given
			} else {
				_ = Stderr.line!(usage)
				return Err(Exit(2))
			}
			$i = $i + 2
		}
		version = if ($version.is_empty() and $to.starts_with("v")) $to.drop_prefix("v") else $version
		if version.is_empty() {
			_ = Stderr.line!("rocx release-notes: which version? --version 2026.12.05, or --to its tag (v2026.12.05)")
			return Err(Exit(2))
		}
		if $from.is_empty() {
			_ = Stdout.write!("${Notes.installing(version)}\n")
			return Ok({})
		}
		match Notes.gather!(root, { version, from: $from, to: $to }) {
			Ok(changes) => {
				_ = Stdout.write!(Notes.markdown(changes))
				Ok({})
			}
			Err(Failed(why)) => {
				_ = Stderr.line!("rocx release-notes: ${why}")
				Err(Exit(1))
			}
		}
	}
}

## Every string of `Retired.roc` that cites a decision (its messages), in its order: what each of
## its rules says (`said: "…"`, a string a rule's message is bound to, or, before D-188, a tuple's).
## An `expect`'s samples aren't messages, nor what its list of refusals raised elsewhere says of each
## (`what:`, `refused:`: the transpiler's and the command's own are read where they are).
retired_messages : Str -> List(Str)
retired_messages = |text| code_strings_labelled(text).keep_if(|each| cites_decision(each.text) and !["what", "refused", "file", "since"].contains(each.label)).map(|each| each.text)

## Each string of a module that cites a decision and says what is gone, or what it is now (the
## transpiler's refusals of what it took away), in its order.
gone_messages : Str -> List(Str)
gone_messages = |text| code_strings(text).keep_if(|said| cites_decision(said) and (has_word(said, "gone") or has_word(said, "now")))

## The commands `main.roc` says are gone (`retired!("rocx lint", "…")`), each as it says them: `rocx
## lint is gone: …`.
retired_commands : Str -> List(Str)
retired_commands = |text| {
	var $found = []
	for line in Text.lines(text) {
		if !Text.trim(line).starts_with("#") {
			match line.split_first("retired!(") {
				Ok({ after, .. }) =>
					match strings_of(after) {
						[what, instead, ..] => {
							$found = $found.append("${what} is gone: ${instead}")
						}
						_ => {}
					}
				Err(_) => {}
			}
		}
	}
	$found
}

## The strings a module's code writes, line by line, but an `expect`'s.
code_strings : Str -> List(Str)
code_strings = |text| code_strings_labelled(text).map(|each| each.text)

## The strings a module's code writes, line by line, but an `expect`'s, each with the field it is
## given to (`strings_labelled`).
code_strings_labelled : Str -> List({ label : Str, text : Str })
code_strings_labelled = |text| Text.lines(text).keep_if(|line| !Text.trim(line).starts_with("expect")).join_map(strings_labelled)

## Whether a text cites a decision: `(D-170)`, `(D-070, D-169)`.
cites_decision : Str -> Bool
cites_decision = |text| text.split_on("(D-").drop_first(1).any(|after| Text.is_digit(Text.at(after.to_utf8(), 0)))

## Whether `word` is in `text` as a word of its own (not `gonest`, nor `known`).
has_word : Str, Str -> Bool
has_word = |text, word|
	match text.split_first(word) {
		Ok({ before, after }) => {
			starts = !Text.is_letter(before.to_utf8().last() ?? ' ')
			ends = !Text.is_letter(after.to_utf8().first() ?? ' ')
			if (starts and ends) Bool.True else has_word(after, word)
		}
		Err(_) => Bool.False
	}

## The strings a line of Roc writes (`"…"`, on the line), each as it reads: its escapes read, and each
## `${…}` in it written as what it holds isn't known here: `‹name›` for a name (`${name}`), else `…`.
## What is past a `#` outside a string is a comment; a `"""` or `\\` string runs to the line's end,
## and isn't read.
strings_of : Str -> List(Str)
strings_of = |line| strings_labelled(line).map(|each| each.text)

## `strings_of`'s strings, each with the name of the field it is given to (`said` for `said: "…"`),
## or "" when it is given to none.
strings_labelled : Str -> List({ label : Str, text : Str })
strings_labelled = |line| {
	bytes = line.to_utf8()
	n = bytes.len()
	var $found = []
	var $i = 0
	while $i < n {
		byte = Text.at(bytes, $i)
		next = Text.at(bytes, $i + 1)
		if byte == '#' or (byte == '\\' and next == '\\') or (byte == '"' and next == '"' and Text.at(bytes, $i + 2) == '"') {
			$i = n
		} else if byte == '\'' {
			$i = past_character(bytes, $i + 1)
		} else if byte == '"' {
			read = string_at(bytes, $i + 1)
			$found = $found.append({ label: label_before(bytes, $i), text: read.text })
			$i = read.end
		} else {
			$i = $i + 1
		}
	}
	$found
}

## The name of the field a value at `at` is given to (`said` in `said: "…"`), or "".
label_before : List(U8), U64 -> Str
label_before = |bytes, at| {
	colon = Text.skip_space_back(bytes, at)
	if colon == 0 or Text.at(bytes, colon - 1) != ':' {
		return ""
	}
	end = Text.skip_space_back(bytes, colon - 1)
	var $start = end
	while $start > 0 and Text.is_word(Text.at(bytes, $start - 1)) {
		$start = $start - 1
	}
	Text.cut(bytes, $start, end)
}

## Past a character's closing quote, from just after its opening one (on its line).
past_character : List(U8), U64 -> U64
past_character = |bytes, from| {
	var $j = from
	while $j < bytes.len() and Text.at(bytes, $j) != '\'' {
		$j = if (Text.at(bytes, $j) == '\\') $j + 2 else $j + 1
	}
	$j + 1
}

## A string's text, from just after its opening quote, and where its closing quote ends: its escapes
## read (`\"`, `\\`, `\$`, `\n`, `\t`, `\r`; `\u(…)` kept as written), each `${…}` as `strings_of`
## writes it.
string_at : List(U8), U64 -> { text : Str, end : U64 }
string_at = |bytes, from| {
	n = bytes.len()
	var $out = []
	var $i = from
	while $i < n {
		byte = Text.at(bytes, $i)
		if byte == '"' {
			return { text: Str.from_utf8_lossy($out), end: $i + 1 }
		} else if byte == '\\' {
			escaped_byte = Text.at(bytes, $i + 1)
			$out =
				if escaped_byte == 'n' {
					$out.append('\n')
				} else if escaped_byte == 't' {
					$out.append('\t')
				} else if escaped_byte == 'r' {
					$out.append('\r')
				} else if escaped_byte == 'u' {
					$out.concat(['\\', 'u'])
				} else {
					$out.append(escaped_byte)
				}
			$i = $i + 2
		} else if byte == '$' and Text.at(bytes, $i + 1) == '{' {
			end = past_interpolation(bytes, $i + 2)
			inside = Text.cut(bytes, $i + 2, end - 1)
			$out = $out.concat(if (!inside.is_empty() and Text.all_of(inside, Text.is_word)) "‹${inside}›".to_utf8() else "…".to_utf8())
			$i = end
		} else {
			$out = $out.append(byte)
			$i = $i + 1
		}
	}
	{ text: Str.from_utf8_lossy($out), end: n }
}

## Past an interpolation's closing brace, from just after its `${`: braces counted, and a string in
## it passed over whole.
past_interpolation : List(U8), U64 -> U64
past_interpolation = |bytes, from| {
	var $depth = 0
	var $i = from
	while $i < bytes.len() {
		byte = Text.at(bytes, $i)
		if byte == '"' {
			$i = string_at(bytes, $i + 1).end
		} else if byte == '{' {
			$depth = $depth + 1
			$i = $i + 1
		} else if byte == '}' and $depth == 0 {
			return $i + 1
		} else if byte == '}' {
			$depth = $depth - 1
			$i = $i + 1
		} else {
			$i = $i + 1
		}
	}
	bytes.len()
}

## Markdown that reads as `text` does, for a message that isn't Markdown: each character Markdown
## reads as markup (emphasis, code, links, HTML, tables, a mention) escaped with a backslash.
escaped : Str -> Str
escaped = |text| {
	special = ['\\', '`', '*', '_', '[', ']', '<', '>', '&', '|', '~', '@', '#']
	Str.from_utf8_lossy(text.to_utf8().join_map(|byte| if (special.contains(byte)) ['\\', byte] else [byte]))
}

expect strings_of("x = \"a \\\"b\\\" c\" # \"not this\"") == ["a \"b\" c"]
expect strings_of("Err(fail(\"\${name} is gone (D-1)\", \"<\${x.y}>\"))") == ["‹name› is gone (D-1)", "<…>"]
expect strings_of("q = '\"'\ny = \"z\"") == ["z"]
expect strings_of("a = \"\${f(\"}\")} and \${g({ x: 1 })}!\"") == ["… and …!"]
expect strings_of("b = \"\${Transpile.snake_case(name)}\"") == ["…"]
expect strings_of("t = \"\"\"a \"b\" c") == []
expect cites_decision("x is gone (D-170): y") and cites_decision("(D-070, D-169)") and !cites_decision("D-170") and !cites_decision("(D-x)")
expect retired_messages("fetch = \"Http is gone (D-170): fetch!\"\nexpect x == \"y (D-1)\"\nplain = \"no decision\"\n") == ["Http is gone (D-170): fetch!"]
expect retired_messages("\t\t{ since: \"2026.11.30\", found: f, said: \"Call is gone (D-171): x\" },\n\t\t(found, \"Log.line! is gone (D-170)\"),\n\t\t{ what: \"<For> (D-071)\", file: \"Transpile.roc\", refused: \"<For> is gone (D-071)\", since: \"2026.11.24\" },\n") == ["Call is gone (D-171): x", "Log.line! is gone (D-170)"]
expect gone_messages("a = fail(\"<For> is gone (D-071): .map\")\nb = fail(\"view_with! is view! now: a child (D-169)\")\nc = fail(\"key on a component (D-071)\")\nd = fail(\"nowhere (D-1)\")\n") == ["<For> is gone (D-071): .map", "view_with! is view! now: a child (D-169)"]
expect retired_commands("\t\tOk(\"lint\") => retired!(\"rocx lint\", \"rocx check does it\")\n## retired!(\"no\", \"comment\")\nretired! = |what, instead| {\n") == ["rocx lint is gone: rocx check does it"]
expect Notes.decisions("# Title\n\n## D-001 One\n\ntext\n## D-170 Two: `fetch!`\n## Not one\n## D-x No\n") == [{ id: "D-001", title: "One", line: 3 }, { id: "D-170", title: "Two: `fetch!`", line: 6 }]
expect Notes.added(["a", "b"], ["b", "c", "a", "d", "c"]) == ["c", "d"]
expect Notes.added_decisions([{ id: "D-1", title: "x", line: 1 }], [{ id: "D-1", title: "y", line: 2 }, { id: "D-2", title: "z", line: 9 }]) == [{ id: "D-2", title: "z", line: 9 }]
expect Notes.stamp("2026.11.29", 0) == "rocx 2026.11.29"
expect Notes.stamp("2026.11.29", 1) == "master, 1 change after 2026.11.29"
expect Notes.stamp("2026.11.29", 114) == "master, 114 changes after 2026.11.29"
expect Notes.stamp("", 0) == "version unknown"
expect Notes.described("v2026.11.29-114-g07dd335\n") == { release: "2026.11.29", after: 114 }
expect Notes.described("v2026.11.29.2-0-gabc") == { release: "2026.11.29.2", after: 0 }
expect Notes.described("roc-fork-4abc379d9a-35-g07dd335") == { release: "", after: 0 }
expect Notes.described("") == { release: "", after: 0 }
expect Notes.shown("v2026.11.29") == "2026.11.29"
expect Notes.shown("07dd33586d0f2b0cbd1f4b7c1c1a7e5d2f3a4b5c") == "07dd33586d"
expect escaped("a <p> *b* create_memo! @x [y](z) `c` | d") == "a \\<p\\> \\*b\\* create\\_memo! \\@x \\[y\\](z) \\`c\\` \\| d"
expect Notes.markdown({ version: "2026.12.05", from: "v2026.11.29", to: "v2026.12.05", commits: 2, gone: ["<For> is gone (D-071)"], decisions: [{ id: "D-187", title: "Notes", line: 12 }] }) == "Roc Solid's rocx 2026.12.05. Install: `curl -fsSL https://github.com/Roc-Solid/rocx/releases/latest/download/install.sh | sh` (this version: `| sh -s -- 2026.12.05`). The archives' SHA-256s are in SHA256SUMS and in install.sh.\n\nWhat changed in the 2 commits after 2026.11.29 ([the commits](https://github.com/Roc-Solid/rocx/compare/v2026.11.29...v2026.12.05)). `rocx upgrade 2026.12.05` moves an app onto this version; then `rocx check` says, at each line, what the app still has that is gone, and what to write instead: the first list below.\n\n## Removed or changed: what to write instead\n\n- \\<For\\> is gone (D-071)\n\n## Decisions\n\nEach is in DECISIONS.md as this version has it (every archive has the file).\n\n- [D-187](https://github.com/Roc-Solid/rocx/blob/v2026.12.05/DECISIONS.md?plain=1#L12) Notes\n"
