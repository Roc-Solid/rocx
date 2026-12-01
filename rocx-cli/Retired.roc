import Text
import Transpile
import Value

## Code an app may still have from APIs Roc Solid has taken away (D-170, D-171, D-176, D-177,
## D-180, D-183), each found at its line with what to write instead. `rocx build` (and so `rocx
## check`) says these before the compiler does, whose errors (a module the platform or a package
## doesn't expose, a field the program doesn't have) don't say what replaced them.
## Only code is read: what a string, a character or a comment holds, and in a .rocx file its markup
## (text, tags, attributes' values, stylesheets, stories; a hole's and an attribute's `{…}` are
## code), is blanked first (`code_lines`), so prose or a sample that names a removed API isn't one.
## A package is the one the app's header names (`g: "…/packages/guard/main.roc"`: `import g.Guard`).
## What was gone only in one place is looked for there alone, so an app's own code that happens to
## use the name is its own: a removed option among its call's options (`Auth.plugin`'s `key_env`,
## on the call's line or below it, or in a record bound at a line's start to the name the call is
## given whole, `Ai.plugin(options)`), a removed member of a module the code imports from where it
## was (`Search.here` of `pf.Search`, not of the app's own `Search`).
## `.with_fields(` on a value is refused in a module that imports pf.Endpoint and defines no
## `with_fields` of its own: a line doesn't say the value's type, so there an app's own type's
## method of that name is refused too.
## Left to the compiler's errors: options given any other way (a name bound inside a function,
## which another function may bind to something else; a record update, `{ ..options, model: m }`; a
## record of another module), and a plugin's module imported under another name (`import auth.Auth
## as A`).
##
## When an entry goes (D-188): each rule here (`checks_in`), and each refusal of a removed form
## the transpiler, the routes and the command raise where they are (`refusals`), says the day it was
## added, `since`, written as a release is (`2026.11.30`). It first ships in the first release dated
## after that day, and goes once two releases newer than that one exist: an app two releases behind
## has met it. Nobody edits an entry at a release: test/retired.test.mjs (`just test-rocx`) reads
## the releases from the tags and nix/release.json, and names each entry due, which is then deleted
## with what raises it in a commit of its own.
Retired := [].{

	## How a module is read: as a .rocx file or as Roc, and what the app's header calls each package
	## (`{ name: "g", folder: "guard" }` for `g: "…/packages/guard/main.roc"`: a package is the folder
	## its main.roc is in) and its platform (`folder: "pf"`). With none, each is called by its folder.
	Reading : { rocx : Bool, shorthands : List({ name : Str, folder : Str }) }

	## A call or record an option was taken from (D-170, D-171, D-177), by how it starts (only at a
	## line's start when `first`), how deep its options sit past that, and the call whose options they
	## are (`call`: itself, but for a record bound to a name the call is given). Options sit at 1 in a
	## call's record (`Auth.plugin({ key_env: … })`), and at 0 in a record update's (`{ ..Auth.google,
	## client_id_env: … }`), a record's (`program = { logs: … }`) or a list's (`import pf.Solid
	## exposing [latest!]`).
	Opener : { start : Str, options : U64, call : Str, first : Bool }

	## What a module's code still uses that is gone: each at its line (from 1). A module whose text
	## has none of the rules' words, loosely (anywhere, in code or not), has none: most are read no
	## further.
	problems : Str, Retired.Reading -> List({ line : U64, said : Str })
	problems = |source, reading| {
		pf = called_in(reading.shorthands, "pf")
		known = openers(pf)
		# Its import lines as written but for their comments: what the code's are, and maybe more.
		uncommented = Text.lines(source).map(
			|line|
				match line.split_first("#") {
					Ok(parts) => parts.before
					Err(_) => line
				},
		)
		if retired_in(Loosely({ text: source, openers: known }), reading.shorthands, names_in(uncommented, reading.shorthands, Bool.False)).is_empty() {
			return []
		}
		raw = Text.lines(source)
		lines = code_lines(source, reading.rocx)
		names = names_in(lines, reading.shorthands, defines(lines, "with_fields"))
		header = header_lines(lines)
		looked_for = known.concat(bound_openers(lines, known))
		var $found = []
		var $at = 0
		var $open = []
		for line in lines {
			read = within(line, $open, looked_for)
			$open = read.open
			paths = if ($at >= header.from and $at < header.to) raw.get($at) ?? "" else ""
			$at = $at + 1
			for said in retired_in(Line({ code: line, paths, inside: read.inside }), reading.shorthands, names) {
				$found = $found.append({ line: $at, said: said })
			}
		}
		$found
	}

	## What a module calls the modules a removed member was in (each name it imports one as), and
	## whether it defines a `with_fields` of its own.
	Names : { http : List(Str), search : List(Str), log : List(Str), endpoint : List(Str), guard : List(Str), flag_store : List(Str), own_with_fields : Bool }

	## Every rule, with the day it was added (`since`): what `rocx check` says where it finds one.
	rules : List({ since : Str, said : Str })
	rules = checks_in(Loosely({ text: "", openers: [] }), [], names_in([], [], Bool.False)).map(|check| { since: check.since, said: check.said })

	## The refusals of removed forms raised where they are, each saying what to write instead, as
	## entries of this rule: what is refused (`what`), a part of its message as written in `file` (a
	## file of rocx-cli/), and the day it was added (`since`). test/retired.test.mjs checks that each is
	## raised, and that every message saying a form is gone and naming its decision is one of these.
	refusals : List({ what : Str, file : Str, refused : Str, since : Str })
	refusals = [
		{ what: "server!(…), a server function (D-023)", file: "Transpile.roc", refused: "server!(…) is gone (D-023)", since: "2026.11.22" },
		{ what: "<Show>, <Switch> and <Match> (D-070)", file: "Transpile.roc", refused: "is gone (D-070): write a hole's if or match", since: "2026.11.24" },
		{ what: "<For> (D-071)", file: "Transpile.roc", refused: "<For> is gone (D-071)", since: "2026.11.24" },
		{ what: "a route file that names its own middleware (D-103)", file: "Routes.roc", refused: "names its own middleware, which a directory's +middleware.roc names now (D-103)", since: "2026.11.26" },
		{ what: "rocx build --release (D-107)", file: "BuildArgs.roc", refused: "rocx build --release: a build is a release without it", since: "2026.11.27" },
		{ what: "rocx build --client (D-107)", file: "BuildArgs.roc", refused: "rocx build --client: rocx generate [dir] --client <out>", since: "2026.11.27" },
		{ what: "rocx build --dev (D-107)", file: "BuildArgs.roc", refused: "rocx build --dev: rocx build makes what is deployed", since: "2026.11.27" },
		{ what: "a .rocx file's view_with! (D-169)", file: "Transpile.roc", refused: "view_with! is view! now", since: "2026.11.30" },
		{ what: "on:event.key (D-169)", file: "Transpile.roc", refused: "which gets the key (keys.key) and the modifier keys held", since: "2026.11.30" },
		{ what: "the hole {=…} (D-169)", file: "Transpile.roc", refused: "{=…} is gone: write {…}, the same hole (D-070, D-169)", since: "2026.11.30" },
		{ what: "the boolean attribute name?={…} (D-180)", file: "Transpile.roc", refused: "?= is gone: write \${name}={…}", since: "2026.11.30" },
		{ what: "rocx lint, and its word in Versions.app_commands (D-172)", file: "main.roc", refused: "retired!(\"rocx lint\"", since: "2026.11.30" },
		{ what: "rocx qr (D-172)", file: "main.roc", refused: "retired!(\"rocx qr\"", since: "2026.11.30" },
		{ what: "on:frame (D-183)", file: "Transpile.roc", refused: "is gone (D-183): frames are a hook", since: "2026.12.01" },
	]

	## For test/retired.test.mjs (`rocx internal`): `retired`, every entry of this rule, each with what
	## it is, where it is said, the day it was added, and for a refusal raised elsewhere, its text.
	rpc : Str, List(Value) -> Try(Value, [Failed(Value), Unknown(Str)])
	rpc = |name, _args|
		match name {
			"retired" => {
				of_rules = Retired.rules.map(|rule| Object([{ key: "what", value: Text(rule.said) }, { key: "where", value: Text("Retired.roc") }, { key: "since", value: Text(rule.since) }]))
				of_refusals = Retired.refusals.map(|each| Object([{ key: "what", value: Text(each.what) }, { key: "where", value: Text(each.file) }, { key: "refused", value: Text(each.refused) }, { key: "since", value: Text(each.since) }]))
				Ok(Array(of_rules.concat(of_refusals)))
			}
			_ => Err(Unknown(name))
		}
}

