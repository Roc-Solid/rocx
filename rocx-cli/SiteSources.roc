## What the docs site's pages show of the repository's own files (`rocx site prepare`): the
## examples (site/examples, each beside the Roc rocx wrote for it); the parts site/sources.json
## lists (its `sources`: parts of the site, the packages, the platform's tests and the example apps,
## picked from a file by name, by lines or by the start of each line, and the site's routes as rocx
## sees them); the markup rocx refuses (its `refused`), in rocx's own words; and the compiler's report
## on a real mistake, pointed into the .rocx file by `rocx check`. Written as
## site/Generated/Sources.roc. Changing what a page shows is an edit to site/sources.json, which
## rebuilds no rocx.
import pf.Cmd
import pf.Env
import Fs
import Problem
import Routes
import Text
import Transpile
import Value

SiteSources := [].{
	Source : { name : Str, file : Str, rocx : Str, roc : Str, first : U64, call : Str }

	## What a part shows of its file: the one key beside its `"file"` in site/sources.json, if any.
	## - none (`Whole`): the file as it is;
	## - `"first": n`: the first n lines, "…" after them;
	## - `"header": [names]`: an app's header with only the entries named, "…" where others were;
	## - `"defined": [names]`: definitions by name, each with its `##` comment and its annotation;
	## - `"pick": [starts]`: the lines the starts find (`found_lines`), as they are there, "…" where
	##   lines were left out, dedented together; `"picks": [[starts]…]`: groups of those, each
	##   dedented on its own, a blank line between them;
	## - `"lines": [starts]`: the lines the starts find, dedented together, nothing between them; with
	##   `"and": { "file": …, "lines": [starts] }` (`Both`), another file's after a blank line;
	## - `"excerpt": [starts]`: the lines the starts find, each without its indentation, "…" where
	##   lines were left out.
	Shown : [
		Whole,
		First(U64),
		Header(List(Str)),
		Defined(List(Str)),
		Pick(List(Str)),
		Picks(List(List(Str))),
		Lines(List(Str)),
		Excerpt(List(Str)),
		Both(List(Str), Str, List(Str)),
	]

	## One part a page shows, by its name (one of site/sources.json's `sources`): from a file under the
	## repository (`"file"`), or what rocx makes of a folder's routes: each route file with the path it
	## is or what it does (`"tree"`), what `rocx routes <folder>` prints (`"routes"`), and the Paths
	## rocx writes for them (`"paths"`).
	Spec : [
		File({ name : Str, file : Str, shows : Shown }),
		RouteTree({ name : Str, dir : Str }),
		RouteList({ name : Str, dir : Str }),
		FixturePaths({ name : Str, dir : Str }),
	]

	## Where the parts are listed, under the repository.
	list_file : Str
	list_file = "site/sources.json"

	## The keys that say what a part shows of its file: at most one.
	shown_keys : List(Str)
	shown_keys = ["first", "header", "defined", "pick", "picks", "lines", "excerpt"]

	## The keys that name a folder rocx reads the routes of: one, with only a name beside it.
	folder_keys : List(Str)
	folder_keys = ["tree", "routes", "paths"]

	## site/sources.json's text: `{ "sources": [parts…], "refused": [markup…] }`.
	parse_list : Str -> Try({ specs : List(Spec), refused : List(Str) }, [Problem(Str)])
	parse_list = |text| {
		at = SiteSources.list_file
		value = match Value.parse(text) {
			Ok(parsed) => parsed
			Err(BadJson(why)) => return Err(Problem("${at}: not JSON (${why})"))
		}
		match Value.fields(value).find_first(|each| each.key != "sources" and each.key != "refused") {
			Ok(each) => return Err(Problem("${at}: an unknown key ${Value.json_string(each.key)} (it has \"sources\" and \"refused\")"))
			Err(_) => {}
		}
		parts = match Value.field(value, "sources") {
			Array(items) => items
			_ => return Err(Problem("${at}: \"sources\" is a list of parts"))
		}
		var $specs = []
		var $names = []
		for part in parts {
			spec = SiteSources.spec_of(part)?
			name = SiteSources.name_of(spec)
			if $names.contains(name) {
				return Err(Problem("${at}, ${name}: a second part with this name"))
			}
			$specs = $specs.append(spec)
			$names = $names.append(name)
		}
		refused = match SiteSources.strings_of(Value.field(value, "refused"), "\"refused\"") {
			Ok(markups) => markups
			Err(Problem(why)) => return Err(Problem("${at}: ${why}"))
		}
		Ok({ specs: $specs, refused })
	}

	## A part's name.
	name_of : Spec -> Str
	name_of = |spec|
		match spec {
			File({ name, .. }) => name
			RouteTree({ name, .. }) => name
			RouteList({ name, .. }) => name
			FixturePaths({ name, .. }) => name
		}

	## A part, from one of site/sources.json's `sources`; what's wrong with it names the file and it.
	spec_of : Value -> Try(Spec, [Problem(Str)])
	spec_of = |value| {
		name = Value.str(Value.field(value, "name"))
		bytes = name.to_utf8()
		if !Text.is_lower(Text.at(bytes, 0)) or !Text.all_of(name, |b| Text.is_lower(b) or Text.is_digit(b) or b == '_') {
			return Err(Problem("${SiteSources.list_file}: a part's \"name\" is a Roc name, such as \"demo_counter\": ${Value.encode(value)}"))
		}
		match SiteSources.spec_in(name, value) {
			Ok(spec) => Ok(spec)
			Err(Problem(why)) => Err(Problem("${SiteSources.list_file}, ${name}: ${why}"))
		}
	}

	## The part named `name`, from the rest of its keys.
	spec_in : Str, Value -> Try(Spec, [Problem(Str)])
	spec_in = |name, value| {
		keys = Value.fields(value).map(|each| each.key).drop_if(|key| key == "name")
		known = ["file", "and"].concat(SiteSources.shown_keys).concat(SiteSources.folder_keys)
		match keys.find_first(|key| !known.contains(key)) {
			Ok(key) => return Err(Problem("an unknown key ${Value.json_string(key)} (a part has a \"file\" and at most one of ${Str.join_with(SiteSources.shown_keys, ", ")}; or one of ${Str.join_with(SiteSources.folder_keys, ", ")})"))
			Err(_) => {}
		}
		folder = |key|
			match Value.field(value, key) {
				Text(dir) if !dir.is_empty() and keys.len() == 1 => Ok(dir)
				Text(dir) if !dir.is_empty() => Err(Problem("\"${key}\" has only a \"name\" beside it"))
				_ => Err(Problem("\"${key}\" is a folder under the repository"))
			}
		match keys.keep_if(|key| SiteSources.folder_keys.contains(key)) {
			[] => {}
			["tree"] => return Ok(RouteTree({ name, dir: folder("tree")? }))
			["routes"] => return Ok(RouteList({ name, dir: folder("routes")? }))
			["paths"] => return Ok(FixturePaths({ name, dir: folder("paths")? }))
			more => return Err(Problem("one of ${Str.join_with(more, ", ")}, not more"))
		}
		file = match Value.field(value, "file") {
			Text(path) if !path.is_empty() => path
			_ => return Err(Problem("no \"file\""))
		}
		given = keys.keep_if(|key| SiteSources.shown_keys.contains(key))
		if given.len() > 1 {
			return Err(Problem("at most one of ${Str.join_with(given, ", ")}"))
		}
		listed = |key| SiteSources.some_strings(Value.field(value, key), "\"${key}\"")
		shows = match given {
			[] => Whole
			["first"] =>
				match Value.field(value, "first") {
					Number(n) if n >= 0 => First(n.to_u64_wrap())
					_ => return Err(Problem("\"first\" is a count of lines"))
				}
			["header"] => Header(listed("header")?)
			["defined"] => Defined(listed("defined")?)
			["pick"] => Pick(listed("pick")?)
			["picks"] => {
				groups = match Value.field(value, "picks") {
					Array(items) if !items.is_empty() => items
					_ => return Err(Problem("\"picks\" is a list of lists of starts"))
				}
				var $all = []
				for group in groups {
					$all = $all.append(SiteSources.some_strings(group, "each of \"picks\"")?)
				}
				Picks($all)
			}
			["lines"] => Lines(listed("lines")?)
			_ => Excerpt(listed("excerpt")?)
		}
		also = Value.field(value, "and")
		if Value.is_null(also) {
			return Ok(File({ name, file, shows }))
		}
		these = match shows {
			Lines(found) => found
			_ => return Err(Problem("\"and\" goes with \"lines\""))
		}
		also_keys = Value.fields(also).map(|each| each.key)
		other = match Value.field(also, "file") {
			Text(path) if !path.is_empty() and also_keys.len() == 2 and also_keys.contains("lines") => path
			_ => return Err(Problem("\"and\" is { \"file\": …, \"lines\": [starts] }"))
		}
		Ok(File({ name, file, shows: Both(these, other, SiteSources.some_strings(Value.field(also, "lines"), "\"and\"'s \"lines\"")?) }))
	}

	## A list of strings, or what's wrong with it (`what` names it).
	strings_of : Value, Str -> Try(List(Str), [Problem(Str)])
	strings_of = |value, what| {
		wrong = Err(Problem("${what} is a list of strings"))
		items = match value {
			Array(list) => list
			_ => return wrong
		}
		var $out = []
		for item in items {
			match item {
				Text(text) => {
					$out = $out.append(text)
				}
				_ => return wrong
			}
		}
		Ok($out)
	}

	## A list of strings, at least one: starts (`found_lines`), or names.
	some_strings : Value, Str -> Try(List(Str), [Problem(Str)])
	some_strings = |value, what| {
		strings = SiteSources.strings_of(value, what)?
		if strings.is_empty() {
			return Err(Problem("${what} is empty"))
		}
		Ok(strings)
	}

	## The lines `starts` find in `all`, in order: each start finds the next line, after the one the
	## start before it found, that starts with it once its indentation is set aside (so `""` finds
	## the next line, and a start said twice finds two lines). Each says whether lines were left out
	## just before it (never before the first).
	found_lines : List(Str), List(Str) -> Try(List({ line : Str, gap : Bool }), [Problem(Str)])
	found_lines = |all, starts| {
		var $kept = []
		var $at = 0
		for start in starts {
			index = match all.sublist({ start: $at, len: all.len() }).find_first_index(|line| Text.trim_start(line).starts_with(start)) {
				Ok(i) => $at + i
				Err(_) => return Err(Problem(if ($at == 0) "no line starts with ${Value.json_string(start)}" else "no line after line ${$at.to_str()} starts with ${Value.json_string(start)}"))
			}
			$kept = $kept.append({ line: all.get(index) ?? "", gap: !$kept.is_empty() and index > $at })
			$at = index + 1
		}
		Ok($kept)
	}

	## `"pick"`: the lines `starts` find, as they are there, "…" (indented as the line after it) where
	## lines were left out; dedented together.
	picked : List(Str), List(Str) -> Try(Str, [Problem(Str)])
	picked = |all, starts| {
		lines_found = SiteSources.found_lines(all, starts)?
		var $kept = []
		for each in lines_found {
			if each.gap {
				$kept = $kept.append("${Str.from_utf8_lossy(each.line.to_utf8().take_first(SiteSources.tabs(each.line)))}…")
			}
			$kept = $kept.append(each.line)
		}
		Ok(SiteSources.dedent($kept))
	}

	## `"lines"`: the lines `starts` find, dedented together, with nothing where lines were left out.
	lined : List(Str), List(Str) -> Try(Str, [Problem(Str)])
	lined = |all, starts| {
		lines_found = SiteSources.found_lines(all, starts)?
		Ok(SiteSources.dedent(lines_found.map(|each| each.line)))
	}

	## `"excerpt"`: the lines `starts` find, each without its indentation, "…" where lines were left
	## out.
	excerpted : List(Str), List(Str) -> Try(Str, [Problem(Str)])
	excerpted = |all, starts| {
		lines_found = SiteSources.found_lines(all, starts)?
		var $out = []
		for each in lines_found {
			if each.gap {
				$out = $out.append("…")
			}
			$out = $out.append(Text.trim(each.line))
		}
		Ok(Str.join_with($out, "\n"))
	}

	## How many tabs a line starts with.
	tabs : Str -> U64
	tabs = |line| Text.run_end(line.to_utf8(), 0, |b| b == '\t')

	## Lines without the indentation they all share.
	dedent : List(Str) -> Str
	dedent = |lines| {
		indents = lines.keep_if(|line| !Text.trim(line).is_empty()).map(SiteSources.tabs)
		common = indents.fold(if (indents.is_empty()) 0xFFFFFFFF else indents.first() ?? 0, |least, n| if (n < least) n else least)
		cut = |line| {
			bytes = line.to_utf8()
			Text.rest(bytes, if (bytes.len() < common) bytes.len() else common)
		}
		Str.join_with(lines.map(cut), "\n")
	}

	## `ExampleName` as `example_name`.
	snake : Str -> Str
	snake = |name| {
		bytes = name.to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			b = Text.at(bytes, $i)
			if Text.is_upper(b) {
				$out = (if ($i > 0) $out.append('_') else $out).append(b + 32)
			} else {
				$out = $out.append(b)
			}
			$i = $i + 1
		}
		Str.from_utf8_lossy($out)
	}

	## The call a component's example makes (`/demo = \|\{\}\| view\((.*)\)$/m`): what is between
	## `view(` and the `)` its line ends with.
	view_call : Str -> Str
	view_call = |text| {
		marker = "demo = || view("
		for line in Text.lines(text) {
			match line.split_first(marker) {
				Ok({ after, .. }) if after.ends_with(")") => return after.drop_suffix(")")
				_ => {}
			}
		}
		""
	}

	read! : Str, Str => Try(List(Str), [Problem(Str)])
	read! = |root, path|
		match Fs.read!(Fs.join([root, path])) {
			Ok(text) => Ok(Text.lines(text))
			Err(_) => Err(Problem("${path}: can't be read"))
		}

	## An example: the lines between `# example` and `# /example`, from both files, which match.
	example! : Str, Str => Try(Source, [Problem(Str)])
	example! = |root, file| {
		path = "site/examples/${file}"
		rocx = SiteSources.read!(root, path)?
		generated = SiteSources.read!(root, path.drop_suffix(".rocx").concat(".roc"))?
		start = rocx.find_first_index(|line| Text.trim(line) == "# example")
		end = rocx.find_first_index(|line| Text.trim(line) == "# /example")
		match (start, end) {
			(Ok(s), Ok(e)) if e >= s => {
				module_name = file.drop_suffix(".rocx")
				body = |lines| SiteSources.dedent(lines.sublist({ start: s + 1, len: e - (s + 1) }))
				Ok({ name: SiteSources.snake(module_name), file: "examples/${file}", rocx: body(rocx), roc: body(generated), first: s + 2, call: "${module_name}.view(${SiteSources.view_call(Str.join_with(rocx, "\n"))})" })
			}
			_ => Err(Problem("${file}: mark the example with # example and # /example"))
		}
	}

	shown : Str, Str, Str -> Source
	shown = |name, file, rocx| { name, file, rocx, roc: "", first: 1, call: "" }

	## `Whole`: the file as it is, without the blank lines it ends with.
	whole_of : List(Str) -> Str
	whole_of = |all| {
		bytes = Str.join_with(all, "\n").to_utf8()
		var $end = bytes.len()
		while $end > 0 and Text.at(bytes, $end - 1) == '\n' {
			$end = $end - 1
		}
		Text.cut(bytes, 0, $end)
	}

	## `text` split at each `, ` that a `name: ` follows (`/, (?=[a-z_]+: )/`).
	entries : Str -> List(Str)
	entries = |text| {
		bytes = text.to_utf8()
		var $parts = []
		var $from = 0
		var $i = 0
		while $i + 1 < bytes.len() {
			if Text.at(bytes, $i) == ',' and Text.at(bytes, $i + 1) == ' ' {
				end = Text.run_end(bytes, $i + 2, |b| Text.is_lower(b) or b == '_')
				if end > $i + 2 and Text.rest(bytes, end).starts_with(": ") {
					$parts = $parts.append(Text.cut(bytes, $from, $i))
					$from = $i + 2
				}
			}
			$i = $i + 1
		}
		$parts.append(Text.rest(bytes, $from))
	}

	## The line an app's header is on (`app [program] { … }`), from its main.roc: rocx's, not a part's.
	app_header : List(Str) -> Try(Str, [Problem(Str)])
	app_header = |all| {
		kept = all.keep_if(|line| line.starts_with("app [program] {"))
		if kept.is_empty() {
			return Err(Problem("no line starts with \"app [program] {\""))
		}
		Ok(SiteSources.dedent(kept))
	}

	## `"header"`: an app's header (`app [program] { … }`) with only the entries named in `keep`, "…"
	## where others were left out: so a page can show the one package it is about, in the file that
	## names it.
	header_of : List(Str), List(Str) -> Try(Str, [Problem(Str)])
	header_of = |all, keep| {
		line = SiteSources.app_header(all)?
		bytes = line.to_utf8()
		open = Text.index_of(bytes, "{ ".to_utf8(), 0) ?? bytes.len()
		inside = if (line.ends_with(" }") and open + 4 <= bytes.len()) Text.cut(bytes, open + 2, bytes.len() - 2) else ""
		listed = SiteSources.entries(inside)
		kept = listed.fold(
			[],
			|so_far, entry| {
				key = match entry.split_first(":") {
					Ok({ before, .. }) => before
					Err(_) => Str.from_utf8_lossy(entry.to_utf8().drop_last(1))
				}
				if keep.contains(key) {
					so_far.append(entry)
				} else {
					match so_far.last() {
						Ok("…") => so_far
						_ => so_far.append("…")
					}
				}
			},
		)
		missing = keep.keep_if(|wanted| !listed.any(|entry| entry.starts_with("${wanted}:")))
		if !missing.is_empty() {
			return Err(Problem("the header names no ${Str.join_with(missing, ", ")}"))
		}
		brace = Text.index_of_byte(bytes, '{', 0) ?? bytes.len()
		Ok("${Text.cut(bytes, 0, brace)}{ ${Str.join_with(kept, ", ")} }")
	}

	## Whether `line` annotates `wanted` (`/^\s*wanted\s*:(?!=)/`).
	annotates : Str, Str -> Bool
	annotates = |line, wanted| {
		rest = Text.trim_start(line)
		if !rest.starts_with(wanted) {
			return Bool.False
		}
		after = Text.trim_start(rest.drop_prefix(wanted))
		after.starts_with(":") and !after.starts_with(":=")
	}

	## `"defined"`: definitions by name, whole, each with its `##` comment and its annotation: from the
	## comment to the blank line after it (or the line that closes its block). A blank line between
	## them; each dedented.
	defined_of : List(Str), List(Str) -> Try(Str, [Problem(Str)])
	defined_of = |all, names| {
		line_at = |i| all.get(i) ?? ""
		var $parts = []
		for wanted in names {
			at = match all.find_first_index(|line| SiteSources.annotates(line, wanted)) {
				Ok(i) => i
				Err(_) => return Err(Problem("no definition of ${wanted}"))
			}
			var $start = at
			while $start > 0 and Text.trim_start(line_at($start - 1)).starts_with("##") {
				$start = $start - 1
			}
			var $end = at
			while $end + 1 < all.len() and !Text.trim(line_at($end + 1)).is_empty() and !line_at($end + 1).starts_with("}") {
				$end = $end + 1
			}
			$parts = $parts.append(SiteSources.dedent(all.sublist({ start: $start, len: $end + 1 - $start })))
		}
		Ok(Str.join_with($parts, "\n\n"))
	}

	## What a part shows of a file's lines (`all`): all but `Both`, which reads a second file.
	shown_of : List(Str), Shown -> Try(Str, [Problem(Str)])
	shown_of = |all, shows|
		match shows {
			Whole => Ok(SiteSources.whole_of(all))
			First(count) => Ok(Str.join_with(all.take_first(count).concat(if (all.len() > count) ["…"] else []), "\n"))
			Header(keep) => SiteSources.header_of(all, keep)
			Defined(names) => SiteSources.defined_of(all, names)
			Pick(starts) => SiteSources.picked(all, starts)
			Picks(groups) => {
				var $parts = []
				for starts in groups {
					$parts = $parts.append(SiteSources.picked(all, starts)?)
				}
				Ok(Str.join_with($parts, "\n\n"))
			}
			Lines(starts) => SiteSources.lined(all, starts)
			Excerpt(starts) => SiteSources.excerpted(all, starts)
			Both(starts, _, _) => SiteSources.lined(all, starts)
		}

	## What a part shows of `file`; what's wrong names the file.
	file_text! : Str, Str, Shown => Try(Str, [Problem(Str)])
	file_text! = |root, file, shows| {
		in_file = |path, made|
			match made {
				Ok(text) => Ok(text)
				Err(Problem(why)) => Err(Problem("${path}: ${why}"))
			}
		text = in_file(file, SiteSources.shown_of(SiteSources.read!(root, file)?, shows))?
		match shows {
			Both(_, other, starts) => {
				more = in_file(other, SiteSources.lined(SiteSources.read!(root, other)?, starts))?
				Ok("${text}\n\n${more}")
			}
			_ => Ok(text)
		}
	}

	## A folder of route files, under the repository, or what's wrong.
	routes_dir! : Str, Str => Try(Str, [Problem(Str)])
	routes_dir! = |root, dir| {
		path = Fs.join([root, dir])
		if (Fs.is_dir!(path)) Ok(path) else Err(Problem("${dir}: no such folder"))
	}

	## A problem rocx finds in the routes of the app in `home` (a path under the repository's
	## `root`), as rocx says it.
	route_problem : Str, Str, Problem -> [Problem(Str)]
	route_problem = |root, home, problem| Problem(Problem.text(Problem.under(problem, Fs.join([root, home])).relative_to(root), ""))

	## `"tree"`: the route files in `dir`, each with the path it is or what it does.
	route_tree! : Str, Str, Str => Try(Source, [Problem(Str)])
	route_tree! = |root, name, dir| {
		routes = SiteSources.routes_dir!(root, dir)?
		files = Routes.find_route_files!(routes)
		table =
			match Routes.route_table(files) {
				Ok(made) => made
				Err(Problem(problem)) => return Err(SiteSources.route_problem(root, Fs.dirname(dir), problem))
			}
		var $sources = []
		for file in files {
			$sources = $sources.append({ file, defs: Routes.definitions(Fs.read_or_empty!(Fs.join([routes, file]))) })
		}
		sources = $sources
		# What a page or an endpoint runs behind: its directories' middleware (D-103), not the app's.
		behind = |file| {
			dirs = file.split_on("/").drop_last(1)
			if table.pages.any(|page| page.file == file) or table.servers.any(|server| server.file == file) {
				said = Routes.chain_of(table, dirs).map(
					|each|
						match Routes.defs_of(sources, each.file).middleware {
							Some(text) if !text.is_empty() => text
							_ => "routes/${each.file}"
						},
				)
				if (said.is_empty()) "" else ", behind ${Str.join_with(said, " → ")}"
			} else {
				""
			}
		}
		paths = table.pages.map(|page| { file: page.file, path: page.path }).concat(table.servers.map(|server| { file: server.file, path: "${server.path}, its endpoints" }))
		depth = |file| file.split_on("/").len()
		sorted = files.sort_with(
			|a, b|
				if depth(a) < depth(b) {
					Before
				} else if depth(a) > depth(b) {
					After
				} else {
					Text.locale_order(a, b)
				},
		)
		width = sorted.fold(0, |widest, file| if (Text.length(file) > widest) Text.length(file) else widest) + 2
		# What a file no path names does, by its kind (a page's or an endpoint's is its path, above).
		role = |file|
			match Routes.route_kind(file.split_on("/").last() ?? "") {
				Ok(Layout) => if (file == "+layout.rocx") "around every page" else "around every page in it and below it"
				Ok(Error) => "where no page is"
				Ok(Middleware) => if (file == "+middleware.roc") "around every request" else "around every route in it and below it"
				Ok(Mount) => "a package's routes, mounted here"
				Ok(Page) => "a page"
				Ok(Server) => "endpoints"
				Err(NotRoute) => "not a route file"
			}
		lines = sorted.map(
			|file| {
				what =
					match paths.keep_if(|each| each.file == file).last() {
						Ok(found) => found.path
						Err(_) => role(file)
					}
				"${Text.pad_end(file, width)}# ${what}${behind(file)}"
			},
		)
		Ok(SiteSources.shown(name, dir, Str.join_with(lines, "\n")))
	}

	## `"routes"`: what `rocx routes <dir>` prints.
	route_list! : Str, Str, Str => Try(Source, [Problem(Str)])
	route_list! = |root, name, dir| {
		table =
			match Routes.routes_table!(SiteSources.routes_dir!(root, dir)?, All) {
				Ok(made) => made
				Err(Problem(problem)) => return Err(SiteSources.route_problem(root, dir, problem))
			}
		Ok(SiteSources.shown(name, "rocx routes ${dir}", "$ rocx routes ${dir}\n${table}"))
	}

	## `"paths"`: what rocx writes for the routes in `dir` as Generated/Paths.roc.
	fixture_paths! : Str, Str, Str => Try(Source, [Problem(Str)])
	fixture_paths! = |root, name, dir| {
		table =
			match Routes.route_table(Routes.find_route_files!(SiteSources.routes_dir!(root, dir)?)) {
				Ok(made) => made
				Err(Problem(problem)) => return Err(SiteSources.route_problem(root, Fs.dirname(dir), problem))
			}
		kept = Text.lines(Routes.paths_module(table, [])).keep_if(|line| !line.starts_with("# rocx"))
		Ok(SiteSources.shown(name, "Generated/Paths.roc", Text.trim(Str.join_with(kept, "\n"))))
	}

	## One part, from its spec; what's wrong names site/sources.json and the part.
	source! : Str, Spec => Try(Source, [Problem(Str)])
	source! = |root, spec| {
		made = match spec {
			File({ name, file, shows }) =>
				match SiteSources.file_text!(root, file, shows) {
					Ok(text) => Ok(SiteSources.shown(name, file, text))
					Err(why) => Err(why)
				}
			RouteTree({ name, dir }) => SiteSources.route_tree!(root, name, dir)
			RouteList({ name, dir }) => SiteSources.route_list!(root, name, dir)
			FixturePaths({ name, dir }) => SiteSources.fixture_paths!(root, name, dir)
		}
		match made {
			Ok(source) => Ok(source)
			Err(Problem(why)) => Err(Problem("${SiteSources.list_file}, ${SiteSources.name_of(spec)}: ${why}"))
		}
	}

	## The markup rocx refuses (site/sources.json's `refused`), and why, in its own words (the column
	## in the markup, not in `x = …`).
	refusals : List(Str) -> Try(List({ source : Str, reason : Str, column : U64 }), [Problem(Str)])
	refusals = |markups| {
		var $found = []
		for markup in markups {
			match Transpile.transpile_module("x = ${markup}", "Page.rocx", Transpile.options_of(Object([]))) {
				Ok(_) => return Err(Problem("${SiteSources.list_file}: rocx accepted ${markup}, which \"refused\" lists"))
				Err(Rocx(e)) => {
					$found = $found.append({ source: markup, reason: e.reason, column: if (e.column > 4) e.column - 4 else 0 })
				}
				Err(Crash(message)) => return Err(Problem(message))
			}
		}
		Ok($found)
	}

	## A key for what the check's report is made from: FNV-1a, 64 bits, in hex.
	key_of : List(Str) -> Str
	key_of = |inputs| {
		start : U64
		start = 0xcbf29ce484222325
		prime : U64
		prime = 0x100000001b3
		hash = Str.join_with(inputs, "\u(0)").to_utf8().fold(start, |h, b| h.bitwise_xor(b.to_u64()).times_wrap(prime))
		Text.in_base(hash, 16)
	}

	## The compiler's report on a real mistake, pointed into the .rocx file by `rocx check`. It takes
	## a compiler run, so it is kept (site/build/check-report.json), and made again only when what
	## makes it changes. `rocx` is this program, `roc` the compiler.
	check_report! : Str, Str, Str => Try({ source : Str, report : Str }, [Problem(Str)])
	check_report! = |root, rocx, roc| {
		# The mistake: an attribute takes text, and `posts.len()` is a number (a hole shows either).
		source = Str.join_with(["import pf.Html", "", "Posts := [].{", "\tview : List(Str) -> Html", "\tview = |posts|", "\t\t<p class=\"count\" title={posts.len()}>", "\t\t\tYou have {posts.len()} posts", "\t\t</p>", "}", ""], "\n")
		read_root! = |path| Fs.read_or_empty!(Fs.join([root, path]))
		key = SiteSources.key_of([source, roc, read_root!("rocx-cli/Transpile.roc"), read_root!("rocx-cli/Remap.roc"), read_root!("rocx-cli/main.roc"), read_root!("web/platform/Html.roc")])
		kept = Fs.join([root, "site", "build", "check-report.json"])
		saved = Value.parse(Fs.read_or_empty!(kept)) ?? Null
		if Value.str(Value.field(saved, "key")) == key {
			return Ok({ source: Value.str(Value.field(saved, "source")), report: Value.str(Value.field(saved, "report")) })
		}
		dir = Fs.join([root, "site", "build", "check"])
		Fs.delete_all!(dir)
		Fs.make_dirs!(dir)
		# An app on the web platform, whose main! renders the posts: `roc check Posts.roc` checks it.
		web = Fs.relative(dir, Fs.join([root, "web", "platform", "main.roc"]))
		_ = Fs.write!(Fs.join([dir, "main.roc"]), "app [main!] { pf: platform ${Value.json_string(web)} }\n\nimport pf.Html\nimport Posts\n\nmain! : () => Html\nmain! = || Posts.view([])\n")
		_ = Fs.write!(Fs.join([dir, "Posts.rocx"]), source)
		built = match Cmd.new(rocx).args(["generate", "."]).cwd(dir).merged!() {
			Ok(ran) => ran
			Err(CantStart(why)) => return Err(Problem(why))
		}
		if built.code != 0 {
			return Err(Problem("rocx generate . failed:\n${built.output}"))
		}
		checked = match Cmd.new(rocx).args(["check", "--", roc, "check", "Posts.roc"]).cwd(dir).output!() {
			Ok(ran) => Text.trim(ran.stdout)
			Err(CantStart(why)) => return Err(Problem(why))
		}
		made = { source: Text.trim_end(Fs.read_or_empty!(Fs.join([dir, "Posts.rocx"]))), report: if (checked.is_empty()) "(the compiler said nothing)" else checked }
		_ = Fs.write!(kept, Value.encode(Object([{ key: "key", value: Text(key) }, { key: "source", value: Text(made.source) }, { key: "report", value: Text(made.report) }])))
		Ok(made)
	}

	## site/Generated/Sources.roc: the sources, refusals and report the pages show.
	module! : Str, Str, Str => Try(Str, [Problem(Str)])
	module! = |root, rocx, roc| {
		parts = match Fs.read!(Fs.join([root, SiteSources.list_file])) {
			Ok(text) => SiteSources.parse_list(text)?
			Err(_) => return Err(Problem("${SiteSources.list_file}: can't be read"))
		}
		check = SiteSources.check_report!(root, rocx, roc)?
		var $sources = []
		for file in Fs.entries!(Fs.join([root, "site", "examples"])) {
			if file.ends_with(".rocx") {
				$sources = $sources.append(SiteSources.example!(root, file)?)
			}
		}
		for spec in parts.specs {
			$sources = $sources.append(SiteSources.source!(root, spec)?)
		}
		q = Text.roc_string
		record = |s| "{ file: ${q(s.file)}, rocx: ${q(s.rocx)}, roc: ${q(s.roc)}, first: ${s.first.to_str()}, call: ${q(s.call)} }"
		refusal = |r| "{ source: ${q(r.source)}, reason: ${q(r.reason)}, column: ${r.column.to_str()} }"
		refused_found = SiteSources.refusals(parts.refused)?
		lines =
			[
				"## Written by `rocx site prepare` (rocx-cli/SiteSources.roc): the sources, refusals and reports the",
				"## pages show, from the files site/sources.json names. Edit those (site/sources.json,",
				"## site/examples, site/Demos…), not this one.",
				"Sources := [].{",
				"\tSource : { file : Str, rocx : Str, roc : Str, first : U64, call : Str }",
				"",
			]
				.concat($sources.fold([], |all, s| all.concat(["\t${s.name} : Source", "\t${s.name} = ${record(s)}", ""])))
				.concat([
					"\trefusals : List({ source : Str, reason : Str, column : U64 })",
					"\trefusals = [${Str.join_with(refused_found.map(refusal), ", ")}]",
					"",
					"\tcheck_source : Str",
					"\tcheck_source = ${q(check.source)}",
					"",
					"\tcheck_report : Str",
					"\tcheck_report = ${q(check.report)}",
					"}",
					"",
				])
		Ok(Str.join_with(lines, "\n"))
	}
}

