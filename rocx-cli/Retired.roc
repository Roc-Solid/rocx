import Header
import RocLex
import Text
import Transpile
import Value

## Code an app may still have from APIs Roc Solid has taken away (D-237, D-246, D-249, D-251, D-256,
## D-259, D-264, D-270), each found at its line with what to write instead. `rocx build` (and so
## `rocx check`) says these before the compiler does, whose errors (a module the platform or a
## package doesn't expose, a type that isn't the one asked for) don't say what replaced them.
## Only code is read: what a string, a character or a comment holds, and in a .rocx file its markup
## (text, tags, attributes' values, stylesheets, stories; a hole's and an attribute's `{…}` are
## code), is blanked first (`code_lines`), so prose or a sample that names a removed API isn't one.
## A package is the one the app's header names (`g: "…/packages/guard/main.roc"`: `import g.Guard`).
## What was gone only in one place is looked for there alone, so an app's own code that happens to
## use the name is its own: a removed member of a module the code imports from where it was
## (`Endpoint.to_request` of `pf.Endpoint`, not of the app's own `Endpoint`).
## `.to_request(` on a value is refused in a module that imports pf.Endpoint and defines no
## `to_request` of its own: a line doesn't say the value's type, so there an app's own type's
## method of that name is refused too.
##
## When an entry goes (D-188): each rule here (`checks_in`), and each refusal of a removed form
## the transpiler, the routes and the command raise where they are (`refusals`), says the day it was
## added, `since`, written as a release is (`2026.11.30`). It first ships in the first release dated
## after that day, and goes once two releases newer than that one exist: an app two releases behind
## has met it. Nobody edits an entry at a release: test/retired.test.mjs (`just test-rocx`) reads
## the releases from the tags and nix/release.json, and names each entry due, which is then deleted
## with what raises it in a commit of its own.
##
## `rocx check --fix` (D-190) makes a rule's rewrite (`rewrite`, beside its message) where it has
## one: only in a module the rule finds something in, only where the rule looks, and only in a shape
## whose new form is certain (`fixed`, `fixed_header`); what needs judgment stays a message.
Retired := [].{

	## How a module is read: as a .rocx file or as Roc, and what the app's header calls each package
	## (`{ name: "g", folder: "guard" }` for `g: "…/packages/guard/main.roc"`: a package is the folder
	## its main.roc is in) and its platform (`folder: "pf"`). With none, each is called by its folder.
	Reading : { rocx : Bool, shorthands : List({ name : Str, folder : Str }) }

	## What a module's code still uses that is gone: each at its line (from 1). A module whose text
	## has none of the rules' words, loosely (anywhere, in code or not), has none: most are read no
	## further.
	problems : Str, Retired.Reading -> List({ line : U64, said : Str })
	problems = |source, reading| {
		# Its import lines as written but for their comments: what the code's are, and maybe more.
		uncommented = Text.lines(source).map(
			|line|
				match line.split_first("#") {
					Ok(parts) => parts.before
					Err(_) => line
				},
		)
		if retired_in(Loosely(source), reading.shorthands, names_in(uncommented, reading.shorthands)).is_empty() {
			return []
		}
		raw = Text.lines(source)
		lines = code_lines(source, reading.rocx)
		names = names_in(lines, reading.shorthands)
		header = header_lines(lines)
		# Strings taken as tags now (D-251): read from the whole module, each said once a line.
		var $tagged = []
		if tags_loosely(source, names).any(|each| each.found) {
			bytes = source.to_utf8()
			spans = markup_of(source, reading.rocx)
			for found in tag_findings(RocLex.blank(bytes, spans), bytes, spans, names) {
				said = { line: Text.line_of(bytes, found.at), said: found.said }
				if !$tagged.contains(said) {
					$tagged = $tagged.append(said)
				}
			}
		}
		var $found = []
		var $at = 0
		for line in lines {
			paths = if ($at >= header.from and $at < header.to) raw.get($at) ?? "" else ""
			$at = $at + 1
			for said in retired_in(Line({ code: line, paths }), reading.shorthands, names) {
				$found = $found.append({ line: $at, said: said })
			}
			number = $at
			for found in $tagged.keep_if(|each| each.line == number) {
				$found = $found.append(found)
			}
		}
		$found
	}

	## What a module calls the modules a removed member was in (each name it imports one as), and
	## whether it defines a `to_request` of its own.
	Names : { endpoint : List(Str), look : List(Str), tables_view : List(Str), admin_icon : List(Str), admin_empty : List(Str), admin_notice : List(Str), admin_nav_link : List(Str), stripe_rules : List(Str), mcp : List(Str), server : List(Str), plugin : List(Str), storage : List(Str), own_to_request : Bool, rules_without_write : List(Str) }

	## Every rule, with the day it was added (`since`): what `rocx check` says where it finds one, and
	## the rewrite `rocx check --fix` makes for it, if it has one.
	rules : List({ since : Str, said : Str, rewrite : [Some(Retired.Rewrite), None] })
	rules = checks_in(Loosely(""), [], names_in([], [])).map(|check| { since: check.since, said: check.said, rewrite: check.rewrite })

	## A rule's rewrite, which `rocx check --fix` makes where the move is certain (`fixed`): each is
	## made only in a module the rule finds something in, only where the rule looks, and only in a
	## shape whose new form is known to be right; anything else stays the rule's message.
	##
	## `RouteModules`: each import of a route's module by its old name (`Generated/ApiShoutServer`)
	## names it as it is now (`Generated/Route_ApiShoutServer`, D-246), and so do its uses
	## (`ApiShoutServer.post!`) where it is imported as itself.
	##
	## `Tags`: a string a package takes as a tag now becomes the tag (`tag_findings`): `<Icon
	## name="retry" />` → `<Icon name={Retry} />`, `mode: "payment"` → `mode: Payment`.
	##
	## `OneAction`: `use_submission!` becomes `use_action!` in a module that uses neither `use_action!`
	## nor `use_submissions!` (`one_actions`).
	##
	## `KeyOptional` and `PropOptional` are the transpiler's refusals' (`refusals`), made in a .rocx
	## file where it stops at each (`fixed_markup`).
	Rewrite : [Device, FileStorage, KeyOptional, PropOptional, RouteModules, Tags, OneAction]

	## Where a rewrite moves code to a package the app's header may not name yet
	## (packages/file-storage): the name the header gives it (`Named`), the name and path `rocx check
	## --fix` gives it in the header (`Add`, a sibling of the package the code comes from), or nowhere
	## (`Cant`: the name is another's, the path can't be told, or the header has more than names and
	## paths in it), and then the rewrite isn't made.
	Target : [Named(Str), Add({ name : Str, path : Str }), Cant]

	## The aims of an app (`planned`).
	Plan : { file_storage : Retired.Target }

	## A module's text with its rewrites made, and what changed at which of its lines (as they were).
	Fixed : { text : Str, changes : List({ line : U64, said : Str }) }

	## A module (`source`) with every rewrite its rules have made: first, in a .rocx file, the
	## transpiler's refusals that have one (`key??={…}`), each where the transpiler stops at
	## it, until it stops at none or at another; then the rules' rewrites, all read from the text as
	## it is then (in a .rocx file only once the transpiler reads it, so its markup is known). Made
	## again, it changes nothing.
	fixed : Str, Retired.Reading, Retired.Plan -> Retired.Fixed
	fixed = |source, reading, plan| {
		marked = if (reading.rocx) fixed_markup(source) else { text: source, changes: [] }
		ruled = fixed_rules(marked.text, reading, plan)
		{ text: ruled.text, changes: marked.changes.concat(ruled.changes) }
	}

	## The aims for an app whose main.roc is `main` (its header's names and paths).
	planned : Str -> Retired.Plan
	planned = |main|
		match header_of(main.to_utf8()) {
			Some(header) => {
				# Its name in the header is its folder's, `_` for `-`: `file_storage`.
				target = |folder, from| {
					called = folder.replace_each("-", "_")
					match header.entries.find_first(|each| each.folder == folder) {
						Ok(named) => Named(named.name)
						Err(_) =>
							if !header.plain or header.entries.any(|each| each.name == called and !from.contains(each.folder)) {
								Cant
							} else {
								match header.entries.find_first(|each| from.contains(each.folder) and each.path.ends_with("/${each.folder}/main.roc")) {
									Ok(sibling) => Add({ name: called, path: "${sibling.path.drop_suffix("/${sibling.folder}/main.roc")}/${folder}/main.roc" })
									Err(_) => Cant
								}
							}
					}
				}
				{ file_storage: target("file-storage", ["storage"]) }
			}
			None => { file_storage: Cant }
		}

	## main.roc's text with its header naming, as `aims` says, `file_storage` in place of
	## packages/storage (D-270), the names kept in their order and a new one placed by the alphabet;
	## with what changed, at the header's line.
	fixed_header : Str, Retired.Plan -> { text : Str, changes : List({ line : U64, said : Str }) }
	fixed_header = |main, aims| {
		bytes = main.to_utf8()
		unchanged = { text: main, changes: [] }
		match header_of(bytes) {
			None => unchanged
			Some(header) => {
				# Packages that are another now: the first of its old ones is that one, the others go.
				moves = [
					{ olds: ["storage"], aim: aims.file_storage, now: "file-storage", by: "D-270" },
				]
				var $entries = header.entries.map(|each| { name: each.name, is_platform: each.is_platform, path: each.path })
				var $said = []
				var $added = []
				for move in moves {
					gone = header.entries.keep_if(|each| move.olds.contains(each.folder))
					if !gone.is_empty() {
						without = $entries.drop_if(|each| gone.any(|old| old.name == each.name))
						match move.aim {
							Add(add) => {
								$said = $said.append("${add.name}: \"${add.path}\" in place of ${Str.join_with(gone.map(|old| "${old.name}: \"${old.path}\""), " and ")} (${move.by})")
								$entries = without
								$added = $added.append(add)
							}
							Named(name) => {
								$said = $said.append("${Str.join_with(gone.map(|old| old.name), " and ")} gone: ${name} is packages/${move.now} (${move.by})")
								$entries = without
							}
							Cant => {}
						}
					}
				}
				# A name placed by the alphabet, before the first that comes after it.
				placed = |entries, add| {
					at = entries.find_first_index(|each| Text.order(each.name, add.name) == After) ?? entries.len()
					entries.sublist({ start: 0, len: at }).append({ name: add.name, is_platform: Bool.False, path: add.path }).concat(entries.drop_first(at))
				}
				for add in $added {
					$entries = placed($entries, add)
				}
				if $said.is_empty() {
					return unchanged
				}
				written = $entries.map(|each| "${each.name}: ${if (each.is_platform) "platform " else ""}${Text.json_string(each.path)}")
				inside =
					if header.multiline {
						"\n${Str.join_with(written.map(|each| "${header.indent}${each},"), "\n")}\n${header.closing_indent}"
					} else {
						" ${Str.join_with(written, ", ")} "
					}
				text = Text.cut(bytes, 0, header.open + 1).concat(inside).concat(Text.rest(bytes, header.close))
				line = Text.line_of(bytes, header.open)
				{ text, changes: $said.map(|said| { line, said }) }
			}
		}
	}

	## The refusals of removed forms raised where they are, each saying what to write instead, as
	## entries of this rule: what is refused (`what`), a part of its message as written in `file` (a
	## file of rocx-cli/), and the day it was added (`since`). test/retired.test.mjs checks that each is
	## raised, and that every message saying a form is gone and naming its decision is one of these.
	refusals : List({ what : Str, file : Str, refused : Str, since : Str, rewrite : [Some(Retired.Rewrite), None] })
	refusals = [
		# `??=` leaves an element's attribute out while its string is empty; on these it did something
		# else (D-248). A class's and a style's right value isn't certain: no rewrite.
		{ what: "class:name??={…}, which set an attribute named class:name (D-248)", file: "Transpile.roc", refused: "takes {a Bool}: write \${name}={…}, which has the class while it is true", since: "2026.12.10", rewrite: None },
		{ what: "style:name??={…}, which set an attribute named style:name (D-248)", file: "Transpile.roc", refused: "is left out while its value is empty already: write \${name}={…}", since: "2026.12.10", rewrite: None },
		{ what: "key??={…}, which was key={…} (D-248)", file: "Transpile.roc", refused: "key is never left out: write key={…}", since: "2026.12.10", rewrite: Some(KeyOptional) },
		{ what: "style??={…}, which set a whole style from data (D-248)", file: "Transpile.roc", refused: "style takes a static value, with ??= too", since: "2026.12.10", rewrite: None },
		{ what: "a component's prop given as name??={…}, which was name={…} (D-248)", file: "Transpile.roc", refused: "is a prop of <\${tag}>, passed as it is: write \${name}={…}", since: "2026.12.10", rewrite: Some(PropOptional) },
		{ what: "android/app.properties, mobile.properties now (D-269)", file: "Mobile.roc", refused: "android/app.properties is gone (D-269)", since: "2026.12.26", rewrite: None },
	]

	## For test/retired.test.mjs (`rocx internal`): `retired`, every entry of this rule, each with what
	## it is, where it is said, the day it was added, and for a refusal raised elsewhere, its text. For
	## test/corpus.mjs: `retiredProblems`, what a module (`source`, read as a .rocx file when `rocx`)
	## still uses that is gone, as `problems` says it of an app whose header calls each package by its
	## folder.
	rpc : Str, List(Value) -> Try(Value, [Failed(Value), Unknown(Str)])
	rpc = |name, args|
		match name {
			"retiredProblems" => {
				source = Value.str(args.get(0) ?? Null)
				rocx = Value.bool_or(args.get(1) ?? Null, Bool.False)
				found = Retired.problems(source, { rocx, shorthands: [] })
				Ok(Array(found.map(|problem| Object([{ key: "line", value: Value.count(problem.line) }, { key: "said", value: Text(problem.said) }]))))
			}
			"retired" => {
				of_rules = Retired.rules.map(|rule| Object([{ key: "what", value: Text(rule.said) }, { key: "where", value: Text("Retired.roc") }, { key: "since", value: Text(rule.since) }, { key: "rewrite", value: Boolean(rule.rewrite != None) }]))
				of_refusals = Retired.refusals.map(|each| Object([{ key: "what", value: Text(each.what) }, { key: "where", value: Text(each.file) }, { key: "refused", value: Text(each.refused) }, { key: "since", value: Text(each.since) }, { key: "rewrite", value: Boolean(each.rewrite != None) }]))
				Ok(Array(of_rules.concat(of_refusals)))
			}
			_ => Err(Unknown(name))
		}
}