## What `lines` (a module's) call the modules a removed member was in (`Retired.Names`).
names_in : List(Str), List({ name : Str, folder : Str }), Bool -> Retired.Names
names_in = |lines, shorthands, own_with_fields| {
	pf = called_in(shorthands, "pf")
	guard = called_in(shorthands, "guard")
	{
		http: imported_as(lines, pf, "Http"),
		search: imported_as(lines, pf, "Search"),
		log: imported_as(lines, pf, "Log"),
		endpoint: imported_as(lines, pf, "Endpoint"),
		guard: imported_as(lines, guard, "Guard"),
		flag_store: imported_as(lines, guard, "FlagStore"),
		own_with_fields,
	}
}

## A module's code, line by line: each byte that a string or a character holds, of a comment, and in
## a .rocx file of its markup (text, tags, attributes' values, stylesheets, stories) a space, with
## quotes, columns and lines kept, so no rule takes prose or a sample for code. A string's `${…}`, a
## hole's and an attribute's `{…}` are code. A .rocx file the transpiler can't read is read as Roc
## (rocx build says what is wrong with it).
code_lines : Str, Bool -> List(Str)
code_lines = |source, rocx| Text.lines(Str.from_utf8_lossy(Text.blank_code(source.to_utf8(), markup_of(source, rocx))))