expect SiteSources.dedent(["\t\ta", "\t\t\tb", "", "\t\tc"]) == "a\n\tb\n\nc"
expect SiteSources.snake("EscapeLab") == "escape_lab"
expect SiteSources.view_call("x\ndemo = || view({ n: 1 })\n") == "{ n: 1 }"
expect SiteSources.entries("pf: platform \"a\", admin: \"b, c\", x: \"y\"") == ["pf: platform \"a\"", "admin: \"b, c\"", "x: \"y\""]

# Each start finds the next line that starts with it, its indentation aside; the three ways of
# showing them differ only in what stands where lines were left out, and in the indentation.
expect SiteSources.picked(["a", "\tb {", "\t\tc", "\t\td", "\t}"], ["b", "d", "}"]) == Ok("b {\n\t…\n\td\n}")
expect SiteSources.lined(["a", "\tb {", "\t\tc", "\t\td", "\t}"], ["b", "d", "}"]) == Ok("b {\n\td\n}")
expect SiteSources.excerpted(["a", "\tb {", "\t\tc", "\t\td", "\t}"], ["b", "d", "}"]) == Ok("b {\n…\nd\n}")
expect SiteSources.lined(["expect 1", "\tx", "expect 2"], ["expect ", "expect "]) == Ok("expect 1\nexpect 2")
expect SiteSources.picked(["a", "b"], ["b", "a"]) == Err(Problem("no line after line 2 starts with \"a\""))

# A part of site/sources.json, and one it refuses.
expect SiteSources.spec_of(Value.parse("{ \"name\": \"a\", \"file\": \"f.roc\", \"picks\": [[\"b\"], [\"c\"]] }") ?? Null) == Ok(File({ name: "a", file: "f.roc", shows: Picks([["b"], ["c"]]) }))
expect SiteSources.spec_of(Value.parse("{ \"name\": \"a\", \"file\": \"f.roc\", \"lines\": [\"b\"], \"and\": { \"file\": \"g.roc\", \"lines\": [\"c\"] } }") ?? Null) == Ok(File({ name: "a", file: "f.roc", shows: Both(["b"], "g.roc", ["c"]) }))
expect SiteSources.spec_of(Value.parse("{ \"name\": \"a\", \"tree\": \"site/routes\" }") ?? Null) == Ok(RouteTree({ name: "a", dir: "site/routes" }))
expect SiteSources.spec_of(Value.parse("{ \"name\": \"a\", \"file\": \"f.roc\", \"pick\": [\"b\"], \"first\": 2 }") ?? Null) == Err(Problem("site/sources.json, a: at most one of pick, first"))