## What `lines` (a module's) call the modules a removed member was in (`Retired.Names`).
names_in : List(Str), List({ name : Str, folder : Str }) -> Retired.Names
names_in = |lines, shorthands| {
	pf = called_in(shorthands, "pf")
	{
		endpoint: imported_as(lines, pf, "Endpoint"),
		look: imported_as(lines, called_in(shorthands, "admin"), "Look"),
		tables_view: imported_as(lines, called_in(shorthands, "admin"), "TablesView"),
		admin_icon: imported_as(lines, called_in(shorthands, "admin"), "Icon"),
		admin_empty: imported_as(lines, called_in(shorthands, "admin"), "Empty"),
		admin_notice: imported_as(lines, called_in(shorthands, "admin"), "Notice"),
		admin_nav_link: imported_as(lines, called_in(shorthands, "admin"), "NavLink"),
		stripe_rules: imported_as(lines, called_in(shorthands, "stripe"), "StripeRules"),
		mcp: imported_as(lines, called_in(shorthands, "mcp"), "Mcp"),
		server: imported_as(lines, pf, "Server"),
		plugin: imported_as(lines, pf, "Plugin"),
		storage: imported_as(lines, called_in(shorthands, "storage"), "Storage").concat(imported_as(lines, called_in(shorthands, "file-storage"), "FileStorage")),
		own_to_request: defines(lines, "to_request"),
		# Rules for Endpoint.checked without write (D-249): said where json_schema's type is, or
		# where it is defined when it has none.
		rules_without_write: if (defines(lines, "parse") and defines(lines, "json_schema") and !defines(lines, "write")) [(if (annotates(lines, "json_schema")) "json_schema :" else "json_schema =")] else [],
	}
}

## A module's code, line by line: each byte that a string or a character holds, of a comment, and in
## a .rocx file of its markup (text, tags, attributes' values, stylesheets, stories) a space, with
## quotes, columns and lines kept, so no rule takes prose or a sample for code. A string's `${…}`, a
## hole's and an attribute's `{…}` are code. A .rocx file the transpiler can't read is read as Roc
## (rocx build says what is wrong with it).
code_lines : Str, Bool -> List(Str)
code_lines = |source, rocx| Text.lines(Str.from_utf8_lossy(RocLex.blank(source.to_utf8(), markup_of(source, rocx))))

## Where a module's markup is and the code in it (`Transpile.code_spans`): none for Roc, or for a
## .rocx file the transpiler can't read.
markup_of : Str, Bool -> List(Transpile.Span)
markup_of = |source, rocx|
	if rocx {
		Transpile.code_spans(source, "module.rocx") ?? []
	} else {
		[]
	}

## What the module's header calls the package in `folder` (`pf`: its platform); the folder's name
## with no header.
called_in : List({ name : Str, folder : Str }), Str -> List(Str)
called_in = |shorthands, folder| if (shorthands.is_empty()) [folder.replace_each("-", "_")] else shorthands.keep_if(|each| each.folder == folder).map(|each| each.name)

## The names a module gives `name` of a package it calls one of `shorthands` (`Http` for `import
## pf.Http`, `Client` for `import pf.Http as Client`): none when it doesn't import it, as an app's
## own module may have that name too.
imported_as : List(Str), List(Str), Str -> List(Str)
imported_as = |lines, shorthands, name| {
	var $given = []
	for pkg in shorthands {
		plain = "import ${pkg}.${name}"
		for line in lines {
			bare = Text.trim(line)
			if bare == plain or bare.starts_with("${plain} exposing ") {
				$given = $given.append(name)
			} else if bare.starts_with("${plain} as ") {
				$given = $given.append(Text.trim(bare.drop_prefix("${plain} as ")))
			}
		}
	}
	$given
}

## Whether the module defines `name` (`with_fields = |…| …`, or says its type), as a type's method
## or otherwise.
defines : List(Str), Str -> Bool
defines = |lines, name| {
	wanted = name.to_utf8()
	lines.any(
		|line| {
			bare = Text.trim_start(line).to_utf8()
			after = Text.run_end(bare, wanted.len(), |b| b == ' ' or b == '\t')
			Text.starts_with_at(bare, wanted, 0) and (Text.at(bare, after) == ':' or (Text.at(bare, after) == '=' and Text.at(bare, after + 1) != '='))
		},
	)
}

## Whether the module says `name`'s type (`json_schema : …`), as a type's method or otherwise.
annotates : List(Str), Str -> Bool
annotates = |lines, name| {
	wanted = name.to_utf8()
	lines.any(
		|line| {
			bare = Text.trim_start(line).to_utf8()
			after = Text.run_end(bare, wanted.len(), |b| b == ' ' or b == '\t')
			Text.starts_with_at(bare, wanted, 0) and Text.at(bare, after) == ':' and Text.at(bare, after + 1) != '='
		},
	)
}

## The lines (from 0, up to `to`) of the app's header, `app [program] { … }`, whose paths are strings
## and so not code: none in a module without one.
header_lines : List(Str) -> { from : U64, to : U64 }
header_lines = |lines|
	match lines.find_first_index(|line| line.starts_with("app") and (Text.at(line.to_utf8(), 3) == '[' or Text.at(line.to_utf8(), 3) == ' ')) {
		Ok(first) => {
			var $last = first
			while $last + 1 < lines.len() and !(lines.get($last) ?? "").contains("}") {
				$last = $last + 1
			}
			{ from: first, to: $last + 1 }
		}
		Err(_) => { from: 0, to: 0 }
	}

## What is gone, and what to write instead: the message of each rule whose words are where `look`
## looks (`checks_in`).
retired_in : [Line({ code : Str, paths : Str }), Loosely(Str)], List({ name : Str, folder : Str }), Retired.Names -> List(Str)
retired_in = |look, shorthands, names| checks_in(look, shorthands, names).keep_if(|check| check.found).map(|check| check.said)

## Every rule: the day it was added (`since`, the header says what it is for), what it says
## (`said`), and whether its words are where `look` looks (`found`). `Line`: one line of a module's
## code (`code`), and its text as written when it is the app's header's, whose paths are strings
## (`paths`). `Loosely`: anywhere in a module's text, in code or not, which finds what its lines
## would and maybe more. `shorthands` are what the header calls each package; `names` what the
## module calls the modules a removed member was in.
checks_in : [Line({ code : Str, paths : Str }), Loosely(Str)], List({ name : Str, folder : Str }), Retired.Names -> List({ since : Str, found : Bool, said : Str, rewrite : [Some(Retired.Rewrite), None] })
checks_in = |look, shorthands, names| {
	# A word in the code; a member of a module the code imports; a path in the header; a module of a
	# package, as the header calls it.
	anywhere = |words|
		match look {
			Line(line) => words.any(|word| has_word(line.code, word))
			Loosely(text) => words.any(|word| text.contains(word))
		}
	# As `anywhere`, for words that end a name (`send! = …`).
	ends_name = |words|
		match look {
			Line(line) => words.any(|word| line.code.contains(word))
			Loosely(text) => words.any(|word| text.contains(word))
		}
	of = |given_names, member| given_names.map(|name| "${name}.${member}")
	header = |paths|
		match look {
			Line(line) => paths.any(|path| has_word(line.paths, path))
			Loosely(text) => paths.any(|path| text.contains(path))
		}
	imported = |folder, modules| called_in(shorthands, folder).join_map(|short| modules.map(|each| "import ${short}.${each}"))
	# `.to_request(` called on a value (D-249): the platform's Endpoint's, in a module that imports it
	# and has none of its own.
	to_request_method = if (names.endpoint.is_empty() or names.own_to_request) [] else [".to_request("]
	# Where an import of a route's module by its old name (D-246) is looked for.
	route_text =
		match look {
			Line(line) => line.code
			Loosely(text) => text
		}
	# A string a package takes as a tag now (D-251): read from the whole module
	# (`tag_findings`, which says each at its line), so a line finds none.
	tag_found = |said|
		match look {
			Line(_) => Bool.False
			Loosely(text) => tags_loosely(text, names).any(|each| each.said == said and each.found)
		}
	[
		{ since: "2026.12.26", found: anywhere(["use_submission!"]), said: "use_submission! is use_action! now (D-264), one value that sends and says how it went: saving = use_action!(Api.post_x({})), its form's action={saving.url()}, saving.send!(arg) in a handler, and pending!, error!, result!, input! and field! as they were", rewrite: Some(OneAction) },
		{ since: "2026.12.26", found: anywhere(["use_submissions!"]), said: "use_submissions! is use_action! now (D-264), the value that sends too: moves = use_action!(Api.post_x({})), moves.send!(arg), moves.all!() and moves.refused!() ({ id, input, why }); clear!(id) is forget!(id), and retry!(id) is resend!(id)", rewrite: None },
		{ since: "2026.12.26", found: ends_name(["! = use_action!(", "! = Router.use_action!("]), said: "use_action! gives a value now, not a function (D-264): moves = use_action!(Api.post_x({})), then moves.send!(arg)", rewrite: None },
		{ since: "2026.12.26", found: anywhere(imported("pf", ["Submission", "Submissions"])), said: "Submission and Submissions are Action now (D-264): import pf.Action, whose Action(arg, result) use_action! gives", rewrite: None },
		{ since: "2026.12.10", found: tag_found(icons_said), said: icons_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(tone_said), said: tone_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(nav_said), said: nav_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(done_said), said: done_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(mode_said), said: mode_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(method_said), said: method_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(early_said), said: early_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(forward_said), said: forward_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(endpoint_said), said: endpoint_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(asked_said), said: asked_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: tag_found(link_said), said: link_said, rewrite: Some(Tags) },
		{ since: "2026.12.10", found: anywhere(names.rules_without_write), said: "rules a checked endpoint reads its arg by (Endpoint.checked, a route's post_body) have a write method too now (D-249), the arg as the fields parse reads back, so a typed send!(arg) and use_action! post it as a form: write : Rules, Arg -> Try(List({ name : Str, value : Str }), why); packages/forms' Form has one", rewrite: None },
		{ since: "2026.12.10", found: anywhere(of(names.endpoint, "to_request(").concat(to_request_method)), said: "Endpoint.to_request is Endpoint.to_request! now (D-249), called where effects are: a checked endpoint's arg its rules don't write goes as JSON, and the log says why", rewrite: None },
		{ since: "2026.12.10", found: !old_route_imports(route_text).is_empty(), said: "a module rocx writes from a route file is named Route_ and its old name now (D-246), so it never takes the name of a module its file imports: import ../Generated/Route_ApiShoutServer and call Route_ApiShoutServer.post!, where it was ApiShoutServer", rewrite: Some(RouteModules) },
		{ since: "2026.12.08", found: old_actor_method(look), said: "Actor.Method takes the kind, the app's context, the input and the reply now (D-237): the key and the state are the kind's own, from its initial's type. Write initial : Str -> State in the kind, Method(kind, input, reply) : Actor.Method(kind, Acme.Context, input, reply) once in a module named after the app, and add : Acme.Method(Carts, Str, U64) where it was Actor.Method(Carts, {}, Str, Carts.State, Str, U64)", rewrite: None },
		{ since: "2026.12.26", found: anywhere(imported("storage", ["Storage"])) or header(["packages/storage/main.roc"]), said: "packages/storage is packages/file-storage now (D-270), and its Storage is FileStorage: name file_storage: \"…/packages/file-storage/main.roc\" in the app's header, import file_storage.FileStorage, and call FileStorage.put!; the files, STORAGE_URL and /_storage stay as they are (Storage is packages/device's now: what the device keeps)", rewrite: Some(FileStorage) },
		{ since: "2026.12.26", found: anywhere(imported("device", ["Local", "LocalStore"])), said: "device.Local is device.Storage now (D-270), and its plugin device.LocalStore is device.BrowserStorage: import device.Storage and call Storage.signal!, and list BrowserStorage.plugin() in the app's plugins; what devices keep stays under the same keys", rewrite: Some(Device) },
	]
}