## Where a module's markup is and the code in it (`Transpile.code_spans`): none for Roc, or for a
## .rocx file the transpiler can't read.
markup_of : Str, Bool -> List({ kind : Str, from : U64, to : U64 })
markup_of = |source, rocx|
	if rocx {
		Transpile.code_spans(source, "module.rocx") ?? []
	} else {
		[]
	}

## What the module's header calls the package in `folder` (`pf`: its platform); the folder's name
## with no header.
called_in : List({ name : Str, folder : Str }), Str -> List(Str)
called_in = |shorthands, folder| if (shorthands.is_empty()) [folder] else shorthands.keep_if(|each| each.folder == folder).map(|each| each.name)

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

## The calls and records options were taken from, `pf_names` being what the header calls the
## platform.
openers : List(Str) -> List(Retired.Opener)
openers = |pf_names| {
	of = |options, starts| starts.map(|start| { start, options, call: start, first: Bool.False })
	solid = pf_names.map(|pf| { start: "import ${pf}.Solid exposing [", options: 0, call: "import pf.Solid exposing [", first: Bool.False })
	of(1, ["Auth.plugin(", "Auth.oidc(", "Stripe.plugin(", "Ai.plugin(", "PostHog.plugin(", "Slack.plugin("])
		.concat(of(0, ["..Auth.google", "..Auth.github", "..Auth.oidc", "program = {"]))
		.concat(solid)
}

## The records bound at a line's start (`options = {`, a module's own definition) to a name that a
## call of `known` is given whole (`Ai.plugin(options)`): their fields are its options.
bound_openers : List(Str), List(Retired.Opener) -> List(Retired.Opener)
bound_openers = |lines, known| {
	var $found = []
	for line in lines {
		bytes = line.to_utf8()
		first = Text.at(bytes, 0)
		if Text.is_lower(first) or first == '_' {
			name_end = Text.run_end(bytes, 0, Text.is_word)
			eq = Text.run_end(bytes, name_end, |b| b == ' ' or b == '\t')
			brace = Text.run_end(bytes, eq + 1, |b| b == ' ' or b == '\t')
			if Text.at(bytes, eq) == '=' and Text.at(bytes, eq + 1) != '=' and Text.at(bytes, brace) == '{' {
				name = Text.cut(bytes, 0, name_end)
				for opener in known {
					if opener.options == 1 and lines.any(|other| has_word(other, "${opener.start}${name})")) {
						$found = $found.append({ start: Text.cut(bytes, 0, brace + 1), options: 0, call: opener.call, first: Bool.True })
					}
				}
			}
		}
	}
	$found
}

## A line's text inside each call or record of `looked_for` that is open on it, at its options' depth
## (what is deeper blanked, so a field of the app's own record inside an option isn't one), and those
## still open past the line (`before`: those open before it).
within : Str, List({ start : Str, options : U64, call : Str, depth : U64, from : U64, text : List(U8) }), List(Retired.Opener) -> { inside : List({ call : Str, text : Str }), open : List({ start : Str, options : U64, call : Str, depth : U64, from : U64, text : List(U8) }) }
within = |line, before, looked_for| {
	starting = looked_for.keep_if(|opener| line.contains(opener.start))
	if before.is_empty() and starting.is_empty() {
		return { inside: [], open: [] }
	}
	bytes = line.to_utf8()
	var $open = before.map(|each| { ..each, from: 0, text: [] })
	var $inside = []
	var $i = 0
	while $i < bytes.len() {
		byte = Text.at(bytes, $i)
		var $still = []
		for each in $open {
			if $i < each.from {
				$still = $still.append(each)
			} else if byte == ')' or byte == ']' or byte == '}' {
				if each.depth == 0 {
					$inside = $inside.append({ call: each.call, text: Str.from_utf8_lossy(each.text) })
				} else {
					$still = $still.append({ ..each, depth: each.depth - 1, text: each.text.append(' ') })
				}
			} else if byte == '(' or byte == '[' or byte == '{' {
				$still = $still.append({ ..each, depth: each.depth + 1, text: each.text.append(' ') })
			} else {
				$still = $still.append({ ..each, text: each.text.append(if (each.depth == each.options) byte else ' ') })
			}
		}
		$open = $still
		for opener in starting {
			if (!opener.first or $i == 0) and opens_at(bytes, opener.start, $i) {
				$open = $open.append({ start: opener.start, options: opener.options, call: opener.call, depth: 0, from: $i + opener.start.to_utf8().len(), text: [] })
			}
		}
		$i = $i + 1
	}
	{
		inside: $inside.concat($open.map(|each| { call: each.call, text: Str.from_utf8_lossy(each.text) })),
		open: $open,
	}
}

