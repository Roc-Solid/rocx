import Header
import RocLex
import Text
import Transpile
import Value

## Code an app may still have from APIs Roc Solid has taken away (D-170, D-171, D-176, D-177,
## D-180, D-183, D-193, D-207, D-208, D-210, D-212, D-214, D-215, D-216, D-237, D-246, D-251, D-264), each
## found at its line with what to write instead. `rocx build` (and so `rocx check`) says these
## before the compiler does, whose errors (a module the platform or a package doesn't expose, a
## field the program doesn't have) don't say what replaced them.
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
## record of another module), a plugin's module imported under another name (`import auth.Auth
## as A`), and an agent's model, in a record of packages/ai's `Agent` type.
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
	## `api`: the Api names the app's endpoints had before D-215 (`get_api_tasks_id`), each with its
	## name now (`get_tasks_id`), from its routes (`Routes.renamed_api`).
	Reading : { rocx : Bool, shorthands : List({ name : Str, folder : Str }), api : List({ old : Str, new : Str }) }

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
		if retired_in(Loosely({ text: source, openers: known }), reading.shorthands, { ..names_in(uncommented, reading.shorthands, Bool.False), api: reading.api }).is_empty() {
			return []
		}
		raw = Text.lines(source)
		lines = code_lines(source, reading.rocx)
		names = { ..names_in(lines, reading.shorthands, defines(lines, "with_fields")), api: reading.api }
		header = header_lines(lines)
		looked_for = known.concat(bound_openers(lines, known))
		# Lists of pairs (D-216) are read from the whole module, each said at its call's line.
		bytes = source.to_utf8()
		tagging = tags_loosely(source, names).any(|each| each.found)
		spans = if (pairs_maybe(source, names) or source.contains("Catalog.new(") or tagging) markup_of(source, reading.rocx) else []
		code = if (pairs_maybe(source, names) or source.contains("Catalog.new(") or tagging) RocLex.blank(bytes, spans) else []
		# Strings taken as tags now (D-251): read from the whole module, each said once a line.
		var $tagged = []
		if tagging {
			for found in tag_findings(code, bytes, spans, names) {
				said = { line: Text.line_of(bytes, found.at), said: found.said }
				if !$tagged.contains(said) {
					$tagged = $tagged.append(said)
				}
			}
		}
		catalogs = catalog_findings(code).map(|at| { line: Text.line_of(bytes, at), said: catalog_said }).concat($tagged)
		paired =
			if pairs_maybe(source, names) {
				catalogs.concat(pair_findings(code, bytes, names).map(|found| { line: Text.line_of(bytes, found.at), said: found.said }))
			} else {
				catalogs
			}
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
			for found in paired.keep_if(|each| each.line == $at) {
				$found = $found.append(found)
			}
		}
		$found
	}

	## What a module calls the modules a removed member was in (each name it imports one as), and
	## whether it defines a `with_fields` of its own.
	Names : { api : List({ old : Str, new : Str }), http : List(Str), search : List(Str), log : List(Str), endpoint : List(Str), errored : List(Str), guard : List(Str), flag_store : List(Str), posthog : List(Str), push : List(Str), notification : List(Str), push_options : List(Str), feature_flags : List(Str), trace : List(Str), email : List(Str), stripe : List(Str), auth : List(Str), admin : List(Str), json_value : List(Str), yaml : List(Str), dom : List(Str), slack : List(Str), intl : List(Str), security : List(Str), tool : List(Str), issue_summary : List(Str), look : List(Str), tables_view : List(Str), admin_icon : List(Str), admin_empty : List(Str), admin_notice : List(Str), admin_nav_link : List(Str), stripe_rules : List(Str), mcp : List(Str), server : List(Str), plugin : List(Str), storage : List(Str), own_with_fields : Bool, own_to_request : Bool, old_transaction : Bool, rules_without_write : List(Str) }

	## Every rule, with the day it was added (`since`): what `rocx check` says where it finds one, and
	## the rewrite `rocx check --fix` makes for it, if it has one.
	rules : List({ since : Str, said : Str, rewrite : [Some(Retired.Rewrite), None] })
	rules = checks_in(Loosely({ text: "", openers: [] }), [], names_in([], [], Bool.False)).map(|check| { since: check.since, said: check.said, rewrite: check.rewrite })

	## A rule's rewrite, which `rocx check --fix` makes where the move is certain (`fixed`): each is
	## made only in a module the rule finds something in, only where the rule looks, and only in a
	## shape whose new form is known to be right; anything else stays the rule's message.
	##
	## `Phrases`: each `old` of `phrases` in the code (where a name starts, or anywhere when it
	## starts with `.`, a method's call) becomes its `new`.
	##
	## `ApiNames`: each old Api name (`Api.get_api_tasks_id`) becomes its name now (`Api.get_tasks_id`).
	##
	## `RouteModules`: each import of a route's module by its old name (`Generated/ApiShoutServer`)
	## names it as it is now (`Generated/Route_ApiShoutServer`, D-246), and so do its uses
	## (`ApiShoutServer.post!`) where it is imported as itself.
	##
	## `Tags`: a string a package takes as a tag now becomes the tag (`tag_findings`): `<Icon
	## name="retry" />` → `<Icon name={Retry} />`, `mode: "payment"` → `mode: Payment`.
	##
	## `OptionalAttr`, `EqualsHole`, `DragPairs`, `KeyOptional` and `PropOptional` are the
	## transpiler's refusals' (`refusals`), made in a .rocx file where it stops at each
	## (`fixed_markup`).
	Rewrite : [LogLine, WithoutCookie, Flag, Latest, WithQuery, HttpResponse, Date, Flags, Device, FileStorage, Webhook, ClientIds, AiModel, OptionalAttr, EqualsHole, KeyOptional, PropOptional, Phrases, Response, JobDefine, JobKeys, Transaction, ApiNames, RouteModules, Pairs, DragPairs, Tags, OneAction]

	## Where a rewrite moves code to a package the app's header may not name yet (packages/time,
	## packages/flags, packages/device, packages/file-storage): the name the header gives it (`Named`), the name and path
	## `rocx check --fix` gives it in the header (`Add`, a sibling of the package the code comes from),
	## or nowhere (`Cant`: the name is another's, the path can't be told, or the header has more than
	## names and paths in it), and then the rewrite isn't made.
	Target : [Named(Str), Add({ name : Str, path : Str }), Cant]

	## The aims of an app (`plan`).
	Plan : { time : Retired.Target, flags : Retired.Target, device : Retired.Target, file_storage : Retired.Target }

	## A module's text with its rewrites made, what changed at which of its lines (as they were), and
	## the folders of the packages its new code imports (`time`, `flags`, `device`, `file-storage`), which the header
	## must name.
	Fixed : { text : Str, changes : List({ line : U64, said : Str }), needs : List(Str) }

	## A module (`source`) with every rewrite its rules have made: first, in a .rocx file, the
	## transpiler's refusals that have one (`name?={…}`, `{=…}`), each where the transpiler stops at
	## it, until it stops at none or at another; then the rules' rewrites, all read from the text as
	## it is then (in a .rocx file only once the transpiler reads it, so its markup is known). Made
	## again, it changes nothing.
	fixed : Str, Retired.Reading, Retired.Plan -> Retired.Fixed
	fixed = |source, reading, plan| {
		marked = if (reading.rocx) fixed_markup(source) else { text: source, changes: [] }
		ruled = fixed_rules(marked.text, reading, plan)
		{ text: ruled.text, changes: marked.changes.concat(ruled.changes), needs: ruled.needs }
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
				{ time: target("time", ["forms", "intl"]), flags: target("flags", ["guard"]), device: target("device", ["audio", "vibrate", "local"]), file_storage: target("file-storage", ["storage"]) }
			}
			None => { time: Cant, flags: Cant, device: Cant, file_storage: Cant }
		}

	## main.roc's text with its header naming what the app's rewritten code needs (`needs`, folders)
	## as `aims` says, `device` in place of packages/audio, vibrate and local (D-177), and
	## `file_storage` in place of packages/storage (D-270), the names kept in their order and a new
	## one placed by the alphabet; with what changed, at the header's line.
	fixed_header : Str, Retired.Plan, List(Str) -> { text : Str, changes : List({ line : U64, said : Str }) }
	fixed_header = |main, aims, needs| {
		bytes = main.to_utf8()
		unchanged = { text: main, changes: [] }
		match header_of(bytes) {
			None => unchanged
			Some(header) => {
				# Packages that are another now: the first of its old ones is that one, the others go.
				moves = [
					{ olds: ["audio", "vibrate", "local"], aim: aims.device, now: "device", by: "D-177" },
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
				for folder in ["time", "flags"] {
					target = if (folder == "time") aims.time else aims.flags
					match target {
						Add(add) if needs.contains(folder) and !$entries.any(|each| each.name == add.name) => {
							$entries = placed($entries, add)
							$said = $said.append("${add.name}: \"${add.path}\" added, for the code moved to it (${if (folder == "time") "D-176" else "D-177"})")
						}
						_ => {}
					}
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
		{ what: "server!(…), a server function (D-023)", file: "Transpile.roc", refused: "server!(…) is gone (D-023)", since: "2026.11.22", rewrite: None },
		{ what: "<Show>, <Switch> and <Match> (D-070)", file: "Transpile.roc", refused: "is gone (D-070): write a hole's if or match", since: "2026.11.24", rewrite: None },
		{ what: "<For> (D-071)", file: "Transpile.roc", refused: "<For> is gone (D-071)", since: "2026.11.24", rewrite: None },
		{ what: "a route file that names its own middleware (D-103)", file: "Routes.roc", refused: "names its own middleware, which a directory's +middleware.roc names now (D-103)", since: "2026.11.26", rewrite: None },
		{ what: "rocx build --release (D-107)", file: "BuildArgs.roc", refused: "rocx build --release: a build is a release without it", since: "2026.11.27", rewrite: None },
		{ what: "rocx build --client (D-107)", file: "BuildArgs.roc", refused: "rocx build --client: rocx generate [dir] --client <out>", since: "2026.11.27", rewrite: None },
		{ what: "rocx build --dev (D-107)", file: "BuildArgs.roc", refused: "rocx build --dev: rocx build makes what is deployed", since: "2026.11.27", rewrite: None },
		{ what: "a .rocx file's view_with! (D-169)", file: "Transpile.roc", refused: "view_with! is view! now", since: "2026.11.30", rewrite: None },
		{ what: "on:event.key (D-169)", file: "Transpile.roc", refused: "which gets the key (keys.key) and the modifier keys held", since: "2026.11.30", rewrite: None },
		{ what: "the hole {=…} (D-169)", file: "Transpile.roc", refused: "{=…} is gone: write {…}, the same hole (D-070, D-169)", since: "2026.11.30", rewrite: Some(EqualsHole) },
		{ what: "the boolean attribute name?={…} (D-180)", file: "Transpile.roc", refused: "?= is gone: write \${name}={…}", since: "2026.11.30", rewrite: Some(OptionalAttr) },
		{ what: "rocx lint, and its word in Versions.app_commands (D-172)", file: "main.roc", refused: "retired!(\"rocx lint\"", since: "2026.11.30", rewrite: None },
		{ what: "rocx qr (D-172)", file: "main.roc", refused: "retired!(\"rocx qr\"", since: "2026.11.30", rewrite: None },
		{ what: "on:frame (D-183)", file: "Transpile.roc", refused: "is gone (D-183): frames are a hook", since: "2026.12.01", rewrite: None },
		{ what: "drag:data given pairs (D-216)", file: "Transpile.roc", refused: "drag:data takes { type, value } records now", since: "2026.12.02", rewrite: Some(DragPairs) },
		{ what: "a component's view or view! without its type (D-217)", file: "Transpile.roc", refused: "has no type: write its props above it", since: "2026.12.02", rewrite: None },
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
				found = Retired.problems(source, { rocx, shorthands: [], api: [] })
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
names_in : List(Str), List({ name : Str, folder : Str }), Bool -> Retired.Names
names_in = |lines, shorthands, own_with_fields| {
	pf = called_in(shorthands, "pf")
	guard = called_in(shorthands, "guard")
	push = called_in(shorthands, "push")
	{
		api: [],
		http: imported_as(lines, pf, "Http"),
		search: imported_as(lines, pf, "Search"),
		log: imported_as(lines, pf, "Log"),
		endpoint: imported_as(lines, pf, "Endpoint"),
		errored: imported_as(lines, pf, "Errored"),
		guard: imported_as(lines, guard, "Guard"),
		flag_store: imported_as(lines, guard, "FlagStore"),
		posthog: imported_as(lines, called_in(shorthands, "posthog"), "PostHog"),
		push: imported_as(lines, push, "Push"),
		notification: imported_as(lines, push, "Notification"),
		push_options: imported_as(lines, push, "Options"),
		feature_flags: imported_as(lines, called_in(shorthands, "flags"), "FeatureFlags"),
		trace: imported_as(lines, pf, "Trace"),
		email: imported_as(lines, called_in(shorthands, "email"), "Email"),
		stripe: imported_as(lines, called_in(shorthands, "stripe"), "Stripe"),
		auth: imported_as(lines, called_in(shorthands, "auth"), "Auth"),
		admin: imported_as(lines, called_in(shorthands, "admin"), "Admin").concat(imported_as(lines, called_in(shorthands, "admin"), "Tables")),
		json_value: imported_as(lines, called_in(shorthands, "tools"), "JsonValue"),
		yaml: imported_as(lines, called_in(shorthands, "markdown"), "Yaml"),
		dom: imported_as(lines, called_in(shorthands, "testing"), "Dom"),
		slack: imported_as(lines, called_in(shorthands, "slack"), "Slack"),
		intl: imported_as(lines, called_in(shorthands, "intl"), "Intl"),
		security: imported_as(lines, guard, "Security"),
		tool: imported_as(lines, called_in(shorthands, "tools"), "Tool"),
		issue_summary: imported_as(lines, called_in(shorthands, "forms"), "IssueSummary"),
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
		own_with_fields,
		own_to_request: defines(lines, "to_request"),
		old_transaction: old_transaction(Str.join_with(lines, "\n").to_utf8()),
		# Rules for Endpoint.checked without write (D-249): said where json_schema's type is, or
		# where it is defined when it has none.
		rules_without_write: if (defines(lines, "parse") and defines(lines, "json_schema") and !defines(lines, "write")) [(if (annotates(lines, "json_schema")) "json_schema :" else "json_schema =")] else [],
	}
}

## Whether `code` calls `Db.transaction!` with a function of `{}` (`Db.transaction!(|{}| …)`, on
## the call's line or below it), which takes no arguments now (D-214).
old_transaction : List(U8) -> Bool
old_transaction = |code|
	names_at(code, "Db.transaction!(").any(
		|at| {
			from = Text.run_end(code, at + 16, |b| b == ' ' or b == '\t' or b == '\n' or b == '\r')
			Text.starts_with_at(code, "|{}|".to_utf8(), from)
		},
	)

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

## The calls and records options were taken from, `pf_names` being what the header calls the
## platform.
openers : List(Str) -> List(Retired.Opener)
openers = |pf_names| {
	of = |options, starts| starts.map(|start| { start, options, call: start, first: Bool.False })
	solid = pf_names.map(|pf| { start: "import ${pf}.Solid exposing [", options: 0, call: "import pf.Solid exposing [", first: Bool.False })
	of(1, ["Auth.plugin(", "Auth.oidc(", "Stripe.plugin(", "PostHog.plugin(", "Slack.plugin("].concat(ai_calls))
		.concat(of(0, ["..Auth.google", "..Auth.github", "..Auth.oidc", "program = {", "Db.transaction!("]))
		.concat(solid)
}

## packages/ai's calls whose options name a model (D-193).
ai_calls : List(Str)
ai_calls = ["Ai.plugin(", "Ai.ask!(", "Ai.stream!(", "Ai.extract!(", "Ai.run!(", "Ai.run_with_cost!("]

## The records bound at a line's start (`options = {`, a module's own definition) to a name that a
## call of `known` is given whole, alone or first (`Ai.plugin(options)`, `Ai.run!(request, tools, …)`):
## their fields are its options.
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
					if opener.options == 1 and lines.any(|other| has_word(other, "${opener.start}${name})") or has_word(other, "${opener.start}${name},")) {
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
checks_in : [Line({ code : Str, paths : Str, inside : List({ call : Str, text : Str }) }), Loosely({ text : Str, openers : List(Retired.Opener) })], List({ name : Str, folder : Str }), Retired.Names -> List({ since : Str, found : Bool, said : Str, rewrite : [Some(Retired.Rewrite), None] })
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
	# As `anywhere`, for words that end a name (`send! = …`).
	ends_name = |words|
		match look {
			Line(line) => words.any(|word| line.code.contains(word))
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
	# `.to_request(` called on a value (D-249), as `method` is.
	to_request_method = if (names.endpoint.is_empty() or names.own_to_request) [] else [".to_request("]
	solid = "import pf.Solid exposing ["
	# `request.method` compared with a method's name: as code has it (its string blanked, three to
	# seven spaces: GET to OPTIONS) and as the text does.
	verbs = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]
	method_compares = ["==", "!="].join_map(|op| verbs.join_map(|verb| ["request.method ${op} \"${verb}\"", "request.method ${op} \"${Str.repeat(" ", verb.count_utf8_bytes())}\""]))
	ids = ["client_id_env:", "client_secret_env:"]
	# The app's old Api names (D-215) where `look` looks, each said with its name now.
	old_api =
		match look {
			Line(line) => names.api.keep_if(|each| has_word(line.code, "Api.${each.old}"))
			Loosely(loose) => names.api.keep_if(|each| loose.text.contains("Api.${each.old}"))
		}
	renamed = if (old_api.is_empty()) "Api.<method>_api_<path> is Api.<method>_<path>" else Str.join_with(old_api.map(|each| "Api.${each.old} is Api.${each.new}"), ", ")
	# Where an import of a route's module by its old name (D-246) is looked for.
	route_text =
		match look {
			Line(line) => line.code
			Loosely(loose) => loose.text
		}
	# A list of pairs given where a list of records is taken now (D-216): read from the whole module
	# (`pair_findings`, which says each at its line), so a line finds none; loosely, a call or field
	# that takes one, and a pair.
	tupled =
		match look {
			Line(_) => Bool.False
			Loosely(loose) => pairs_maybe(loose.text, names)
		}
	# `Catalog.new(` given a pair (its languages, or their messages, as pairs): read from the whole
	# module (`catalog_findings`), so a line finds none.
	catalog_pairs =
		match look {
			Line(_) => Bool.False
			Loosely(loose) => loose.text.contains("Catalog.new(") and (loose.text.contains("(\"") or loose.text.contains("(\n"))
		}
	pairs_said = "a list of names and values is a list of records now (D-216), never of pairs: [{ name: \"days\", value: \"30\" }] where it was [(\"days\", \"30\")]; rocx check names each list it finds, with what to write"
	# A string a package takes as a tag now (D-251): read from the whole module
	# (`tag_findings`, which says each at its line), so a line finds none.
	tag_found = |said|
		match look {
			Line(_) => Bool.False
			Loosely(loose) => tags_loosely(loose.text, names).any(|each| each.said == said and each.found)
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
		{ since: "2026.12.02", found: tupled, said: pairs_said, rewrite: Some(Pairs) },
		{ since: "2026.12.02", found: catalog_pairs, said: catalog_said, rewrite: None },
		{ since: "2026.11.30", found: anywhere(imported("pf", ["Store"]).append("Solid.create_store!")) or given(solid, ["create_store!"]), said: store, rewrite: None },
		{ since: "2026.11.30", found: anywhere(imported("pf", ["Call"])), said: "Call is gone (D-171): an endpoint's own methods send it and listen to it (Api.post_x({}).send!(arg), Api.events_x({}).listen!(heard!))", rewrite: None },
		{ since: "2026.11.30", found: anywhere(of(names.search, "here")), said: "Search.here is the platform's own (D-171): search = use_search_params!() (import pf.Router exposing [use_search_params!])", rewrite: None },
		{ since: "2026.11.30", found: anywhere(["Solid.latest!"]) or given(solid, ["latest!"]), said: "latest! is gone (D-171): read the accessor itself (read!()); a memo read again shows its last value meanwhile", rewrite: Some(Latest) },
		{ since: "2026.11.30", found: anywhere(of(names.endpoint, "with_fields(").concat(method).concat(of(names.endpoint, "base_of("))), said: "with_fields and base_of are gone (D-171): a form's fields given ahead of time are a query, action={Endpoint.url_of(toggle.with_query([{ name: \"id\", value: id }]))}; its submissions are the endpoint's (Endpoint.url_of)", rewrite: None },
		{ since: "2026.11.30", found: anywhere(["}).with_query(\"", ".with_query(Search.text(", ".with_query(Router.location!({}).query)", ".with_query(Router.location!().query)"]), said: "with_query takes names and values now (D-171, D-216), each encoded: with_query([{ name: \"q\", value: q }]); the page's own query is use_search_params!().all!()", rewrite: Some(WithQuery) },
		{ since: "2026.11.30", found: anywhere(imported("pf", ["OpenApi"])), said: "OpenApi is a package now (D-170): name it in the app's header, openapi: \"…/packages/openapi/main.roc\", and import openapi.OpenApi", rewrite: None },
		{ since: "2026.11.30", found: anywhere(imported("forms", ["Date"]).concat(imported("intl", ["Date"]))), said: "Date is packages/time's now (D-176), one for forms, intl and the app: name it in the app's header, time: \"…/packages/time/main.roc\", and import time.Date (from_iso_str, to_iso_str, to_days_since_epoch, from_days_since_epoch, from_millis_since_epoch)", rewrite: Some(Date) },
		{ since: "2026.11.30", found: anywhere(imported("jobs", ["Calendar"])), said: "Calendar is gone (D-176): packages/time's Date.from_days_since_epoch(days) is the day, and Date.weekday(date) its weekday", rewrite: None },
		{ since: "2026.11.30", found: anywhere(imported("pf", ["HttpResponse"])), said: "HttpResponse is Http.Response now (D-170): import pf.Http and name Http.Response", rewrite: Some(HttpResponse) },
		{ since: "2026.11.30", found: given("program = {", ["logs:"]), said: "the program has no logs field now (D-170): ROCX_LOG=json or ROCX_LOG=pretty sets the log's format where the server runs, else it is pretty on a terminal and JSON elsewhere", rewrite: None },
		{ since: "2026.11.30", found: anywhere(of(names.log, "line!(")), said: "Log.line! is gone (D-170): Log.info!(message, {})", rewrite: Some(LogLine) },
		{ since: "2026.11.30", found: anywhere(["Server.without_cookie("]), said: "Server.without_cookie is gone (D-170): Server.clear_cookie(answer, name, Server.cookie_defaults)", rewrite: Some(WithoutCookie) },
		{ since: "2026.11.30", found: anywhere(["Html.flag(", "Html.flag_of("]), said: "Html.flag and Html.flag_of are gone (D-180): Html.attr(name, is_on) and Html.attr_of(name, || Html.attr_value(is_on)) take a Bool, there while it is true and left out while it is false, as name={…} is in markup", rewrite: Some(Flag) },
		{ since: "2026.12.02", found: anywhere(["Db.backend!("]), said: "Db.backend! is gone (D-207): Db.engine!() is the one, Postgres, Sqlite, Turso or None, and Turso runs SQLite's SQL: match Db.engine!() { Postgres => … Sqlite | Turso => … None => … }", rewrite: None },
		{ since: "2026.12.02", found: anywhere(["Kv.swap!("]), said: "Kv.swap! is gone (D-207): Kv.update!(key, start, |was| Ok({ value: next, out: answer }), opts) reads, changes and keeps a value as one step, reading again when another changed it first; Err(why) from the change writes nothing, and the call answers Refused(why)", rewrite: None },
		{ since: "2026.12.01", found: anywhere(["Html.on_frame("]), said: "Html.on_frame is gone (D-183): frames are a hook in the component's body, on_frame!(|ms| …) for as long as it lives, or create_effect!(moving!, |on| if on { on_frame!(|ms| …) }) while moving!() is true (import pf.Solid exposing [create_effect!, on_frame!])", rewrite: None },
		{ since: "2026.11.30", found: anywhere(old_http), said: fetch, rewrite: None },
		{ since: "2026.12.02", found: anywhere(of(names.errored, "status_of(")), said: "Errored.status_of is gone (D-208): the fallback is given what failed as a value, Errored.Failure: match it (Refused({ status: 404, .. }) => …), and Errored.text(failure) says it as text", rewrite: None },
		{ since: "2026.12.02", found: positional(look, "Server.response(") or anywhere(["Server.bytes("]), said: "Server.response and Server.bytes are one, Server.response({ status, type, headers, body }) (D-208): body: Text(…) or Bytes(…), type its content-type; status is 200, type none, headers [] and body Text(\"\") when left out", rewrite: Some(Response) },
		{ since: "2026.12.02", found: anywhere(method_compares), said: "a request's method is a tag now (D-208), Server.Method: Get, Head, Post, Put, Patch, Delete, Options or Other(\"PROPFIND\"); Server.method_name(method) writes it as text, for a log line", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["Endpoint.not_allowed(request, [\""]), said: "Endpoint.not_allowed takes Server.Method tags now (D-208): Endpoint.not_allowed(request, [Post])", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["Middleware.when(Server.changes, "]), said: "Middleware.when takes an effectful predicate of the request and the context now (D-208): Middleware.when(|request, _| Server.changes(request), guard)", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["set_interval_with!"]), said: "set_interval_with! is gone (D-208): start the interval in an effect's apply, which the next apply's cleanups stop: create_effect!(running!, |on| if on { _ = set_interval!(ms, tick!) }), running! a memo or a signal (import pf.Solid exposing [create_effect!, set_interval!])", rewrite: None },
		{ since: "2026.12.02", found: anywhere(["on_frame_with!"]), said: "on_frame_with! is gone (D-208): start the frames in an effect's apply, which the next apply's cleanups stop: create_effect!(moving!, |on| if on { on_frame!(|ms| …) }), moving! a memo or a signal (import pf.Solid exposing [create_effect!, on_frame!])", rewrite: None },
		{ since: "2026.12.02", found: anywhere(["equals: |_, _| Bool.False"]), said: "create_signal_with!'s equals is a tag now (D-208), as Solid's equals: false or a function: equals: Never writes whatever it is given, equals: By(|a, b| …) compares", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["create_signal_with!("]) and anywhere(["equals: |"]), said: "create_signal_with!'s equals is a tag now (D-208): equals: By(|a, b| …) compares with the function, equals: Never writes whatever it is given (Solid's equals: false)", rewrite: None },
		{ since: "2026.12.02", found: anywhere([".retry!(Bool.True)"]), said: "Leave.retry! takes a tag now (D-208): leave.retry!(Force) goes without asking the listeners again, leave.retry!(AskAgain) asks them", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere([".retry!(Bool.False)"]), said: "Leave.retry! takes a tag now (D-208): leave.retry!(AskAgain) asks the listeners again, leave.retry!(Force) goes without", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(of(names.guard, "rate_limit_with(")), said: "Guard.rate_limit_with is Guard.rate_limit now (D-210): one record, Guard.rate_limit({ name, policy, key, max_keys }), max_keys 10,000 when left out", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: names.guard.any(|guard| positional(look, "${guard}.rate_limit(")), said: "Guard.rate_limit takes one record now (D-210): Guard.rate_limit({ name: \"login\", policy: RateLimit.per_minute(5), key: Guard.ip(Hops(1)) }); a key answers Limit(text), or Unlimited (not counted) where it answered \"\", and Guard.user's function answers User(id) or Nobody", rewrite: None },
		{ since: "2026.12.02", found: anywhere(of(names.posthog, "capture_for!(")), said: "PostHog.capture_for! is PostHog.capture! now (D-210), who first: PostHog.capture!(User(id), message, fields), or Nobody", rewrite: None },
		{ since: "2026.12.02", found: anywhere(of(names.posthog, "capture!(\"")), said: "PostHog.capture! takes who first now (D-210): PostHog.capture!(Nobody, message, fields), or User(id), as track! does", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(of(names.posthog, "errors_route_for!(")), said: "PostHog.errors_route_for! is PostHog.errors_route! now (D-210): PostHog.errors_route!(request, User(id)), or Nobody for the person the page's posthog-js names", rewrite: None },
		{ since: "2026.12.02", found: anywhere(of(names.posthog, "errors_route!(request)")), said: "PostHog.errors_route! takes who asks now (D-210): PostHog.errors_route!(request, Nobody), or User(id)", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(of(names.posthog, "pageviews(")), said: "PostHog.pageviews is PostHog.middleware's now (D-210): PostHog.middleware({ user: |c| User(c.member.id), pageviews: Bool.True }), one middleware for errors and page views", rewrite: None },
		{ since: "2026.12.02", found: names.posthog.any(|posthog| positional(look, "${posthog}.middleware(")), said: "PostHog.middleware takes a record now (D-210): PostHog.middleware({ user: |c| User(c.member.id) }), whose user answers PostHog.Who, User(id) or Nobody, where it answered text and \"\"; pageviews: Bool.True tracks page views too; PostHog.middleware({}) for nobody known", rewrite: None },
		{ since: "2026.12.02", found: anywhere(of(names.push, "subscribe_route!(request, \"\")").concat(of(names.push, "unsubscribe_route!(request, \"\")"))), said: "Push's routes take a Push.Who now (D-210): Nobody for a visitor, where it was \"\", or User(id)", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(of(names.notification, "new(")), said: "Notification.new is gone (D-210): Push.notify!(user, { title, body, url: \"/\" }) and Push.broadcast!({ title, body }) take one record, every field but title and body optional (url, tag, icon, ttl, urgency, topic)", rewrite: None },
		{ since: "2026.12.02", found: anywhere(of(names.push_options, "defaults")), said: "Options.defaults is gone (D-210): a notification's ttl, urgency and topic are fields of its record, a day, Normal and none when left out: Push.broadcast!({ title, body, ttl: 3_600 })", rewrite: None },
		{ since: "2026.12.02", found: anywhere(of(names.feature_flags, "set!(\"").concat(of(names.feature_flags, "reset!(\""))), said: "FeatureFlags.set! and reset! take the flag now, not its name (D-210): FeatureFlags.set!(Features.new_checkout, Flags.on); a name a form posts is Flags.find(Features.all, name), or Unknown", rewrite: None },
		{ since: "2026.12.02", found: positional(look, "Job.define(") or anywhere(["Job.define_with("]), said: "Job.define takes one record now (D-211), with Job.define_with's options in it: Job.define({ name: \"welcome\" }, run!), Job.define({ name: \"reminder\", attempts: 1, timeout_ms: 60_000 }, run!); attempts is 5 and timeout_ms 0 (none) when left out", rewrite: Some(JobDefine) },
		{ since: "2026.12.02", found: tagged_not(look, "Job.cancel!(", ["Id(", "Key("]) or tagged_not(look, "Job.move!(", ["Id(", "Key("]), said: "Job.cancel! and Job.move! say which jobs by a tag now (D-211): Job.cancel!(Key(key)) or Job.cancel!(Id(id)), Job.move!(Key(key), when) or Job.move!(Id(id), when); each answers how many jobs it changed", rewrite: Some(JobKeys) },
		{ since: "2026.12.02", found: anywhere(["Job.cancel_id!("]), said: "Job.cancel_id! is gone (D-211): Job.cancel!(Id(id)) cancels a queued job, and answers how many it canceled (0 when it wasn't queued: Job.get!(id) says where it is)", rewrite: None },
		{ since: "2026.12.02", found: anywhere(["Job.run_now!("]), said: "Job.run_now! is gone (D-211): Job.move!(Id(id), Now) makes a queued job due now, and answers how many it moved (0 when it wasn't queued)", rewrite: None },
		{ since: "2026.12.02", found: anywhere(["Cron.run_now!("]), said: "Cron.run_now! is Cron.trigger! now (D-211): Cron.trigger!(name) queues a schedule's job now", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["Time.now_millis!({}).to_i64_wrap()"]), said: "Time.now_millis! answers an I64 now (D-212), milliseconds since the epoch as Time.offset! and Db's Int take them: Time.now_millis!() without .to_i64_wrap()", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["Time.now_millis!({})", "Time.now_nanos!({})", "Router.location!({})", "Router.is_routing!({})", "Router.use_search_params!({})", "use_search_params!({})", "Search.query!({})", "Search.path!({})", "Server.flash!({})", "Server.request!({})", "Browser.languages!({})", "Html.empty({})", "Html.doctype({})", "Events.none({})", "Middleware.same_origin({})", "Db.connected!({})", "Db.engine!({})", "Env.dev!({})", "Env.debug!({})", "Env.public_url!({})", "P256.generate!({})", "Plugin.stopping!({})", "Trace.current!({})", "Auth.back_to_app({})", "Auth.providers!({})", "Auth.dev_sign_in!({})", "Chrome.find!({})", "Cron.schedules!({})", "Job.kinds!({})", "Job.keeps!({})", "Job.counts!({})", "AudioPlayer.plugin({})", "LocalStore.plugin({})", "Vibrator.plugin({})", "Local.loaded!({})", "FeatureFlags.plugin({})", "FeatureFlags.env!({})", "FeatureFlags.overrides!({})", "FeatureFlags.settings!({})", "McpHttp.openapi({})", "Otel.middleware({})", "Mirror.empty({})", "Push.keys!({})", "Push.public_key!({})", "Slack.client!({})"]), said: "a function with no arguments takes () now (D-214), and is called with nothing: Time.now_millis!(), Env.dev!(), Db.engine!(), Html.empty(), Router.location!(), AudioPlayer.plugin(); one that takes a record of options (Email.plugin({}), Otel.plugin({})), an endpoint's params (Api.get_x({})) or a component's props still takes it", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["client_id!: |{}|", "client_secret!: |{}|", "app_secret!: |{}|", "cookie_domain!: |{}|", "key!: |{}|", "smtp_url!: |{}|", "headers!: |{}|", "keys!: |{}|", "bot_token!: |{}|", "app_token!: |{}|", "signing_secret!: |{}|", "secret_key!: |{}|", "webhook_secret!: |{}|"]), said: "a function an option takes with no arguments is written || now (D-214): client_id!: || Env.var!(\"ACME_ID\") ?? \"\"", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: names.old_transaction and anywhere(["Db.transaction!("]), said: "Db.transaction! takes a function of no arguments now (D-214): Db.transaction!(|| { … })", rewrite: Some(Transaction) },
		{ since: "2026.12.10", found: anywhere(names.rules_without_write), said: "rules a checked endpoint reads its arg by (Endpoint.checked, a route's post_body) have a write method too now (D-249), the arg as the fields parse reads back, so a typed send!(arg) and use_action! post it as a form: write : Rules, Arg -> Try(List({ name : Str, value : Str }), why); packages/forms' Form has one", rewrite: None },
		{ since: "2026.12.10", found: anywhere(of(names.endpoint, "to_request(").concat(to_request_method)), said: "Endpoint.to_request is Endpoint.to_request! now (D-249), called where effects are: a checked endpoint's arg its rules don't write goes as JSON, and the log says why", rewrite: None },
		{ since: "2026.12.02", found: !old_api.is_empty(), said: "${renamed} now (D-215): an endpoint's name in Api leaves out a leading api/", rewrite: Some(ApiNames) },
		{ since: "2026.12.10", found: !old_route_imports(route_text).is_empty(), said: "a module rocx writes from a route file is named Route_ and its old name now (D-246), so it never takes the name of a module its file imports: import ../Generated/Route_ApiShoutServer and call Route_ApiShoutServer.post!, where it was ApiShoutServer", rewrite: Some(RouteModules) },
		{ since: "2026.12.08", found: old_actor_method(look), said: "Actor.Method takes the kind, the app's context, the input and the reply now (D-237): the key and the state are the kind's own, from its initial's type. Write initial : Str -> State in the kind, Method(kind, input, reply) : Actor.Method(kind, Acme.Context, input, reply) once in a module named after the app, and add : Acme.Method(Carts, Str, U64) where it was Actor.Method(Carts, {}, Str, Carts.State, Str, U64)", rewrite: None },
		{ since: "2026.12.02", found: anywhere(["name = |{}| \""]), said: "an actor kind's name takes () now (D-214): name = || \"room\"", rewrite: Some(Phrases) },
		{ since: "2026.12.02", found: anywhere(["Auth.provider_route!(", "Auth.callback_route!(", "Auth.link_route!(", "Auth.dev_route!(", "Auth.app_route!("]), said: "the sign-in steps that let someone in are methods of the app's Auth.Steps now (D-211), made once with its providers and admit!: in Accounts, steps = Auth.steps({ providers: Accounts.providers, admit!: Accounts.admit! }); a route file calls Accounts.steps.callback_route!(request, params.provider), Accounts.steps.provider_route!(request, params.provider), Accounts.steps.link_route!(request), Accounts.steps.dev_route!(request) or Accounts.steps.app_route!(request, params.step)", rewrite: None },
		{ since: "2026.11.30", found: anywhere(imported("guard", ["FlagStore", "Flag", "Flags", "Flagged"]).concat(of(names.flag_store, ""))), said: "feature flags are packages/flags now (D-177): name flags: \"…/packages/flags/main.roc\" in the app's header, import flags.Flag, flags.Flags and flags.Flagged, and flags.FeatureFlags for what FlagStore was (FeatureFlags.plugin({}), FeatureFlags.set!)", rewrite: Some(Flags) },
		{ since: "2026.12.26", found: anywhere(imported("storage", ["Storage"])) or header(["packages/storage/main.roc"]), said: "packages/storage is packages/file-storage now (D-270), and its Storage is FileStorage: name file_storage: \"…/packages/file-storage/main.roc\" in the app's header, import file_storage.FileStorage, and call FileStorage.put!; the files, STORAGE_URL and /_storage stay as they are (Storage is packages/device's now: what the device keeps)", rewrite: Some(FileStorage) },
		{ since: "2026.12.26", found: anywhere(imported("device", ["Local", "LocalStore"])), said: "device.Local is device.Storage now (D-270), and its plugin device.LocalStore is device.BrowserStorage: import device.Storage and call Storage.signal!, and list BrowserStorage.plugin() in the app's plugins; what devices keep stays under the same keys", rewrite: Some(Device) },
		{ since: "2026.11.30", found: anywhere(imported("audio", ["Audio", "AudioPlayer"]).concat(imported("vibrate", ["Vibrate", "Vibrator"])).concat(imported("local", ["Local", "LocalStore"]))) or header(["packages/audio/main.roc", "packages/vibrate/main.roc", "packages/local/main.roc"]), said: "packages/audio, packages/vibrate and packages/local are packages/device now (D-177): name device: \"…/packages/device/main.roc\" in the app's header in their place, and import device.Audio, device.Vibrate and device.Storage (which was Local, D-270), and their plugins (device.AudioPlayer, device.Vibrator, device.BrowserStorage)", rewrite: Some(Device) },
		{ since: "2026.11.30", found: anywhere(of(names.guard, "feature(")), said: "Guard.feature is FeatureFlags.required now, in packages/flags (D-177)", rewrite: Some(Flags) },
		{ since: "2026.11.30", found: anywhere(of(names.guard, "maintenance(")), said: "Guard.maintenance is FeatureFlags.maintenance now, in packages/flags (D-177)", rewrite: Some(Flags) },
		{ since: "2026.11.30", found: given("Auth.plugin(", ["key_env:", "apps_env:"]), said: "Auth.plugin's key_env and apps_env are gone (D-177): it reads APP_SECRET and AUTH_APPS, and takes the secret from elsewhere as a function, app_secret!: || … (called once as the server starts)", rewrite: None },
		{ since: "2026.11.30", found: given("Auth.oidc(", ids) or given("..Auth.google", ids) or given("..Auth.github", ids) or given("..Auth.oidc", ids), said: "a provider's client id and secret are functions now (D-177): client_id!: || Env.var!(\"ACME_ID\") ?? \"\", client_secret!: || …, called once as the server starts", rewrite: Some(ClientIds) },
		{ since: "2026.11.30", found: given("Stripe.plugin(", ["webhook_at:"]), said: "Stripe.plugin has no webhook_at now (D-177): the webhook is the app's route file, wherever it is, and the plugin needs nothing more", rewrite: Some(Webhook) },
		{ since: "2026.12.01", found: ai_calls.any(|call| given(call, ["model: \""])), said: "a model is a tag now (D-193), its family's: model: Opus, Sonnet, Haiku or Fable (Ai.Model), each the family's newest, which rocx keeps current; Default (or no model) for the plugin's", rewrite: Some(AiModel) },
		{ since: "2026.11.30", found: given("Ai.plugin(", ["key:"]), said: "Ai.plugin's key is key! now (D-177): the plugin reads ANTHROPIC_API_KEY, or calls key!: || … once as the server starts", rewrite: None },
		{ since: "2026.11.30", found: given("PostHog.plugin(", ["key:"]), said: "PostHog.plugin's key is key! now (D-177): the plugin reads POSTHOG_KEY, or calls key!: || … once as the server starts", rewrite: None },
		{ since: "2026.11.30", found: given("Slack.plugin(", ["bot_token:", "app_token:", "signing_secret:"]), said: "Slack.plugin's credentials are functions now (D-177): the plugin reads SLACK_BOT_TOKEN, SLACK_APP_TOKEN and SLACK_SIGNING_SECRET, or calls bot_token!: || … (app_token!, signing_secret!) once as the server starts", rewrite: None },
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
old_actor_method : [Line({ code : Str, paths : Str, inside : List({ call : Str, text : Str }) }), Loosely({ text : Str, openers : List(Retired.Opener) })] -> Bool
old_actor_method = |look| {
	text =
		match look {
			Line(line) => line.code
			Loosely(loose) => loose.text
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

## What `rocx check` says of `Catalog.new(` given pairs (D-216).
catalog_said : Str
catalog_said = "Catalog.new takes each language as a record now (D-216), its messages as name and value records: Catalog.new(\"en\", [{ locale: \"en\", messages: [{ name: \"hello\", value: \"Hello\" }] }, { locale: \"pl\", messages: polish }])"

## Where `code` calls `Catalog.new(` with a tuple anywhere in its arguments (D-216), on the
## call's line or below it.
catalog_findings : List(U8) -> List(U64)
catalog_findings = |code|
	names_at(code, "Catalog.new(").keep_if(
		|at|
			match close_of(code, at + 11) {
				Some(close) => !tuples_in(code, at + 11, close).is_empty()
				None => Bool.False
			},
	)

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

## Whether `text` may give a list of pairs where a list of records is taken now (D-216): it has a
## pair and a call or field that takes one (`pair_findings` says which, if any).
pairs_maybe : Str, Retired.Names -> Bool
pairs_maybe = |text, names|
	(text.contains("(\"") or text.contains("(\n"))
		and (pair_calls(names).any(|call| text.contains(call))
			or pair_fields(names).any(|field| text.contains(field))
			or pair_call_fields(names).any(|each| text.contains(each.call))
			or (!names.issue_summary.is_empty() and text.contains("labels={")))

## The calls that take a list of names and values (D-216), a list of records now where it was a
## list of pairs (`[("days", "30")]`), in a module that calls the modules they are in `names`: a
## method (`.set!(`) wherever it is called, and a module's member as it is written. A bare tag
## counts only in a module that imports its type from its package (`Object(` with tools'
## JsonValue, `Map(` with markdown's Yaml, `Element(` with testing's Dom), as an app's own type may
## have a tag of that name; so does `.call!(` (Slack's) and Trace's `set!(` and `baggage!(`.
## `Html.drag_data(`'s items are `{ type, value }`, the rest `{ name, value }`.
pair_calls : Retired.Names -> List(Str)
pair_calls = |names| {
	of = |given, calls| given.join_map(|name| calls.map(|call| "${name}.${call}"))
	bare = |given, calls| if (given.is_empty()) [] else calls
	everywhere = [
		".set!(",
		".set_with!(",
		".with_query(",
		".filled!(",
		".local_filled!(",
		".t(",
		".format(",
		"Endpoint.with_query(",
		"LiveForm.filled!(",
		"LiveForm.local_filled!(",
		"Intl.t(",
		"Intl.format(",
		"Message.format(",
		"Search.text(",
		"Search.merged(",
		"Transition.style(",
		"Html.drag_data(",
		"Http.form(",
		"Trace.span!(",
		"Form.choice(",
		"Value.choice(",
		"Otel.record!(",
		"Metric.measure(",
		"Catalog.add(",
		"Rules.url(",
		"Stripe.post!(",
		"Stripe.get!(",
		"Slack.call!(",
		"Security.directive(",
		"Security.csp(",
		"Keys.slots(",
		"Keys.slot_of(",
		"JsonValue.Object(",
		"JsonValue.object_of(",
		"Yaml.Map(",
		"Dom.Element(",
	]
	Text.unique(
		everywhere
			.concat(of(names.trace, ["set!(", "baggage!("]))
			.concat(of(names.json_value, ["Object(", "object_of("]))
			.concat(of(names.yaml, ["Map("]))
			.concat(of(names.dom, ["Element("]))
			.concat(bare(names.json_value, ["Object("]))
			.concat(bare(names.yaml, ["Map("]))
			.concat(bare(names.dom, ["Element("]))
			.concat(bare(names.slack, [".call!("])),
	)
}

## Where `code` calls one of `pair_calls`: a module's member where a name starts; a method where
## it is called on a value (`search.set!(`, `Api.get_x({}).with_query(`), not on a module of the
## app's own (`Http.with_query(`, whose receiver starts with a capital).
pair_call_spots : List(U8), Retired.Names -> List({ at : U64, call : Str })
pair_call_spots = |code, names|
	pair_calls(names).join_map(
		|call|
			if call.starts_with(".") {
				method_at(code, call).keep_if(
					|at| {
						first = Text.at(code, receiver_start(code, at))
						receiver_start(code, at) == at or !(first >= 'A' and first <= 'Z')
					},
				).map(|at| { at, call })
			} else {
				names_at(code, call).map(|at| { at, call })
			},
	)

## Where the name a method is called on starts, when the method's `.` is at `at` (`at` itself when
## it is called on something else, `f().set!(`).
receiver_start : List(U8), U64 -> U64
receiver_start = |code, at| {
	var $from = at
	while $from > 0 and Text.is_word(Text.at(code, $from - 1)) {
		$from = $from - 1
	}
	$from
}

## The fields whose list of pairs is a list of records now (D-216), each where the module imports
## the module whose record it is: Http.fetch!'s `query`, Trace.start!'s `attributes`, an email's
## `headers`, Stripe's `metadata`, a provider's `params` (Auth), a table's `labels` and `widgets`
## (Admin), Guard's `directives` (Security) and a tool's `hints` (Tool).
pair_fields : Retired.Names -> List(Str)
pair_fields = |names| {
	when = |given, fields| if (given.is_empty()) [] else fields
	when(names.http, ["query:"])
		.concat(when(names.trace, ["attributes:"]))
		.concat(when(names.email, ["headers:"]))
		.concat(when(names.stripe, ["metadata:"]))
		.concat(when(names.auth, ["params:"]))
		.concat(when(names.admin, ["labels:", "widgets:"]))
		.concat(when(names.security, ["directives:"]))
		.concat(when(names.tool, ["hints:"]))
}

## The fields of a call's record whose list of pairs is a list of records now (D-216), only in that
## call: Stripe.post_with!'s `fields`, and Intl.error's `args` (`intl.error({ code, args })` too, in
## a module that imports Intl).
pair_call_fields : Retired.Names -> List({ call : Str, field : Str })
pair_call_fields = |names| {
	method = if (names.intl.is_empty()) [] else [{ call: ".error(", field: "args:" }]
	[{ call: "Stripe.post_with!(", field: "fields:" }, { call: "Intl.error(", field: "args:" }].concat(method)
}

## A place a list of names and values is given (D-216): where its call or field is (`at`), what a
## message calls it (`label`: "given to search.set!", "as query"), what its records' first field
## is (`field`), where what it is given starts (`value`), and whether that is a .rocx attribute's
## (`attribute`: what follows its list is markup).
PairSpot : { at : U64, label : Str, field : Str, value : U64, attribute : Bool }

## Every place in a module (`code`, its strings blanked; `raw` as written) a list of names and
## values is given (D-216): each argument of `pair_calls`, the value of each of `pair_fields` and
## `pair_call_fields`, and, in a module importing forms' IssueSummary, a `labels={…}` attribute's.
pair_spots : List(U8), List(U8), Retired.Names -> List(PairSpot)
pair_spots = |code, raw, names| {
	blank = |b| b == ' ' or b == '\t' or b == '\n' or b == '\r'
	after = |at| Text.run_end(code, at, blank)
	called = pair_call_spots(code, names).join_map(
		|spot| {
			name = spot.call.drop_suffix("(")
			label = if (spot.call.starts_with(".")) "given to ${Text.cut(code, receiver_start(code, spot.at), spot.at)}${name}" else "given to ${name}"
			field = if (spot.call == "Html.drag_data(") "type" else "name"
			match call_at(code, spot.at + spot.call.to_utf8().len() - 1) {
				Some({ args, .. }) => args.map(|arg| { at: spot.at, label, field, value: untracked(code, arg.from), attribute: Bool.False })
				None => []
			}
		},
	)
	fielded = pair_fields(names).join_map(
		|field| names_at(code, field).map(|at| { at, label: "as ${field.drop_suffix(":")}", field: "name", value: after(at + field.to_utf8().len()), attribute: Bool.False }),
	)
	in_calls = pair_call_fields(names).join_map(
		|each| {
			calls = if (each.call.starts_with(".")) method_at(code, each.call) else names_at(code, each.call)
			calls.join_map(
				|at|
					match call_at(code, at + each.call.to_utf8().len() - 1) {
						Some({ args, .. }) =>
							args.join_map(
								|arg|
									if Text.at(code, arg.from) == '{' and Text.at(code, arg.to - 1) == '}' {
										items_of(code, arg.from, arg.to - 1).keep_if(|item| Text.starts_with_at(code, each.field.to_utf8(), item.from)).map(
											|item| { at: item.from, label: "as ${each.call.drop_prefix(".").drop_suffix("(")}'s ${each.field.drop_suffix(":")}", field: "name", value: after(item.from + each.field.to_utf8().len()), attribute: Bool.False },
										)
									} else {
										[]
									},
							)
						None => []
					},
			)
		},
	)
	# In a .rocx file, an attribute is markup, blanked in `code` but for the code in its `{…}`.
	attributes =
		if names.issue_summary.is_empty() {
			[]
		} else {
			method_at(raw, " labels={").keep_if(|at| Text.at(code, at + 1) == ' ').map(|at| { at: at + 1, label: "as IssueSummary's labels", field: "name", value: after(at + 9), attribute: Bool.True })
		}
	called.concat(fielded).concat(in_calls).concat(attributes)
}

## Where what an argument at `from` gives starts: the list `untrack!(|| [(…)])` answers, as
## `LiveForm.filled!` is often given, or the argument itself.
untracked : List(U8), U64 -> U64
untracked = |code, from| {
	blank = |b| b == ' ' or b == '\t' or b == '\n' or b == '\r'
	body = Text.run_end(code, from + 9, blank)
	if Text.starts_with_at(code, "untrack!(".to_utf8(), from) and Text.starts_with_at(code, "||".to_utf8(), body) {
		Text.run_end(code, body + 2, blank)
	} else {
		from
	}
}

## Where the expression that starts at `from` in `code` ends: at the comma or the closing bracket
## outside brackets, without the spaces before it.
expression_end : List(U8), U64 -> U64
expression_end = |code, from| {
	var $depth = 0
	var $i = from
	while $i < code.len() {
		b = Text.at(code, $i)
		if b == '(' or b == '[' or b == '{' {
			$depth = $depth + 1
		} else if b == ')' or b == ']' or b == '}' {
			if $depth == 0 {
				return trimmed(code, { from, to: $i }).to
			}
			$depth = $depth - 1
		} else if b == ',' and $depth == 0 {
			return trimmed(code, { from, to: $i }).to
		}
		$i = $i + 1
	}
	trimmed(code, { from, to: $i }).to
}

## Each tuple in `code` from `from` to `to`, a pattern's too (`|(key, value)|`): a bracket `(` that
## isn't a call's (after a name, a `!`, a `?` or a closing bracket) with more than one item in it.
tuples_in : List(U8), U64, U64 -> List({ from : U64, to : U64 })
tuples_in = |code, from, to| {
	var $found = []
	var $i = from
	while $i < to {
		if Text.at(code, $i) == '(' {
			before = if ($i == 0) ' ' else Text.at(code, $i - 1)
			called = Text.is_word(before) or before == '!' or before == '?' or before == ')' or before == ']' or before == '}'
			found =
				match close_of(code, $i) {
					Some(close) if !called and items_of(code, $i, close).len() > 1 => [{ from: $i, to: close + 1 }]
					_ => []
				}
			$found = $found.concat(found)
		}
		$i = $i + 1
	}
	$found
}

## The tuple at `tuple` as a pair of a string and a value (`("days", "30")`): its two items.
pair_in : List(U8), List(U8), { from : U64, to : U64 } -> [Some({ first : { from : U64, to : U64 }, second : { from : U64, to : U64 } }), None]
pair_in = |code, raw, tuple|
	if Text.at(code, tuple.from) == '(' and close_of(code, tuple.from) == Some(tuple.to - 1) {
		match items_of(code, tuple.from, tuple.to - 1) {
			[first, second] if Text.at(raw, first.from) == '"' => Some({ first, second })
			_ => None
		}
	} else {
		None
	}

## Whether the list whose `[` is at `open` in `code` is one of pairs, a string first, as its first
## item says (`[("days", …`).
pairs_listed : List(U8), U64 -> Bool
pairs_listed = |code, open|
	match close_of(code, open) {
		Some(close) =>
			match items_of(code, open, close) {
				[first, ..] => Text.at(code, first.from) == '(' and Text.at(code, Text.run_end(code, first.from + 1, |b| b == ' ' or b == '\t' or b == '\n' or b == '\r')) == '"'
				[] => Bool.False
			}
		None => Bool.False
	}

## Each list of pairs given where a list of records is taken now (D-216), in a module (`code`, its
## strings blanked; `raw` as written): where it is given (`at`, its call's or field's), what
## `rocx check` says of it, and the edits `rocx check --fix` makes, `[("days", "30")]` →
## `[{ name: "days", value: "30" }]`. A list given inside another's value (a JSON object's in a
## field of one) is moved with it, as one. It is moved only when that is certain: every item of
## each such list a pair of a string and a value, nothing joined to a list but `.append((…))` and
## `.concat([…])` of pairs, and no other tuple anywhere in what is given (one a function makes,
## `.map(|(key, value)| (key, …))`, or a list not given to such a call); else nothing in it is
## moved, and the message says what to write.
pair_findings : List(U8), List(U8), Retired.Names -> List({ at : U64, said : Str, edits : List(Edit) })
pair_findings = |code, raw, names| {
	listed = pair_spots(code, raw, names).keep_if(|spot| Text.at(code, spot.value) == '[' and pairs_listed(code, spot.value)).map(
		|spot| {
			to =
				match close_of(code, spot.value) {
					Some(close) if spot.attribute => close + 1
					_ => expression_end(code, spot.value)
				}
			{ spot, scope: { from: spot.value, to } }
		},
	)
	inside = |inner, outer| outer.from <= inner.from and inner.to <= outer.to
	# Each given once (a call found by two names, `JsonValue.Object(` and `Object(`), the outermost
	# with those inside it.
	var $seen = []
	var $given = []
	for each in listed {
		if !$seen.contains(each.scope.from) {
			$seen = $seen.append(each.scope.from)
			$given = $given.append(each)
		}
	}
	outermost = $given.keep_if(|each| !$given.any(|other| other.scope != each.scope and inside(each.scope, other.scope)))
	outermost.map(
		|outer| {
			inner = $given.keep_if(|each| inside(each.scope, outer.scope))
			moved = inner.map(|each| pairs_moved(code, raw, each.scope, each.spot.field))
			blocked = moved.join_map(
				|each|
					match each {
						Moved(_) => []
						Stuck(why) => [why]
					},
			)
			pairs = moved.join_map(
				|each|
					match each {
						Moved(found) => found
						Stuck(_) => []
					},
			)
			stray = tuples_in(code, outer.scope.from, outer.scope.to).drop_if(|tuple| pairs.any(|pair| pair.tuple == tuple))
			why =
				match (blocked, stray) {
					([first, ..], _) => Some(first)
					([], [tuple, ..]) => Some("${shown(raw, tuple)} in it is a pair it can't move")
					([], []) => None
				}
			old = shown(raw, outer.scope)
			match why {
				Some(reason) => {
					said = "${old} ${outer.spot.label} is a list of records now (D-216), never of pairs; rocx check --fix leaves it, as ${reason}: write each pair as a record, [{ ${outer.spot.field}: \"days\", value: \"30\" }] where it was [(\"days\", \"30\")]"
					{ at: outer.spot.at, said, edits: [] }
				}
				None => {
					edits = pair_edits(raw, pairs)
					new = shown_with(raw, outer.scope, edits)
					said = "${old} ${outer.spot.label} is ${new} now (D-216): a list of names and values is a list of records, never of pairs"
					{ at: outer.spot.at, said, edits: edits.map(|edit| { ..edit, said: "" }).concat([{ from: outer.scope.from, to: outer.scope.from, text: "", said: "[(\"…\", …)] → [{ ${outer.spot.field}: \"…\", value: … }] (D-216)" }]) }
				}
			}
		},
	)
}

## A pair found to move: the tuple, its two items, and its record's first field.
MovedPair : { tuple : { from : U64, to : U64 }, first : { from : U64, to : U64 }, second : { from : U64, to : U64 }, field : Str }

## The pairs of what is given at `scope`, a list (`[` at its start), with what is joined to it:
## `Moved` with each when every item of it (and of a list it is concatenated with) is a pair of a
## string and a value, and nothing but `.append((…))` and `.concat([…])` follows it; else `Stuck`,
## with why.
pairs_moved : List(U8), List(U8), { from : U64, to : U64 }, Str -> [Moved(List(MovedPair)), Stuck(Str)]
pairs_moved = |code, raw, scope, field| {
	of_list = |open|
		match close_of(code, open) {
			Some(close) => {
				items = items_of(code, open, close)
				found = items.join_map(
					|item|
						match pair_in(code, raw, item) {
							Some(pair) => [{ tuple: item, first: pair.first, second: pair.second, field }]
							None => []
						},
				)
				match items.find_first(|item| pair_in(code, raw, item) == None) {
					Ok(item) => Err("${shown(raw, item)} isn't a pair of a string and a value")
					Err(_) => Ok({ found, close })
				}
			}
			None => Err("its list isn't closed")
		}
	match of_list(scope.from) {
		Err(why) => Stuck(why)
		Ok(first) => {
			var $pairs = first.found
			var $at = first.close + 1
			var $stuck = None
			while $stuck == None and $at < scope.to {
				joined =
					if Text.starts_with_at(code, ".append(".to_utf8(), $at) {
						match call_at(code, $at + 7) {
							Some({ args: [arg], close }) =>
								match pair_in(code, raw, arg) {
									Some(pair) => Ok({ found: [{ tuple: arg, first: pair.first, second: pair.second, field }], close })
									None => Err("${shown(raw, arg)} appended to it isn't a pair of a string and a value")
								}
							_ => Err("${shown(raw, { from: $at, to: scope.to })} follows it")
						}
					} else if Text.starts_with_at(code, ".concat(".to_utf8(), $at) {
						match call_at(code, $at + 7) {
							Some({ args: [arg], close }) if Text.at(code, arg.from) == '[' and close_of(code, arg.from) == Some(arg.to - 1) =>
								match of_list(arg.from) {
									Ok(list) => Ok({ found: list.found, close })
									Err(why) => Err(why)
								}
							_ => Err("${shown(raw, { from: $at, to: scope.to })} follows it")
						}
					} else {
						Err("${shown(raw, { from: $at, to: scope.to })} follows it")
					}
				match joined {
					Ok(more) => {
						$pairs = $pairs.concat(more.found)
						$at = more.close + 1
					}
					Err(why) => {
						$stuck = Some(why)
					}
				}
			}
			match $stuck {
				Some(why) => Stuck(why)
				None => Moved($pairs)
			}
		}
	}
}

## The edits that write each of `pairs` as a record, `("days", "30")` → `{ name: "days", value: "30" }`,
## its brackets and comma only, so a list in its value moves too. A value of more than one line
## gets a record of a line for each field, as `roc fmt` writes it, and, when it started on the
## pair's line, its lines one tab further in.
pair_edits : List(U8), List(MovedPair) -> List(Edit)
pair_edits = |raw, pairs| {
	tall = |pair| Text.cut(raw, pair.second.from, pair.second.to).contains("\n") and !Text.cut(raw, pair.second.from, pair.second.to).contains("\"\"\"")
	flat = |pair| !Text.cut(raw, pair.tuple.from, pair.first.from).contains("\n")
	moving = pairs.keep_if(|pair| tall(pair) and flat(pair))
	pairs.join_map(
		|pair| {
			first = Text.cut(raw, pair.first.from, pair.first.to)
			if tall(pair) {
				deeper = moving.keep_if(|other| other.tuple != pair.tuple and other.second.from <= pair.tuple.from and pair.tuple.to <= other.second.to).len()
				indent = Str.concat(indent_at(raw, pair.tuple.from), Str.repeat("\t", deeper))
				tabs =
					if flat(pair) {
						line_starts(raw, pair.second.from, pair.second.to).map(|at| { from: at, to: at, text: "\t", said: "" })
					} else {
						[]
					}
				[{ from: pair.tuple.from, to: pair.second.from, text: "{\n${indent}\t${pair.field}: ${first},\n${indent}\tvalue: ", said: "" }].concat(tabs).concat([{ from: pair.second.to, to: pair.tuple.to, text: ",\n${indent}}", said: "" }])
			} else {
				[{ from: pair.tuple.from, to: pair.second.from, text: "{ ${pair.field}: ${first}, value: ", said: "" }, { from: pair.second.to, to: pair.tuple.to, text: " }", said: "" }]
			}
		},
	)
}

## Where each line that isn't empty starts in `raw` after a line end from `from` to `to`.
line_starts : List(U8), U64, U64 -> List(U64)
line_starts = |raw, from, to| {
	var $found = []
	var $i = from
	while $i < to {
		next = Text.at(raw, $i + 1)
		if Text.at(raw, $i) == '\n' and next != '\n' and next != '\r' {
			$found = $found.append($i + 1)
		}
		$i = $i + 1
	}
	$found
}

## The spaces and tabs the line `at` is on starts with.
indent_at : List(U8), U64 -> Str
indent_at = |raw, at| {
	var $start = at
	while $start > 0 and Text.at(raw, $start - 1) != '\n' {
		$start = $start - 1
	}
	Text.cut(raw, $start, Text.run_end(raw, $start, |b| b == ' ' or b == '\t'))
}

## `span` of `raw` as a message shows it: on one line, and cut short past 70 bytes.
shown : List(U8), { from : U64, to : U64 } -> Str
shown = |raw, span| one_line(Text.cut(raw, span.from, span.to))

## `span` of `raw` with `edits` (those inside it) made, as a message shows it.
shown_with : List(U8), { from : U64, to : U64 }, List(Edit) -> Str
shown_with = |raw, span, edits| {
	inside = edits.keep_if(|edit| span.from <= edit.from and edit.to <= span.to).map(|edit| { ..edit, from: edit.from - span.from, to: edit.to - span.from })
	one_line(apply(Text.slice(raw, span.from, span.to), inside).text)
}

## `text` on one line (each run of spaces, tabs and line ends one space, none just inside a bracket),
## cut short past 70 bytes with `…`.
one_line : Str -> Str
one_line = |text| {
	var $out = []
	var $space = Bool.False
	for b in text.to_utf8() {
		if b == ' ' or b == '\t' or b == '\n' or b == '\r' {
			$space = Bool.True
		} else {
			last = if ($out.is_empty()) ' ' else Text.at($out, $out.len() - 1)
			closer = b == ')' or b == ']' or b == '}'
			# A trailing comma goes: `{ a: 1, }` is `{ a: 1 }`.
			if closer and last == ',' {
				$out = $out.drop_last(1)
			}
			if (b == '}' and last != '{' and last != ' ' and !$out.is_empty()) or ($space and !$out.is_empty() and last != '(' and last != '[' and !closer) {
				$out = $out.append(' ')
			}
			$out = $out.append(b)
			$space = Bool.False
		}
	}
	line = Str.from_utf8_lossy($out)
	if $out.len() > 70 {
		Str.concat(Str.from_utf8_lossy($out.sublist({ start: 0, len: 69 })), "…")
	} else {
		line
	}
}

## Each list of pairs given where a list of records is taken now (D-216) → that list of records
## (`pair_findings`), where the move is certain.
pairs_rewritten : Module -> List(Edit)
pairs_rewritten = |mod| pair_findings(mod.code, mod.raw, mod.names).join_map(|found| found.edits)

## The list whose `[` is at `open` in `code` (its strings blanked; `raw` as written), each of its
## items that is a pair of two, a string first, written as a record: `{ ${field}: …, value: … }`.
## None when an item is anything else, so a list is moved whole or not at all.
listed_pairs : List(U8), List(U8), U64, Str -> List(Edit)
listed_pairs = |code, raw, open, field| {
	said = "[(\"…\", …)] → [{ ${field}: \"…\", value: … }] (D-216)"
	match close_of(code, open) {
		Some(close) => {
			items = items_of(code, open, close)
			edits = items.join_map(
				|item|
					if Text.at(code, item.from) == '(' and close_of(code, item.from) == Some(item.to - 1) {
						match items_of(code, item.from, item.to - 1) {
							[first, second] if Text.at(raw, first.from) == '"' => [{ from: item.from, to: item.to, text: "{ ${field}: ${text_of(raw, first)}, value: ${text_of(raw, second)} }", said }]
							_ => []
						}
					} else {
						[]
					},
			)
			if (edits.len() == items.len()) edits else []
		}
		None => []
	}
}

## Whether `look` has a call of `call` (`Server.response(`) whose first argument isn't a record:
## the positional form a record of options replaced. In a line, a call whose argument starts on
## the next line isn't counted.
positional : [Line({ code : Str, paths : Str, inside : List({ call : Str, text : Str }) }), Loosely({ text : Str, openers : List(Retired.Opener) })], Str -> Bool
positional = |look, call| {
	text =
		match look {
			Line(line) => line.code
			Loosely(loose) => loose.text
		}
	bytes = text.to_utf8()
	wanted = call.to_utf8()
	var $i = 0
	var $found = Bool.False
	while !$found and $i + wanted.len() <= bytes.len() {
		if Text.starts_with_at(bytes, wanted, $i) and ($i == 0 or !(Text.is_word(Text.at(bytes, $i - 1)) or Text.at(bytes, $i - 1) == '.')) {
			var $j = $i + wanted.len()
			while $j < bytes.len() and (Text.at(bytes, $j) == ' ' or Text.at(bytes, $j) == '\t' or Text.at(bytes, $j) == '\n') {
				$j = $j + 1
			}
			first = Text.at(bytes, $j)
			$found = $j < bytes.len() and first != '{' and first != ')'
		}
		$i = $i + 1
	}
	$found
}

## Whether `look` has a call of `call` (`Job.cancel!(`) whose first argument starts with none of
## `tags` (`Id(`, `Key(`): the form from before its argument was a tag. In a line, a call whose
## argument starts on the next line isn't counted.
tagged_not : [Line({ code : Str, paths : Str, inside : List({ call : Str, text : Str }) }), Loosely({ text : Str, openers : List(Retired.Opener) })], Str, List(Str) -> Bool
tagged_not = |look, call, tags| {
	text =
		match look {
			Line(line) => line.code
			Loosely(loose) => loose.text
		}
	bytes = text.to_utf8()
	wanted = call.to_utf8()
	var $i = 0
	var $found = Bool.False
	while !$found and $i + wanted.len() <= bytes.len() {
		if Text.starts_with_at(bytes, wanted, $i) and ($i == 0 or !(Text.is_word(Text.at(bytes, $i - 1)) or Text.at(bytes, $i - 1) == '.')) {
			var $j = $i + wanted.len()
			while $j < bytes.len() and (Text.at(bytes, $j) == ' ' or Text.at(bytes, $j) == '\t' or Text.at(bytes, $j) == '\n') {
				$j = $j + 1
			}
			$found = $j < bytes.len() and Text.at(bytes, $j) != ')' and !tags.any(|tag| Text.starts_with_at(bytes, tag.to_utf8(), $j))
		}
		$i = $i + 1
	}
	$found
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
	unchanged = { text: source, changes: [], needs: [] }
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
	mod = { raw, code, lines: $lines, reading, names: { ..names_in(split, reading.shorthands, defines(split, "with_fields")), api: reading.api }, plan }
	wanted = Retired.rules.keep_if(|rule| found.contains(rule.said)).join_map(
		|rule|
			match rule.rewrite {
				Some(rewrite) => [rewrite]
				None => []
			},
	)
	# D-215's message names the module's own old names, so it isn't one of `rules`' as written.
	api_wanted = if (mod.names.api.is_empty()) [] else [ApiNames]
	var $edits = []
	var $needs = []
	for rewrite in [LogLine, WithoutCookie, Flag, Latest, WithQuery, HttpResponse, Date, Flags, Device, FileStorage, Webhook, ClientIds, AiModel, Response, JobDefine, JobKeys, Transaction, Phrases, ApiNames, RouteModules, Pairs, Tags, OneAction] {
		# D-216's messages name the lists found, so Pairs is tried wherever something is found.
		if wanted.contains(rewrite) or api_wanted.contains(rewrite) or rewrite == Pairs {
			made = rewritten(rewrite, mod)
			$edits = $edits.concat(made.edits)
			$needs = $needs.concat(made.needs)
		}
	}
	applied = apply(raw, $edits)
	if applied.kept.is_empty() {
		return unchanged
	}
	{ text: applied.text, changes: changes_of(raw, applied.kept), needs: if (applied.kept.is_empty()) [] else Text.unique($needs) }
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

## The edits a rewrite makes in a module, and the folders of the packages its new code imports.
rewritten : Retired.Rewrite, Module -> { edits : List(Edit), needs : List(Str) }
rewritten = |rewrite, mod| {
	none = { edits: [], needs: [] }
	match rewrite {
		LogLine => { edits: mod.names.log.join_map(|log| log_lines(mod, log)), needs: [] }
		WithoutCookie => if (imports_plainly(mod, "pf", "Server")) { edits: without_cookies(mod), needs: [] } else none
		Flag => if (imports_plainly(mod, "pf", "Html")) { edits: html_flags(mod), needs: [] } else none
		Latest => { edits: latests(mod), needs: [] }
		WithQuery => { edits: with_queries(mod), needs: [] }
		HttpResponse => { edits: http_responses(mod), needs: [] }
		Date => dates(mod)
		Flags => flags(mod)
		Device => device_imports(mod)
		FileStorage => file_storage(mod)
		Webhook => { edits: webhooks(mod), needs: [] }
		ClientIds => { edits: client_ids(mod), needs: [] }
		AiModel => { edits: ai_models(mod), needs: [] }
		Response => if (imports_plainly(mod, "pf", "Server")) { edits: responses(mod), needs: [] } else none
		OptionalAttr | EqualsHole | KeyOptional | PropOptional | DragPairs => none
		JobDefine => { edits: job_defines(mod), needs: [] }
		JobKeys => { edits: job_keys(mod), needs: [] }
		Transaction => { edits: transactions(mod), needs: [] }
		Phrases => { edits: phrases.join_map(|phrase| phrased(mod, phrase)), needs: [] }
		ApiNames => { edits: mod.names.api.join_map(|each| phrased(mod, { old: "Api.${each.old}", new: "Api.${each.new}", said: "Api.${each.old} → Api.${each.new} (D-215)" })), needs: [] }
		RouteModules => { edits: route_module_edits(mod), needs: [] }
		Pairs => { edits: pairs_rewritten(mod), needs: [] }
		OneAction => { edits: one_actions(mod), needs: [] }
		Tags => { edits: tag_findings(mod.code, mod.raw, markup_of(Str.from_utf8_lossy(mod.raw), mod.reading.rocx), mod.names).join_map(|found| found.edits), needs: [] }
	}
}

## `Job.define("name", run!)` → `Job.define({ name: "name" }, run!)`, and
## `Job.define_with("name", { attempts: 1 }, run!)` → `Job.define({ name: "name", attempts: 1 }, run!)`
## (D-211): only the call's start changes, up to its options, so a function given after them is as
## it was.
job_defines : Module -> List(Edit)
job_defines = |mod| {
	said = "Job.define(name, …) and Job.define_with(name, options, …) → Job.define({ name, …options }, …) (D-211)"
	plain = names_at(mod.code, "Job.define(").join_map(
		|at|
			match call_at(mod.code, at + 10) {
				Some({ args: [name, _, ..], .. }) if text_of(mod.raw, name).starts_with("\"") => [{ from: at, to: name.to, text: "Job.define({ name: ${text_of(mod.raw, name)} }", said }]
				_ => []
			},
	)
	with_options = names_at(mod.code, "Job.define_with(").join_map(
		|at|
			match call_at(mod.code, at + 15) {
				Some({ args: [name, options, _, ..], .. }) => {
					given = text_of(mod.raw, options)
					if given.starts_with("{") and given.ends_with("}") {
						inner = given.drop_prefix("{").drop_suffix("}").trim()
						fields = if (inner.is_empty()) "" else ", ${inner}"
						[{ from: at, to: options.to, text: "Job.define({ name: ${text_of(mod.raw, name)}${fields} }", said }]
					} else {
						[]
					}
				}
				_ => []
			},
	)
	plain.concat(with_options)
}

## `Db.transaction!(|{}| …)` → `Db.transaction!(|| …)` (D-214), the function on the call's line or
## below it.
transactions : Module -> List(Edit)
transactions = |mod|
	names_at(mod.code, "Db.transaction!(").join_map(
		|at|
			match call_at(mod.code, at + 15) {
				Some({ args: [first, ..], .. }) => {
					from = Text.run_end(mod.raw, first.from, |b| b == ' ' or b == '\t' or b == '\n')
					if (Text.starts_with_at(mod.raw, "|{}|".to_utf8(), from)) [{ from, to: from + 4, text: "||", said: "Db.transaction!(|{}| …) → Db.transaction!(|| …) (D-214)" }] else []
				}
				_ => []
			},
	)

## `Job.cancel!(key)` → `Job.cancel!(Key(key))` and `Job.move!(key, when)` → `Job.move!(Key(key), when)`
## (D-211): a first argument that isn't a tag already was a key.
job_keys : Module -> List(Edit)
job_keys = |mod|
	[("Job.cancel!", "Job.cancel!(key) → Job.cancel!(Key(key)) (D-211)"), ("Job.move!", "Job.move!(key, when) → Job.move!(Key(key), when) (D-211)")].join_map(
		|(call, said)|
			names_at(mod.code, "${call}(").join_map(
				|at|
					match call_at(mod.code, at + call.to_utf8().len()) {
						Some({ args: [first, ..], .. }) => {
							given = text_of(mod.raw, first)
							if given.starts_with("Id(") or given.starts_with("Key(") {
								[]
							} else {
								[{ from: first.from, to: first.to, text: "Key(${given})", said }]
							}
						}
						_ => []
					},
			),
	)

## `Server.response(status, headers, text)` → `Server.response({ status, headers, body: Text(text) })`,
## and `Server.bytes(…)`'s with `Bytes` (D-208).
responses : Module -> List(Edit)
responses = |mod|
	[("Server.response", "Text"), ("Server.bytes", "Bytes")].join_map(
		|(call, body)|
			names_at(mod.code, "${call}(").join_map(
				|at|
					match call_at(mod.code, at + call.to_utf8().len()) {
						Some({ args: [status, headers, sent], close }) => {
							said = "${call}(status, headers, body) → Server.response({ status, headers, body: ${body}(…) }) (D-208)"
							made = "Server.response({ status: ${text_of(mod.raw, status).trim()}, headers: ${text_of(mod.raw, headers).trim()}, body: ${body}(${text_of(mod.raw, sent).trim()}) })"
							[{ from: at, to: close + 1, text: made, said }]
						}
						_ => []
					},
			),
	)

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

## The `Phrases` rewrite: each `old` in code becomes `new`, the change said as `said`. Only where
## the move is certain: the same words always mean the same new ones.
phrases : List({ old : Str, new : Str, said : Str })
phrases = [
	{ old: "equals: |_, _| Bool.False", new: "equals: Never", said: "equals: |_, _| Bool.False → equals: Never (D-208)" },
	{ old: ".retry!(Bool.True)", new: ".retry!(Force)", said: "leave.retry!(Bool.True) → leave.retry!(Force) (D-208)" },
	{ old: ".retry!(Bool.False)", new: ".retry!(AskAgain)", said: "leave.retry!(Bool.False) → leave.retry!(AskAgain) (D-208)" },
	{ old: "request.method == \"GET\"", new: "request.method == Get", said: "request.method == \"GET\" → request.method == Get (D-208)" },
	{ old: "request.method != \"GET\"", new: "request.method != Get", said: "request.method != \"GET\" → request.method != Get (D-208)" },
	{ old: "request.method == \"HEAD\"", new: "request.method == Head", said: "request.method == \"HEAD\" → request.method == Head (D-208)" },
	{ old: "request.method != \"HEAD\"", new: "request.method != Head", said: "request.method != \"HEAD\" → request.method != Head (D-208)" },
	{ old: "request.method == \"POST\"", new: "request.method == Post", said: "request.method == \"POST\" → request.method == Post (D-208)" },
	{ old: "request.method != \"POST\"", new: "request.method != Post", said: "request.method != \"POST\" → request.method != Post (D-208)" },
	{ old: "request.method == \"PUT\"", new: "request.method == Put", said: "request.method == \"PUT\" → request.method == Put (D-208)" },
	{ old: "request.method != \"PUT\"", new: "request.method != Put", said: "request.method != \"PUT\" → request.method != Put (D-208)" },
	{ old: "request.method == \"PATCH\"", new: "request.method == Patch", said: "request.method == \"PATCH\" → request.method == Patch (D-208)" },
	{ old: "request.method != \"PATCH\"", new: "request.method != Patch", said: "request.method != \"PATCH\" → request.method != Patch (D-208)" },
	{ old: "request.method == \"DELETE\"", new: "request.method == Delete", said: "request.method == \"DELETE\" → request.method == Delete (D-208)" },
	{ old: "request.method != \"DELETE\"", new: "request.method != Delete", said: "request.method != \"DELETE\" → request.method != Delete (D-208)" },
	{ old: "request.method == \"OPTIONS\"", new: "request.method == Options", said: "request.method == \"OPTIONS\" → request.method == Options (D-208)" },
	{ old: "request.method != \"OPTIONS\"", new: "request.method != Options", said: "request.method != \"OPTIONS\" → request.method != Options (D-208)" },
	{ old: "Endpoint.not_allowed(request, [\"GET\"])", new: "Endpoint.not_allowed(request, [Get])", said: "Endpoint.not_allowed(request, [\"GET\"]) → Endpoint.not_allowed(request, [Get]) (D-208)" },
	{ old: "Endpoint.not_allowed(request, [\"POST\"])", new: "Endpoint.not_allowed(request, [Post])", said: "Endpoint.not_allowed(request, [\"POST\"]) → Endpoint.not_allowed(request, [Post]) (D-208)" },
	{ old: "Endpoint.not_allowed(request, [\"GET\", \"POST\"])", new: "Endpoint.not_allowed(request, [Get, Post])", said: "Endpoint.not_allowed(request, [\"GET\", \"POST\"]) → Endpoint.not_allowed(request, [Get, Post]) (D-208)" },
	{ old: "Endpoint.not_allowed(request, [\"GET\", \"HEAD\"])", new: "Endpoint.not_allowed(request, [Get, Head])", said: "Endpoint.not_allowed(request, [\"GET\", \"HEAD\"]) → Endpoint.not_allowed(request, [Get, Head]) (D-208)" },
	{ old: "Cron.run_now!(", new: "Cron.trigger!(", said: "Cron.run_now!(name) → Cron.trigger!(name) (D-211)" },
	{ old: "Time.now_millis!({}).to_i64_wrap()", new: "Time.now_millis!()", said: "Time.now_millis!({}).to_i64_wrap() → Time.now_millis!() (D-212, D-214)" },
	{ old: "Time.now_millis!({})", new: "Time.now_millis!()", said: "Time.now_millis!({}) → Time.now_millis!() (D-214)" },
	{ old: "Time.now_nanos!({})", new: "Time.now_nanos!()", said: "Time.now_nanos!({}) → Time.now_nanos!() (D-214)" },
	{ old: "Router.location!({})", new: "Router.location!()", said: "Router.location!({}) → Router.location!() (D-214)" },
	{ old: "Router.is_routing!({})", new: "Router.is_routing!()", said: "Router.is_routing!({}) → Router.is_routing!() (D-214)" },
	{ old: "Router.use_search_params!({})", new: "Router.use_search_params!()", said: "Router.use_search_params!({}) → Router.use_search_params!() (D-214)" },
	{ old: "use_search_params!({})", new: "use_search_params!()", said: "use_search_params!({}) → use_search_params!() (D-214)" },
	{ old: "Search.query!({})", new: "Search.query!()", said: "Search.query!({}) → Search.query!() (D-214)" },
	{ old: "Search.path!({})", new: "Search.path!()", said: "Search.path!({}) → Search.path!() (D-214)" },
	{ old: "Server.flash!({})", new: "Server.flash!()", said: "Server.flash!({}) → Server.flash!() (D-214)" },
	{ old: "Server.request!({})", new: "Server.request!()", said: "Server.request!({}) → Server.request!() (D-214)" },
	{ old: "Browser.languages!({})", new: "Browser.languages!()", said: "Browser.languages!({}) → Browser.languages!() (D-214)" },
	{ old: "Html.empty({})", new: "Html.empty()", said: "Html.empty({}) → Html.empty() (D-214)" },
	{ old: "Html.doctype({})", new: "Html.doctype()", said: "Html.doctype({}) → Html.doctype() (D-214)" },
	{ old: "Events.none({})", new: "Events.none()", said: "Events.none({}) → Events.none() (D-214)" },
	{ old: "Middleware.same_origin({})", new: "Middleware.same_origin()", said: "Middleware.same_origin({}) → Middleware.same_origin() (D-214)" },
	{ old: "Db.connected!({})", new: "Db.connected!()", said: "Db.connected!({}) → Db.connected!() (D-214)" },
	{ old: "Db.engine!({})", new: "Db.engine!()", said: "Db.engine!({}) → Db.engine!() (D-214)" },
	{ old: "Env.dev!({})", new: "Env.dev!()", said: "Env.dev!({}) → Env.dev!() (D-214)" },
	{ old: "Env.debug!({})", new: "Env.debug!()", said: "Env.debug!({}) → Env.debug!() (D-214)" },
	{ old: "Env.public_url!({})", new: "Env.public_url!()", said: "Env.public_url!({}) → Env.public_url!() (D-214)" },
	{ old: "P256.generate!({})", new: "P256.generate!()", said: "P256.generate!({}) → P256.generate!() (D-214)" },
	{ old: "Plugin.stopping!({})", new: "Plugin.stopping!()", said: "Plugin.stopping!({}) → Plugin.stopping!() (D-214)" },
	{ old: "Trace.current!({})", new: "Trace.current!()", said: "Trace.current!({}) → Trace.current!() (D-214)" },
	{ old: "Auth.back_to_app({})", new: "Auth.back_to_app()", said: "Auth.back_to_app({}) → Auth.back_to_app() (D-214)" },
	{ old: "Auth.providers!({})", new: "Auth.providers!()", said: "Auth.providers!({}) → Auth.providers!() (D-214)" },
	{ old: "Auth.dev_sign_in!({})", new: "Auth.dev_sign_in!()", said: "Auth.dev_sign_in!({}) → Auth.dev_sign_in!() (D-214)" },
	{ old: "Chrome.find!({})", new: "Chrome.find!()", said: "Chrome.find!({}) → Chrome.find!() (D-214)" },
	{ old: "Cron.schedules!({})", new: "Cron.schedules!()", said: "Cron.schedules!({}) → Cron.schedules!() (D-214)" },
	{ old: "Job.kinds!({})", new: "Job.kinds!()", said: "Job.kinds!({}) → Job.kinds!() (D-214)" },
	{ old: "Job.keeps!({})", new: "Job.keeps!()", said: "Job.keeps!({}) → Job.keeps!() (D-214)" },
	{ old: "Job.counts!({})", new: "Job.counts!()", said: "Job.counts!({}) → Job.counts!() (D-214)" },
	{ old: "AudioPlayer.plugin({})", new: "AudioPlayer.plugin()", said: "AudioPlayer.plugin({}) → AudioPlayer.plugin() (D-214)" },
	{ old: "LocalStore.plugin({})", new: "LocalStore.plugin()", said: "LocalStore.plugin({}) → LocalStore.plugin() (D-214)" },
	{ old: "Vibrator.plugin({})", new: "Vibrator.plugin()", said: "Vibrator.plugin({}) → Vibrator.plugin() (D-214)" },
	{ old: "Local.loaded!({})", new: "Local.loaded!()", said: "Local.loaded!({}) → Local.loaded!() (D-214)" },
	{ old: "FeatureFlags.plugin({})", new: "FeatureFlags.plugin()", said: "FeatureFlags.plugin({}) → FeatureFlags.plugin() (D-214)" },
	{ old: "FeatureFlags.env!({})", new: "FeatureFlags.env!()", said: "FeatureFlags.env!({}) → FeatureFlags.env!() (D-214)" },
	{ old: "FeatureFlags.overrides!({})", new: "FeatureFlags.overrides!()", said: "FeatureFlags.overrides!({}) → FeatureFlags.overrides!() (D-214)" },
	{ old: "FeatureFlags.settings!({})", new: "FeatureFlags.settings!()", said: "FeatureFlags.settings!({}) → FeatureFlags.settings!() (D-214)" },
	{ old: "McpHttp.openapi({})", new: "McpHttp.openapi()", said: "McpHttp.openapi({}) → McpHttp.openapi() (D-214)" },
	{ old: "Otel.middleware({})", new: "Otel.middleware()", said: "Otel.middleware({}) → Otel.middleware() (D-214)" },
	{ old: "Mirror.empty({})", new: "Mirror.empty()", said: "Mirror.empty({}) → Mirror.empty() (D-214)" },
	{ old: "Push.keys!({})", new: "Push.keys!()", said: "Push.keys!({}) → Push.keys!() (D-214)" },
	{ old: "Push.public_key!({})", new: "Push.public_key!()", said: "Push.public_key!({}) → Push.public_key!() (D-214)" },
	{ old: "Slack.client!({})", new: "Slack.client!()", said: "Slack.client!({}) → Slack.client!() (D-214)" },
	{ old: "client_id!: |{}|", new: "client_id!: ||", said: "client_id!: |{}| … → client_id!: || … (D-214)" },
	{ old: "client_secret!: |{}|", new: "client_secret!: ||", said: "client_secret!: |{}| … → client_secret!: || … (D-214)" },
	{ old: "app_secret!: |{}|", new: "app_secret!: ||", said: "app_secret!: |{}| … → app_secret!: || … (D-214)" },
	{ old: "cookie_domain!: |{}|", new: "cookie_domain!: ||", said: "cookie_domain!: |{}| … → cookie_domain!: || … (D-214)" },
	{ old: "key!: |{}|", new: "key!: ||", said: "key!: |{}| … → key!: || … (D-214)" },
	{ old: "smtp_url!: |{}|", new: "smtp_url!: ||", said: "smtp_url!: |{}| … → smtp_url!: || … (D-214)" },
	{ old: "headers!: |{}|", new: "headers!: ||", said: "headers!: |{}| … → headers!: || … (D-214)" },
	{ old: "keys!: |{}|", new: "keys!: ||", said: "keys!: |{}| … → keys!: || … (D-214)" },
	{ old: "bot_token!: |{}|", new: "bot_token!: ||", said: "bot_token!: |{}| … → bot_token!: || … (D-214)" },
	{ old: "app_token!: |{}|", new: "app_token!: ||", said: "app_token!: |{}| … → app_token!: || … (D-214)" },
	{ old: "signing_secret!: |{}|", new: "signing_secret!: ||", said: "signing_secret!: |{}| … → signing_secret!: || … (D-214)" },
	{ old: "secret_key!: |{}|", new: "secret_key!: ||", said: "secret_key!: |{}| … → secret_key!: || … (D-214)" },
	{ old: "webhook_secret!: |{}|", new: "webhook_secret!: ||", said: "webhook_secret!: |{}| … → webhook_secret!: || … (D-214)" },
	{ old: "name = |{}| \"", new: "name = || \"", said: "name = |{}| \"…\" → name = || \"…\" (D-214)" },
	{ old: "Middleware.when(Server.changes, ", new: "Middleware.when(|request, _| Server.changes(request), ", said: "Middleware.when(Server.changes, …) → Middleware.when(|request, _| Server.changes(request), …) (D-208)" },
	{ old: "Guard.rate_limit_with(", new: "Guard.rate_limit(", said: "Guard.rate_limit_with(…) → Guard.rate_limit(…) (D-210)" },
	{ old: "PostHog.capture!(\"", new: "PostHog.capture!(Nobody, \"", said: "PostHog.capture!(\"…\", …) → PostHog.capture!(Nobody, \"…\", …) (D-210)" },
	{ old: "PostHog.errors_route!(request)", new: "PostHog.errors_route!(request, Nobody)", said: "PostHog.errors_route!(request) → PostHog.errors_route!(request, Nobody) (D-210)" },
	{ old: "Push.subscribe_route!(request, \"\")", new: "Push.subscribe_route!(request, Nobody)", said: "Push.subscribe_route!(request, \"\") → Push.subscribe_route!(request, Nobody) (D-210)" },
	{ old: "Push.unsubscribe_route!(request, \"\")", new: "Push.unsubscribe_route!(request, Nobody)", said: "Push.unsubscribe_route!(request, \"\") → Push.unsubscribe_route!(request, Nobody) (D-210)" },
]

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

## Whether the module imports `name` of the package in `folder` as itself (`import pf.Server`, or
## with `exposing […]`).
imports_plainly : Module, Str, Str -> Bool
imports_plainly = |mod, folder, name| imported_as(mod.lines.map(|line| line.text), called_in(mod.reading.shorthands, folder), name).contains(name)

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

## Whether `text` is an accessor or a value named whole (`count!`, `props.open!`, `done`): something
## `name()` calls as `latest!(name)` read it.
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

## Whether an import statement imports an app's own module called `name` (`import Http`,
## `import ../Http`, with `as` or `exposing` after it).
imports_own : Str, Str -> Bool
imports_own = |statement, name| {
	path = statement.drop_prefix("import ").split_on(" ").first() ?? ""
	path == name or path.ends_with("/${name}")
}

## The edit that deletes an import statement, with its line's end.
delete_import : Module, { from : U64, to : U64, text : Str }, Str -> Edit
delete_import = |mod, statement, said| { from: statement.from, to: if (statement.to < mod.raw.len()) statement.to + 1 else statement.to, text: "", said }

## The edit that adds `import <what>` after the module's last import (at its start when it has none).
add_import : Module, Str, Str -> Edit
add_import = |mod, what, said|
	match imports_of(mod).last() {
		Ok(last) if last.to < mod.raw.len() => { from: last.to + 1, to: last.to + 1, text: "import ${what}\n", said }
		Ok(last) => { from: last.to, to: last.to, text: "\nimport ${what}", said }
		Err(_) => { from: 0, to: 0, text: "import ${what}\n", said }
	}

## The edit that replaces the name at `at` (`old`, as `names_at` found it) with `new`.
rename_at : U64, Str, Str, Str -> Edit
rename_at = |at, old, new, said| { from: at, to: at + old.to_utf8().len(), text: new, said }

# ---- the rewrites ----

## `Log.line!(message)` → `Log.info!(message, {})` (D-170), `log` being what the module calls pf.Log.
log_lines : Module, Str -> List(Edit)
log_lines = |mod, log| {
	call = "${log}.line!"
	names_at(mod.code, "${call}(").join_map(
		|at| {
			open = at + call.to_utf8().len()
			match call_at(mod.code, open) {
				Some({ args: [message], close: _ }) => [
					{ from: at + log.to_utf8().len() + 1, to: open, text: "info!", said: "${log}.line!(…) → ${log}.info!(…, {}) (D-170)" },
					{ from: message.to, to: message.to, text: ", {}", said: "" },
				]
				_ => []
			}
		},
	)
}

## `Server.without_cookie(answer, name)` → `Server.clear_cookie(answer, name, Server.cookie_defaults)`
## (D-170).
without_cookies : Module -> List(Edit)
without_cookies = |mod|
	names_at(mod.code, "Server.without_cookie(").join_map(
		|at| {
			open = at + "Server.without_cookie".to_utf8().len()
			match call_at(mod.code, open) {
				Some({ args: [_, name], close: _ }) => [
					{ from: at + 7, to: open, text: "clear_cookie", said: "Server.without_cookie(…) → Server.clear_cookie(…, Server.cookie_defaults) (D-170)" },
					{ from: name.to, to: name.to, text: ", Server.cookie_defaults", said: "" },
				]
				_ => []
			}
		},
	)

## `Html.flag(name, is_on)` → `Html.attr(name, is_on)`, and `Html.flag_of(name, || is_on)` (or
## `Html.flag_of(name, on!)`) → `Html.attr_of(name, || Html.attr_value(is_on))` (D-180).
html_flags : Module -> List(Edit)
html_flags = |mod| {
	flags_made = names_at(mod.code, "Html.flag(").join_map(
		|at|
			match call_at(mod.code, at + 9) {
				Some({ args: [_, _], close: _ }) => [{ from: at + 5, to: at + 9, text: "attr", said: "Html.flag(…) → Html.attr(…) (D-180)" }]
				_ => []
			},
	)
	computed = names_at(mod.code, "Html.flag_of(").join_map(
		|at|
			match call_at(mod.code, at + 12) {
				Some({ args: [_, compute], close: _ }) => {
					written = text_of(mod.raw, compute)
					value =
						if written.starts_with("||") {
							Some(Text.trim(written.drop_prefix("||")))
						} else if is_named(written) {
							Some("${written}()")
						} else {
							None
						}
					match value {
						Some(is_on) => [
							{ from: at + 5, to: at + 12, text: "attr_of", said: "Html.flag_of(…) → Html.attr_of(…, || Html.attr_value(…)) (D-180)" },
							{ from: compute.from, to: compute.to, text: "|| Html.attr_value(${is_on})", said: "" },
						]
						None => []
					}
				}
				_ => []
			},
	)
	flags_made.concat(computed)
}

## `latest!(read!)` → `read!()` (D-171), `Solid.latest!(…)` and `latest!` imported from pf.Solid
## (the import then without it), when each is given an accessor named whole.
latests : Module -> List(Edit)
latests = |mod| {
	said = "latest!(read!) → read!() (D-171)"
	call = |at, length|
		match call_at(mod.code, at + length) {
			Some({ args: [given], close }) if is_named(text_of(mod.raw, given)) => Some({ from: at, to: close + 1, text: "${text_of(mod.raw, given)}()", said })
			_ => None
		}
	qualified =
		if imports_plainly(mod, "pf", "Solid") {
			names_at(mod.code, "Solid.latest!(").join_map(
				|at|
					match call(at, 13) {
						Some(edit) => [edit]
						None => []
					},
			)
		} else {
			[]
		}
	# `import pf.Solid exposing [… latest! …]`, and every bare `latest!` but there a call to rewrite.
	solids = called_in(mod.reading.shorthands, "pf").map(|pf| "import ${pf}.Solid exposing [")
	listing = imports_of(mod).find_first(|statement| solids.any(|start| statement.text.starts_with(start)))
	bare =
		match listing {
			Ok(statement) => {
				open = Text.index_of_byte(mod.code, '[', statement.from) ?? statement.from
				match close_of(mod.code, open) {
					Some(close) => {
						items = items_of(mod.code, open, close)
						match items.find_first_index(|item| text_of(mod.code, item) == "latest!") {
							Ok(index) => {
								uses = names_at(mod.code, "latest!").keep_if(|at| at < statement.from or at >= statement.to)
								calls = uses.map(|at| if (Text.at(mod.code, at + 7) == '(') call(at, 7) else None)
								if calls.all(|each| each != None) {
									item = items.get(index) ?? { from: 0, to: 0 }
									others = names_at(mod.code, "Solid.").keep_if(|at| !Text.starts_with_at(mod.code, "Solid.latest!(".to_utf8(), at))
									removed =
										if items.len() == 1 and others.is_empty() {
											delete_import(mod, statement, said)
										} else if items.len() == 1 {
											{ from: Text.index_of(mod.code, " exposing".to_utf8(), statement.from) ?? open, to: close + 1, text: "", said }
										} else if index + 1 < items.len() {
											{ from: item.from, to: (items.get(index + 1) ?? item).from, text: "", said }
										} else {
											{ from: (items.get(index - 1) ?? item).to, to: item.to, text: "", said }
										}
									calls.join_map(
										|each|
											match each {
												Some(edit) => [edit]
												None => []
											},
									).append(removed)
								} else {
									[]
								}
							}
							Err(_) => []
						}
					}
					None => []
				}
			}
			Err(_) => []
		}
	# A plain `import pf.Solid` that only the calls rewritten used.
	unused =
		if qualified.is_empty() or !names_at(mod.code, "Solid.").all(|at| Text.starts_with_at(mod.code, "Solid.latest!(".to_utf8(), at)) {
			[]
		} else {
			imports_of(mod).keep_if(|statement| called_in(mod.reading.shorthands, "pf").any(|pf| statement.text == "import ${pf}.Solid")).map(|statement| delete_import(mod, statement, ""))
		}
	qualified.concat(bare).concat(unused)
}

## `Api.get_x({}).with_query("days=7")` → `.with_query([{ name: "days", value: "7" }])` (D-216),
## for a query of letters, digits and `-._~` alone (encoded as it was), and
## `.with_query(Search.text(pairs))` → `.with_query(pairs)` (D-171).
with_queries : Module -> List(Edit)
with_queries = |mod| {
	said = "with_query(text) → with_query([{ name, value }]) (D-171)"
	plain = |b| Text.is_alnum(b) or b == '-' or b == '.' or b == '_' or b == '~'
	literal = names_at(mod.code, "}).with_query(\"").join_map(
		|at| {
			open = at + 13
			match call_at(mod.code, open) {
				Some({ args: [given], close: _ }) => {
					written = text_of(mod.raw, given)
					inner = written.drop_prefix("\"").drop_suffix("\"")
					pairs = inner.split_on("&").map(|pair| pair.split_on("="))
					fine = written.starts_with("\"") and written.ends_with("\"") and !inner.is_empty() and pairs.all(|parts| parts.len() == 2 and parts.all(|part| Text.all_of(part, plain) or part.is_empty()) and (parts.first() ?? "") != "")
					if fine {
						[{ from: given.from, to: given.to, text: "[${Str.join_with(pairs.map(|parts| "{ name: \"${parts.first() ?? ""}\", value: \"${parts.get(1) ?? ""}\" }"), ", ")}]", said }]
					} else {
						[]
					}
				}
				_ => []
			}
		},
	)
	searched =
		if imports_plainly(mod, "pf", "Search") {
			method_at(mod.code, ".with_query(Search.text(").join_map(
				|at| {
					open = at + 11
					inner = at + 23
					match (call_at(mod.code, open), close_of(mod.code, inner)) {
						(Some({ args: [only], close }), Some(inner_close)) if only.to == inner_close + 1 and inner_close + 1 == close => [
							{ from: open + 1, to: inner + 1, text: "", said },
							{ from: inner_close, to: inner_close + 1, text: "", said: "" },
						]
						_ => []
					}
				},
			)
		} else {
			[]
		}
	literal.concat(searched)
}

## Each place `word` is in `code`, wherever (a method's call, `.with_query(`).
method_at : List(U8), Str -> List(U64)
method_at = |code, word| {
	wanted = word.to_utf8()
	var $found = []
	var $i = 0
	while $i + wanted.len() <= code.len() {
		if Text.starts_with_at(code, wanted, $i) {
			$found = $found.append($i)
			$i = $i + wanted.len()
		} else {
			$i = $i + 1
		}
	}
	$found
}

## `import pf.HttpResponse` → `import pf.Http` (or nothing, where the module imports it already),
## and `HttpResponse` → `Http.Response` (D-170).
http_responses : Module -> List(Edit)
http_responses = |mod| {
	said = "HttpResponse → Http.Response (D-170)"
	pfs = called_in(mod.reading.shorthands, "pf")
	statements = imports_of(mod)
	own_http = statements.any(|statement| imports_own(statement.text, "Http"))
	match statements.find_first(|statement| pfs.any(|pf| statement.text == "import ${pf}.HttpResponse")) {
		Ok(old) if !own_http => {
			http = imported_as(mod.lines.map(|line| line.text), pfs, "Http")
			import_edit =
				if http.is_empty() {
					at = Text.index_of(mod.code, "HttpResponse".to_utf8(), old.from) ?? old.from
					{ from: at, to: at + 12, text: "Http", said }
				} else {
					delete_import(mod, old, said)
				}
			named = http.first() ?? "Http"
			uses = names_at(mod.code, "HttpResponse").keep_if(|at| at < old.from or at >= old.to).map(|at| rename_at(at, "HttpResponse", "${named}.Response", said))
			uses.append(import_edit)
		}
		_ => []
	}
}

## `import forms.Date` and `import intl.Date` → `import time.Date`, their calls renamed (D-176):
## only in a module whose every use of the old `Date` has a new name or the same, which names
## neither old error (`NotDate`, `BadDate`) nor calls a method that may be the old `Date`'s (a
## value's `.to_str()` may be a number's or a day's).
dates : Module -> { edits : List(Edit), needs : List(Str) }
dates = |mod| {
	none = { edits: [], needs: [] }
	time =
		match mod.plan.time {
			Named(name) => name
			Add(add) => add.name
			Cant => return none
		}
	if mod.reading.shorthands.is_empty() {
		return none
	}
	statements = imports_of(mod)
	var $edits = []
	for origin in ["forms", "intl"] {
		renamed = if (origin == "forms") [("from_str", "from_iso_str"), ("to_str", "to_iso_str"), ("days", "to_days_since_epoch"), ("from_days", "from_days_since_epoch")] else [("parse_iso", "from_iso_str"), ("to_iso", "to_iso_str"), ("to_days", "to_days_since_epoch"), ("from_days", "from_days_since_epoch"), ("is_leap_year", "is_leap")]
		same = if (origin == "forms") ["days_between", "is_eq", "parser_for", "encoder_for"] else ["ymd", "weekday", "add_days", "add_months", "days_between", "days_in_month", "is_eq"]
		changed = if (origin == "forms") ["year", "month", "day", "is_before", "is_after"] else ["of_millis"]
		error = if (origin == "forms") "NotDate" else "BadDate"
		for short in called_in(mod.reading.shorthands, origin) {
			match statements.find_first(|statement| statement.text == "import ${short}.Date") {
				Ok(old) => {
					members = names_at(mod.code, "Date.").map(|at| { at, member: Text.cut(mod.code, at + 5, Text.run_end(mod.code, at + 5, Text.is_word)) })
					known = members.all(|each| renamed.any(|(from, _)| from == each.member) or same.contains(each.member))
					# A method's call on a value (`d.to_str()`): a name before the dot that isn't a module's.
					methods = renamed.map(|(from, _)| from).concat(changed).any(
						|name|
							method_at(mod.code, ".${name}(").any(
								|at| {
									receiver = Text.cut(mod.code, word_start(mod.code, at), at)
									receiver != "Date" and !Text.is_upper(Text.at(receiver.to_utf8(), 0))
								},
							),
					)
					errors = !names_at(mod.code, error).is_empty()
					if known and !methods and !errors {
						short_at = Text.index_of(mod.code, "${short}.Date".to_utf8(), old.from) ?? old.from
						kept = statements.any(|statement| statement.text == "import ${time}.Date")
						$edits = $edits.append(if (kept) delete_import(mod, old, "import ${short}.Date → import ${time}.Date (D-176)") else { from: short_at, to: short_at + short.to_utf8().len(), text: time, said: "import ${short}.Date → import ${time}.Date (D-176)" })
						for each in members {
							match renamed.find_first(|(from, _)| from == each.member) {
								Ok((from, to)) => {
									$edits = $edits.append({ from: each.at + 5, to: each.at + 5 + from.to_utf8().len(), text: to, said: "Date.${from} → Date.${to} (D-176)" })
								}
								Err(_) => {}
							}
						}
					}
				}
				Err(_) => {}
			}
		}
	}
	{ edits: $edits, needs: if ($edits.is_empty()) [] else ["time"] }
}

## Where the name that ends at `end` in `code` starts.
word_start : List(U8), U64 -> U64
word_start = |code, end| {
	var $start = end
	while $start > 0 and Text.is_word(Text.at(code, $start - 1)) {
		$start = $start - 1
	}
	$start
}

## guard's `Flag`, `Flags` and `Flagged` → flags' (`import flags.Flag`), `import guard.FlagStore` →
## `import flags.FeatureFlags` with `FlagStore.` → `FeatureFlags.`, and `Guard.feature(` →
## `FeatureFlags.required(`, `Guard.maintenance(` → `FeatureFlags.maintenance(` (D-177), importing
## FeatureFlags where the module doesn't, and no longer importing Guard where nothing else uses it.
flags : Module -> { edits : List(Edit), needs : List(Str) }
flags = |mod| {
	none = { edits: [], needs: [] }
	target =
		match mod.plan.flags {
			Named(name) => name
			Add(add) => add.name
			Cant => return none
		}
	if mod.reading.shorthands.is_empty() {
		return none
	}
	statements = imports_of(mod)
	guards = called_in(mod.reading.shorthands, "guard")
	moved = "in packages/flags (D-177)"
	var $edits = []
	var $featured = statements.any(|statement| statement.text == "import ${target}.FeatureFlags")
	for statement in statements {
		for guard in guards {
			for name in ["Flag", "Flags", "Flagged"] {
				if statement.text == "import ${guard}.${name}" {
					said = "import ${guard}.${name} → import ${target}.${name} (D-177)"
					if statements.any(|other| other.text == "import ${target}.${name}") {
						$edits = $edits.append(delete_import(mod, statement, said))
					} else {
						at = Text.index_of(mod.code, "${guard}.${name}".to_utf8(), statement.from) ?? statement.from
						$edits = $edits.append({ from: at, to: at + guard.to_utf8().len(), text: target, said })
					}
				}
			}
			if statement.text == "import ${guard}.FlagStore" {
				said = "FlagStore → FeatureFlags, ${moved}; overrides set in guard_flags start again (D-177 says how to copy them)"
				if $featured {
					$edits = $edits.append(delete_import(mod, statement, said))
				} else {
					at = Text.index_of(mod.code, "${guard}.FlagStore".to_utf8(), statement.from) ?? statement.from
					$edits = $edits.append({ from: at, to: at + "${guard}.FlagStore".to_utf8().len(), text: "${target}.FeatureFlags", said })
					$featured = Bool.True
				}
				for at in names_at(mod.code, "FlagStore.") {
					# Its plugin takes no arguments now (D-214): moved at once, as one edit.
					$edits = $edits.append(if (Text.starts_with_at(mod.code, "FlagStore.plugin({})".to_utf8(), at)) rename_at(at, "FlagStore.plugin({})", "FeatureFlags.plugin()", "") else rename_at(at, "FlagStore", "FeatureFlags", ""))
				}
			}
		}
	}
	for guard in mod.names.guard {
		calls = names_at(mod.code, "${guard}.feature(").map(|at| rename_at(at, "${guard}.feature", "FeatureFlags.required", "${guard}.feature(…) → FeatureFlags.required(…), ${moved}"))
			.concat(names_at(mod.code, "${guard}.maintenance(").map(|at| rename_at(at, "${guard}.maintenance", "FeatureFlags.maintenance", "${guard}.maintenance(…) → FeatureFlags.maintenance(…), ${moved}")))
		if !calls.is_empty() {
			$edits = $edits.concat(calls)
			if !$featured {
				$edits = $edits.append(add_import(mod, "${target}.FeatureFlags", ""))
				$featured = Bool.True
			}
			others = names_at(mod.code, "${guard}.").keep_if(|at| !calls.any(|edit| edit.from == at))
			if others.is_empty() {
				for statement in statements {
					if guards.any(|short| statement.text == "import ${short}.Guard" and guard == "Guard" or statement.text == "import ${short}.Guard as ${guard}") {
						$edits = $edits.append(delete_import(mod, statement, ""))
					}
				}
			}
		}
	}
	{ edits: $edits, needs: if ($edits.is_empty()) [] else ["flags"] }
}

## `import audio.Audio` → `import device.Audio`, and so for packages/vibrate's and packages/local's
## modules (D-177), as the header names packages/device (`Retired.fixed_header` renames it there);
## its `Local` is `Storage` now, and `LocalStore` `BrowserStorage` (D-270), with their uses.
device_imports : Module -> { edits : List(Edit), needs : List(Str) }
device_imports = |mod| {
	target =
		match mod.plan.device {
			Named(name) => name
			Add(add) => add.name
			Cant => return { edits: [], needs: [] }
		}
	olds = called_in(mod.reading.shorthands, "audio").map(|short| { short, modules: ["Audio", "AudioPlayer"] })
		.concat(called_in(mod.reading.shorthands, "vibrate").map(|short| { short, modules: ["Vibrate", "Vibrator"] }))
		.concat(["local", "device"].join_map(|folder| called_in(mod.reading.shorthands, folder)).map(|short| { short, modules: ["Local", "LocalStore"] }))
	var $edits = []
	for old in olds {
		for name in old.modules {
			(now, by) =
				match name {
					"Local" => ("Storage", "D-270")
					"LocalStore" => ("BrowserStorage", "D-270")
					_ => (name, "D-177")
				}
			$edits = $edits.concat(moved_module(mod, { short: old.short, name }, { short: target, name: now }, by))
		}
	}
	{ edits: $edits, needs: if ($edits.is_empty()) [] else ["device"] }
}

## `import storage.Storage` → `import file_storage.FileStorage`, with its uses (D-270), as the header
## names packages/file-storage (`Retired.fixed_header` renames it there).
file_storage : Module -> { edits : List(Edit), needs : List(Str) }
file_storage = |mod| {
	target =
		match mod.plan.file_storage {
			Named(name) => name
			Add(add) => add.name
			Cant => return { edits: [], needs: [] }
		}
	edits = called_in(mod.reading.shorthands, "storage").join_map(|short| moved_module(mod, { short, name: "Storage" }, { short: target, name: "FileStorage" }, "D-270"))
	{ edits, needs: if (edits.is_empty()) [] else ["file-storage"] }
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

## The records whose fields are options of `call` (`Stripe.plugin(`): each one written in its call
## (`Stripe.plugin({ … })`), and each bound at a line's start to a name the call is given whole: the
## spans of their braces.
records_of : Module, Str -> List({ open : U64, close : U64 })
records_of = |mod, call| {
	braced = |open|
		match close_of(mod.code, open) {
			Some(close) => [{ open, close }]
			None => []
		}
	written = names_at(mod.code, call).join_map(
		|at| {
			brace = Text.skip_space(mod.code, at + call.to_utf8().len())
			if (Text.at(mod.code, brace) == '{') braced(brace) else []
		},
	)
	known = openers(called_in(mod.reading.shorthands, "pf")).keep_if(|opener| opener.call == call)
	bound = bound_openers(mod.lines.map(|line| line.text), known).join_map(
		|opener|
			mod.lines.keep_if(|line| line.text.starts_with(opener.start)).join_map(|line| braced(line.from + opener.start.to_utf8().len() - 1)),
	)
	written.concat(bound)
}

## A record's field named `name` (`name: value`), as an item of its braces: its span and its value's.
fields_named : Module, { open : U64, close : U64 }, Str -> List({ item : { from : U64, to : U64 }, value : { from : U64, to : U64 }, index : U64, count : U64 })
fields_named = |mod, record, name| {
	items = items_of(mod.code, record.open, record.close)
	items.map_with_index(|item, index| { item, index }).join_map(
		|{ item, index }| {
			colon = Text.skip_space(mod.code, item.from + name.to_utf8().len())
			if Text.starts_with_at(mod.code, name.to_utf8(), item.from) and Text.at(mod.code, colon) == ':' and colon < item.to {
				[{ item, value: trimmed(mod.code, { from: colon + 1, to: item.to }), index, count: items.len() }]
			} else {
				[]
			}
		},
	)
}

## The edit that takes an item out of the items between `open` and `close`, with its comma.
without_item : Module, { open : U64, close : U64 }, { item : { from : U64, to : U64 }, value : { from : U64, to : U64 }, index : U64, count : U64 }, Str -> Edit
without_item = |mod, record, field, said| {
	items = items_of(mod.code, record.open, record.close)
	if field.count == 1 {
		{ from: record.open + 1, to: record.close, text: "", said }
	} else if field.index + 1 < field.count {
		{ from: field.item.from, to: (items.get(field.index + 1) ?? field.item).from, text: "", said }
	} else {
		{ from: (items.get(field.index - 1) ?? field.item).to, to: field.item.to, text: "", said }
	}
}

## `Stripe.plugin`'s `webhook_at` goes (D-177): the webhook is the app's route file.
webhooks : Module -> List(Edit)
webhooks = |mod|
	records_of(mod, "Stripe.plugin(").join_map(
		|record| fields_named(mod, record, "webhook_at").map(|field| without_item(mod, record, field, "Stripe.plugin's webhook_at goes (D-177)")),
	)

## A model packages/ai's calls name by its API name, as its family's tag (D-193): only the names
## each tag stands for now (`"claude-sonnet-5-5"` → `Sonnet`), and `""` → `Default`; an older
## version is a choice to make, and stays the rule's message.
ai_models : Module -> List(Edit)
ai_models = |mod|
	ai_calls.join_map(
		|call|
			records_of(mod, call).join_map(
				|record|
					fields_named(mod, record, "model").join_map(
						|field| {
							was = text_of(mod.raw, field.value)
							tag =
								match was {
									"\"claude-opus-5-5\"" => "Opus"
									"\"claude-sonnet-5-5\"" => "Sonnet"
									"\"claude-haiku-5-5\"" => "Haiku"
									"\"claude-fable-5-2\"" => "Fable"
									"\"\"" => "Default"
									_ => ""
								}
							if (tag.is_empty()) [] else [{ from: field.value.from, to: field.value.to, text: tag, said: "model: ${was} → model: ${tag} (D-193)" }]
						},
					),
			),
	)

## A provider's `client_id_env: "ACME_ID"` → `client_id!: |{}| Env.var!("ACME_ID") ?? ""`, and so
## its `client_secret_env` (D-177), importing pf.Env where the module doesn't.
client_ids : Module -> List(Edit)
client_ids = |mod| {
	pfs = called_in(mod.reading.shorthands, "pf")
	statements = imports_of(mod)
	if statements.any(|statement| imports_own(statement.text, "Env")) {
		return []
	}
	given = imported_as(mod.lines.map(|line| line.text), pfs, "Env")
	env = given.first() ?? "Env"
	spread = ["..Auth.google", "..Auth.github", "..Auth.oidc"].join_map(
		|start|
			names_at(mod.code, start).join_map(
				|at|
					match enclosing_open(mod.code, at) {
						Some(open) if Text.at(mod.code, open) == '{' =>
							match close_of(mod.code, open) {
								Some(close) => [{ open, close }]
								None => []
							}
						_ => []
					},
			),
	)
	records = records_of(mod, "Auth.oidc(").concat(spread)
	edits = records.join_map(
		|record|
			[("client_id_env", "client_id!"), ("client_secret_env", "client_secret!")].join_map(
				|(old, new)|
					fields_named(mod, record, old).map(|field| { from: field.item.from, to: field.item.to, text: "${new}: || ${env}.var!(${text_of(mod.raw, field.value)}) ?? \"\"", said: "${old}: … → ${new}: || ${env}.var!(…) ?? \"\" (D-177)" }),
			),
	)
	if edits.is_empty() or !given.is_empty() {
		edits
	} else {
		edits.append(add_import(mod, "${pfs.first() ?? "pf"}.Env", ""))
	}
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
## at a time where it stops at each: `name?={…}` → `name={…}` (D-180; not for an attribute that takes
## its state spelled out, `aria-pressed`, where a `Bool` isn't what it takes), `{=…}` → `{…}`
## (D-169), a list of pairs given to drag:data (D-216), and `key??={…}` and a component's
## `name??={…}` → `={…}`, which they were (D-248). It stops at the first refusal that has none.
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
				dropped = |drop, count, said| Some({ edits: [{ from: drop, to: drop + count, text: "", said }], said })
				gone =
					if problem.reason.starts_with("{=…} is gone") and Text.at(bytes, at) == '{' and Text.at(bytes, at + 1) == '=' {
						dropped(at + 1, 1, "{=…} → {…} (D-169)")
					} else if problem.reason.starts_with("key is never left out") and Text.starts_with_at(bytes, "key??={".to_utf8(), at) {
						dropped(at + 3, 2, "key??={…} → key={…} (D-248)")
					} else if problem.reason.starts_with("drag:data takes { type, value } records now") and Text.starts_with_at(bytes, "drag:data={".to_utf8(), at) {
						# The list from its `[` on, read as code: each pair a `{ type, value }`.
						open = Text.skip_space(bytes, at + 11)
						rest = Text.slice(bytes, open, bytes.len())
						edits = listed_pairs(RocLex.blank(rest, []), rest, 0, "type").map(|edit| { ..edit, from: edit.from + open, to: edit.to + open })
						if (edits.is_empty()) None else Some({ edits, said: "drag:data={[(type, value)]} → drag:data={[{ type, value }]} (D-216)" })
					} else {
						match (problem.reason.split_first(" is a prop of <"), problem.reason.split_first("?= is gone")) {
							(Ok({ before: name, after: _ }), _) if Text.starts_with_at(bytes, "${name}??={".to_utf8(), at) =>
								dropped(at + name.to_utf8().len(), 2, "${name}??={…} → ${name}={…} (D-248)")
							(_, Ok({ before: name, after: _ })) if !Transpile.spelled_out(name) and Text.starts_with_at(bytes, "${name}?={".to_utf8(), at) =>
								dropped(at + name.to_utf8().len(), 1, "${name}?={…} → ${name}={…} (D-180)")
							_ => None
						}
					}
				match gone {
					Some(found) => {
						$text = apply(bytes, found.edits).text
						change = { line: problem.line, said: found.said }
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
roc = { rocx: Bool.False, shorthands: [], api: [] }

expect Retired.problems("import pf.OpenApi\n\nx = 1\n", roc).map(|found| found.line) == [1]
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
expect Retired.problems("## Was pf.OpenApi: import pf.OpenApi\n", roc).is_empty()
expect Retired.problems("program = {\n\tlogs: { format: Auto },\n}\n", roc).map(|found| found.line) == [2]
expect Retired.problems("import pf.Log\n\nLog.line!(\"hi\")\n", roc).map(|found| found.line) == [3]
# An app's own module called Log is its own.
expect Retired.problems("import Log\n\nLog.line!(\"hi\")\n", roc).is_empty()
expect Retired.problems("import pf.Db\n\nlite = Db.backend!({}) == Sqlite\n", roc).map(|found| found.line) == [3]
expect Retired.problems("import pf.Kv\n\nx = Kv.swap!(key, was, now, {})\n", roc).map(|found| found.line) == [3]
# An actor method's type with the key and the state in it (before D-237), and as it is written now.
expect Retired.problems("import pf.Actor\n\nCarts := [].{\n\tMethod(input, reply) : Actor.Method(Carts, {}, Str, { items : List(Str) }, input, reply)\n\tclear : Actor.Method(Carts, {}, {}, {})\n}\n", roc).map(|found| found.line) == [4]
expect Retired.problems("import jobs.Job\n\nJobs := [].{\n\ta = Job.define(\"a\", |_, {}| Ok({}))\n\tb = Job.define({ name: \"b\" }, |_, {}| Ok({}))\n\tc = Job.define_with(\"c\", { attempts: 1 }, |_, {}| Ok({}))\n}\n", roc).map(|found| found.line) == [4, 6]
expect Retired.problems("import jobs.Job\n\nx = Job.cancel!(\"k\")\ny = Job.cancel!(Key(k))\nz = Job.move!(Id(1), Now)\nw = Job.move!(key, Now)\n", roc).map(|found| found.line) == [3, 6]
expect Retired.problems("import jobs.Job\n\nx = Job.cancel_id!(1)\ny = Job.run_now!(2)\nz = Cron.run_now!(\"n\")\n", roc).map(|found| found.line) == [3, 4, 5]
expect Retired.problems("import auth.Auth\n\nrespond! = |{ request, .. }| Auth.link_route!(request, Accounts.admit!)\nout! = |{ request, .. }| Auth.code_route!(request)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("import pf.Kv\n\nx = Kv.update!(key, 0, |n| Ok({ value: n + 1, out: n }), {})\n", roc).is_empty()
expect Retired.problems("answer = Server.without_cookie(given, \"session\")\n", roc).len() == 1
expect Retired.problems("x = Html.void(\"input\", [Html.flag(\"checked\", on), Html.flag_of(\"disabled\", || busy!())])\n", roc).len() == 1
expect Retired.problems("x = Html.attr(\"checked\", on)\ny = Html.flagged(1)\n", roc).is_empty()
expect Retired.problems("x = Html.element(\"i\", [Html.on_frame(tick!)], [])\n", roc).len() == 1
expect Retired.problems("on_frame!(tick!)\ncreate_effect!(moving!, |on| if on { on_frame!(tick!) })\n", roc).is_empty()
expect Retired.problems("on_frame_with!(tick!, { running: moving! })\nset_interval_with!(9, tick!, { running: on! })\n", roc).map(|found| found.line) == [1, 2]
expect Retired.problems("(t!, set_t!) = create_signal_with!(Stopped, { equals: |a, b| a.id == b.id })\n", roc).len() == 1
expect fix("(t!, set_t!) = create_signal_with!(Stopped, { equals: |_, _| Bool.False })\nx = leave.retry!(Bool.True)\ny = leave.retry!(Bool.False)\n") == "(t!, set_t!) = create_signal_with!(Stopped, { equals: Never })\nx = leave.retry!(Force)\ny = leave.retry!(AskAgain)\n"
expect Retired.problems("(t!, set_t!) = create_signal_with!(Stopped, { equals: Never })\nleave.retry!(Force)\n", roc).is_empty()
expect Retired.problems("import pf.Errored\n\ns = Errored.status_of(why)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("a = Server.response(200, [], \"\")\nb = Server.bytes(\n\t200, [], png)\nc = Server.response({ status: 204 })\nd = Server.response(\n\t{ body: Text(t) },\n)\n", roc).map(|found| found.line) == [1, 2]
expect fix("import pf.Server\n\na = Server.response(200, [{ name: \"x\", value: \"y\" }], \"hi\")\nb = Server.bytes(404, [], png)\n") == "import pf.Server\n\na = Server.response({ status: 200, headers: [{ name: \"x\", value: \"y\" }], body: Text(\"hi\") })\nb = Server.response({ status: 404, headers: [], body: Bytes(png) })\n"
expect Retired.problems("x = if (request.method == \"POST\") a else b\n", roc).len() == 1
# An app's own request whose method is no HTTP method's (JSON-RPC's) is its own.
expect Retired.problems("x = if (request.method == \"initialize\") a else b\n", roc).is_empty()
expect fix("x = if (request.method == \"POST\") a else b\ny = request.method != \"GET\"\nz = request.method == \"PROPFIND\"\nn = Endpoint.not_allowed(request, [\"POST\"])\n") == "x = if (request.method == Post) a else b\ny = request.method != Get\nz = request.method == \"PROPFIND\"\nn = Endpoint.not_allowed(request, [Post])\n"
expect fix("w = Middleware.when(Server.changes, limit)\n") == "w = Middleware.when(|request, _| Server.changes(request), limit)\n"
expect Retired.problems("w = Middleware.when(|request, _| Server.changes(request), limit)\nx = request.method == Post\nn = Endpoint.not_allowed(request, [Post])\n", roc).is_empty()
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
expect Retired.problems("r! = create_memo!(|| Api.get_x({}).with_query(Router.location!().query).read!())\n", roc).len() == 1
expect Retired.problems("r! = create_memo!(|| stats.with_query([{ name: \"days\", value: days!() }]).read!())\n", roc).is_empty()
expect Retired.problems("import guard.FlagStore\n\nx = FlagStore.is_on!(f, who)\n", roc).map(|found| found.line) == [1, 3]
expect Retired.problems("import guard.Guard\n\nm = Guard.feature(Features.beta, who)\n", roc).len() == 1
expect Retired.problems("plugins: [Ai.plugin({ model: \"x\", key: k })]\n", roc).len() == 2
expect Retired.problems("plugins: [Ai.plugin({ key!: || Vault.key!() })]\n", roc).is_empty()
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
expect Retired.problems("plugins: [\n\tAi.plugin({\n\t\tmodel: \"x\",\n\t\tkey: k,\n\t}),\n\tSlack.plugin({\n\t\ton_message!: answer!,\n\t\tbot_token: t,\n\t}),\n]\n", roc).map(|found| found.line) == [3, 4, 8]
# A model named by a string, in a call's options or a record bound to them; a tag is the new form.
expect Retired.problems("x = Ai.ask!({ prompt: p, model: \"claude-opus-5-5\" })\n", roc).map(|found| found.line) == [1]
expect Retired.problems("request = {\n\tprompt: p,\n\tmodel: \"claude-haiku-4-5\",\n}\nx = Ai.run!(request, tools, {}, heard!)\n", roc).map(|found| found.line) == [3]
expect Retired.problems("x = Ai.ask!({ prompt: p, model: Sonnet })\nother = { model: \"m\" }\n", roc).is_empty()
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
expect Retired.problems("plugins: [Ai.plugin({\n\tmodel: \")}]\",\n\tkey: k,\n})]\n", roc).map(|found| found.line) == [2, 3]
# A header's paths are strings, read in the header alone.
expect Retired.problems("app [program] {\n\tlocal: \"../../packages/local/main.roc\",\n\tpf: platform \"x\",\n}\n\nsample = \"local: ../../packages/local/main.roc\"\n", roc).map(|found| found.line) == [2]
# In a .rocx file, markup's text and attributes' strings aren't code; its holes and attributes'
# `{…}` are.
expect {
	given = "import pf.Endpoint\n\nPage := [].{\n\tview! : {} => Html\n\tview! = |_| {\n\t\t<main title=\"Html.flag(x) and Solid.latest!(y)\">\n\t\t\t<p>import pf.Store, then Server.without_cookie(a, b)</p>\n\t\t\t<code>{\"Html.on_frame(tick!)\"}</code>\n\t\t\t<form action={Endpoint.url_of(Endpoint.with_fields(toggle, { id: 7 }))}></form>\n\t\t\t{Solid.latest!(sum!)}\n\t\t</main>\n\t}\n}\n"
	Retired.problems(given, { rocx: Bool.True, shorthands: [], api: [] }).map(|found| found.line) == [9, 10]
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
	Retired.problems(given, { rocx: Bool.False, shorthands, api: [] }).map(|found| found.line) == [1, 4, 5, 7]
}
expect Retired.problems("import store.Local\nimport local.Local\n", { rocx: Bool.False, shorthands: [{ name: "store", folder: "local" }, { name: "local", folder: "acme_local" }], api: [] }).map(|found| found.line) == [1]
# A record bound at a line's start to the name a plugin's call is given whole: its fields are the
# plugin's options. One bound inside a function, or given to no such call, is its own.
expect Retired.problems("ai_options = {\n\tmodel: \"x\",\n\tkey: k,\n}\n\nprogram = App.program({ plugins: [Ai.plugin(ai_options)] })\n", roc).map(|found| found.line) == [2, 3]
expect Retired.problems("settings = { key_env: \"ACME_SECRET\" }\nprogram = App.program({ plugins: [Auth.plugin(settings)] })\n", roc).map(|found| found.line) == [1]
expect Retired.problems("options = { key: 1 }\nother = { key: 2 }\nx = Ai.plugin(other_options)\ny = Ai.plugin({ ..options, model: m })\nplugins! = |k| {\n\tlocal = { key: k }\n\t[Ai.plugin(local)]\n}\n", roc).is_empty()

# ---- rocx check --fix: each rewrite makes the move where its rule looks, and leaves look-alikes ----

## How the expects read an app's module: its header names each package by its folder.
an_app : Retired.Reading
an_app = { rocx: Bool.False, shorthands: ["pf", "forms", "intl", "guard", "audio", "vibrate", "local", "storage"].map(|folder| { name: folder, folder }), api: [] }

## An app whose header names packages/device.
a_device_app : Retired.Reading
a_device_app = { rocx: Bool.False, shorthands: ["pf", "device"].map(|folder| { name: folder, folder }), api: [] }

## The expects' app's targets: time, flags and device added beside the packages the code comes from.
aims_all : Retired.Plan
aims_all = { time: Add({ name: "time", path: "../packages/time/main.roc" }), flags: Add({ name: "flags", path: "../packages/flags/main.roc" }), device: Add({ name: "device", path: "../packages/device/main.roc" }), file_storage: Add({ name: "file_storage", path: "../packages/file-storage/main.roc" }) }

## A module as `rocx check --fix` leaves it.
fix : Str -> Str
fix = |source| Retired.fixed(source, an_app, aims_all).text

expect fix("import pf.Log\n\nx = Log.line!(\"hi\")\ny = \"Log.line!(b)\" # Log.line!(c)\n") == "import pf.Log\n\nx = Log.info!(\"hi\", {})\ny = \"Log.line!(b)\" # Log.line!(c)\n"
expect fix("import pf.Log as L\n\nx = L.line!(\n\t\"hi\",\n)\n") == "import pf.Log as L\n\nx = L.info!(\n\t\"hi\", {},\n)\n"
# An app's own Log is its own, and two arguments are no old call.
expect fix("import Log\n\nx = Log.line!(\"hi\")\n") == "import Log\n\nx = Log.line!(\"hi\")\n"
expect fix("import pf.Log\n\nx = Log.line!(a, b)\n") == "import pf.Log\n\nx = Log.line!(a, b)\n"
expect fix("import pf.Server\n\nx = Server.without_cookie(answer, \"s\")\n") == "import pf.Server\n\nx = Server.clear_cookie(answer, \"s\", Server.cookie_defaults)\n"
expect fix("x = Server.without_cookie(answer, \"s\")\n") == "x = Server.without_cookie(answer, \"s\")\n"
expect fix("import pf.Html\n\nx = [Html.flag(\"checked\", on), Html.flag_of(\"disabled\", || busy!()), Html.flag_of(\"hidden\", gone!)]\n") == "import pf.Html\n\nx = [Html.attr(\"checked\", on), Html.attr_of(\"disabled\", || Html.attr_value(busy!())), Html.attr_of(\"hidden\", || Html.attr_value(gone!()))]\n"
# A computed value given any other way needs a closure written for it: left to the message.
expect fix("import pf.Html\n\nx = Html.flag_of(\"hidden\", pick(1))\ny = Html.flagged(2)\n") == "import pf.Html\n\nx = Html.flag_of(\"hidden\", pick(1))\ny = Html.flagged(2)\n"
expect fix("import pf.Solid exposing [create_memo!, latest!]\n\nx = latest!(sum!)\ny = Solid.latest!(props.count!)\nz = phone_latest!(1)\n") == "import pf.Solid exposing [create_memo!]\n\nx = sum!()\ny = props.count!()\nz = phone_latest!(1)\n"
expect fix("import pf.Solid exposing [latest!]\n\nx = latest!(sum!)\n") == "\nx = sum!()\n"
expect fix("import pf.Solid exposing [\n\tcreate_memo!,\n\tlatest!,\n]\n\nx = latest!(sum!)\n") == "import pf.Solid exposing [\n\tcreate_memo!,\n]\n\nx = sum!()\n"
# One use that isn't an accessor named whole keeps the import, and every bare call, as they are.
expect fix("import pf.Solid exposing [latest!]\n\nx = latest!(sum!)\ny = latest!(|| 2)\n") == "import pf.Solid exposing [latest!]\n\nx = latest!(sum!)\ny = latest!(|| 2)\n"
expect fix("x = Api.get_x({}).with_query(\"days=7&mode=all\").read!()\n") == "x = Api.get_x({}).with_query([{ name: \"days\", value: \"7\" }, { name: \"mode\", value: \"all\" }]).read!()\n"
expect fix("x = Api.get_x({}).with_query(\"q=\${q}\").read!()\ny = Api.get_y({}).with_query(\"a b=1\").read!()\n") == "x = Api.get_x({}).with_query(\"q=\${q}\").read!()\ny = Api.get_y({}).with_query(\"a b=1\").read!()\n"
expect fix("import pf.Search\n\nx = Api.get_x({}).with_query(Search.text(pairs)).read!()\n") == "import pf.Search\n\nx = Api.get_x({}).with_query(pairs).read!()\n"
expect fix("import pf.HttpResponse\n\nr : HttpResponse\nr = HttpResponse.new(200)\n") == "import pf.Http\n\nr : Http.Response\nr = Http.Response.new(200)\n"
expect fix("import pf.Http\nimport pf.HttpResponse\n\nr : HttpResponse\n") == "import pf.Http\n\nr : Http.Response\n"
expect fix("import Http\nimport pf.HttpResponse\n\nr : HttpResponse\n") == "import Http\nimport pf.HttpResponse\n\nr : HttpResponse\n"
expect fix("import ../Http\nimport pf.HttpResponse\n\nr : HttpResponse\n") == "import ../Http\nimport pf.HttpResponse\n\nr : HttpResponse\n"
expect {
	done = Retired.fixed("import forms.Date\n\nd = Date.from_str(\"2026-11-30\")\ns = Date.to_str(d)\nn = Num.to_str(1)\n", an_app, aims_all)
	done.text == "import time.Date\n\nd = Date.from_iso_str(\"2026-11-30\")\ns = Date.to_iso_str(d)\nn = Num.to_str(1)\n" and done.needs == ["time"]
}
expect fix("import intl.Date\n\nd = Date.parse_iso(text)\nw = Date.weekday(d)\n") == "import time.Date\n\nd = Date.from_iso_str(text)\nw = Date.weekday(d)\n"
# A method that may be the old Date's, a member with no new name, or the old error: left to the message.
expect fix("import forms.Date\n\ns = due.to_str()\n") == "import forms.Date\n\ns = due.to_str()\n"
expect fix("import forms.Date\n\ny = Date.year(d)\n") == "import forms.Date\n\ny = Date.year(d)\n"
expect fix("import intl.Date\n\nx = when(Date.parse_iso(t), BadDate)\n") == "import intl.Date\n\nx = when(Date.parse_iso(t), BadDate)\n"
expect fix("import forms.Date\n\nd = Date.from_str(t)\n") != "import forms.Date\n\nd = Date.from_str(t)\n"
expect Retired.fixed("import forms.Date\n\nd = Date.from_str(t)\n", an_app, { ..aims_all, time: Cant }).text == "import forms.Date\n\nd = Date.from_str(t)\n"
expect {
	done = Retired.fixed("import guard.FlagStore\nimport guard.Guard\nimport guard.Flags\n\nx = FlagStore.is_on!(f, who)\nm = Guard.feature(beta, who)\n", an_app, aims_all)
	done.text == "import flags.FeatureFlags\nimport flags.Flags\n\nx = FeatureFlags.is_on!(f, who)\nm = FeatureFlags.required(beta, who)\n" and done.needs == ["flags"]
}
expect fix("import guard.Guard\n\nm = Guard.maintenance(config)\nr = Guard.rate_limit(5)\n") == "import guard.Guard\nimport flags.FeatureFlags\n\nm = FeatureFlags.maintenance(config)\nr = Guard.rate_limit(5)\n"
expect fix("import Guard\n\nm = Guard.feature(beta)\n") == "import Guard\n\nm = Guard.feature(beta)\n"
expect fix("import audio.Audio\nimport local.LocalStore as Store\n") == "import device.Audio\nimport device.BrowserStorage as Store\n"
expect fix("plugins: [Stripe.plugin({ webhook_at: \"/stripe\" })]\n") == "plugins: [Stripe.plugin({})]\n"
expect fix("plugins: [Ai.plugin({ model: \"claude-sonnet-5-5\" })]\nx = Ai.run_with_cost!({ model: \"\", prompt: p }, tools, w, h!)\n") == "plugins: [Ai.plugin({ model: Sonnet })]\nx = Ai.run_with_cost!({ model: Default, prompt: p }, tools, w, h!)\n"
# An older version is a choice: it stays, and the rule says it.
expect fix("x = Ai.ask!({ model: \"claude-opus-4-8\" })\n") == "x = Ai.ask!({ model: \"claude-opus-4-8\" })\n"
expect fix("plugins: [\n\tStripe.plugin({\n\t\twebhook_at: \"/stripe\",\n\t\tsecret_key!: || \"k\",\n\t}),\n]\nhook = { webhook_at: 1 }\n") == "plugins: [\n\tStripe.plugin({\n\t\tsecret_key!: || \"k\",\n\t}),\n]\nhook = { webhook_at: 1 }\n"
expect fix("stripe = {\n\tlabel: \"x\",\n\twebhook_at: \"/stripe\",\n}\nplugins = [Stripe.plugin(stripe)]\n") == "stripe = {\n\tlabel: \"x\",\n}\nplugins = [Stripe.plugin(stripe)]\n"
expect fix("import pf.Html\n\nproviders = [{ ..Auth.google, client_id_env: \"ACME_ID\" }]\nsettings = { client_id_env: \"X\" }\n") == "import pf.Html\nimport pf.Env\n\nproviders = [{ ..Auth.google, client_id!: || Env.var!(\"ACME_ID\") ?? \"\" }]\nsettings = { client_id_env: \"X\" }\n"
expect fix("import pf.Env\n\nacme = Auth.oidc({ name: \"acme\", client_secret_env: secret_name })\n") == "import pf.Env\n\nacme = Auth.oidc({ name: \"acme\", client_secret!: || Env.var!(secret_name) ?? \"\" })\n"
# The rules no rewrite has, and code with nothing gone, are left as they are; a rewrite made again
# changes nothing.
expect fix("import pf.Store\n\nat = Store.of(read!)\n") == "import pf.Store\n\nat = Store.of(read!)\n"
expect fix("x = 1\n") == "x = 1\n"
expect fix("import jobs.Job\n\nJobs := [].{\n\ta = Job.define(\"a\", |_context, {}| Ok({}))\n\tc = Job.define_with(\"c\", { attempts: 1, timeout_ms: 5 }, |_context, input| run!(input))\n}\n") == "import jobs.Job\n\nJobs := [].{\n\ta = Job.define({ name: \"a\" }, |_context, {}| Ok({}))\n\tc = Job.define({ name: \"c\", attempts: 1, timeout_ms: 5 }, |_context, input| run!(input))\n}\n"
expect fix("import jobs.Job\n\nx = Job.cancel!(\"reminder:\${who}\")\ny = Job.move!(key, At(5))\nz = Job.cancel!(Id(3))\nc = Cron.run_now!(name)\n") == "import jobs.Job\n\nx = Job.cancel!(Key(\"reminder:\${who}\"))\ny = Job.move!(Key(key), At(5))\nz = Job.cancel!(Id(3))\nc = Cron.trigger!(name)\n"
expect Retired.problems("import pf.Time\n\nx = Time.now_millis!({}).to_i64_wrap()\n", roc).map(|found| found.line) == [3, 3]
expect fix("import pf.Time\n\nx = Time.now_millis!({}).to_i64_wrap() - 5\n") == "import pf.Time\n\nx = Time.now_millis!() - 5\n"
expect Retired.problems("import pf.Env\n\nx = Env.dev!({})\ny = Html.empty({})\n", roc).map(|found| found.line) == [3, 4]
expect Retired.problems("import Store\n\nx = Store.today!({})\ny = Email.plugin({})\n", roc).is_empty()
expect fix("import pf.Db\n\nx = if (Env.dev!({})) Db.engine!({}) else None\nr = Db.transaction!(|{}| run!(Time.now_millis!({})))\n") == "import pf.Db\n\nx = if (Env.dev!()) Db.engine!() else None\nr = Db.transaction!(|| run!(Time.now_millis!()))\n"
expect fix("plugins: [Auth.plugin({ app_secret!: |{}| \"s\" }), AudioPlayer.plugin({}), Email.plugin({})]\n") == "plugins: [Auth.plugin({ app_secret!: || \"s\" }), AudioPlayer.plugin(), Email.plugin({})]\n"
expect Retired.problems("import pf.Db\n\nx = Db.transaction!(\n\t|{}| {\n\t\tOk(1)\n\t},\n)\n", roc).map(|found| found.line) == [3]
expect fix("import pf.Db\n\nx = Db.transaction!(\n\t|{}| {\n\t\tOk(1)\n\t},\n)\n") == "import pf.Db\n\nx = Db.transaction!(\n\t|| {\n\t\tOk(1)\n\t},\n)\n"
expect fix("Room := [].{\n\tname = |{}| \"room\"\n}\n") == "Room := [].{\n\tname = || \"room\"\n}\n"
expect {
	once = fix("import pf.Log\nimport pf.HttpResponse\n\nx = Log.line!(\"a\")\nr : HttpResponse\n")
	once == fix(once)
}
# In a .rocx file: the transpiler's `name?={…}` and `{=…}` where it stops at them, never in markup's
# text, nor an attribute that takes its state spelled out; and the rules' rewrites in its code alone.
expect {
	page = "import pf.Html\nimport pf.Log\n\nview! = |_| {\n\tLog.line!(\"seen\")\n\t<main title=\"Log.line!(x)\">\n\t\t<p>a?={b} and Log.line!(c)</p>\n\t\t<input checked?={on!()} disabled?={busy} />\n\t\t<p>{=count!()}</p>\n\t</main>\n}\n"
	done = Retired.fixed(page, { ..an_app, rocx: Bool.True }, aims_all)
	done.text == "import pf.Html\nimport pf.Log\n\nview! = |_| {\n\tLog.info!(\"seen\", {})\n\t<main title=\"Log.line!(x)\">\n\t\t<p>a?={b} and Log.line!(c)</p>\n\t\t<input checked={on!()} disabled={busy} />\n\t\t<p>{count!()}</p>\n\t</main>\n}\n"
		and done.changes.map(|change| change.line) == [8, 8, 9, 5]
}
expect {
	page = "view! = |_| <button aria-pressed?={on} disabled?={busy} />\n"
	Retired.fixed(page, { ..an_app, rocx: Bool.True }, aims_all).text == page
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
# The header: device in place of packages/audio, vibrate and local, and a package the moved code
# needs added by the alphabet, on one line or a name a line.
expect {
	main = "app [program] { audio: \"../../packages/audio/main.roc\", forms: \"../../packages/forms/main.roc\", pf: platform \"x\", vibrate: \"../../packages/vibrate/main.roc\" }\n"
	aims = Retired.planned(main)
	done = Retired.fixed_header(main, aims, ["time"])
	aims.time == Add({ name: "time", path: "../../packages/time/main.roc" }) and aims.flags == Cant and done.text == "app [program] { device: \"../../packages/device/main.roc\", forms: \"../../packages/forms/main.roc\", pf: platform \"x\", time: \"../../packages/time/main.roc\" }\n"
}
expect {
	main = "## Acme\napp [program] {\n\tguard: \".rocx/packages/guard/main.roc\",\n\tpf: platform \".rocx/server/platform/main.roc\",\n}\n\nimport pf.Log\n"
	Retired.fixed_header(main, Retired.planned(main), ["flags"]).text == "## Acme\napp [program] {\n\tflags: \".rocx/packages/flags/main.roc\",\n\tguard: \".rocx/packages/guard/main.roc\",\n\tpf: platform \".rocx/server/platform/main.roc\",\n}\n\nimport pf.Log\n"
}
expect {
	main = "app [program] { device: \"../packages/device/main.roc\", local: \"../packages/local/main.roc\", pf: platform \"x\" }\n"
	Retired.planned(main).device == Named("device") and Retired.fixed_header(main, Retired.planned(main), []).text == "app [program] { device: \"../packages/device/main.roc\", pf: platform \"x\" }\n"
}
expect {
	main = "app [program] { crypto: \"../packages/crypto/main.roc\", pf: platform \"x\", storage: \"../packages/storage/main.roc\" }\n"
	Retired.fixed_header(main, Retired.planned(main), ["file-storage"]).text == "app [program] { crypto: \"../packages/crypto/main.roc\", file_storage: \"../packages/file-storage/main.roc\", pf: platform \"x\" }\n"
}
# packages/storage's Storage is packages/file-storage's FileStorage, and packages/device's Local is
# Storage (D-270): the import, its uses, and nothing of an app's own by either name.
expect fix("import storage.Storage\n\nput! = |b : Storage.Bucket| Storage.put!(b, \"Storage.x\", [], {}) # Storage.put!\n") == "import file_storage.FileStorage\n\nput! = |b : FileStorage.Bucket| FileStorage.put!(b, \"Storage.x\", [], {}) # Storage.put!\n"
expect fix("import storage.Storage as Files\n\nx = Files.from_url(url)\n") == "import file_storage.FileStorage as Files\n\nx = Files.from_url(url)\n"
expect fix("import Storage\n\nx = Storage.from_url(url)\n") == "import Storage\n\nx = Storage.from_url(url)\n"
expect fix("import local.Local\nimport local.LocalStore\n\nx = Local.read!(key)\ny = [LocalStore.plugin()]\n") == "import device.Storage\nimport device.BrowserStorage\n\nx = Storage.read!(key)\ny = [BrowserStorage.plugin()]\n"
expect Retired.fixed("import device.Local\n\nx = Local.read!(key)\n", a_device_app, { ..aims_all, device: Named("device") }).text == "import device.Storage\n\nx = Storage.read!(key)\n"
expect Retired.fixed("import Storage\nimport device.Local\n\nx = Local.read!(key)\n", a_device_app, { ..aims_all, device: Named("device") }).text == "import Storage\nimport device.Local\n\nx = Local.read!(key)\n"
expect Retired.problems("import device.Storage\n\nx = Storage.read!(key)\n", a_device_app).is_empty()
# A header with more than names and paths in it, or a name another package has, isn't written.
expect Retired.planned("app [program] {\n\t# the forms\n\tforms: \"../packages/forms/main.roc\",\n}\n").time == Cant
expect Retired.planned("app [program] { forms: \"../packages/forms/main.roc\", time: \"../vendor/clock/main.roc\" }\n").time == Cant
expect {
	main = "app [program] { pf: platform \"x\" }\n"
	Retired.fixed_header(main, Retired.planned(main), []).text == main
}

# D-210: packages' who asks, and one function each.
expect Retired.problems("import guard.Guard\n\na = Guard.rate_limit(\"login\", policy, key)\nb = Guard.rate_limit_with({ name, policy, key, max_keys: 5 })\nc = Guard.rate_limit({ name, policy, key })\n", roc).map(|found| found.line) == [3, 4]
expect Retired.fixed("import guard.Guard\n\nb = Guard.rate_limit_with({ name, policy, key, max_keys: 5 })\n", roc, aims_all).text == "import guard.Guard\n\nb = Guard.rate_limit({ name, policy, key, max_keys: 5 })\n"
expect Retired.problems("import posthog.PostHog\n\na = PostHog.capture_for!(id, \"x\", {})\nb = PostHog.errors_route_for!(request, id)\nc = PostHog.pageviews(|c| c.id)\nd = PostHog.middleware(|c| c.id)\ne = PostHog.middleware({ user: |c| User(c.id) })\nf = PostHog.capture!(Nobody, \"x\", {})\n", roc).map(|found| found.line) == [3, 4, 5, 6]
expect Retired.fixed("import posthog.PostHog\n\na = PostHog.capture!(\"refused\", { why })\nr = PostHog.errors_route!(request)\n", roc, aims_all).text == "import posthog.PostHog\n\na = PostHog.capture!(Nobody, \"refused\", { why })\nr = PostHog.errors_route!(request, Nobody)\n"
# An app's own PostHog is its own.
expect Retired.problems("import PostHog\n\na = PostHog.capture_for!(id, \"x\", {})\n", roc).is_empty()
expect Retired.fixed("import push.Push\n\na = Push.subscribe_route!(request, \"\")\nb = Push.unsubscribe_route!(request, \"\")\n", roc, aims_all).text == "import push.Push\n\na = Push.subscribe_route!(request, Nobody)\nb = Push.unsubscribe_route!(request, Nobody)\n"
expect Retired.problems("import push.Notification\nimport push.Options\n\nn = Notification.new(\"a\", \"b\")\no = Options.defaults\n", roc).map(|found| found.line) == [4, 5]
expect Retired.problems("import flags.FeatureFlags\n\na = FeatureFlags.set!(\"beta\", Flags.on)\nb = FeatureFlags.reset!(\"beta\")\nc = FeatureFlags.set!(Features.beta, Flags.on)\n", roc).map(|found| found.line) == [3, 4]

# D-215: an endpoint's name in Api leaves out a leading api/; only the app's old names are said,
# not a name that goes on past one (get_api_tasks_id_tags) or one that is an endpoint's now.
an_api : Retired.Reading
an_api = { ..roc, api: [{ old: "get_api_tasks_id", new: "get_tasks_id" }, { old: "post_api_tasks", new: "post_tasks" }] }
expect Retired.problems("a = Api.get_api_tasks_id({ id }).read!()\nb = Api.get_api_tasks_id_tags({ id })\nc = Api.get_tasks_id({ id })\n# Api.post_api_tasks\n", an_api).map(|found| found.line) == [1]
# The message names the call found and its name now, not another endpoint's.
expect Retired.problems("a = Api.get_api_space({}).read!()\nb = Api.post_api_consent({})\n", { ..roc, api: [{ old: "get_api_space", new: "get_space" }, { old: "post_api_consent", new: "post_consent" }] }) == [{ line: 1, said: "Api.get_api_space is Api.get_space now (D-215): an endpoint's name in Api leaves out a leading api/" }, { line: 2, said: "Api.post_api_consent is Api.post_consent now (D-215): an endpoint's name in Api leaves out a leading api/" }]
expect Retired.fixed("a = Api.get_api_space({}).read!()\n", { ..roc, api: [{ old: "get_api_space", new: "get_space" }] }, aims_all).text == "a = Api.get_space({}).read!()\n"
expect Retired.fixed("a = Api.get_api_tasks_id({ id }).read!()\nb = Api.post_api_tasks({}).send!(x)\nc = Api.get_api_tasks_id_tags({ id })\n", an_api, aims_all).text == "a = Api.get_tasks_id({ id }).read!()\nb = Api.post_tasks({}).send!(x)\nc = Api.get_api_tasks_id_tags({ id })\n"
expect Retired.fixed("<a href={Endpoint.url_of(Api.post_api_tasks({}))}>Add</a>\n", { ..an_api, rocx: Bool.True }, aims_all).text == "<a href={Endpoint.url_of(Api.post_tasks({}))}>Add</a>\n"

# D-246: a route's module is Route_ and its old name; an import of one by its old name is said, at
# its line, and --fix names it as it is now, and its uses where it is imported as itself. Api, a
# mounted tree's Mount and a module already Route_'s are left.
old_routes = "import pf.Endpoint\nimport ../../../Generated/Api\nimport ../../../Generated/ApiShoutServer\nimport ../Generated/AdminHello/RootPage as Home\nimport ../../Generated/Mount\nimport ../Generated/Route_RootLayout\n\nshout = Endpoint.bind(Api.post_shout({}), |r, c, b| ApiShoutServer.post!({ request: r, params: {}, context: c, body: b }))\nmine = MyApiShoutServer.post!\nsaid = \"ApiShoutServer.post!\"\nhome = Home.view!\n"
expect Retired.problems(old_routes, roc).map(|found| found.line) == [3, 4]
expect Retired.fixed(old_routes, roc, aims_all).text == "import pf.Endpoint\nimport ../../../Generated/Api\nimport ../../../Generated/Route_ApiShoutServer\nimport ../Generated/AdminHello/Route_RootPage as Home\nimport ../../Generated/Mount\nimport ../Generated/Route_RootLayout\n\nshout = Endpoint.bind(Api.post_shout({}), |r, c, b| Route_ApiShoutServer.post!({ request: r, params: {}, context: c, body: b }))\nmine = MyApiShoutServer.post!\nsaid = \"ApiShoutServer.post!\"\nhome = Home.view!\n"
expect Retired.problems("import ../Generated/Route_ApiShoutServer\nimport ../Generated/Paths\nimport ../Generated/Mount\n", roc).is_empty()

# A list of pairs where a list of records is taken (D-216): each call and field, said and rewritten.
expect Retired.problems("x = search.set!([(\"days\", \"30\")])\n", roc).map(|found| found.line) == [1]
expect Retired.problems("x = search.set!([{ name: \"days\", value: \"30\" }])\n", roc).is_empty()
expect Retired.problems("t = Trace.span!(\"resize\", [(\"image.width\", Int(640))], || 1)\n", roc).len() == 1
expect Retired.problems("x = Kv.set!(\"days\", \"30\")\n", roc).is_empty()
expect Retired.problems("q = { query: [(\"a\", \"b\")] }\n", roc).is_empty()
# An app's own function's pairs, given to a call that takes records, are its own.
expect Retired.problems("r = stats.with_query(Query.given([(\"q\", q)]))\n", roc).is_empty()
expect Retired.problems("import pf.Http\n\nq = Http.fetch!(url, { query: [(\"city\", city)] })\n", roc).map(|found| found.line) == [3]
expect Retired.problems("c = Catalog.new(\"en\", [(\"en\", english)])\n", roc).len() == 1
expect fix("x = search.set!([(\"days\", \"30\"), (\"page\", \"\")])\n") == "x = search.set!([{ name: \"days\", value: \"30\" }, { name: \"page\", value: \"\" }])\n"
expect fix("x = stats.with_query([(\"q\", \"(a, b)\"), (\"n\", n.to_str())]).read!()\n") == "x = stats.with_query([{ name: \"q\", value: \"(a, b)\" }, { name: \"n\", value: n.to_str() }]).read!()\n"
expect fix("t = Trace.span!(\"resize\", [(\"image.width\", Int(640))], || 1)\n") == "t = Trace.span!(\"resize\", [{ name: \"image.width\", value: Int(640) }], || 1)\n"
expect fix("live = LiveForm.filled!(TaskForm.editing, save, [(\"title\", task.title)])\n") == "live = LiveForm.filled!(TaskForm.editing, save, [{ name: \"title\", value: task.title }])\n"
expect fix("d = Html.drag_data([(\"text/plain\", title)])\n") == "d = Html.drag_data([{ type: \"text/plain\", value: title }])\n"
expect fix("import pf.Http\n\nq = Http.fetch!(url, { query: [(\"city\", city)], body: Http.form([(\"a\", \"1\")]) })\n") == "import pf.Http\n\nq = Http.fetch!(url, { query: [{ name: \"city\", value: city }], body: Http.form([{ name: \"a\", value: \"1\" }]) })\n"
# A list with anything but pairs of a string and a value stays the compiler's to say.
expect fix("x = search.set!([(\"days\", \"30\"), pair])\n") == "x = search.set!([(\"days\", \"30\"), pair])\n"
expect fix("x = search.set!([(name, \"30\")])\n") == "x = search.set!([(name, \"30\")])\n"
expect Retired.fixed("x = |{}| <li drag:data={[(\"text/plain\", title)]} />\n", { ..roc, rocx: Bool.True }, aims_all).text == "x = |{}| <li drag:data={[{ type: \"text/plain\", value: title }]} />\n"
# The message names the list found and what it is now (D-216).
expect Retired.problems("x = search.set!([(\"days\", \"30\")])\n", roc) == [{ line: 1, said: "[(\"days\", \"30\")] given to search.set! is [{ name: \"days\", value: \"30\" }] now (D-216): a list of names and values is a list of records, never of pairs" }]
expect Retired.problems("import pf.Http\n\nq = Http.fetch!(url, { query: [(\"city\", city)] })\n", roc) == [{ line: 3, said: "[(\"city\", city)] as query is [{ name: \"city\", value: city }] now (D-216): a list of names and values is a list of records, never of pairs" }]
# An app's own type's Object tag is its own; tools' JsonValue's, bare or not, takes records.
expect Retired.problems("Json := [Null, Object(List((Str, Json)))]\n\nx = Object([(\"a\", Null)])\n", roc).is_empty()
expect Retired.fixed("Json := [Null, Object(List((Str, Json)))]\n\nx = Object([(\"a\", Null)])\n", roc, aims_all).text == "Json := [Null, Object(List((Str, Json)))]\n\nx = Object([(\"a\", Null)])\n"
expect Retired.fixed("import tools.JsonValue\n\nx = Object([(\"a\", Null)])\ny = JsonValue.Object([(\"b\", Null)])\n", roc, aims_all).text == "import tools.JsonValue\n\nx = Object([{ name: \"a\", value: Null }])\ny = JsonValue.Object([{ name: \"b\", value: Null }])\n"
# Trace's set! and baggage!, in a module that imports pf.Trace.
expect Retired.fixed("import pf.Trace\n\nx = Trace.baggage!([(\"tenant\", Str(t))])\ny = Trace.set!([(\"n\", Int(1))])\n", roc, aims_all).text == "import pf.Trace\n\nx = Trace.baggage!([{ name: \"tenant\", value: Str(t) }])\ny = Trace.set!([{ name: \"n\", value: Int(1) }])\n"
expect Retired.problems("x = Trace.baggage!([(\"tenant\", Str(t))])\n", roc).is_empty()
# A list in a value moves with the list it is in, and a pair appended to one moves with it.
expect Retired.fixed("import tools.JsonValue\n\nx = Slack.call!(c, \"m\", [(\"category\", Object([(\"id\", String(id))]))])\n", roc, aims_all).text == "import tools.JsonValue\n\nx = Slack.call!(c, \"m\", [{ name: \"category\", value: Object([{ name: \"id\", value: String(id) }]) }])\n"
expect Retired.fixed("import tools.JsonValue\n\nx = Object([(\"a\", Null)].append((\"error\", String(e))).concat([(\"b\", Null)]))\n", roc, aims_all).text == "import tools.JsonValue\n\nx = Object([{ name: \"a\", value: Null }].append({ name: \"error\", value: String(e) }).concat([{ name: \"b\", value: Null }]))\n"
# Pairs a function makes, or a list joined with one built elsewhere, leave the whole list as it was,
# and the message says why.
lambda_pairs = "import tools.JsonValue\n\nx = Object([(\"a\", Object(xs.map(|(key, value)| (key, String(value)))))])\n"
expect Retired.fixed(lambda_pairs, roc, aims_all).text == lambda_pairs
expect Retired.problems(lambda_pairs, roc).map(|found| found.said.contains("rocx check --fix leaves it, as (key, value) in it is a pair it can't move")) == [Bool.True]
expect fix("x = search.set!([(\"days\", \"30\")].concat(more))\n") == "x = search.set!([(\"days\", \"30\")].concat(more))\n"
# A value of more than one line: a record of a line for each field, as roc fmt writes it.
expect fix("t = Trace.span!(\"a\", [(\"x\", match y {\n\tA => 1\n\tB => 2\n})], || 1)\n") == "t = Trace.span!(\"a\", [{\n\tname: \"x\",\n\tvalue: match y {\n\t\tA => 1\n\t\tB => 2\n\t},\n}], || 1)\n"
expect fix("t = Trace.span!(\n\t\"a\",\n\t[\n\t\t(\n\t\t\t\"x\",\n\t\t\tmatch y {\n\t\t\t\tA => 1\n\t\t\t},\n\t\t),\n\t\t(\n\t\t\t\"y\",\n\t\t\t2,\n\t\t),\n\t],\n\t|| 1,\n)\n") == "t = Trace.span!(\n\t\"a\",\n\t[\n\t\t{\n\t\t\tname: \"x\",\n\t\t\tvalue: match y {\n\t\t\t\tA => 1\n\t\t\t},\n\t\t},\n\t\t{ name: \"y\", value: 2 },\n\t],\n\t|| 1,\n)\n"
# IssueSummary's labels, in a .rocx file that imports it.
expect Retired.fixed("import forms.IssueSummary\n\nview! = |_| <IssueSummary live={live} title=\"Fix\" labels={[(\"email\", \"Email\")]} />\n", { ..roc, rocx: Bool.True }, aims_all).text == "import forms.IssueSummary\n\nview! = |_| <IssueSummary live={live} title=\"Fix\" labels={[{ name: \"email\", value: \"Email\" }]} />\n"
expect Retired.fixed("import forms.IssueSummary\n\nview! = |_| <div><IssueSummary live={live} labels={[(\"email\", \"Email\")]} />\n<form action={live.url()}></form></div>\n", { ..roc, rocx: Bool.True }, aims_all).text == "import forms.IssueSummary\n\nview! = |_| <div><IssueSummary live={live} labels={[{ name: \"email\", value: \"Email\" }]} />\n<form action={live.url()}></form></div>\n"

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
# A list untrack! answers, given to LiveForm.filled!.
expect fix("live = LiveForm.filled!(TaskForm.editing, save, untrack!(|| [(\"title\", task!().title)]))\n") == "live = LiveForm.filled!(TaskForm.editing, save, untrack!(|| [{ name: \"title\", value: task!().title }]))\n"
# Catalog.new with its pairs on the lines below it.
expect Retired.problems("c = Catalog.new(\n\t\"en\",\n\t[\n\t\t(\n\t\t\t\"en\",\n\t\t\tenglish,\n\t\t),\n\t],\n)\n", roc).map(|found| found.line) == [1]
# Stripe.post_with!'s fields and Intl.error's args, only in those calls.
expect fix("x = Stripe.post_with!({ path: \"/v1/x\", fields: [(\"a\", \"1\")], idempotency_key: k })\ny = { fields: [(\"a\", \"1\")] }\n") == "x = Stripe.post_with!({ path: \"/v1/x\", fields: [{ name: \"a\", value: \"1\" }], idempotency_key: k })\ny = { fields: [(\"a\", \"1\")] }\n"
# One value for an endpoint a page sends to (D-264): a form's submission is its action, renamed where
# nothing else is there to be made one with it.
expect Retired.problems("import pf.Router exposing [use_submission!]\n\nsaving = use_submission!(Api.post_new({}))\n", roc).map(|found| found.line) == [1, 3]
expect Retired.problems("import pf.Submissions\n\nsend! = use_action!(sender)\nmoves = use_submissions!(sender)\n", roc).map(|found| found.line) == [1, 3, 4]
expect Retired.problems("import pf.Router exposing [use_action!]\n\nsaving = use_action!(Api.post_new({}))\nx = saving.pending!()\n", roc).is_empty()
expect fix("import pf.Router exposing [use_submission!]\n\na = use_submission!(b)\nc = Router.use_submission!(d)\n") == "import pf.Router exposing [use_action!]\n\na = use_action!(b)\nc = Router.use_action!(d)\n"
expect fix("send! = use_action!(sender)\nsent = use_submission!(sender)\n") == "send! = use_action!(sender)\nsent = use_submission!(sender)\n"