## The route modules `text` imports by the names they had before D-246, each as its import names
## it (`path`, from `Generated/` on), its name (`ApiShoutServer`), and whether it is imported under
## another (`as …`): `import ../../Generated/ApiShoutServer`, where a module rocx writes from a
## route file is `Route_ApiShoutServer` now. A module of `Generated/` (or of a mounted tree's folder
## in it) named after more than a route file's kind (`…Page`, `…Server`, `…Layout`, `…Error`,
## `…Middleware`, `…Mount`) is one of those: rocx writes nothing else there with such a name (a
## tree's `Mount` is its own).
old_route_imports : Str -> List({ path : Str, name : Str, aliased : Bool })
old_route_imports = |text|
	Text.lines(text).join_map(
		|line| {
			words = line.split_on(" ").keep_if(|word| !word.is_empty())
			match words {
				["import", target, .. as rest] => {
					parts = target.split_on("/")
					match parts.find_first_index(|part| part == "Generated") {
						Ok(at) => {
							name = parts.last() ?? ""
							kinds = ["Page", "Server", "Layout", "Error", "Middleware", "Mount"]
							routed = kinds.any(|kind| name.ends_with(kind) and name != kind)
							if routed and !name.starts_with("Route_") and at + 1 < parts.len() {
								[{ path: Str.join_with(parts.drop_first(at), "/"), name, aliased: rest.first() == Ok("as") }]
							} else {
								[]
							}
						}
						Err(_) => []
					}
				}
				_ => []
			}
		},
	)

## D-246's rewrite: each import of a route's module by its old name names the module as it is now,
## and so do its uses (`ApiShoutServer.post!`, at a name's start) where it is imported as itself.
route_module_edits : Module -> List(Edit)
route_module_edits = |mod|
	old_route_imports(Str.from_utf8_lossy(mod.code)).join_map(
		|each| {
			said = "${each.name} → Route_${each.name} (D-246)"
			path = phrased(mod, { old: each.path, new: "${each.path.drop_suffix(each.name)}Route_${each.name}", said })
			uses = if (each.aliased) [] else phrased(mod, { old: "${each.name}.", new: "Route_${each.name}.", said })
			path.concat(uses)
		},
	)

## Whether `look` has an actor method's type as it was before D-237: `Actor.Method(` with six
## arguments (the kind, the context, the key, the state, the input and the reply), where it takes
## four now.
old_actor_method : [Line({ code : Str, paths : Str }), Loosely(Str)] -> Bool
old_actor_method = |look| {
	text =
		match look {
			Line(line) => line.code
			Loosely(whole) => whole
		}
	code = text.to_utf8()
	names_at(code, "Actor.Method(").any(
		|at| {
			open = at + 12
			match close_of(code, open) {
				Some(close) => items_of(code, open, close).len() == 6
				None => Bool.False
			}
		},
	)
}

## What `rocx check` says of a string a package takes as a tag now (D-251), each where
## `tag_findings` finds one: packages/admin's icons, its tones, a sidebar link's icon and what a
## form just did; `StripeRules.checkout_form`'s mode; an MCP request's method; and of a method the
## platform takes as a tag now (D-256): a plugin's early path's, an upstream's (`Server.forward`'s,
## a body's `Forward`).
icons_said : Str
icons_said = "packages/admin's icons are tags now (D-251), Look.Icon, not names: <Icon name={Retry} />, <Empty icon={Check} … />, <Notice icon={Alert} … />, Look.icon(Mail), Look.empty(Check, …) and Look.button_with(class, Retry, …) where each was a name (\"retry\"); the tags are Refresh, Overview, Clock, Close, Alert, Check, Back, Leave, Next, Mail, Play, Retry, Stop, Layers, Table, Plus, Trash, Search and Filter, and a button has one"

tone_said : Str
tone_said = "packages/admin's tones are tags now (D-251), Look.Tone: <Notice tone={Bad} … />, <NavLink tone={Accent} …> and Look.nav_link's tone: Accent where each was a name (\"bad\", \"accent\"); the tags are Good, Warn, Bad, Active, Neutral and Accent"

nav_said : Str
nav_said = "packages/admin's NavLink and Look.nav_link take their icon as a tag now (D-251): icon={Icon(Table)} where it was icon=\"table\" (Look.nav_link's record: icon: Icon(Table)), and Dot, a dot of the link's tone, where it was \"\""

done_said : Str
done_said = "TablesView.listed and TablesView.row are told what a form just did as a tag now (D-251), done: Created, Saved, Unchanged, Deleted or Nothing, where they were told notice: \"created\", \"saved\", \"unchanged\", \"deleted\" or \"\"; TablesView.done_of(text) reads one from the address, and TablesView.notice(Saved) says it"

mode_said : Str
mode_said = "StripeRules.checkout_form takes the mode as a tag now (D-251), as Stripe.checkout! does: mode: Payment or mode: Subscription where it was mode: \"payment\" or \"subscription\" (StripeRules.mode_name(mode) writes it as Stripe names it)"

method_said : Str
method_said = "an MCP request's method is a tag now (D-251), an Mcp.Method, with Server.Method's tags: Mcp.receive(server, { method: Post, headers, body }) and Mcp.handle!(server, { method: Post, … }, ctx) where it was method: \"POST\"; a route gives the request's own, request.method"

early_said : Str
early_said = "a plugin's early path names its method as a tag now (D-256), a Server.Method: { method: Get, path: \"/__rocx/…\", under: [Dev], answer!: … } where it was method: \"GET\" (a Get answers HEAD too); \"*\", any method, is gone: give the path once for each method it answers"

endpoint_said : Str
endpoint_said = "an endpoint's method is a tag now (D-259), an Endpoint.Method: Endpoint.local(Post, \"/x\", handler), Endpoint.local_json(Get, …) and Endpoint.remote(Get, url) where it was \"POST\" or \"GET\" (Get, Post, Put, Patch, Delete, and Channel for a channel's, where it was \"CHANNEL\"); no endpoint's method is HEAD or OPTIONS: a Get answers HEAD"

asked_said : Str
asked_said = "Endpoint.channel_asked answers a tag now (D-259): Open, Check, Receive or Close, and None for a request nobody asked about, where it answered \"open\", \"check\", \"receive\", \"close\" or \"\": if Endpoint.channel_asked(request) == Check { … }"

link_said : Str
link_said = "a signed link's method is a tag now (D-259): FileStorage.signed_url!(bucket, key, { method: Put, expires_s: 600 }) where it was method: \"PUT\" (Get or Put)"

forward_said : Str
forward_said = "an upstream names its method as a tag now (D-256), a Server.Method: Server.forward({ method: Get, url, headers }, …) and a body's Forward({ method: Get, url, headers }) where it was method: \"GET\"; Server.method_of(text) reads one from text"

## Each rule of `tag_findings` with whether `text` (a module's, in code or not) has its words: a
## call or a component the module imports from where it changed, and a string where a tag goes.
tags_loosely : Str, Retired.Names -> List({ said : Str, found : Bool })
tags_loosely = |text, names| {
	holds = |words| words.any(|word| text.contains(word))
	tags = |components| components.map(|name| "<${name}")
	calls = |modules, members| modules.join_map(|named| members.map(|member| "${named}.${member}("))
	icons = names.admin_icon.concat(names.admin_empty).concat(names.admin_notice)
	[
		{ said: icons_said, found: (holds(tags(icons)) and holds(["name=\"", "icon=\""])) or holds(calls(names.look, ["icon", "empty", "button_with"])) },
		{ said: tone_said, found: (holds(tags(names.admin_notice.concat(names.admin_nav_link))) and holds(["tone=\""])) or (holds(calls(names.look, ["nav_link"])) and holds(["tone: \""])) },
		{ said: nav_said, found: (holds(tags(names.admin_nav_link)) and holds(["icon=\""])) or holds(calls(names.look, ["nav_link"])) },
		{ said: done_said, found: holds(calls(names.tables_view, ["listed", "row", "notice"])) },
		{ said: mode_said, found: holds(calls(names.stripe_rules, ["checkout_form"])) and holds(["mode: \""]) },
		{ said: method_said, found: holds(calls(names.mcp, ["receive", "handle!"])) and holds(["method: \""]) },
		{ said: early_said, found: !names.plugin.is_empty() and holds(["method: \""]) and holds(["under:"]) },
		{ said: forward_said, found: (holds(calls(names.server, ["forward"])) or (!names.server.is_empty() and holds(["Forward("]))) and holds(["method: \""]) },
		{ said: endpoint_said, found: holds(calls(names.endpoint, ["local", "local_json", "remote"])) },
		{ said: asked_said, found: holds(calls(names.endpoint, ["channel_asked"])) and holds(["= \"", "=\"", "\"open\"", "\"check\"", "\"receive\"", "\"close\""]) },
		{ said: link_said, found: holds(calls(names.storage, ["signed_url!"])) and holds(["method: \""]) },
	]
}

## A string a package takes as a tag now: where it is (`at`), what `rocx check` says (one of the
## rules' messages), and the edit `rocx check --fix` makes where the tag is certain.
Tagged : { at : U64, said : Str, edits : List(Edit) }