## Whether `start` is at `i` where a name starts (not `MyAuth.plugin(`, nor `acme.Auth.plugin(`),
## and, when it ends in a name, where that name ends (not `..Auth.google_workspace`).
opens_at : List(U8), Str, U64 -> Bool
opens_at = |bytes, start, i| {
	wanted = start.to_utf8()
	if !Text.starts_with_at(bytes, wanted, i) {
		return Bool.False
	}
	before = if (i == 0) ' ' else Text.at(bytes, i - 1)
	before_that = if (i < 2) ' ' else Text.at(bytes, i - 2)
	last = Text.at(wanted, wanted.len() - 1)
	after = Text.at(bytes, i + wanted.len())
	!Text.is_word(before) and !(before == '.' and Text.is_word(before_that)) and !(Text.is_word(last) and Text.is_word(after))
}

## What is gone, and what to write instead: the message of each rule whose words are where `look`
## looks (`checks_in`).
retired_in : [Line({ code : Str, paths : Str, inside : List({ call : Str, text : Str }) }), Loosely({ text : Str, openers : List(Retired.Opener) })], List({ name : Str, folder : Str }), Retired.Names -> List(Str)
retired_in = |look, shorthands, names| checks_in(look, shorthands, names).keep_if(|check| check.found).map(|check| check.said)