## The strings a package takes as tags now in a module (`code`, its strings and markup blanked;
## `raw` as written; `spans` its markup, `markup_of`'s), each as a component's attribute or in a
## call of a module it imports from where it changed:
## - admin's `<Icon name>`, `<Empty icon>` and `<Notice icon>`, `Look.icon`, `Look.empty` and
##   `Look.button_with`'s icon: `"retry"` → `Retry`;
## - `<Notice tone>`, `<NavLink tone>` and `Look.nav_link`'s `tone`: `"bad"` → `Bad` (`Look.Tone`);
## - `<NavLink icon>` and `Look.nav_link`'s `icon`: `"table"` → `Icon(Table)`, `""` → `Dot`;
## - `TablesView.listed` and `row`'s `notice: "saved"` → `done: Saved` (any other value `v`, `done:
##   TablesView.done_of(v)`, which reads it as the old `notice` did), and `TablesView.notice("saved")`
##   → `TablesView.notice(Saved)`;
## - `StripeRules.checkout_form`'s `mode: "payment"` → `mode: Payment`;
## - `Mcp.receive` and `Mcp.handle!`'s `method: "POST"` → `method: Post` (`Other("PROPFIND")` for
##   a method of no tag);
## - a plugin's early path's `method: "GET"` → `method: Get`, in a module that imports pf.Plugin,
##   in a record with `under:` and `answer!:` (`Plugin.Early`'s); `"*"` is said, not moved;
## - an upstream's `method: "GET"` → `method: Get`, `Server.forward`'s or a body's `Forward`'s (in a
##   module that imports pf.Server), in the record it is given, or the one bound at a line's start
##   to the name it is given whole (`upstream = { … }`).
## - `Endpoint.local`, `local_json` and `remote`'s method: `"POST"` → `Post`, `"CHANNEL"` → `Channel`;
## - `Endpoint.channel_asked(request)` compared with a string: `== "check"` → `== Check`, `!= ""` →
##   `!= None`; in a module that calls it, `"open"`, `"check"`, `"receive"` or `"close"` compared or
##   matched elsewhere (its answer bound to a name: `asked == "close"`) is said, not moved;
## - `Storage.signed_url!`'s `method: "PUT"` → `method: Put`.
## Only a string written in place is found, as a value of the old type: a name given whole may be a
## tag already. One that names no tag (`"spinner"`, `""` for a button's icon) is said, not moved.
tag_findings : List(U8), List(U8), List(Transpile.Span), Retired.Names -> List(Tagged)
tag_findings = |code, raw, spans, names| {
	icon = |text| tag_named(icon_tags, text)
	nav = |text|
		if text.is_empty() {
			Some("Dot")
		} else {
			match icon(text) {
				Some(tag) => Some("Icon(${tag})")
				None => None
			}
		}
	tone = |text| tag_named(["good", "warn", "bad", "active", "neutral", "accent"].map(|name| { old: name, new: capitalized(name) }), text)
	mode = |text| tag_named([{ old: "payment", new: "Payment" }, { old: "subscription", new: "Subscription" }], text)
	method = |text|
		match tag_named(["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"].map(|verb| { old: verb, new: capitalized(verb.with_ascii_lowercased()) }), text) {
			Some(tag) => Some(tag)
			None => if (text.is_empty()) None else Some("Other(${Text.json_string(text)})")
		}
	# An endpoint's method (`Endpoint.Method`, D-259): an HTTP method's or a channel's.
	endpoint_method = |text| tag_named(["GET", "POST", "PUT", "PATCH", "DELETE", "CHANNEL"].map(|verb| { old: verb, new: capitalized(verb.with_ascii_lowercased()) }), text)
	# What the host asks of a channel's route (D-259), and `None` for a request nobody asked about.
	asked = |text| tag_named(["open", "check", "receive", "close"].map(|name| { old: name, new: capitalized(name) }).append({ old: "", new: "None" }), text)
	# A signed link's method (D-259), which `signed_url!` read in any case.
	link = |text| tag_named(["GET", "PUT"].join_map(|verb| [{ old: verb, new: capitalized(verb.with_ascii_lowercased()) }, { old: verb.with_ascii_lowercased(), new: capitalized(verb.with_ascii_lowercased()) }]), text)
	done = |text| tag_named([{ old: "created", new: "Created" }, { old: "saved", new: "Saved" }, { old: "unchanged", new: "Unchanged" }, { old: "deleted", new: "Deleted" }, { old: "", new: "Nothing" }], text)
	# A component's attribute given a string (`name="retry"`), in markup.
	marked = |components, attribute, said, tag|
		components.join_map(
			|component|
				tags_named(raw, spans, component).join_map(
					|end|
						attributes_at(raw, spans, end).keep_if(|each| each.name == attribute).join_map(
							|each|
								match each.value {
									Quoted(inside) => {
										text = Text.cut(raw, inside.from, inside.to)
										edits =
											match tag(text) {
												Some(written) => [{ from: inside.from - 1, to: inside.to + 1, text: "{${written}}", said: "${attribute}=\"${text}\" → ${attribute}={${written}}" }]
												None => []
											}
										[{ at: each.at, said, edits }]
									}
									Other => []
								},
						),
				),
		)
	# Each call of a module's member: its arguments.
	called = |modules, member|
		modules.join_map(
			|named|
				names_at(code, "${named}.${member}(").join_map(
					|at|
						match call_at(code, at + "${named}.${member}".to_utf8().len()) {
							Some({ args, .. }) => [{ at, args }]
							None => []
						},
				),
		)
	# A string written in place at `span` (a whole argument, or a field's value), said with `said` and
	# moved to `tag`'s; nothing when `span` is anything else.
	literal = |span, at, said, tag|
		match literal_at(code, raw, span) {
			Some(text) => {
				edits =
					match tag(text) {
						Some(written) => [{ from: span.from, to: span.to, text: written, said: "\"${text}\" → ${written}" }]
						None => []
					}
				[{ at, said, edits }]
			}
			None => []
		}
	# The value of a record's field given in place, as `literal` reads one.
	fielded = |calls, index, field, said, tag|
		calls.join_map(
			|call|
				match call.args.get(index) {
					Ok(arg) =>
						match field_value(code, arg, field) {
							Some(value) => literal(value.value, value.from, said, tag)
							None => []
						}
					Err(_) => []
				},
		)
	argued = |calls, index, said, tag|
		calls.join_map(
			|call|
				match call.args.get(index) {
					Ok(arg) => literal(arg, call.at, said, tag)
					Err(_) => []
				},
		)
	# `Endpoint.channel_asked(request)` compared with a string written in place (`== "check"`): the
	# call, and where the string starts.
	asked_calls = names.endpoint.join_map(|named| names_at(code, "${named}.channel_asked(").map(|at| { at, after: at + "${named}.channel_asked".to_utf8().len() }))
	asked_strings =
		asked_calls.join_map(
			|call|
				match call_at(code, call.after) {
					Some({ close, .. }) => {
						operator = Text.skip_space(code, close + 1)
						compares = (Text.at(code, operator) == '=' or Text.at(code, operator) == '!') and Text.at(code, operator + 1) == '='
						quote = Text.skip_space(code, operator + 2)
						if (compares and Text.at(code, quote) == '"') [{ at: call.at, quote }] else []
					}
					None => []
				},
		)
	asked_compared =
		asked_strings.join_map(
			|found| {
				end = Text.run_end(code, found.quote + 1, |b| b != '"')
				literal({ from: found.quote, to: end + 1 }, found.at, asked_said, asked)
			},
		)
	# A word `channel_asked` answered (`"close"`) compared or matched elsewhere in a module that calls
	# it, as the answer bound to a name was (`asked == "close"`, `"open" | "check" =>`): said, not
	# moved, as the name may hold something else. One compared with the call itself is found above.
	asked_words =
		if asked_calls.is_empty() {
			[]
		} else {
			["open", "check", "receive", "close"].join_map(
				|word|
					names_at(raw, "\"${word}\"").join_map(
						|from| {
							to = from + word.to_utf8().len() + 2
							before = Text.skip_space_back(code, from)
							after = Text.skip_space(code, to)
							next = Text.at(code, after + 1)
							compared = if (before < 2) Bool.False else Text.at(code, before - 1) == '=' and (Text.at(code, before - 2) == '=' or Text.at(code, before - 2) == '!')
							compares = ((Text.at(code, after) == '=' or Text.at(code, after) == '!') and next == '=') or (Text.at(code, after) == '=' and next == '>') or Text.at(code, after) == '|'
							in_code = literal_at(code, raw, { from, to }) != None
							if (in_code and (compared or compares) and !asked_strings.any(|found| found.quote == from)) [{ at: from, said: asked_said, edits: [] }] else []
						},
					),
			)
		}
	# TablesView's `notice:`, which is `done:` now, whatever it is given.
	tables_view = names.tables_view.first() ?? "TablesView"
	noticed =
		called(names.tables_view, "listed").concat(called(names.tables_view, "row")).join_map(
			|call|
				match call.args.first() {
					Ok(arg) =>
						match field_value(code, arg, "notice:") {
							Some(value) => {
								given = Text.cut(raw, value.value.from, value.value.to)
								read = literal_at(code, raw, value.value)
								written =
									match read {
										Some(text) => done(text)
										None => Some("${tables_view}.done_of(${given})")
									}
								edits =
									match written {
										Some(tag) => [{ from: value.from, to: value.value.to, text: "done: ${tag}", said: "notice: ${given} → done: ${tag}" }]
										None => []
									}
								[{ at: value.from, said: done_said, edits }]
							}
							None => []
						}
					Err(_) => []
				},
		)
	# A plugin's early paths: each record with `method:`, `under:` and `answer!:` (`Plugin.Early`).
	early_methods =
		names_at(code, "method:").join_map(
			|at|
				match enclosing_open(code, at) {
					Some(open) if Text.at(code, open) == '{' =>
						match close_of(code, open) {
							Some(close) => {
								record = { from: open, to: close + 1 }
								match (field_value(code, record, "under:"), field_value(code, record, "answer!:"), field_value(code, record, "method:")) {
									(Some(_), Some(_), Some(value)) if value.from == at => literal(value.value, at, early_said, |text| if (text == "*") None else method(text))
									_ => []
								}
							}
							None => []
						}
					_ => []
				},
		)
	# An upstream (`Server.forward`'s, or a body's `Forward`): the record it is given, or the one
	# bound to the name it is given.
	upstream_of = |arg| {
		given = text_of(raw, arg)
		if Text.at(code, arg.from) == '{' {
			Some(arg)
		} else if is_named(given) and !given.contains(".") {
			bound = names_at(code, "${given} = {").keep_if(|at| Text.slice(code, Text.line_start(code, at), at).all(|b| b == ' ' or b == '\t'))
			match bound.first() {
				Ok(at) => {
					open = at + "${given} = ".to_utf8().len()
					match close_of(code, open) {
						Some(close) => Some({ from: open, to: close + 1 })
						None => None
					}
				}
				Err(_) => None
			}
		} else {
			None
		}
	}
	# A body's `Forward(…)`, written in place (in `Server.response`, or a response's record), in a
	# module that imports pf.Server: its argument.
	forward_tags =
		if names.server.is_empty() {
			[]
		} else {
			names_at(code, "Forward(").join_map(
				|at|
					match call_at(code, at + "Forward".to_utf8().len()) {
						Some({ args, .. }) => [{ at, args }]
						None => []
					},
			)
		}
	forwarded =
		called(names.server, "forward").concat(forward_tags).join_map(
			|call|
				match call.args.first() {
					Ok(arg) =>
						match upstream_of(arg) {
							Some(record) =>
								match field_value(code, record, "method:") {
									Some(value) => literal(value.value, value.from, forward_said, method)
									None => []
								}
							None => []
						}
					Err(_) => []
				},
		)
	marked(names.admin_icon, "name", icons_said, icon)
		.concat(marked(names.admin_empty, "icon", icons_said, icon))
		.concat(marked(names.admin_notice, "icon", icons_said, icon))
		.concat(marked(names.admin_notice, "tone", tone_said, tone))
		.concat(marked(names.admin_nav_link, "icon", nav_said, nav))
		.concat(marked(names.admin_nav_link, "tone", tone_said, tone))
		.concat(argued(called(names.look, "icon"), 0, icons_said, icon))
		.concat(argued(called(names.look, "empty"), 0, icons_said, icon))
		.concat(argued(called(names.look, "button_with"), 1, icons_said, icon))
		.concat(fielded(called(names.look, "nav_link"), 0, "icon:", nav_said, nav))
		.concat(fielded(called(names.look, "nav_link"), 0, "tone:", tone_said, tone))
		.concat(noticed)
		.concat(argued(called(names.tables_view, "notice"), 0, done_said, done))
		.concat(fielded(called(names.stripe_rules, "checkout_form"), 0, "mode:", mode_said, mode))
		.concat(fielded(called(names.mcp, "receive"), 1, "method:", method_said, method))
		.concat(fielded(called(names.mcp, "handle!"), 1, "method:", method_said, method))
		.concat(if (names.plugin.is_empty()) [] else early_methods)
		.concat(forwarded)
		.concat(argued(called(names.endpoint, "local"), 0, endpoint_said, endpoint_method))
		.concat(argued(called(names.endpoint, "local_json"), 0, endpoint_said, endpoint_method))
		.concat(argued(called(names.endpoint, "remote"), 0, endpoint_said, endpoint_method))
		.concat(asked_compared)
		.concat(asked_words)
		.concat(fielded(called(names.storage, "signed_url!"), 2, "method:", link_said, link))
}

## The icons packages/admin's `Look.Icon` names, each as its name was before it was a tag.
icon_tags : List({ old : Str, new : Str })
icon_tags = ["refresh", "overview", "clock", "close", "alert", "check", "back", "leave", "next", "mail", "play", "retry", "stop", "layers", "table", "plus", "trash", "search", "filter"].map(|name| { old: name, new: capitalized(name) })

## The tag `table` gives `text`, if any.
tag_named : List({ old : Str, new : Str }), Str -> [Some(Str), None]
tag_named = |table, text|
	match table.find_first(|each| each.old == text) {
		Ok(each) => Some(each.new)
		Err(_) => None
	}

## `name` with its first letter a capital (`retry` → `Retry`).
capitalized : Str -> Str
capitalized = |name| {
	bytes = name.to_utf8()
	first = Text.at(bytes, 0)
	if (first >= 'a' and first <= 'z') Str.from_utf8_lossy([first - 32].concat(bytes.drop_first(1))) else name
}

## The text of the string at `span` of `code` (its strings blanked, quotes kept; `raw` as written),
## when `span` is one string and nothing else: one line, no escape, no `${…}`.
literal_at : List(U8), List(U8), { from : U64, to : U64 } -> [Some(Str), None]
literal_at = |code, raw, span|
	if span.to < span.from + 2 or Text.at(code, span.from) != '"' or Text.at(raw, span.from) != '"' or Text.at(code, span.to - 1) != '"' {
		None
	} else {
		text = Text.cut(raw, span.from + 1, span.to - 1)
		if (text.contains("\"") or text.contains("\\") or text.contains("\n") or text.contains("\${")) None else Some(text)
	}

## The field `field` (`icon:`) of the record `arg` is, when it is a record written in place: where
## the field starts, and its value.
field_value : List(U8), { from : U64, to : U64 }, Str -> [Some({ from : U64, value : { from : U64, to : U64 } }), None]
field_value = |code, arg, field|
	if Text.at(code, arg.from) != '{' or Text.at(code, arg.to - 1) != '}' {
		None
	} else {
		wanted = field.to_utf8()
		match items_of(code, arg.from, arg.to - 1).find_first(|item| Text.starts_with_at(code, wanted, item.from)) {
			Ok(item) => Some({ from: item.from, value: trimmed(code, { from: item.from + wanted.len(), to: item.to }) })
			Err(_) => None
		}
	}

## Whether the byte at `at` of a .rocx module is its markup's own (`spans`, `markup_of`'s), not a
## hole's or an attribute's code, nor Roc around the markup.
in_markup : List(Transpile.Span), U64 -> Bool
in_markup = |spans, at| {
	var $inner = None
	for span in spans {
		if span.from <= at and at < span.to {
			inner =
				match $inner {
					Some(found) => span.from > found.from or (span.from == found.from and span.to < found.to)
					None => Bool.True
				}
			if inner {
				$inner = Some(span)
			}
		}
	}
	match $inner {
		Some(found) => found.kind == Markup
		None => Bool.False
	}
}

## Where each tag of the component `name` (`<Icon`) opens in a .rocx module's markup: where its name
## ends.
tags_named : List(U8), List(Transpile.Span), Str -> List(U64)
tags_named = |raw, spans, name| {
	wanted = "<${name}".to_utf8()
	var $found = []
	var $from = 0
	while $from < raw.len() {
		match Text.index_of(raw, wanted, $from) {
			Ok(at) => {
				after = Text.at(raw, at + wanted.len())
				if (after == ' ' or after == '\t' or after == '\n' or after == '\r' or after == '/' or after == '>') and in_markup(spans, at) {
					$found = $found.append(at + wanted.len())
				}
				$from = at + 1
			}
			Err(_) => {
				$from = raw.len()
			}
		}
	}
	$found
}

## The attributes of the tag whose name ends at `from` in a .rocx module (`raw`; `spans`, its code
## in markup), up to the tag's end: each one's name, where it starts, and its value when that is a
## string (`Quoted`, inside its quotes).
attributes_at : List(U8), List(Transpile.Span), U64 -> List({ name : Str, at : U64, value : [Quoted({ from : U64, to : U64 }), Other] })
attributes_at = |raw, spans, from| {
	blank = |b| b == ' ' or b == '\t' or b == '\n' or b == '\r'
	var $found = []
	var $i = from
	while $i < raw.len() {
		b = Text.at(raw, $i)
		if blank(b) {
			$i = $i + 1
		} else if b == '>' or b == '/' {
			return $found
		} else if b == '{' {
			$i = past_braces(raw, spans, $i)
		} else {
			end = Text.run_end(raw, $i, |c| !(blank(c) or c == '=' or c == '>' or c == '/' or c == '{' or c == '"'))
			name = Text.cut(raw, $i, end)
			if Text.at(raw, end) == '=' and Text.at(raw, end + 1) == '"' {
				close = Text.index_of(raw, ['"'], end + 2) ?? raw.len()
				$found = $found.append({ name, at: $i, value: Quoted({ from: end + 2, to: close }) })
				$i = close + 1
			} else if Text.at(raw, end) == '=' and Text.at(raw, end + 1) == '{' {
				$found = $found.append({ name, at: $i, value: Other })
				$i = past_braces(raw, spans, end + 1)
			} else {
				$found = $found.append({ name, at: $i, value: Other })
				$i = if (end == $i) $i + 1 else end
			}
		}
	}
	$found
}

## Where an attribute's or a hole's `{…}` whose `{` is at `at` ends, past its `}`: its code's span
## (`spans`), or the brackets' count when the transpiler gave none.
past_braces : List(U8), List(Transpile.Span), U64 -> U64
past_braces = |raw, spans, at|
	match spans.find_first(|span| span.kind == Code and span.from == at + 1) {
		Ok(span) => span.to + 1
		Err(_) =>
			match close_of(raw, at) {
				Some(close) => close + 1
				None => raw.len()
			}
	}

## Whether `word` is in `line` where a name starts (not inside a longer name: `MyHttp.get(`). A
## word that starts with `.` is a method's call, anywhere (`board.with_fields(`).
has_word : Str, Str -> Bool
has_word = |line, word|
	if word.starts_with(".") {
		line.contains(word)
	} else {
		match line.split_first(word) {
			Ok({ before, after }) => {
				last = before.to_utf8().last() ?? ' '
				starts = !(Text.is_word(last) or last == '.')
				# A name that goes on past `word` (`Http.defaults_for`) is another.
				ends = !Text.is_word(word.to_utf8().last() ?? ' ') or !Text.is_word(after.to_utf8().first() ?? ' ')
				if (starts and ends) Bool.True else has_word(after, word)
			}
			Err(_) => Bool.False
		}
	}

## An app's header in main.roc's bytes: where its `{` and `}` are, each name and path in it with the
## folder its main.roc is in (`pf` for the platform), whether it holds nothing else (`plain`, so it
## can be written again: no comment in it), and how it is laid out (on one line, or a name a line
## with `indent` before each and `closing_indent` before the `}`).
header_of : List(U8) -> [Some({ open : U64, close : U64, entries : List({ name : Str, folder : Str, is_platform : Bool, path : Str }), plain : Bool, multiline : Bool, indent : Str, closing_indent : Str }), None]
header_of = |bytes| {
	var $line = 0
	while $line < bytes.len() {
		if Text.starts_with_at(bytes, "app".to_utf8(), $line) {
			square = Text.skip_space(bytes, $line + 3)
			if Text.at(bytes, square) == '[' {
				match Text.index_of_byte(bytes, ']', square) {
					Ok(shut) => {
						open = Text.skip_space(bytes, shut + 1)
						if Text.at(bytes, open) == '{' {
							match Text.index_of_byte(bytes, '}', open) {
								Ok(close) => return Some(header_parts(bytes, open, close))
								Err(_) => return None
							}
						}
					}
					Err(_) => return None
				}
			}
		}
		$line =
			match Text.index_of_byte(bytes, '\n', $line) {
				Ok(newline) => newline + 1
				Err(_) => bytes.len()
			}
	}
	None
}

## The parts of a header whose braces are at `open` and `close` (`header_of`).
header_parts : List(U8), U64, U64 -> { open : U64, close : U64, entries : List({ name : Str, folder : Str, is_platform : Bool, path : Str }), plain : Bool, multiline : Bool, indent : Str, closing_indent : Str }
header_parts = |bytes, open, close| {
	var $entries = []
	var $plain = Bool.True
	var $indent = ""
	var $i = open + 1
	while $i < close {
		match Header.named_path_at(bytes, $i, Bool.True) {
			Some(each) if each.end <= close => {
				if $entries.is_empty() {
					start = Text.line_start(bytes, $i)
					$indent = Text.cut(bytes, start, $i)
				}
				segments = each.found.path.split_on("/")
				folder = if (each.found.is_platform) "pf" else segments.get(segments.len() - 2) ?? ""
				$entries = $entries.append({ name: each.found.name, folder, is_platform: each.found.is_platform, path: each.found.path })
				$i = each.end
			}
			_ => {
				b = Text.at(bytes, $i)
				if !(b == ',' or b == ' ' or b == '\t' or b == '\n' or b == '\r') {
					$plain = Bool.False
				}
				$i = $i + 1
			}
		}
	}
	multiline = Text.slice(bytes, open, close).contains('\n')
	{
		open,
		close,
		entries: $entries,
		plain: $plain and (!multiline or Text.all_of($indent, |b| b == ' ' or b == '\t')),
		multiline,
		indent: $indent,
		closing_indent: Text.cut(bytes, Text.line_start(bytes, close), close),
	}
}

## One change of a module's text: the bytes from `from` to `to` (as it was) replaced by `text`, and
## what to say of it (nothing for a part of a change already said).
Edit : { from : U64, to : U64, text : Str, said : Str }

## What a rewrite reads: the module's text (`raw`), the same with only its code kept (`code`, a
## byte for a byte), its lines of code with where each starts, what the header calls each package,
## what the module calls the modules a removed member was in, and the app's aims.
Module : { raw : List(U8), code : List(U8), lines : List({ from : U64, text : Str }), reading : Retired.Reading, names : Retired.Names, plan : Retired.Plan }

## The rules' rewrites (`Retired.fixed`), each made only where its rule finds something in the
## module; all are read from `source` as it is, and edits that would overlap one made before are
## left for another run.
fixed_rules : Str, Retired.Reading, Retired.Plan -> Retired.Fixed
fixed_rules = |source, reading, plan| {
	unchanged = { text: source, changes: [] }
	found = Retired.problems(source, reading).map(|problem| problem.said)
	if found.is_empty() or (reading.rocx and Transpile.code_spans(source, "module.rocx").is_err()) {
		return unchanged
	}
	raw = source.to_utf8()
	code = RocLex.blank(raw, markup_of(source, reading.rocx))
	code_text = Str.from_utf8_lossy(code)
	split = Text.lines(code_text)
	var $lines = []
	var $from = 0
	for text in split {
		$lines = $lines.append({ from: $from, text })
		$from = $from + text.to_utf8().len() + 1
	}
	mod = { raw, code, lines: $lines, reading, names: names_in(split, reading.shorthands), plan }
	wanted = Retired.rules.keep_if(|rule| found.contains(rule.said)).join_map(
		|rule|
			match rule.rewrite {
				Some(rewrite) => [rewrite]
				None => []
			},
	)
	var $edits = []
	for rewrite in [Device, FileStorage, RouteModules, Tags, OneAction] {
		if wanted.contains(rewrite) {
			$edits = $edits.concat(rewritten(rewrite, mod))
		}
	}
	applied = apply(raw, $edits)
	if applied.kept.is_empty() {
		return unchanged
	}
	{ text: applied.text, changes: changes_of(raw, applied.kept) }
}

## `raw` with `edits` made, those that overlap one before them (in the order of where they start)
## left out; with the edits made.
apply : List(U8), List(Edit) -> { text : Str, kept : List(Edit) }
apply = |raw, edits| {
	sorted = edits.sort_with(|a, b| if (a.from < b.from) Before else if (a.from > b.from) After else Same)
	var $kept = []
	var $end = 0
	for edit in sorted {
		if edit.from >= $end or $kept.is_empty() {
			$kept = $kept.append(edit)
			$end = edit.to
		}
	}
	var $out = []
	var $at = 0
	for edit in $kept {
		$out = $out.concat(Text.slice(raw, $at, edit.from)).concat(edit.text.to_utf8())
		$at = edit.to
	}
	{ text: Str.from_utf8_lossy($out.concat(Text.slice(raw, $at, raw.len()))), kept: $kept }
}

## What `edits` changed of `raw`, at the lines they start on: each said once a line.
changes_of : List(U8), List(Edit) -> List({ line : U64, said : Str })
changes_of = |raw, edits| {
	var $changes = []
	for edit in edits {
		change = { line: Text.line_of(raw, edit.from), said: edit.said }
		if !edit.said.is_empty() and !$changes.contains(change) {
			$changes = $changes.append(change)
		}
	}
	$changes
}

## The edits a rewrite makes in a module.
rewritten : Retired.Rewrite, Module -> List(Edit)
rewritten = |rewrite, mod|
	match rewrite {
		Device => device_imports(mod)
		FileStorage => file_storage(mod)
		KeyOptional | PropOptional => []
		RouteModules => route_module_edits(mod)
		Tags => tag_findings(mod.code, mod.raw, markup_of(Str.from_utf8_lossy(mod.raw), mod.reading.rocx), mod.names).join_map(|found| found.edits)
		OneAction => one_actions(mod)
	}

## `use_submission!` → `use_action!` (D-264), its import and its calls: where the module has neither
## `use_action!` nor `use_submissions!`, whose values it would be made one with by hand.
one_actions : Module -> List(Edit)
one_actions = |mod| {
	said = "use_submission! → use_action! (D-264)"
	others = ["use_action!", ".use_action!", "use_submissions!", ".use_submissions!"].join_map(|old| phrased(mod, { old, new: old, said }))
	if !others.is_empty() {
		return []
	}
	[("use_submission!", "use_action!"), (".use_submission!", ".use_action!")].join_map(|(old, new)| phrased(mod, { old, new, said }))
}

## Each `phrase.old` in the module's code, as an edit to `phrase.new`: found in the code with its
## strings blanked (`mod.code`), as `old`'s are, and kept where the text there is `old` itself.
phrased : Module, { old : Str, new : Str, said : Str } -> List(Edit)
phrased = |mod, phrase| {
	old = phrase.old.to_utf8()
	length = old.len()
	blanked = Str.from_utf8_lossy(RocLex.blank(old, []))
	ats =
		if phrase.old.starts_with(".") {
			wanted = blanked.to_utf8()
			var $found = []
			var $i = 0
			while $i + length <= mod.code.len() {
				if Text.starts_with_at(mod.code, wanted, $i) {
					$found = $found.append($i)
					$i = $i + length
				} else {
					$i = $i + 1
				}
			}
			$found
		} else {
			names_at(mod.code, blanked)
		}
	ats.keep_if(|at| Text.slice(mod.raw, at, at + length) == old).map(|at| { from: at, to: at + length, text: phrase.new, said: phrase.said })
}

# ---- reading code: names, brackets, a call's arguments, a record's fields, import lines ----

## Each place in `code` where `word` starts a name (not inside a longer one, `MyLog.line!`, nor a
## member, `x.Log.line!`), and where that name ends when `word` ends in one (not
## `Html.flag_of` for `Html.flag`).
names_at : List(U8), Str -> List(U64)
names_at = |code, word| {
	wanted = word.to_utf8()
	last = Text.at(wanted, wanted.len() - 1)
	var $found = []
	var $i = 0
	while $i + wanted.len() <= code.len() {
		before = if ($i == 0) ' ' else Text.at(code, $i - 1)
		after = Text.at(code, $i + wanted.len())
		if Text.starts_with_at(code, wanted, $i) and !(Text.is_word(before) or before == '.') and !(Text.is_word(last) and Text.is_word(after)) {
			$found = $found.append($i)
			$i = $i + wanted.len()
		} else {
			$i = $i + 1
		}
	}
	$found
}

## Where the bracket at `open` in `code` is closed: the `)`, `]` or `}` that balances it.
close_of : List(U8), U64 -> [Some(U64), None]
close_of = |code, open| {
	var $depth = 0
	var $i = open
	while $i < code.len() {
		b = Text.at(code, $i)
		if b == '(' or b == '[' or b == '{' {
			$depth = $depth + 1
		} else if b == ')' or b == ']' or b == '}' {
			if $depth <= 1 {
				return Some($i)
			}
			$depth = $depth - 1
		}
		$i = $i + 1
	}
	None
}

## The items between the brackets at `open` and `close` in `code`, split at their commas outside
## brackets, each without the spaces around it (an empty one, a trailing comma's, left out).
items_of : List(U8), U64, U64 -> List({ from : U64, to : U64 })
items_of = |code, open, close| {
	var $items = []
	var $start = open + 1
	var $depth = 0
	var $i = open + 1
	while $i < close {
		b = Text.at(code, $i)
		if b == '(' or b == '[' or b == '{' {
			$depth = $depth + 1
		} else if (b == ')' or b == ']' or b == '}') and $depth > 0 {
			$depth = $depth - 1
		} else if b == ',' and $depth == 0 {
			$items = $items.append({ from: $start, to: $i })
			$start = $i + 1
		}
		$i = $i + 1
	}
	$items.append({ from: $start, to: close }).map(|item| trimmed(code, item)).drop_if(|item| item.from >= item.to)
}

## `span` of `code` without the spaces, tabs and line ends at its ends.
trimmed : List(U8), { from : U64, to : U64 } -> { from : U64, to : U64 }
trimmed = |code, span| {
	blank = |b| b == ' ' or b == '\t' or b == '\n' or b == '\r'
	var $from = span.from
	var $to = span.to
	while $from < $to and blank(Text.at(code, $from)) {
		$from = $from + 1
	}
	while $to > $from and blank(Text.at(code, $to - 1)) {
		$to = $to - 1
	}
	{ from: $from, to: $to }
}

## A call's arguments, when `(` is at `open` in `code`: their spans, and where the call closes.
call_at : List(U8), U64 -> [Some({ args : List({ from : U64, to : U64 }), close : U64 }), None]
call_at = |code, open|
	match close_of(code, open) {
		Some(close) => Some({ args: items_of(code, open, close), close })
		None => None
	}