## Every rule: the day it was added (`since`, the header says what it is for), what it says
## (`said`), and whether its words are where `look` looks (`found`). `Line`: one line of a module's
## code (`code`), its text as written when it is the app's header's, whose paths are strings
## (`paths`), and its text among the options of each call or record of `openers` open on it
## (`inside`). `Loosely`: anywhere in a module's text, in code or not, where a rule's call or record
## starts as one of `openers` does, which finds what its lines would and maybe more. `shorthands`
## are what the header calls each package; `names` what the module calls the modules a removed
## member was in.
checks_in : [Line({ code : Str, paths : Str, inside : List({ call : Str, text : Str }) }), Loosely({ text : Str, openers : List(Retired.Opener) })], List({ name : Str, folder : Str }), Retired.Names -> List({ since : Str, found : Bool, said : Str })
checks_in = |look, shorthands, names| {
	fetch = "Http's API from before fetch! is gone (D-170): Http.fetch!(url, init), whose headers are { name, value } records and whose answer is an Http.Response (server/README.md, \"Requests to other servers\")"
	old_http = names.http.join_map(|http| ["send!(", "send_request!(", "defaults", "post_form(", "post_json(", "with_header(", "get(", "header(", "text(", "Request", "Opts"].map(|name| "${http}.${name}"))
	store = "stores are gone (D-171): a signal of the whole (create_signal!) and a memo of each part read (create_memo!(|| todos!().filter)), which tells its readers only when that part changes"
	# A word in the code; a member of a module the code imports; an option of a call or record of
	# `openers`; a path in the header; a module of a package, as the header calls it.
	anywhere = |words|
		match look {
			Line(line) => words.any(|word| has_word(line.code, word))
			Loosely(loose) => words.any(|word| loose.text.contains(word))
		}
	of = |given_names, member| given_names.map(|name| "${name}.${member}")
	given = |call, words|
		match look {
			Line(line) => line.inside.any(|each| each.call == call and words.any(|word| has_word(each.text, word)))
			Loosely(loose) => loose.openers.any(|opener| opener.call == call and loose.text.contains(opener.start)) and words.any(|word| loose.text.contains(word))
		}
	header = |paths|
		match look {
			Line(line) => paths.any(|path| has_word(line.paths, path))
			Loosely(loose) => paths.any(|path| loose.text.contains(path))
		}
	imported = |folder, modules| called_in(shorthands, folder).join_map(|short| modules.map(|each| "import ${short}.${each}"))
	# `.with_fields(` called on a value: the platform's Endpoint's, in a module that imports it and
	# has none of its own.
	method = if (names.endpoint.is_empty() or names.own_with_fields) [] else [".with_fields("]
	solid = "import pf.Solid exposing ["
	ids = ["client_id_env:", "client_secret_env:"]
	[
		{ since: "2026.11.30", found: anywhere(imported("pf", ["Store"]).append("Solid.create_store!")) or given(solid, ["create_store!"]), said: store },
		{ since: "2026.11.30", found: anywhere(imported("pf", ["Call"])), said: "Call is gone (D-171): an endpoint's own methods send it and listen to it (Api.post_x({}).send!(arg), Api.events_x({}).listen!(heard!))" },
		{ since: "2026.11.30", found: anywhere(of(names.search, "here")), said: "Search.here is the platform's own (D-171): search = use_search_params!({}) (import pf.Router exposing [use_search_params!])" },
		{ since: "2026.11.30", found: anywhere(["Solid.latest!"]) or given(solid, ["latest!"]), said: "latest! is gone (D-171): read the accessor itself (read!()); a memo read again shows its last value meanwhile" },
		{ since: "2026.11.30", found: anywhere(of(names.endpoint, "with_fields(").concat(method).concat(of(names.endpoint, "base_of("))), said: "with_fields and base_of are gone (D-171): a form's fields given ahead of time are a query, action={Endpoint.url_of(toggle.with_query([(\"id\", id)]))}; its submissions are the endpoint's (Endpoint.url_of)" },
		{ since: "2026.11.30", found: anywhere(["}).with_query(\"", ".with_query(Search.text(", ".with_query(Router.location!({}).query)"]), said: "with_query takes pairs now (D-171), each encoded: with_query([(\"q\", q)]); the page's own query is use_search_params!({}).all!()" },
		{ since: "2026.11.30", found: anywhere(imported("pf", ["OpenApi"])), said: "OpenApi is a package now (D-170): name it in the app's header, openapi: \"…/packages/openapi/main.roc\", and import openapi.OpenApi" },
		{ since: "2026.11.30", found: anywhere(imported("forms", ["Date"]).concat(imported("intl", ["Date"]))), said: "Date is packages/time's now (D-176), one for forms, intl and the app: name it in the app's header, time: \"…/packages/time/main.roc\", and import time.Date (from_iso_str, to_iso_str, to_days_since_epoch, from_days_since_epoch, from_millis_since_epoch)" },
		{ since: "2026.11.30", found: anywhere(imported("jobs", ["Calendar"])), said: "Calendar is gone (D-176): packages/time's Date.from_days_since_epoch(days) is the day, and Date.weekday(date) its weekday" },
		{ since: "2026.11.30", found: anywhere(imported("pf", ["HttpResponse"])), said: "HttpResponse is Http.Response now (D-170): import pf.Http and name Http.Response" },
		{ since: "2026.11.30", found: given("program = {", ["logs:"]), said: "the program has no logs field now (D-170): ROCX_LOG=json or ROCX_LOG=pretty sets the log's format where the server runs, else it is pretty on a terminal and JSON elsewhere" },
		{ since: "2026.11.30", found: anywhere(of(names.log, "line!(")), said: "Log.line! is gone (D-170): Log.info!(message, {})" },
		{ since: "2026.11.30", found: anywhere(["Server.without_cookie("]), said: "Server.without_cookie is gone (D-170): Server.clear_cookie(answer, name, Server.cookie_defaults)" },
		{ since: "2026.11.30", found: anywhere(["Html.flag(", "Html.flag_of("]), said: "Html.flag and Html.flag_of are gone (D-180): Html.attr(name, is_on) and Html.attr_of(name, || Html.attr_value(is_on)) take a Bool, there while it is true and left out while it is false, as name={…} is in markup" },
		{ since: "2026.12.01", found: anywhere(["Html.on_frame("]), said: "Html.on_frame is gone (D-183): frames are a hook in the component's body, on_frame!(|ms| …) for as long as it lives, or on_frame_with!(|ms| …, { running: moving! }) while moving!() is true (import pf.Solid exposing [on_frame!, on_frame_with!])" },
		{ since: "2026.11.30", found: anywhere(old_http), said: fetch },
		{ since: "2026.11.30", found: anywhere(imported("guard", ["FlagStore", "Flag", "Flags", "Flagged"]).concat(of(names.flag_store, ""))), said: "feature flags are packages/flags now (D-177): name flags: \"…/packages/flags/main.roc\" in the app's header, import flags.Flag, flags.Flags and flags.Flagged, and flags.FeatureFlags for what FlagStore was (FeatureFlags.plugin({}), FeatureFlags.set!)" },
		{ since: "2026.11.30", found: anywhere(imported("audio", ["Audio", "AudioPlayer"]).concat(imported("vibrate", ["Vibrate", "Vibrator"])).concat(imported("local", ["Local", "LocalStore"]))) or header(["packages/audio/main.roc", "packages/vibrate/main.roc", "packages/local/main.roc"]), said: "packages/audio, packages/vibrate and packages/local are packages/device now (D-177): name device: \"…/packages/device/main.roc\" in the app's header in their place, and import device.Audio, device.Vibrate and device.Local, and their plugins (device.AudioPlayer, device.Vibrator, device.LocalStore)" },
		{ since: "2026.11.30", found: anywhere(of(names.guard, "feature(")), said: "Guard.feature is FeatureFlags.required now, in packages/flags (D-177)" },
		{ since: "2026.11.30", found: anywhere(of(names.guard, "maintenance(")), said: "Guard.maintenance is FeatureFlags.maintenance now, in packages/flags (D-177)" },
		{ since: "2026.11.30", found: given("Auth.plugin(", ["key_env:", "apps_env:"]), said: "Auth.plugin's key_env and apps_env are gone (D-177): it reads APP_SECRET and AUTH_APPS, and takes the secret from elsewhere as a function, app_secret!: |{}| … (called once as the server starts)" },
		{ since: "2026.11.30", found: given("Auth.oidc(", ids) or given("..Auth.google", ids) or given("..Auth.github", ids) or given("..Auth.oidc", ids), said: "a provider's client id and secret are functions now (D-177): client_id!: |{}| Env.var!(\"ACME_ID\") ?? \"\", client_secret!: |{}| …, called once as the server starts" },
		{ since: "2026.11.30", found: given("Stripe.plugin(", ["webhook_at:"]), said: "Stripe.plugin has no webhook_at now (D-177): the webhook is the app's route file, wherever it is, and the plugin needs nothing more" },
		{ since: "2026.11.30", found: given("Ai.plugin(", ["key:"]), said: "Ai.plugin's key is key! now (D-177): the plugin reads ANTHROPIC_API_KEY, or calls key!: |{}| … once as the server starts" },
		{ since: "2026.11.30", found: given("PostHog.plugin(", ["key:"]), said: "PostHog.plugin's key is key! now (D-177): the plugin reads POSTHOG_KEY, or calls key!: |{}| … once as the server starts" },
		{ since: "2026.11.30", found: given("Slack.plugin(", ["bot_token:", "app_token:", "signing_secret:"]), said: "Slack.plugin's credentials are functions now (D-177): the plugin reads SLACK_BOT_TOKEN, SLACK_APP_TOKEN and SLACK_SIGNING_SECRET, or calls bot_token!: |{}| … (app_token!, signing_secret!) once as the server starts" },
	]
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

## How the expects read a module: as Roc, with no header (each package called by its folder).
roc : Retired.Reading
roc = { rocx: Bool.False, shorthands: [] }

expect Retired.problems("import pf.OpenApi\n\nx = 1\n", roc).map(|found| found.line) == [1]
expect Retired.problems("## Was pf.OpenApi: import pf.OpenApi\n", roc).is_empty()
expect Retired.problems("program = {\n\tlogs: { format: Auto },\n}\n", roc).map(|found| found.line) == [2]
expect Retired.problems("import pf.Log\n\nLog.line!(\"hi\")\n", roc).map(|found| found.line) == [3]
# An app's own module called Log is its own.
expect Retired.problems("import Log\n\nLog.line!(\"hi\")\n", roc).is_empty()
expect Retired.problems("answer = Server.without_cookie(given, \"session\")\n", roc).len() == 1
expect Retired.problems("x = Html.void(\"input\", [Html.flag(\"checked\", on), Html.flag_of(\"disabled\", || busy!())])\n", roc).len() == 1
expect Retired.problems("x = Html.attr(\"checked\", on)\ny = Html.flagged(1)\n", roc).is_empty()
expect Retired.problems("x = Html.element(\"i\", [Html.on_frame(tick!)], [])\n", roc).len() == 1
expect Retired.problems("on_frame!(tick!)\non_frame_with!(tick!, { running: moving! })\n", roc).is_empty()
expect Retired.problems("import pf.Http\n\nres = Http.send!(Http.get(url), Http.defaults)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("import pf.Http as Client\n\nres = Client.send!(request, { ..Client.defaults, timeout_ms: 5 })\n", roc).len() == 1
expect Retired.problems("import pf.Http\n\nres : Http.Response\nres = Http.fetch!(url, {})?\n", roc).is_empty()
# An app's own module called Http: its `get` and `Request` are its own.
expect Retired.problems("import Http\n\nrequest : Http.Request\nrequest = Http.get(url, [])\n", roc).is_empty()
expect Retired.problems("import pf.Http\n\nx = MyHttp.get(1)\ny = Http.defaults_for(2)\n", roc).is_empty()
expect Retired.problems("import pf.Store\n\nat = Store.of(read!)\n", roc).map(|found| found.line) == [1]
expect Retired.problems("(todos, set_todos!) = Solid.create_store!({ items: [] })\n", roc).len() == 1
# An app's own module called Store is its own.
expect Retired.problems("import Store\n\nids = Store.ids!({})\n", roc).is_empty()
expect Retired.problems("import pf.Call\n", roc).len() == 1
expect Retired.problems("import forms.Date\nimport intl.Date\nimport jobs.Calendar\nimport time.Date\n", roc).map(|found| found.line) == [1, 2, 3]
expect Retired.problems("import pf.Search\n\npicked! = || Search.here.get!(\"game\") ?? \"\"\n", roc).map(|found| found.line) == [3]
expect Retired.problems("import Search\n\nhits = Search.here\n", roc).is_empty()
expect Retired.problems("import pf.Solid exposing [create_memo!, latest!]\n\nx = latest!(sum!)\n", roc).map(|found| found.line) == [1]
expect Retired.problems("x = Solid.latest!(sum!)\ny = phone_latest!(1)\nz = signal_latest!(2)\n", roc).map(|found| found.line) == [1]
expect Retired.problems("import pf.Endpoint\n\nurl = Endpoint.base_of(toggle)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("r! = create_memo!(|| Api.get_x({}).with_query(\"days=7\").read!())\n", roc).len() == 1
# An app's own with_query of a URL is its own.
expect Retired.problems("url = Http.with_query(\"https://example.com/auth\", [(\"state\", state)])\n", roc).is_empty()
expect Retired.problems("r! = create_memo!(|| Api.get_x({}).with_query(Router.location!({}).query).read!())\n", roc).len() == 1
expect Retired.problems("r! = create_memo!(|| stats.with_query([(\"days\", days!())]).read!())\n", roc).is_empty()
expect Retired.problems("import guard.FlagStore\n\nx = FlagStore.is_on!(f, who)\n", roc).map(|found| found.line) == [1, 3]
expect Retired.problems("import guard.Guard\n\nm = Guard.feature(Features.beta, who)\n", roc).len() == 1
expect Retired.problems("plugins: [Ai.plugin({ model: \"x\", key: k })]\n", roc).len() == 1
expect Retired.problems("plugins: [Ai.plugin({ key!: |{}| Vault.key!({}) })]\n", roc).is_empty()
expect Retired.problems("x = { key: 1 }\n", roc).is_empty()
expect Retired.problems("app [program] { local: \"../../packages/local/main.roc\", pf: platform \"x\" }\nimport local.Local\n", roc).map(|found| found.line) == [1, 2]
# A removed option is found among its call's options, on the call's line or a line below it, with
# what it says on one line; an app's own record with a field of that name is its own.
expect {
	given = "program = App.program({\n\tplugins: [\n\t\tAuth.plugin({\n\t\t\tcookie: \"acme_session\",\n\t\t\tkey_env: \"ACME_SECRET\",\n\t\t\tapps_env: \"ACME_APPS\",\n\t\t}),\n\t],\n})\n"
	found = Retired.problems(given, roc)
	found.map(|each| each.line) == [5, 6] and found.map(|each| each.said) == Retired.problems("x = Auth.plugin({ key_env: \"ACME_SECRET\" })\n", roc).map(|each| each.said).concat(Retired.problems("x = Auth.plugin({ apps_env: \"ACME_APPS\" })\n", roc).map(|each| each.said))
}
expect Retired.problems("settings = {\n\tkey_env: \"ACME_SECRET\",\n\tapps_env: \"ACME_APPS\",\n\tclient_id_env: \"ACME_ID\",\n\twebhook_at: \"/hooks/acme\",\n\tbot_token: token,\n}\nx = { key_env: 1, webhook_at: 2 }\n", roc).is_empty()
expect Retired.problems("providers = [\n\t{\n\t\t..Auth.google,\n\t\tclient_id_env: \"ACME_ID\",\n\t\tclient_secret_env: \"ACME_SECRET\",\n\t},\n\tAuth.github,\n]\n", roc).map(|found| found.line) == [4, 5]
expect Retired.problems("acme = Auth.oidc({\n\tname: \"acme\",\n\tclient_id_env: \"ACME_ID\",\n})\nlater = { ..acme, label: \"Acme\" }\n", roc).map(|found| found.line) == [3]
expect Retired.problems("acme = { ..Auth.oidc({ name: \"acme\" }), client_secret_env: \"ACME_SECRET\" }\n", roc).len() == 1
expect Retired.problems("plugins: [\n\tStripe.plugin({\n\t\twebhook_at: \"/stripe/webhook\",\n\t}),\n]\n", roc).map(|found| found.line) == [3]
expect Retired.problems("plugins: [\n\tAi.plugin({\n\t\tmodel: \"x\",\n\t\tkey: k,\n\t}),\n\tSlack.plugin({\n\t\ton_message!: answer!,\n\t\tbot_token: t,\n\t}),\n]\n", roc).map(|found| found.line) == [4, 8]
# Once the call is closed, or deeper than its options, a field is the app's own.
expect Retired.problems("plugins: [Ai.plugin({\n\tmodel: pick({ key: 1 }),\n})]\nkeys = { key: 1 }\nhook = { webhook_at: 1 }\n", roc).is_empty()
# A call in a string or a comment (a sample on a docs page) isn't one.
expect Retired.problems("sample = \"Auth.plugin({ key_env: X })\"\n# Stripe.plugin({\nhook = { webhook_at: 1 }\n", roc).is_empty()
expect Retired.problems("program = { ..App.program({ init!: |_| Ok({}) }), logs: { format: Json } }\n", roc).len() == 1
expect Retired.problems("export = { logs: { format: Csv } }\n", roc).is_empty()
expect Retired.problems("import pf.Solid exposing [\n\tcreate_memo!,\n\tcreate_store!,\n\tlatest!,\n]\n", roc).map(|found| found.line) == [3, 4]
# A shop's own create_store! is its own.
expect Retired.problems("shop = create_store!(db, \"Acme\")\n", roc).is_empty()
expect Retired.problems("import Guard\nimport FlagStore\n\nm = Guard.feature(beta)\nx = FlagStore.get!(1)\n", roc).is_empty()
# Every rule reads code alone: a removed name in a string, a character's quotes, a comment after
# code, a multi-line string's lines or a string's text around its `${…}` isn't one; in a `${…}` it is.
expect {
	given = "intro = \"import pf.Store, then Solid.latest!(x)\"\nquote = '\"'\nx = 1 # Html.flag(\"a\", b)\nhelp =\n\t\\\\ Server.without_cookie(answer, \"s\")\n\t\"\"\"Html.on_frame(tick!)\nlater = \"\${Solid.latest!(sum!)} and Html.flag(x)\"\n"
	Retired.problems(given, roc).map(|found| found.line) == [7]
}
# A string's brackets aren't the call's: its options go on past them.
expect Retired.problems("plugins: [Ai.plugin({\n\tmodel: \")}]\",\n\tkey: k,\n})]\n", roc).map(|found| found.line) == [3]
# A header's paths are strings, read in the header alone.
expect Retired.problems("app [program] {\n\tlocal: \"../../packages/local/main.roc\",\n\tpf: platform \"x\",\n}\n\nsample = \"local: ../../packages/local/main.roc\"\n", roc).map(|found| found.line) == [2]
# In a .rocx file, markup's text and attributes' strings aren't code; its holes and attributes'
# `{…}` are.
expect {
	given = "import pf.Endpoint\n\nPage := [].{\n\tview! = |_| {\n\t\t<main title=\"Html.flag(x) and Solid.latest!(y)\">\n\t\t\t<p>import pf.Store, then Server.without_cookie(a, b)</p>\n\t\t\t<code>{\"Html.on_frame(tick!)\"}</code>\n\t\t\t<form action={Endpoint.url_of(Endpoint.with_fields(toggle, { id: 7 }))}></form>\n\t\t\t{Solid.latest!(sum!)}\n\t\t</main>\n\t}\n}\n"
	Retired.problems(given, { rocx: Bool.True, shorthands: [] }).map(|found| found.line) == [8, 9]
}
# with_fields is pf.Endpoint's: called on a value only where the module imports it and has no
# with_fields of its own, or as Endpoint's.
expect Retired.problems("import pf.Endpoint\n\nx = Endpoint.url_of(toggle.with_fields({ id: 7 }))\ny = Endpoint.with_fields(toggle, {})\n", roc).map(|found| found.line) == [3, 4]
expect Retired.problems("import pf.Endpoint as E\n\nx = E.with_fields(toggle, {})\n", roc).map(|found| found.line) == [3]
expect Retired.problems("x = board.with_fields({ id: 7 })\ny = Endpoint.with_fields(toggle, {})\nz = Endpoint.base_of(toggle)\n", roc).is_empty()
expect Retired.problems("import pf.Endpoint\n\nForm := [].{\n\twith_fields = |form, fields| { ..form, fields }\n}\n\nx = form.with_fields([])\n", roc).is_empty()
# A package is the one the header names, whatever it calls it; a name it gives another is that one's.
expect {
	shorthands = [{ name: "g", folder: "guard" }, { name: "guard", folder: "acme_guard" }, { name: "p", folder: "pf" }]
	given = "import g.FlagStore\nimport g.Guard\nimport guard.Flags\nimport p.Store\nimport p.Solid exposing [latest!]\n\nm = Guard.maintenance(x)\n"
	Retired.problems(given, { rocx: Bool.False, shorthands }).map(|found| found.line) == [1, 4, 5, 7]
}
expect Retired.problems("import store.Local\nimport local.Local\n", { rocx: Bool.False, shorthands: [{ name: "store", folder: "local" }, { name: "local", folder: "acme_local" }] }).map(|found| found.line) == [1]
# A record bound at a line's start to the name a plugin's call is given whole: its fields are the
# plugin's options. One bound inside a function, or given to no such call, is its own.
expect Retired.problems("ai_options = {\n\tmodel: \"x\",\n\tkey: k,\n}\n\nprogram = App.program({ plugins: [Ai.plugin(ai_options)] })\n", roc).map(|found| found.line) == [3]
expect Retired.problems("settings = { key_env: \"ACME_SECRET\" }\nprogram = App.program({ plugins: [Auth.plugin(settings)] })\n", roc).map(|found| found.line) == [1]
expect Retired.problems("options = { key: 1 }\nother = { key: 2 }\nx = Ai.plugin(other_options)\ny = Ai.plugin({ ..options, model: m })\nplugins! = |k| {\n\tlocal = { key: k }\n\t[Ai.plugin(local)]\n}\n", roc).is_empty()