## The text of `span` in `raw`.
text_of : List(U8), { from : U64, to : U64 } -> Str
text_of = |raw, span| Text.cut(raw, span.from, span.to)

## Whether `text` is an accessor or a value named whole (`count!`, `props.open!`, `done`).
is_named : Str -> Bool
is_named = |text| {
	parts = text.split_on(".")
	!text.is_empty() and parts.all(
		|part| {
			bytes = part.to_utf8()
			bare = if (bytes.last() == Ok('!')) bytes.drop_last(1) else bytes
			first = Text.at(bare, 0)
			!bare.is_empty() and (Text.is_lower(first) or first == '_') and bare.all(Text.is_word)
		},
	)
}

## The module's import statements: where each starts (its line's start), ends (its last line's
## end, past a list over several lines) and its code without spaces at its ends.
imports_of : Module -> List({ from : U64, to : U64, text : Str })
imports_of = |mod| {
	var $found = []
	for line in mod.lines {
		bare = Text.trim(line.text)
		if bare.starts_with("import ") {
			end = line.from + line.text.to_utf8().len()
			open = Text.index_of_byte(Text.slice(mod.code, line.from, end), '[', 0)
			to =
				match open {
					Ok(at) =>
						match close_of(mod.code, line.from + at) {
							Some(close) => Text.line_end(mod.code, close)
							None => end
						}
					Err(_) => end
				}
			$found = $found.append({ from: line.from, to, text: Text.trim(Text.cut(mod.code, line.from, to)) })
		}
	}
	$found
}

## The edit that deletes an import statement, with its line's end.
delete_import : Module, { from : U64, to : U64, text : Str }, Str -> Edit
delete_import = |mod, statement, said| { from: statement.from, to: if (statement.to < mod.raw.len()) statement.to + 1 else statement.to, text: "", said }

## The edit that replaces the name at `at` (`old`, as `names_at` found it) with `new`.
rename_at : U64, Str, Str, Str -> Edit
rename_at = |at, old, new, said| { from: at, to: at + old.to_utf8().len(), text: new, said }

# ---- the rewrites ----

## packages/device's `Local` → `Storage`, and `LocalStore` → `BrowserStorage` (D-270), with their
## uses.
device_imports : Module -> List(Edit)
device_imports = |mod|
	called_in(mod.reading.shorthands, "device").join_map(
		|short|
			[{ old: "Local", new: "Storage" }, { old: "LocalStore", new: "BrowserStorage" }].join_map(
				|each| moved_module(mod, { short, name: each.old }, { short, name: each.new }, "D-270"),
			),
	)

## `import storage.Storage` → `import file_storage.FileStorage`, with its uses (D-270), as the header
## names packages/file-storage (`Retired.fixed_header` renames it there).
file_storage : Module -> List(Edit)
file_storage = |mod| {
	target =
		match mod.plan.file_storage {
			Named(name) => name
			Add(add) => add.name
			Cant => return []
		}
	called_in(mod.reading.shorthands, "storage").join_map(|short| moved_module(mod, { short, name: "Storage" }, { short: target, name: "FileStorage" }, "D-270"))
}

## The edits that import a package's module by its new package and name (`by`: the decision that
## moved it), its uses renamed where the module is called by its own name (`import local.Local as
## Kept` keeps `Kept`). None where the module already calls something else by the new name: which is
## which is the app's to say.
moved_module : Module, { short : Str, name : Str }, { short : Str, name : Str }, Str -> List(Edit)
moved_module = |mod, old, now, by| {
	from = "${old.short}.${old.name}"
	to = "${now.short}.${now.name}"
	statements = imports_of(mod)
	taken = old.name != now.name and statements.any(|each| each.text != "import ${to}" and (each.text == "import ${now.name}" or each.text.ends_with(".${now.name}") or each.text.ends_with("/${now.name}") or each.text.ends_with(" as ${now.name}")))
	if from == to {
		return []
	}
	said = "import ${from} → import ${to} (${by})"
	var $edits = []
	for statement in statements {
		plain = statement.text == "import ${from}"
		listing = statement.text.starts_with("import ${from} exposing ")
		if (plain or listing or statement.text.starts_with("import ${from} as ")) and !(taken and (plain or listing)) {
			if plain and statements.any(|other| other.text == "import ${to}") {
				$edits = $edits.append(delete_import(mod, statement, said))
			} else {
				at = Text.index_of(mod.code, from.to_utf8(), statement.from) ?? statement.from
				$edits = $edits.append(rename_at(at, from, to, said))
			}
			if (plain or listing) and old.name != now.name {
				$edits = $edits.concat(names_at(mod.code, "${old.name}.").map(|at| rename_at(at, old.name, now.name, "${old.name} → ${now.name} (${by})")))
			}
		}
	}
	$edits
}

## The bracket that `at` is directly inside of in `code`, if any.
enclosing_open : List(U8), U64 -> [Some(U64), None]
enclosing_open = |code, at| {
	var $depth = 0
	var $i = at
	while $i > 0 {
		$i = $i - 1
		b = Text.at(code, $i)
		if b == ')' or b == ']' or b == '}' {
			$depth = $depth + 1
		} else if b == '(' or b == '[' or b == '{' {
			if $depth == 0 {
				return Some($i)
			}
			$depth = $depth - 1
		}
	}
	None
}

## A .rocx file with the transpiler's refusals that have a rewrite rewritten (`Retired.fixed`), one
## at a time where it stops at each: `key??={…}` and a component's `name??={…}` → `={…}`, which they
## were (D-248). It stops at the first refusal that has none.
fixed_markup : Str -> { text : Str, changes : List({ line : U64, said : Str }) }
fixed_markup = |source| {
	var $text = source
	var $changes = []
	var $tries = 0
	while $tries < 100000 {
		$tries = $tries + 1
		match Transpile.code_spans($text, "module.rocx") {
			Err(Rocx(problem)) => {
				bytes = $text.to_utf8()
				at = offset_at(bytes, problem.line, problem.column)
				gone =
					if problem.reason.starts_with("key is never left out") and Text.starts_with_at(bytes, "key??={".to_utf8(), at) {
						Some("key")
					} else {
						match problem.reason.split_first(" is a prop of <") {
							Ok({ before: name, after: _ }) if Text.starts_with_at(bytes, "${name}??={".to_utf8(), at) => Some(name)
							_ => None
						}
					}
				match gone {
					Some(name) => {
						drop = at + name.to_utf8().len()
						$text = Text.cut(bytes, 0, drop).concat(Text.rest(bytes, drop + 2))
						change = { line: problem.line, said: "${name}??={…} → ${name}={…} (D-248)" }
						if !$changes.contains(change) {
							$changes = $changes.append(change)
						}
					}
					None => return { text: $text, changes: $changes }
				}
			}
			_ => return { text: $text, changes: $changes }
		}
	}
	{ text: $text, changes: $changes }
}

## The byte at `line` and `column` (from 1, the column in UTF-16 units, as `Transpile.fail` gives
## them) of `bytes`.
offset_at : List(U8), U64, U64 -> U64
offset_at = |bytes, line, column| {
	var $i = 0
	var $line = 1
	while $line < line and $i < bytes.len() {
		if Text.at(bytes, $i) == '\n' {
			$line = $line + 1
		}
		$i = $i + 1
	}
	var $units = 1
	while $units < column and $i < bytes.len() {
		b = Text.at(bytes, $i)
		$units = $units + (if (b >= 0xF0) 2 else if (b >= 0x80 and b < 0xC0) 0 else 1)
		$i = $i + 1
	}
	while $i < bytes.len() and Text.at(bytes, $i) >= 0x80 and Text.at(bytes, $i) < 0xC0 {
		$i = $i + 1
	}
	$i
}

## How the expects read a module: as Roc, with no header (each package called by its folder).
roc : Retired.Reading
roc = { rocx: Bool.False, shorthands: [] }

# Rules for Endpoint.checked without write (D-249), said where their json_schema is; with write, none.
expect Retired.problems("Rules := [Rules].{\n\tparse : Rules, List({ name : Str, value : Str }) -> Try(A, B)\n\tparse = |_, _| crash \"\"\n\tjson_schema : Rules -> Str\n\tjson_schema = |_| \"{}\"\n}\n", roc).map(|found| found.line) == [4]
expect Retired.problems("Rules := [Rules].{\n\tparse : Rules, List({ name : Str, value : Str }) -> Try(A, B)\n\twrite : Rules, A -> Try(List({ name : Str, value : Str }), C)\n\tjson_schema : Rules -> Str\n}\n", roc).is_empty()
expect Retired.problems("import pf.Endpoint\n\nsent = Endpoint.to_request(endpoint, arg)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("import pf.Endpoint\n\nsent = Endpoint.to_request!(endpoint, arg)\n", roc).is_empty()
# With no type said, where json_schema is defined.
expect Retired.problems("Rules := [Rules].{\n\tparse = |_, _| crash \"\"\n\tjson_schema = |_| \"{}\"\n}\n", roc).map(|found| found.line) == [3]
# The method call too, in a module that imports Endpoint and has no to_request of its own.
expect Retired.problems("import pf.Endpoint\n\nsent = checked.to_request(arg)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("import pf.Endpoint\n\nsent = checked.to_request!(arg)\n", roc).is_empty()
expect Retired.problems("import pf.Endpoint\n\nMine := [].{\n\tto_request = |_, arg| arg\n}\n\nsent = mine.to_request(arg)\n", roc).is_empty()
expect Retired.problems("sent = mine.to_request(arg)\n", roc).is_empty()
expect Retired.problems("## Was pf.Submissions: import pf.Submissions\n", roc).is_empty()
# A module imported under another name is read by it; an app's own module of the name is its own.
expect Retired.problems("import pf.Endpoint as E\n\nsent = E.to_request(endpoint, arg)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("import Endpoint\n\nsent = Endpoint.to_request(endpoint, arg)\n", roc).is_empty()
# An actor method's type with the key and the state in it (before D-237), and as it is written now.
expect Retired.problems("import pf.Actor\n\nCarts := [].{\n\tMethod(input, reply) : Actor.Method(Carts, {}, Str, { items : List(Str) }, input, reply)\n\tclear : Actor.Method(Carts, {}, {}, {})\n}\n", roc).map(|found| found.line) == [4]
# Every rule reads code alone: a removed name in a string, a character's quotes, a comment after
# code, a multi-line string's lines or a string's text around its `${…}` isn't one; in a `${…}` it is.
expect {
	given = "intro = \"import pf.Submission, then use_submission!(x)\"\nquote = '\"'\nx = 1 # use_submissions!(a)\nhelp =\n\t\\\\ use_submission!(answer)\n\t\"\"\"use_submissions!(b)\nlater = \"\${use_submission!(c)} and use_submissions!(d)\"\n"
	Retired.problems(given, roc).map(|found| found.line) == [7]
}
# A name inside a longer one isn't it.
expect Retired.problems("x = my_use_submission!(a)\ny = use_submission_of!(b)\n", roc).is_empty()
# A header's paths are strings, read in the header alone.
expect Retired.problems("app [program] { pf: platform \"x\", storage: \"../../packages/storage/main.roc\" }\nimport storage.Storage\n", roc).map(|found| found.line) == [1, 2]
expect Retired.problems("app [program] {\n\tpf: platform \"x\",\n\tstorage: \"../../packages/storage/main.roc\",\n}\n\nsample = \"storage: ../../packages/storage/main.roc\"\n", roc).map(|found| found.line) == [3]
# In a .rocx file, markup's text and attributes' strings aren't code; its holes and attributes'
# `{…}` are.
expect {
	given = "Page := [].{\n\tview! : {} => Html\n\tview! = |_| {\n\t\t<main title=\"use_submission!(x)\">\n\t\t\t<p>import pf.Submissions, then use_submissions!(y)</p>\n\t\t\t<code>{\"use_submission!(z)\"}</code>\n\t\t\t<form action={use_submission!(toggle).url()}></form>\n\t\t\t<p>{use_submissions!(moves).refused!().len()}</p>\n\t\t</main>\n\t}\n}\n"
	Retired.problems(given, { rocx: Bool.True, shorthands: [] }).map(|found| found.line) == [7, 8]
}
# A package is the one the header names, whatever it calls it; a name it gives another is that one's.
expect {
	shorthands = [{ name: "d", folder: "device" }, { name: "device", folder: "acme_device" }, { name: "p", folder: "pf" }]
	given = "import d.Local\nimport device.LocalStore\nimport p.Submission\nimport p.Endpoint\n\nsent = Endpoint.to_request(endpoint, arg)\n"
	Retired.problems(given, { rocx: Bool.False, shorthands }).map(|found| found.line) == [1, 3, 6]
}

# ---- rocx check --fix: each rewrite makes the move where its rule looks, and leaves look-alikes ----

## How the expects read an app's module: its header names each package by its folder.
an_app : Retired.Reading
an_app = { rocx: Bool.False, shorthands: ["pf", "device", "storage"].map(|folder| { name: folder, folder }) }

## The expects' app's aim: file_storage added beside the package the code comes from.
aims_all : Retired.Plan
aims_all = { file_storage: Add({ name: "file_storage", path: "../packages/file-storage/main.roc" }) }

## A module as `rocx check --fix` leaves it.
fix : Str -> Str
fix = |source| Retired.fixed(source, an_app, aims_all).text

# The rules no rewrite has, and code with nothing gone, are left as they are; a rewrite made again
# changes nothing.
expect fix("import pf.Submissions\n\nmoves = use_submissions!(sender)\n") == "import pf.Submissions\n\nmoves = use_submissions!(sender)\n"
expect fix("x = 1\n") == "x = 1\n"
expect {
	once = fix("import device.Local\nimport storage.Storage as Files\n\nx = Local.read!(\"a\")\ny = Files.from_url(url)\n")
	once == fix(once) and once == "import device.Storage\nimport file_storage.FileStorage as Files\n\nx = Storage.read!(\"a\")\ny = Files.from_url(url)\n"
}
# In a .rocx file, the rules' rewrites are made in its code alone, never in markup's text.
expect {
	page = "import pf.Router exposing [use_submission!]\n\nview! = |_| {\n\tsaving = use_submission!(save)\n\t<main title=\"use_submission!(x)\">\n\t\t<p>a??={b} and use_submission!(c)</p>\n\t\t<ul>{...xs!().map(|x| <li key??={x}>{x}</li>)}</ul>\n\t\t<form action={saving.url()}></form>\n\t</main>\n}\n"
	done = Retired.fixed(page, { ..an_app, rocx: Bool.True }, aims_all)
	done.text == "import pf.Router exposing [use_action!]\n\nview! = |_| {\n\tsaving = use_action!(save)\n\t<main title=\"use_submission!(x)\">\n\t\t<p>a??={b} and use_submission!(c)</p>\n\t\t<ul>{...xs!().map(|x| <li key={x}>{x}</li>)}</ul>\n\t\t<form action={saving.url()}></form>\n\t</main>\n}\n"
		and done.changes.map(|change| change.line) == [7, 1, 4]
}
# `key??={…}` and a component's `name??={…}` were `={…}` (D-248): made so where the transpiler stops
# at each, a component's key too; `class:x??=` and `style:x??=` stay its message, as what they
# should be given isn't certain.
expect {
	page = "import Badge\n\nview! = |_| <ul>{...items!().map(|item| <li key??={item.id}><Badge label??={item.name} /></li>)}</ul>\n"
	done = Retired.fixed(page, { ..an_app, rocx: Bool.True }, aims_all)
	done.text == "import Badge\n\nview! = |_| <ul>{...items!().map(|item| <li key={item.id}><Badge label={item.name} /></li>)}</ul>\n"
		and done.changes.map(|change| change.said) == ["key??={…} → key={…} (D-248)", "label??={…} → label={…} (D-248)"]
}
expect {
	page = "import Badge\n\nview! = |_| <ul>{...items!().map(|item| <Badge key??={item.id} label={item.name} />)}</ul>\n"
	Retired.fixed(page, { ..an_app, rocx: Bool.True }, aims_all).text == "import Badge\n\nview! = |_| <ul>{...items!().map(|item| <Badge key={item.id} label={item.name} />)}</ul>\n"
}
expect {
	page = "view! = |_| <p class:on??={on}>Hi</p>\nother! = |_| <p style:color??={c}>Hi</p>\n"
	Retired.fixed(page, { ..an_app, rocx: Bool.True }, aims_all).text == page
}
# The header: file_storage in place of packages/storage, placed by the alphabet, on one line or a
# name a line; where the header names it already, storage only goes.
expect {
	main = "app [program] { crypto: \"../packages/crypto/main.roc\", pf: platform \"x\", storage: \"../packages/storage/main.roc\" }\n"
	Retired.fixed_header(main, Retired.planned(main)).text == "app [program] { crypto: \"../packages/crypto/main.roc\", file_storage: \"../packages/file-storage/main.roc\", pf: platform \"x\" }\n"
}
expect {
	main = "## Acme\napp [program] {\n\tguard: \".rocx/packages/guard/main.roc\",\n\tpf: platform \".rocx/server/platform/main.roc\",\n\tstorage: \".rocx/packages/storage/main.roc\",\n}\n\nimport pf.Log\n"
	done = Retired.fixed_header(main, Retired.planned(main))
	done.text == "## Acme\napp [program] {\n\tfile_storage: \".rocx/packages/file-storage/main.roc\",\n\tguard: \".rocx/packages/guard/main.roc\",\n\tpf: platform \".rocx/server/platform/main.roc\",\n}\n\nimport pf.Log\n" and done.changes.map(|change| change.line) == [2]
}
expect {
	main = "app [program] { files: \"../packages/file-storage/main.roc\", pf: platform \"x\", storage: \"../packages/storage/main.roc\" }\n"
	Retired.planned(main).file_storage == Named("files") and Retired.fixed_header(main, Retired.planned(main)).text == "app [program] { files: \"../packages/file-storage/main.roc\", pf: platform \"x\" }\n"
}
# packages/storage's Storage is packages/file-storage's FileStorage, and packages/device's Local is
# Storage (D-270): the import, its uses, and nothing of an app's own by either name.
expect fix("import storage.Storage\n\nput! = |b : Storage.Bucket| Storage.put!(b, \"Storage.x\", [], {}) # Storage.put!\n") == "import file_storage.FileStorage\n\nput! = |b : FileStorage.Bucket| FileStorage.put!(b, \"Storage.x\", [], {}) # Storage.put!\n"
expect fix("import storage.Storage as Files\n\nx = Files.from_url(url)\n") == "import file_storage.FileStorage as Files\n\nx = Files.from_url(url)\n"
expect fix("import Storage\n\nx = Storage.from_url(url)\n") == "import Storage\n\nx = Storage.from_url(url)\n"
expect fix("import device.Local\nimport device.LocalStore\n\nx = Local.read!(key)\ny = [LocalStore.plugin()]\n") == "import device.Storage\nimport device.BrowserStorage\n\nx = Storage.read!(key)\ny = [BrowserStorage.plugin()]\n"
expect fix("import device.LocalStore as Kept\n\ny = [Kept.plugin()]\n") == "import device.BrowserStorage as Kept\n\ny = [Kept.plugin()]\n"
expect fix("import Storage\nimport device.Local\n\nx = Local.read!(key)\n") == "import Storage\nimport device.Local\n\nx = Local.read!(key)\n"
expect Retired.problems("import device.Storage\n\nx = Storage.read!(key)\n", an_app).is_empty()
expect Retired.fixed("import storage.Storage\n\nx = Storage.from_url(url)\n", an_app, { file_storage: Cant }).text == "import storage.Storage\n\nx = Storage.from_url(url)\n"
# A header with more than names and paths in it, or a name another package has, isn't written.
expect Retired.planned("app [program] {\n\t# the files\n\tstorage: \"../packages/storage/main.roc\",\n}\n").file_storage == Cant
expect Retired.planned("app [program] { file_storage: \"../vendor/files/main.roc\", storage: \"../packages/storage/main.roc\" }\n").file_storage == Cant
expect {
	main = "app [program] { pf: platform \"x\" }\n"
	Retired.fixed_header(main, Retired.planned(main)).text == main
}

# D-246: a route's module is Route_ and its old name; an import of one by its old name is said, at
# its line, and --fix names it as it is now, and its uses where it is imported as itself. Api, a
# mounted tree's Mount and a module already Route_'s are left.
old_routes = "import pf.Endpoint\nimport ../../../Generated/Api\nimport ../../../Generated/ApiShoutServer\nimport ../Generated/AdminHello/RootPage as Home\nimport ../../Generated/Mount\nimport ../Generated/Route_RootLayout\n\nshout = Endpoint.bind(Api.post_shout({}), |r, c, b| ApiShoutServer.post!({ request: r, params: {}, context: c, body: b }))\nmine = MyApiShoutServer.post!\nsaid = \"ApiShoutServer.post!\"\nhome = Home.view!\n"
expect Retired.problems(old_routes, roc).map(|found| found.line) == [3, 4]
expect Retired.fixed(old_routes, roc, aims_all).text == "import pf.Endpoint\nimport ../../../Generated/Api\nimport ../../../Generated/Route_ApiShoutServer\nimport ../Generated/AdminHello/Route_RootPage as Home\nimport ../../Generated/Mount\nimport ../Generated/Route_RootLayout\n\nshout = Endpoint.bind(Api.post_shout({}), |r, c, b| Route_ApiShoutServer.post!({ request: r, params: {}, context: c, body: b }))\nmine = MyApiShoutServer.post!\nsaid = \"ApiShoutServer.post!\"\nhome = Home.view!\n"
expect Retired.problems("import ../Generated/Route_ApiShoutServer\nimport ../Generated/Paths\nimport ../Generated/Mount\n", roc).is_empty()

# Strings packages take as tags now (D-251), each where the module imports what changed.
in_rocx : Retired.Reading
in_rocx = { ..roc, rocx: Bool.True }

tagged : Str -> Str
tagged = |source| Retired.fixed(source, in_rocx, aims_all).text

said_at : Str, Retired.Reading -> List((U64, Str))
said_at = |source, reading| Retired.problems(source, reading).map(|found| (found.line, found.said))

# admin's components in markup: an icon's name, a notice's tone, a sidebar link's icon (a dot for "").
expect said_at("import admin.Icon\n\nview! = |_| <Icon name=\"retry\" />\n", in_rocx) == [(3, icons_said)]
expect tagged("import admin.Icon\n\nview! = |_| <Icon name=\"retry\" />\n") == "import admin.Icon\n\nview! = |_| <Icon name={Retry} />\n"
expect tagged("import admin.Icon as Mark\n\nview! = |_| <span class={c}><Mark\n\tname=\"filter\"\n/></span>\n") == "import admin.Icon as Mark\n\nview! = |_| <span class={c}><Mark\n\tname={Filter}\n/></span>\n"
expect tagged("import admin.Empty\n\nview! = |_| <Empty icon=\"check\" title=\"No failed jobs\" line={if (a > b) \"x\" else \"y\"} />\n") == "import admin.Empty\n\nview! = |_| <Empty icon={Check} title=\"No failed jobs\" line={if (a > b) \"x\" else \"y\"} />\n"
expect said_at("import admin.Notice\n\nview! = |_| <Notice tone=\"bad\" icon=\"alert\" title=\"Not saved\" text={why} />\n", in_rocx) == [(3, icons_said), (3, tone_said)]
expect tagged("import admin.Notice\n\nview! = |_| <Notice tone=\"bad\" icon=\"alert\" title=\"Not saved\" text={why} />\n") == "import admin.Notice\n\nview! = |_| <Notice tone={Bad} icon={Alert} title=\"Not saved\" text={why} />\n"
expect tagged("import admin.NavLink\n\nview! = |_| <nav><NavLink href=\"/\" icon=\"table\" tone=\"accent\" count=\"\" on={on}>Tables</NavLink><NavLink href=\"/f\" icon=\"\" tone=\"bad\" count=\"2\" on={on}>Failed</NavLink></nav>\n") == "import admin.NavLink\n\nview! = |_| <nav><NavLink href=\"/\" icon={Icon(Table)} tone={Accent} count=\"\" on={on}>Tables</NavLink><NavLink href=\"/f\" icon={Dot} tone={Bad} count=\"2\" on={on}>Failed</NavLink></nav>\n"
expect said_at("import admin.NavLink\n\nview! = |_| <NavLink href=\"/\" icon=\"table\" tone=\"neutral\" count=\"\" on={on}>Tables</NavLink>\n", in_rocx) == [(3, nav_said), (3, tone_said)]
expect said_at("import admin.NavLink\n\nview! = |_| <NavLink href=\"/\" icon={Icon(Table)} tone={Neutral} count=\"\" on={on}>Tables</NavLink>\n", in_rocx) == []
# A name no icon has is said, and left as it is.
expect said_at("import admin.Icon\n\nview! = |_| <Icon name=\"spinner\" />\n", in_rocx) == [(3, icons_said)]
expect tagged("import admin.Icon\n\nview! = |_| <Icon name=\"spinner\" />\n") == "import admin.Icon\n\nview! = |_| <Icon name=\"spinner\" />\n"
# The new form, a sample in a comment, a tag's text, and an Icon of the app's own are nothing.
expect said_at("import admin.Icon\n\n## <Icon name=\"retry\" />\nview! = |_| <Icon name={Retry} />\n", in_rocx) == []
expect said_at("import admin.Icon\n\nview! = |_| <p>Write &lt;Icon name=\"retry\" /&gt;: <Icon name={Retry} /></p>\n", in_rocx) == []
expect said_at("import Icon\n\nview! = |_| <Icon name=\"retry\" />\n", in_rocx) == []
# Look's calls.
expect said_at("import admin.Look\n\nx = Look.icon(\"mail\")\ny = Look.empty(\"check\", \"No jobs\", \"\")\nz = Look.button_with(\"act\", \"retry\", \"/r\", [], \"Retry\")\n", roc) == [(3, icons_said), (4, icons_said), (5, icons_said)]
expect Retired.fixed("import admin.Look\n\nx = Look.icon(\"mail\")\ny = Look.empty(\"check\", \"No jobs\", \"\")\nz = Look.button_with(\"act\", \"retry\", \"/r\", [], \"Retry\")\n", roc, aims_all).text == "import admin.Look\n\nx = Look.icon(Mail)\ny = Look.empty(Check, \"No jobs\", \"\")\nz = Look.button_with(\"act\", Retry, \"/r\", [], \"Retry\")\n"
expect Retired.fixed("import admin.Look\n\nz = Look.button_with(\"act\", \"\", \"/r\", [], \"Go\")\n", roc, aims_all).text == "import admin.Look\n\nz = Look.button_with(\"act\", \"\", \"/r\", [], \"Go\")\n"
expect Retired.fixed("import admin.Look\n\nx = Look.nav_link({ href: \"/\", icon: \"table\", tone: \"accent\", label: \"Tables\", count: \"\", on: Bool.True })\ny = Look.nav_link({\n\thref: \"/f\",\n\ticon: \"\",\n\ttone: \"bad\",\n\tlabel: \"Failed\",\n\tcount: n,\n\ton: Bool.False,\n})\n", roc, aims_all).text == "import admin.Look\n\nx = Look.nav_link({ href: \"/\", icon: Icon(Table), tone: Accent, label: \"Tables\", count: \"\", on: Bool.True })\ny = Look.nav_link({\n\thref: \"/f\",\n\ticon: Dot,\n\ttone: Bad,\n\tlabel: \"Failed\",\n\tcount: n,\n\ton: Bool.False,\n})\n"
expect said_at("import admin.Look\n\nx = Look.icon(Mail)\ny = Look.icon(symbol)\n", roc) == []
expect said_at("x = Look.icon(\"mail\")\n", roc) == []
# TablesView's notice is done: a string written in place moves to its tag, anything else is read.
expect Retired.fixed("import admin.TablesView\n\nx = TablesView.listed({ mount: m, rows: rows, notice: \"saved\" })\ny = TablesView.row({ mount: m, notice: \"\" })\nz = TablesView.row({ mount: m, notice: Form.get(asked, \"done\") })\nw = TablesView.notice(\"deleted\")\n", roc, aims_all).text == "import admin.TablesView\n\nx = TablesView.listed({ mount: m, rows: rows, done: Saved })\ny = TablesView.row({ mount: m, done: Nothing })\nz = TablesView.row({ mount: m, done: TablesView.done_of(Form.get(asked, \"done\")) })\nw = TablesView.notice(Deleted)\n"
expect said_at("import admin.TablesView\n\nx = TablesView.listed({ mount: m, done: Saved })\n", roc) == []
# StripeRules.checkout_form's mode, and an MCP request's method.
expect Retired.fixed("import stripe.StripeRules\n\nform = StripeRules.checkout_form({ mode: \"subscription\", customer: c })\n", roc, aims_all).text == "import stripe.StripeRules\n\nform = StripeRules.checkout_form({ mode: Subscription, customer: c })\n"
expect said_at("import stripe.StripeRules\n\nform = StripeRules.checkout_form({ mode: asked.mode, customer: c })\n", roc) == []
expect said_at("import mcp.Mcp\n\nexpect Mcp.receive(server, { method: \"POST\", headers: [], body: \"\" }) == x\n", roc) == [(3, method_said)]
expect Retired.fixed("import mcp.Mcp\n\nexpect Mcp.receive(server, { method: \"POST\", headers: [], body: \"\" }) == x\nanswer = Mcp.handle!(server, { method: \"PROPFIND\", headers: h, body: b }, {})\n", roc, aims_all).text == "import mcp.Mcp\n\nexpect Mcp.receive(server, { method: Post, headers: [], body: \"\" }) == x\nanswer = Mcp.handle!(server, { method: Other(\"PROPFIND\"), headers: h, body: b }, {})\n"
# A plugin's early path's method (D-256): in a record with under: and answer!:, where pf.Plugin is
# imported; "*" said, not moved.
expect said_at("import pf.Plugin\n\nearly = [{ method: \"GET\", path: \"/__rocx/x\", under: [Dev], answer!: answer }]\n", roc) == [(3, early_said)]
expect
	Retired.fixed("import pf.Plugin\n\nearly = [\n\t{ method: \"POST\", path: \"/__rocx/x\", under: [Dev], answer!: answer },\n\t{ method: \"*\", path: \"/__rocx/y\", under: [Dev], answer!: answer },\n]\n", roc, aims_all).text
		== "import pf.Plugin\n\nearly = [\n\t{ method: Post, path: \"/__rocx/x\", under: [Dev], answer!: answer },\n\t{ method: \"*\", path: \"/__rocx/y\", under: [Dev], answer!: answer },\n]\n"
expect said_at("import pf.Plugin\n\nearly = [{ method: \"*\", path: \"/__rocx/x\", under: [Dev], answer!: answer }]\n", roc) == [(3, early_said)]
expect said_at("import Plugin\n\nx = { method: \"GET\", under: [Dev], answer!: a }\n", roc).is_empty()
expect said_at("import pf.Plugin\n\nx = { method: \"GET\", url: u, under: [Dev] }\n", roc).is_empty()
expect said_at("import pf.Plugin\n\nearly = [{ method: Get, path: \"/__rocx/x\", under: [Dev], answer!: answer }]\n", roc).is_empty()
# Server.forward's upstream's method (D-256): in the record it is given, or the one bound to its name.
expect
	Retired.fixed("import pf.Server\n\nup = { method: \"GET\", url: u, headers: [] }\nanswer = Server.forward(up, [])\nother = Server.forward({ method: \"HEAD\", url: u, headers: [] }, [])\n", roc, aims_all).text
		== "import pf.Server\n\nup = { method: Get, url: u, headers: [] }\nanswer = Server.forward(up, [])\nother = Server.forward({ method: Head, url: u, headers: [] }, [])\n"
expect said_at("import pf.Server\n\nanswer = |request|\n\tupstream = { method: \"GET\", url: u, headers: Server.passed_on(request) }\n\tServer.forward(upstream, [])\n", roc) == [(4, forward_said)]
expect said_at("import pf.Server\n\nup = { method: Get, url: u, headers: [] }\nanswer = Server.forward(up, [])\nlog = { method: \"GET\" }\n", roc).is_empty()
# A body's Forward, in Server.response or a response's record, given in place or by name.
expect
	Retired.fixed("import pf.Server\n\nanswer = Server.response({ body: Forward({ method: \"GET\", url: u, headers: [] }) })\nup = { method: \"HEAD\", url: u, headers: [] }\nother = { status: 200, headers: [], body: Forward(up) }\n", roc, aims_all).text
		== "import pf.Server\n\nanswer = Server.response({ body: Forward({ method: Get, url: u, headers: [] }) })\nup = { method: Head, url: u, headers: [] }\nother = { status: 200, headers: [], body: Forward(up) }\n"
expect said_at("import pf.Server\n\nanswer = Server.response({ body: Forward({ method: \"GET\", url: u, headers: [] }) })\n", roc) == [(3, forward_said)]
expect said_at("import Other\n\nanswer = { body: Forward({ method: \"GET\", url: u }) }\n", roc).is_empty()
expect said_at("import pf.Server\n\nanswer = Server.response({ body: Forward({ method: Get, url: u, headers: [] }) })\n", roc).is_empty()
expect said_at("import mcp.Mcp\n\nanswer = Mcp.handle!(server, { method: request.method, headers: h, body: b }, {})\n", roc) == []
# An endpoint's method (D-259): Endpoint.local's, local_json's and remote's first argument.
expect
	Retired.fixed("import pf.Endpoint\n\nshout = Endpoint.local(\"POST\", \"/shout\", handler)\nnews = Endpoint.local(\n\t\"CHANNEL\",\n\t\"/news\",\n\thandler,\n)\nread = Endpoint.remote(\"GET\", \"/api/x\")\nodd = Endpoint.local_json(\"OPTIONS\", \"/y\", h)\n", roc, aims_all).text
		== "import pf.Endpoint\n\nshout = Endpoint.local(Post, \"/shout\", handler)\nnews = Endpoint.local(\n\tChannel,\n\t\"/news\",\n\thandler,\n)\nread = Endpoint.remote(Get, \"/api/x\")\nodd = Endpoint.local_json(\"OPTIONS\", \"/y\", h)\n"
expect said_at("import pf.Endpoint\n\nodd = Endpoint.local_json(\"OPTIONS\", \"/y\", h)\n", roc) == [(3, endpoint_said)]
expect said_at("import pf.Endpoint\n\nshout = Endpoint.local(Post, \"/shout\", handler)\nread = Endpoint.remote(method, url)\n", roc).is_empty()
expect said_at("import Endpoint\n\nshout = Endpoint.local(\"POST\", \"/shout\", handler)\n", roc).is_empty()
# What the host asks of a channel's route (D-259), compared with a string written in place.
expect
	Retired.fixed("import pf.Endpoint\n\nx = if Endpoint.channel_asked(request) == \"check\" { beat!() } else {}\ny = Endpoint.channel_asked(request) != \"\"\nz = Endpoint.channel_asked(request)==\"close\"\n", roc, aims_all).text
		== "import pf.Endpoint\n\nx = if Endpoint.channel_asked(request) == Check { beat!() } else {}\ny = Endpoint.channel_asked(request) != None\nz = Endpoint.channel_asked(request)==Close\n"
expect said_at("import pf.Endpoint\n\nx = Endpoint.channel_asked(request) == \"beat\"\n", roc) == [(3, asked_said)]
expect said_at("import pf.Endpoint\n\nx = Endpoint.channel_asked(request) == Check\ny = when(Endpoint.channel_asked(request), \"close\")\n", roc).is_empty()
# Its answer bound to a name and compared, or matched, with a string: said where the string is, not
# moved. A string given elsewhere, or in a module that doesn't call it, is nothing.
expect said_at("import pf.Endpoint\n\nrespond! = |request| {\n\tasked = Endpoint.channel_asked(request)\n\tif asked == \"close\" {\n\t\ta\n\t} else if asked != \"\" {\n\t\tb\n\t} else {\n\t\tc\n\t}\n}\n", roc) == [(5, asked_said)]
expect said_at("import pf.Endpoint\n\nx = match Endpoint.channel_asked(request) {\n\t\"open\" | \"check\" => a\n\t\"close\" => b\n\t_ => c\n}\n", roc) == [(4, asked_said), (5, asked_said)]
expect tagged("import pf.Endpoint\n\nx = match Endpoint.channel_asked(request) {\n\t\"close\" => b\n\t_ => c\n}\n") == "import pf.Endpoint\n\nx = match Endpoint.channel_asked(request) {\n\t\"close\" => b\n\t_ => c\n}\n"
expect said_at("import pf.Endpoint\n\nx = Endpoint.channel_asked(request)\nlabel = Html.text(\"close\")\n# if asked == \"close\"\n", roc).is_empty()
expect said_at("import pf.Server\n\nx = if (state == \"close\") a else b\n", roc).is_empty()
# Unspaced, alone: the loose look finds it too.
expect said_at("import pf.Endpoint\n\nx = Endpoint.channel_asked(request)==\"close\"\n", roc) == [(3, asked_said)]
expect Retired.fixed("import pf.Endpoint\n\nx = Endpoint.channel_asked(request)==\"close\"\n", roc, aims_all).text == "import pf.Endpoint\n\nx = Endpoint.channel_asked(request)==Close\n"
# The three in a .rocx module: in its code and its holes, not in its markup.
expect
	tagged("import pf.Endpoint\nimport file_storage.FileStorage\n\nshout = Endpoint.local(\"POST\", \"/shout\", handler)\nlink! = |b, k| FileStorage.signed_url!(b, k, { method: \"PUT\", expires_s: 60 })\n\nview! = |r| <p title=\"close\">{if (Endpoint.channel_asked(r) == \"check\") \"beat\" else \"close\"}</p>\n")
		== "import pf.Endpoint\nimport file_storage.FileStorage\n\nshout = Endpoint.local(Post, \"/shout\", handler)\nlink! = |b, k| FileStorage.signed_url!(b, k, { method: Put, expires_s: 60 })\n\nview! = |r| <p title=\"close\">{if (Endpoint.channel_asked(r) == Check) \"beat\" else \"close\"}</p>\n"
# A signed link's method (D-259), in FileStorage.signed_url!'s record.
expect
	Retired.fixed("import file_storage.FileStorage\n\nup = FileStorage.signed_url!(bucket, key, { method: \"PUT\", expires_s: 600 })\ndown = FileStorage.signed_url!(bucket, key, { method: \"get\", expires_s: 60, at: \"/files\" })\n", roc, aims_all).text
		== "import file_storage.FileStorage\n\nup = FileStorage.signed_url!(bucket, key, { method: Put, expires_s: 600 })\ndown = FileStorage.signed_url!(bucket, key, { method: Get, expires_s: 60, at: \"/files\" })\n"
expect said_at("import file_storage.FileStorage\n\nx = FileStorage.signed_url!(bucket, key, { method: \"DELETE\", expires_s: 60 })\n", roc) == [(3, link_said)]
expect said_at("import file_storage.FileStorage\n\nx = FileStorage.signed_url!(bucket, key, { method: Put, expires_s: 60 })\ny = { method: \"PUT\" }\n", roc).is_empty()
# One value for an endpoint a page sends to (D-264): a form's submission is its action, renamed where
# nothing else is there to be made one with it.
expect Retired.problems("import pf.Router exposing [use_submission!]\n\nsaving = use_submission!(Api.post_new({}))\n", roc).map(|found| found.line) == [1, 3]
expect Retired.problems("import pf.Submissions\n\nsend! = use_action!(sender)\nmoves = use_submissions!(sender)\n", roc).map(|found| found.line) == [1, 3, 4]
expect Retired.problems("import pf.Router exposing [use_action!]\n\nsaving = use_action!(Api.post_new({}))\nx = saving.pending!()\n", roc).is_empty()
expect fix("import pf.Router exposing [use_submission!]\n\na = use_submission!(b)\nc = Router.use_submission!(d)\n") == "import pf.Router exposing [use_action!]\n\na = use_action!(b)\nc = Router.use_action!(d)\n"
expect fix("send! = use_action!(sender)\nsent = use_submission!(sender)\n") == "send! = use_action!(sender)\nsent = use_submission!(sender)\n"
