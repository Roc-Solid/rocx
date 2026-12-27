## `rocx generate`, and the first step of `rocx dev`, `rocx check` and `rocx build` (D-107): every
## .rocx file under an app's directory into the .roc beside it, its route files into modules under
## Generated/ with Routes, Paths, Styles and App (Api and Handlers for an app with endpoints, Root for
## one with pages), the components of the packages its headers name into Generated/<package>/, a dev
## build's stories, and with `--client` the browser's copy of the app.
import pf.File
import Address
import Fs
import Hashed
import Minify
import Mobile
import Text
import Transpile
import Routes
import Stories
import ServerOnly
import Content
import Header
import Problem
import Retired

Build := [].{

	## What `facts!` finds in an app.
	Facts : {
		dir : Str,
		pkgs : List({ name : Str, own : Str, paths : List(Str), modules : List(Str) }),
		contexts : List({ key : Str, value : Str }),
		views : List({ key : Str, value : Str }),
		table : Routes.Table,
		trees : List(Routes.Tree),
		routed : List(Build.Routed),
		route_files : List(Str),
	}

	## Where rocx writes the modules for an app's routes.
	generated : Str
	generated = "Generated"

	## The module rocx writes the app's component pages in.
	root_module_name : Str
	root_module_name = "Root"

	## The browser's program in the copy of an app with two or more pages (D-226), beside main.roc:
	## the app from its paged root.
	browser_program_name : Str
	browser_program_name = "paged.roc"

	## What a release's build left in `dir` goes (its chunks, its manifest and its engine): the wasm built
	## next is one file over an engine of another name, and the server must not name those for it.
	unsplit! : Str => {}
	unsplit! = |dir| {
		for name in Fs.entries!(dir) {
			if name == "pages.txt" or ((name.starts_with("chunk-") or name.starts_with("engine-")) and name.ends_with(".wasm")) {
				Fs.delete!(Fs.join([dir, name]))
			}
		}
		{}
	}

	## The program the browser's wasm is built from, in the browser's copy `client`: `paged.roc`
	## where the app has two or more pages (D-226), else `main.roc` (which is there or not: an app
	## of endpoints alone has neither).
	browser_program! : Str => Str
	browser_program! = |client| {
		paged = Fs.join([client, Build.browser_program_name])
		if (Fs.exists!(paged)) paged else Fs.join([client, "main.roc"])
	}

	## The module rocx writes the app's program in.
	app_module_name : Str
	app_module_name = "App"

	## The OpenAPI document's place to open under `--dev` (D-111): its page if a route of the app's
	## answers `/openapi.html`, else the document at `/openapi.json`, else none ("") (D-116: the app
	## serves them from route files, `OpenApi.page_route` and `OpenApi.document_route`).
	openapi_link : List(Str) -> Str
	openapi_link = |paths| if (paths.contains("/openapi.html")) "/openapi.html" else if (paths.contains("/openapi.json")) "/openapi.json" else ""

	## The line of a browser's copy's `.rocx-client` that says where its app is, from the copy.
	client_app_lead : Str
	client_app_lead = "app: "

	## What a build found: the problems in the app's files (it failed when one is an error), what
	## else it has to say (`notes`: a line each), and how many files it wrote.
	Built : { problems : List(Problem), notes : List(Str), written : U64 }

	## Whether the build made everything: no problem it found is an error.
	ok : Built -> Bool
	ok = |built| !built.problems.any(Problem.is_error)

	## What the build says, a line each: each problem as rocx says it (paths relative to `cwd`), then
	## its notes.
	said! : Built, Str => List(Str)
	said! = |built, cwd| {
		var $lines = []
		for problem in built.problems {
			$lines = $lines.append(Problem.said!(problem, cwd))
		}
		$lines.concat(built.notes)
	}

	## How many files the build wrote, as `rocx generate` says it: nothing when it wrote none.
	written_note : Built -> List(Str)
	written_note = |built| if (built.written > 0) ["rocx: ${built.written.to_str()} file${if (built.written == 1) "" else "s"} written"] else []

	## `rocx build`: what each directory's build found, together. Paths are relative to `cwd`;
	## `rocx` is where rocx is (the repo: web/platform, web/start.js and web/engine.js are there).
	## `Failed` for what keeps it from building at all (a wrong `--client`).
	build! : List(Str), { client : [Some(Str), None], cwd : Str, dev : Bool, release : Bool, rocx : Str } => Try(Built, [Failed(Str)])
	build! = |dirs, options| {
		match options.client {
			Some(_) if dirs.len() > 1 => return Err(Failed("rocx generate --client: one directory, the app's"))
			_ => {}
		}
		var $built = { problems: [], notes: [], written: 0 }
		for given in dirs {
			one = Build.build_dir!(given, options)?
			$built = { problems: $built.problems.concat(one.problems), notes: $built.notes.concat(one.notes), written: $built.written + one.written }
		}
		Ok($built)
	}

	## One directory's build: what `build!` does for each, a step at a time. The app's .rocx files
	## read (`sources!`), lowered to Roc (`lowered`) and written, then the checks across them
	## (`held_once`). With route files: what their checks need read (`route_facts!`), the checks
	## (`route_checks`), a dev build's stories placed (`placed_stories`), and the modules under
	## Generated/ made (`route_modules`) and written. Then the content collections (`content_modules`),
	## the stale files rocx wrote swept (`sweep!`), and with `--client` the browser's copy written and
	## checked (`client!`). A step that finds an error ends the build there. The steps between the
	## reads and the writes are pure.
	build_dir! : Str, { client : [Some(Str), None], cwd : Str, dev : Bool, release : Bool, rocx : Str } => Try(Built, [Failed(Str)])
	build_dir! = |given, options| {
		cwd = options.cwd
		dir = Fs.resolve(cwd, [given])
		failed = |problems| problems.any(Problem.is_error)
		here = Build.shown(cwd, dir)
		client =
			match options.client {
				Some(_) => Bool.True
				None => Bool.False
			}
		facts =
			match Build.facts!(dir) {
				Ok(found) => found
				Err(Problem(problem)) => return Ok({ problems: [problem], notes: [], written: 0 })
			}
		units = Build.sources!(facts, options.dev)
		# The app's files a release serves by their content's hash (D-281): where there is a browser's copy
		# to put them in, for pages to name. A dev build's keep their names.
		hashes = client and !options.dev and Build.has_pages(facts.table, facts.trees)
		statics = Build.static_files!(dir)
		own_code = Build.own_code!(dir, units)
		read = if (hashes) Build.hashed!(dir, statics, own_code, units) else []
		names = Hashed.names(read)
		transpiled = Build.lowered(units, { cwd, dir, pkgs: facts.pkgs, contexts: facts.contexts, views: facts.views, client, dev: options.dev, release: options.release, files: names })
		files = Build.named_files(read, names, statics, own_code, transpiled)
		var $written = 0
		for each in transpiled.modules {
			if Build.write!(each.out, each.code) {
				$written = $written + 1
			}
		}
		var $problems = transpiled.problems.concat(Build.held_once(transpiled.handed, transpiled.once))
		var $notes = []
		if failed($problems) {
			return Ok({ problems: $problems, notes: $notes, written: $written })
		}
		# What rocx writes under Generated/, which the sweep leaves: the route files' modules and the
		# packages' components, then the modules of the routes and of the content.
		var $kept = units.keep_if(
			|unit|
				match unit.kind {
					Own => Bool.False
					_ => Bool.True
				},
		).map(|unit| unit.out)
		if Build.names_files(own_code) {
			listing = [{ out: Fs.join([dir, Build.generated, "Files.roc"]), what: "${Build.generated}/Files", text: Ok(Hashed.module_text(statics, files.map(|file| { key: file.path, value: file.name }), Transpile.marker)) }]
			wrote = Build.write_modules!(listing)
			$problems = $problems.concat(wrote.problems)
			$written = $written + wrote.written
			$kept = $kept.concat(listing.map(|each| each.out))
		}
		$problems = $problems.concat(Build.computed_imports!(dir, files))
		var $copy = { browser: transpiled.browser, main: None, paged: [], sheets: [], order: [], files, contract: [] }
		if !facts.route_files.is_empty() {
			found = Build.route_facts!(dir, facts.table, options.dev)
			$problems = $problems.concat(Build.route_checks(dir, facts.table, facts.trees, found))
			if failed($problems) {
				return Ok({ problems: $problems, notes: $notes, written: $written })
			}
			stories = Build.placed_stories(dir, transpiled.stories, Build.has_pages(facts.table, facts.trees), options.dev)
			$problems = $problems.concat(stories.problems)
			if failed($problems) {
				return Ok({ problems: $problems, notes: $notes, written: $written })
			}
			# This rocx, which films a story's video (`rocx render`), when the app names packages/video:
			# the catalog's Render.
			render = if (facts.pkgs.any(|pkg| pkg.own == "video")) Fs.join([options.rocx, "bin", "rocx"]) else ""
			made = Build.route_modules({ dir, table: facts.table, trees: facts.trees, found, placed: stories.placed, lowered: transpiled, inputs: Build.module_inputs!(dir, facts.table, found, transpiled.codes, files.map(|file| file.name), options.rocx), files: files.map(|file| file.name), client, dev: options.dev, render })
			wrote = Build.write_modules!(made.modules)
			$problems = $problems.concat(wrote.problems)
			$written = $written + wrote.written
			$kept = $kept.concat(made.modules.map(|each| each.out))
			$copy = { browser: transpiled.browser.concat(made.browser), main: if (made.main) Some(here) else None, paged: made.paged, sheets: made.sheets, order: made.order, files, contract: found.contract }
		}
		match Content.collections!(dir) {
			Err(Problem(problem)) => {
				$problems = $problems.append(Problem.under(problem, dir))
			}
			Ok(collections) => {
				modules = Build.content_modules(dir, collections, Build.package_with!(dir, "Collection"))
				wrote = Build.write_modules!(modules)
				$problems = $problems.concat(wrote.problems)
				$written = $written + wrote.written
				$kept = $kept.concat(modules.map(|each| each.out))
			}
		}
		if facts.route_files.is_empty() and !transpiled.styles.is_empty() {
			styled = Str.join_with(Text.unique(transpiled.styles.map(|style| style.file)), ", ")
			$notes = $notes.append("rocx: ${here} has <style>s (${styled}) but no routes/, so no layout to put them in")
		}
		Build.sweep!(dir, $kept, options.dev)
		match options.client {
			Some(target) => {
				checked = Build.client!(dir, Fs.resolve(cwd, [target]), $copy, options)?
				$problems = $problems.concat(checked.problems)
				$notes = $notes.concat(checked.notes)
			}
			None => {}
		}
		Ok({ problems: $problems, notes: $notes, written: $written })
	}

	## A route file as `facts!` finds it: its path, its route, the module rocx writes from it (`out`,
	## `module_path`), and for a mounted tree's (D-167), the tree.
	Routed : { path : Str, entry : Routes.Layout, out : Str, module_path : Str, tree : [Some({ routes : Str, dir : Str, named : Str, own : Str }), None] }

	## A .rocx file the build lowers to Roc, read (`sources!`): a route file (its module goes under
	## Generated/), one of the app's own (its .roc goes beside it), or a package's component (copied
	## under Generated/<package>/). `Taken` when `out` is a file rocx didn't write, which it won't
	## write over.
	Unit : { path : Str, out : Str, kind : Build.UnitKind, read : [Read(Str), Taken] }

	UnitKind : [Route(Build.Routed), Own, Package({ name : Str, own : Str })]

	## A component's `<style>`, at its file in the app.
	Style : { file : Str, line : U64, component : [Some(Str), None], css : Str }

	## What lowering an app's .rocx files gives (`lowered`): the modules to write, the problems and
	## warnings, the browser's copy of each file (by its path, as .rocx), every module's Roc (where
	## a tag union's names are looked for), the `<style>`s (the app's stylesheet's, each mounted
	## tree's and the packages'), the stylesheets the app's root layout links, the stories, whether a component has variants (D-209), and what
	## `held_once` checks across files.
	Lowered : {
		modules : List({ out : Str, code : Str }),
		problems : List(Problem),
		browser : List({ key : Str, value : Str }),
		codes : List(Str),
		styles : List(Build.Style),
		tree_styles : List({ dir : Str, style : Build.Style }),
		package_styles : List(Build.Style),
		root_sheets : List(Transpile.Sheet),
		stories : List(Stories.Story),
		varied : Bool,
		once : List({ component : Str, prop : Str, line : U64, column : U64, file : Str }),
		handed : List({ tag : Str, prop : Str, name : Str, line : U64, column : U64, file : Str, path : Str }),
	}

	## How a build lowers: where it runs (`cwd`, which names a file to the transpiler), the app's
	## directory, its packages, contexts and views (`facts!`), whether it writes the browser's
	## copy, and the app's files served by their content's hash (`files`, D-281).
	Lowering : { cwd : Str, dir : Str, pkgs : List({ name : Str, own : Str, paths : List(Str), modules : List(Str) }), contexts : List({ key : Str, value : Str }), views : List({ key : Str, value : Str }), client : Bool, dev : Bool, release : Bool, files : List({ key : Str, value : Str }) }

	## Every .rocx file the build lowers, in its order: the route files (the app's and its mounted
	## trees'), the app's own (and a dev build's stories), and the components of the packages its
	## header names.
	sources! : Facts, Bool => List(Build.Unit)
	sources! = |facts, dev| {
		dir = facts.dir
		var $units = []
		for each in facts.routed {
			$units = $units.append(Build.unit!(each.path, each.out, Route(each)))
		}
		for path in Fs.files!(dir, ".rocx", Build.is_output) {
			if !Build.in_routes(dir, path) and (dev or !Build.in_stories(dir, path)) {
				$units = $units.append(Build.unit!(path, "${path.drop_suffix(".rocx")}.roc", Own))
			}
		}
		for pkg in facts.pkgs {
			for path in pkg.paths {
				out = Fs.join([dir, Build.generated, pkg.name, "${Fs.basename_without(path, ".rocx")}.roc"])
				$units = $units.append(Build.unit!(path, out, Package({ name: pkg.name, own: pkg.own })))
			}
		}
		$units
	}

	## The file at `path`, read, unless `out` is a file rocx didn't write.
	unit! : Str, Str, Build.UnitKind => Build.Unit
	unit! = |path, out, kind| {
		read = if (Fs.exists!(out) and !Build.is_generated!(out)) Taken else Read(Fs.read_or_empty!(path))
		{ path, out, kind, read }
	}

	## A directory that holds the build's output, not the app's sources.
	is_output : Str -> Bool
	is_output = |path| {
		last = Fs.basename(path)
		last == "build" or last == "dist"
	}

	## Whether `path` is a route file of the app in `dir` (a mounted tree's are its package's).
	in_routes : Str, Str -> Bool
	in_routes = |dir, path| Routes.is_route_file(Fs.basename(path)) and (Fs.relative(Fs.join([dir, "routes"]), path).split_on("/").first() ?? "") != ".."

	## Whether `path` is under the app's stories/, which holds stories alone (drafts beside one
	## another): only a dev build has it.
	in_stories : Str, Str -> Bool
	in_stories = |dir, path| (Fs.relative(dir, path).split_on("/").first() ?? "") == Stories.stories_dir

	## What the build makes of the .rocx files: each lowered in turn (`lower_unit`).
	lowered : List(Build.Unit), Build.Lowering -> Build.Lowered
	lowered = |units, how| units.fold(Build.nothing_lowered, |so_far, unit| Build.lower_unit(so_far, unit, how))

	## No file lowered yet.
	nothing_lowered : Build.Lowered
	nothing_lowered = { modules: [], problems: [], browser: [], codes: [], styles: [], tree_styles: [], package_styles: [], root_sheets: [], stories: [], varied: Bool.False, once: [], handed: [] }

	## `so_far` with what the build makes of one file: the module it writes (the server's copy of a
	## route file, a package's component with its reports pointed at the package's file), the
	## browser's copy (a route file's, or an app's component's where it has a region only the server
	## renders), what the transpiler refused or warned of, and the rest `Lowered` gathers.
	lower_unit : Build.Lowered, Build.Unit, Build.Lowering -> Build.Lowered
	lower_unit = |so_far, unit, how|
		match (unit.read, unit.kind) {
			(Taken, Package(pkg)) => { ..so_far, problems: so_far.problems.append(Build.foreign(unit.out, "${pkg.name}'s component ${Fs.basename_without(unit.path, ".rocx")}")) }
			(Taken, _) => { ..so_far, problems: so_far.problems.append(Build.foreign_beside(unit.path, unit.out, how.cwd)) }
			(Read(text), Route(each)) => Build.lower_route(so_far, { path: unit.path, out: unit.out, text }, each, how)
			(Read(text), Own) => Build.lower_own(so_far, { path: unit.path, out: unit.out, text }, how)
			(Read(text), Package(pkg)) => Build.lower_package(so_far, { path: unit.path, out: unit.out, text }, pkg, how)
		}

	## A route file lowered: its module under Generated/, the server's copy, and the browser's copy
	## of it, unless only the server has the file (a directory's middleware, a mount).
	lower_route : Build.Lowered, { path : Str, out : Str, text : Str }, Build.Routed, Build.Lowering -> Build.Lowered
	lower_route = |so_far, file, each, how| {
		path = file.path
		named = Fs.relative(how.cwd, path)
		place = { name: each.entry.module_name, source: path, generated: file.out }
		source = Build.linked_route(file.text, each, how.dir, how.pkgs)
		# One copy, the server's or the browser's: what the transpiler made, and the module. A tree's
		# file has its imports written from its module's place already (`Routes.tree_imports`).
		copy_of = |client|
			match Transpile.transpile_module(source, named, Build.transpiling(how, each.module_path, client, client)) {
				Err(refusal) => Err(Build.refused(path, refusal))
				Ok(made) => {
					written =
						match each.tree {
							None => Routes.route_module(made.code, place)
							Some(_) => Routes.tree_route_module(made.code, place)
						}
					match written {
						Ok(code) => Ok({ made, code })
						Err(Problem(problem)) => Err(problem)
					}
				}
			}
		# A directory's middleware is the server's alone: nothing the browser builds reaches it, so it
		# isn't transpiled again for the browser's copy (which has the server's). Nor is a mount.
		browser_too = how.client and each.entry.kind != Middleware and each.entry.kind != Mount
		copies =
			match copy_of(Bool.False) {
				Err(problem) => Err(problem)
				Ok(server) if !browser_too => Ok({ server, browser: [] })
				Ok(server) =>
					match copy_of(Bool.True) {
						Err(problem) => Err(problem)
						Ok(browser) => Ok({ server, browser: [{ key: "${file.out.drop_suffix(".roc")}.rocx", value: browser.code }] })
					}
			}
		match copies {
			Err(problem) => { ..so_far, problems: so_far.problems.append(problem) }
			Ok({ server, browser }) => {
				made = server.made
				styles = Build.styles_of(made, how.files, Fs.relative(how.dir, path))
				{
					..so_far,
					modules: so_far.modules.append({ out: file.out, code: server.code }),
					problems: so_far.problems.concat(made.warnings.map(|warning| Build.warned(path, warning))),
					browser: so_far.browser.concat(browser),
					codes: so_far.codes.append(made.code),
					styles: so_far.styles.concat(if (each.tree == None) styles else []),
					tree_styles: so_far.tree_styles.concat(
						match each.tree {
							None => []
							Some(tree) => styles.map(|style| { dir: tree.dir, style })
						},
					),
					root_sheets: if (each.tree == None and each.entry.kind == Layout and each.entry.dirs.is_empty()) made.sheets else so_far.root_sheets,
					varied: so_far.varied or made.varied,
					once: so_far.once.concat(Build.once_of(made, named)),
					handed: so_far.handed.concat(Build.handed_of(made, named, path)),
				}
			}
		}
	}

	## One of the app's own .rocx files lowered: its module beside it, and the browser's copy, the
	## same Roc unless a region is the server's alone (D-112); and its stories.
	lower_own : Build.Lowered, { path : Str, out : Str, text : Str }, Build.Lowering -> Build.Lowered
	lower_own = |so_far, file, how| {
		path = file.path
		named = Fs.relative(how.cwd, path)
		in_app = Fs.relative(how.dir, path)
		source = Build.link_components(file.text, path, how.dir, how.pkgs)
		module_path = in_app.drop_suffix(".rocx")
		match Transpile.transpile_module(source, named, Build.transpiling(how, module_path, Bool.False, Bool.False)) {
			Err(refusal) => { ..so_far, problems: so_far.problems.append(Build.refused(path, refusal)) }
			Ok(made) => {
				browser =
					if !how.client {
						Ok([])
					} else if made.regions > 0 {
						match Transpile.transpile_module(source, named, Build.transpiling(how, module_path, Bool.True, Bool.False)) {
							Ok(browser_made) => Ok([{ key: path, value: browser_made.code }])
							Err(refusal) => Err(Build.refused(path, refusal))
						}
					} else {
						Ok([{ key: path, value: made.code }])
					}
				warnings = made.warnings.map(|warning| Build.warned(path, warning))
				{
					..so_far,
					modules: so_far.modules.append({ out: file.out, code: made.code }),
					problems: match browser {
						Ok(_) => so_far.problems.concat(warnings)
						Err(problem) => so_far.problems.concat(warnings).append(problem)
					},
					browser: so_far.browser.concat(browser ?? []),
					codes: so_far.codes.append(made.code),
					styles: so_far.styles.concat(Build.styles_of(made, how.files, in_app)),
					stories: so_far.stories.concat(made.stories.map(|story| { file: in_app, module_path, component: story.component, name: story.name, def: story.def, line: story.line, tested: story.tested })),
					varied: so_far.varied or made.varied,
					once: so_far.once.concat(Build.once_of(made, named)),
					handed: so_far.handed.concat(Build.handed_of(made, named, path)),
				}
			}
		}
	}

	## A package's component lowered (`pkg`, as the app names it, and as it names itself): its
	## module under Generated/<package>/, its reports pointed at the package's file.
	lower_package : Build.Lowered, { path : Str, out : Str, text : Str }, { name : Str, own : Str }, Build.Lowering -> Build.Lowered
	lower_package = |so_far, file, pkg, how| {
		path = file.path
		# Its own package, which it imports by the package's directory's name, as the app names it.
		source = if (pkg.own != pkg.name) Build.rename_package_imports(file.text, pkg.own, pkg.name) else file.text
		match Transpile.transpile_module(source, Fs.relative(how.cwd, path), Build.transpiling(how, "${Build.generated}/${pkg.name}/${Fs.basename_without(path, ".rocx")}", Bool.False, Bool.False)) {
			Err(refusal) => { ..so_far, problems: so_far.problems.append(Build.refused(path, refusal)) }
			Ok(made) => {
				styles = Build.styles_of(made, how.files, Fs.relative(how.dir, path))
				{
					..so_far,
					modules: so_far.modules.append({ out: file.out, code: Build.reattribute(made.code, Fs.relative(Fs.dirname(file.out), path)) }),
					codes: so_far.codes.append(made.code),
					styles: so_far.styles.concat(styles),
					package_styles: so_far.package_styles.concat(styles),
					varied: so_far.varied or made.varied,
					once: so_far.once.concat(Build.once_of(made, Fs.relative(how.cwd, path))),
				}
			}
		}
	}

	## The transpiler's options for a file the build lowers to the module at `module_path`: the
	## server's copy or the browser's (`client`), and for the browser's copy of a route file, `route`.
	transpiling : Build.Lowering, Str, Bool, Bool -> Transpile.Options
	transpiling = |how, module_path, client, route| { module_path, client, contexts: how.contexts, views: how.views, route, dev: how.dev, release: how.release, files: how.files }

	## A lowered file's `<style>`s, at its file in the app (`in_app`), the app's files they name by their
	## hashed names (`files`).
	styles_of : Transpile.Module, List({ key : Str, value : Str }), Str -> List(Build.Style)
	styles_of = |made, files, in_app| made.styles.map(|style| { file: in_app, line: style.line, component: style.component, css: Hashed.style(style.css, files) })

	## Where a lowered file's components read a prop once (`held_once` checks them across files), at
	## the file as the transpiler was given it (`named`).
	once_of : Transpile.Module, Str -> List({ component : Str, prop : Str, line : U64, column : U64, file : Str })
	once_of = |made, named| made.once.map(|o| { component: o.component, prop: o.prop, line: o.line, column: o.column, file: named })

	## Where a lowered file hands a value to a component's prop (`held_once` checks them across files).
	handed_of : Transpile.Module, Str, Str -> List({ tag : Str, prop : Str, name : Str, line : U64, column : U64, file : Str, path : Str })
	handed_of = |made, named, path| made.handed.map(|h| { tag: h.tag, prop: h.prop, name: h.name, line: h.line, column: h.column, file: named, path })

	## What the route files' checks and modules need from the disk (`route_facts!`): each route
	## file's definitions, what Api imports for the routes' types (D-037) and the cycles through it,
	## the jobs, actors and (in a dev build) tests the app defines, the packages its header names for
	## jobs and OpenAPI, where its code names Api.openapi, and what an API that is gone left (D-170).
	RouteFacts : {
		sources : List(Routes.Source),
		contract : List(Routes.ContractImport),
		cycles : List(Problem),
		jobs : { jobs : List(Routes.Found), problems : List(Problem) },
		actors : { actors : List(Routes.Found), problems : List(Problem) },
		tests : { tests : List(Routes.Found), problems : List(Problem) },
		jobs_package : Str,
		retired : List(Problem),
		openapi : [Some({ path : Str, line : U64 }), None],
		openapi_package : Str,
	}

	route_facts! : Str, Routes.Table, Bool => Build.RouteFacts
	route_facts! = |dir, table, dev| {
		routes = Fs.join([dir, "routes"])
		var $sources = []
		for entry in Routes.entries(table) {
			$sources = $sources.append({ file: entry.file, defs: Routes.definitions(Fs.read_or_empty!(Fs.join([routes].concat(entry.file.split_on("/"))))) })
		}
		sources = $sources
		contract = Routes.contract_imports(table, sources)
		cycles = Build.contract_cycles!(dir, contract)
		jobs = Routes.jobs_in!(dir, table)
		actors = Routes.actors_in!(dir, table)
		# A dev build's tests (`Test.define`, D-218), which `rocx test` runs: a release has none.
		tests = if (dev) Routes.tests_in!(dir, table) else { tests: [], problems: [] }
		# The jobs package (packages/jobs), as the header names it: `App.jobs` is for its plugin.
		jobs_package = Build.package_with!(dir, "Job")
		retired = Build.retired!(dir)
		# The endpoints' OpenAPI document (`Api.openapi`), written only for an app whose code names it,
		# with packages/openapi as the header names it.
		openapi = Build.naming!(dir, "Api.openapi")
		openapi_package =
			match openapi {
				Some(_) => Build.package_with!(dir, "OpenApi")
				None => ""
			}
		{ sources, contract, cycles, jobs, actors, tests, jobs_package, retired, openapi, openapi_package }
	}

	## What the route files' checks find (`found`: `route_facts!`), in the order they are said: the
	## cycles through the contract; each +server file of the app's that names a channel's hooks with
	## no channel, or answers nothing; what the checks across the route files find (`route_problems`),
	## the app's, then each mounted tree's at its file in the package; middleware that guards nothing;
	## the jobs', actors' and tests' problems; jobs with no jobs package; code from APIs that are
	## gone, each at its line with what to write instead; and Api.openapi with no openapi package.
	route_checks : Str, Routes.Table, List(Routes.Tree), Build.RouteFacts -> List(Problem)
	route_checks = |dir, table, trees, found| {
		routes = Fs.join([dir, "routes"])
		servers =
			table.servers.join_map(
				|server| {
					defined = Routes.defs_of(found.sources, server.file)
					file = Fs.join([routes].concat(server.file.split_on("/")))
					hooks = Str.join_with(defined.hooks, ", ")
					are = if (defined.hooks.len() == 1) "is a channel's hook" else "are a channel's hooks"
					has_channel =
						match defined.channel {
							Some(_) => Bool.True
							None => Bool.False
						}
					unheard = if (defined.hooks.is_empty()) [] else [Problem.error(Path(file), Whole, "${hooks} ${are}, and it defines no channel: define channel!, its check")]
					silent = if (defined.methods.is_empty() and !defined.respond and !has_channel and defined.hooks.is_empty()) [Build.answers_nothing(file)] else []
					unheard.concat(silent)
				},
			)
		in_trees =
			trees.join_map(
				|tree| {
					silent =
						tree.table.servers
							.keep_if(
								|server| {
									defined = Routes.defs_of(tree.sources, server.file)
									defined.methods.is_empty() and !defined.respond and Routes.defs_of(tree.sources, server.file).channel == None
								},
							)
							.map(|server| Build.answers_nothing(Fs.join([tree.routes].concat(server.file.split_on("/")))))
					silent.concat(Build.route_problems(tree.table, tree.sources).map(|problem| Problem.under(problem, Fs.dirname(tree.routes))))
				},
			)
		unpackaged_jobs =
			match found.jobs.jobs.first() {
				Ok(first) if found.jobs_package.is_empty() => [Problem.error(Path(Fs.join([dir, first.file])), Line(first.line), "the app defines jobs, and its header names no jobs package: add jobs: \"…/packages/jobs/main.roc\" to it, and Job.plugin({ jobs: App.jobs }) to the app's plugins")]
				_ => []
			}
		unpackaged_openapi =
			match found.openapi {
				Some(user) if found.openapi_package.is_empty() => [Problem.error(Path(user.path), Line(user.line), "it names Api.openapi, the endpoints' OpenAPI document, and the app's header names no openapi package: add openapi: \"…/packages/openapi/main.roc\" to it, and import openapi.OpenApi where the document is served")]
				_ => []
			}
		found.cycles
			.concat(servers)
			.concat(Build.route_problems(table, found.sources).map(|problem| Problem.under(problem, dir)))
			.concat(in_trees)
			.concat(Routes.idle_middlewares(table).map(|problem| Problem.under(problem, dir)))
			.concat(found.jobs.problems.concat(found.actors.problems).concat(found.tests.problems).map(|problem| Problem.under(problem, dir)))
			.concat(unpackaged_jobs)
			.concat(found.retired)
			.concat(unpackaged_openapi)
	}

	## Whether the app has pages: its own, or a mounted tree's (D-167), which its Root renders by
	## the path.
	has_pages : Routes.Table, List(Routes.Tree) -> Bool
	has_pages = |table, trees| Routes.has_pages(table) or trees.any(|tree| Routes.has_pages(tree.table))

	## A dev build's stories, each at its id (`Stories.story_ids`), and what is wrong with them: a
	## story is shown as the app's page, so an app with no pages (`pages`) has nowhere to show one.
	## None but in a dev build, which alone has stories.
	placed_stories : Str, List(Stories.Story), Bool, Bool -> { problems : List(Problem), placed : [Some(List(Stories.Placed)), None] }
	placed_stories = |dir, stories, pages, dev| {
		if !dev {
			return { problems: [], placed: None }
		}
		match Stories.story_ids(stories) {
			Err(Problem(problem)) => { problems: [Problem.under(problem, dir)], placed: None }
			Ok(ids) => {
				homeless = if (pages) [] else ids.map(|story| Problem.error(Path(Fs.join([dir, story.file])), Line(story.line), "the story \"${story.name}\" is shown as the app's page, and the app has none: give it routes/ with a +page.rocx"))
				{ problems: homeless, placed: Some(ids) }
			}
		}
	}

	## What the modules under Generated/ need from the disk besides the route files: the build's id
	## (D-040), the app's migrations, and for the OpenAPI document of an app with endpoints, the
	## names a tag union's schema is tried with, from its modules' Roc (`codes`) and the app's own.
	module_inputs! : Str, Routes.Table, Build.RouteFacts, List(Str), List(Str), Str => { build : Str, migrations : List(Str), tags : List(Str) }
	module_inputs! = |dir, table, found, codes, files, rocx| {
		tags = if (table.servers.is_empty() or found.openapi_package.is_empty()) [] else Routes.tag_names(codes.concat(Build.roc_code!(dir)))
		{ build: Build.build_id!(dir, rocx, files), migrations: Routes.migrations_in!(dir), tags }
	}

	## A module rocx writes under Generated/ (`what` names it in a problem): its text, or what keeps
	## it from being written.
	Module : { out : Str, what : Str, text : Try(Str, Problem) }

	## The modules rocx writes for an app's routes (`route_modules`), and the parts of the browser's
	## copy they make: Api's browser half of each (`browser`), whether the copy has a main.roc of
	## its own (`main`: an app of pages), the paged roots (D-226), the stylesheets as files,
	## and the order a phone applies the app's in (`sheet_order`).
	RouteModules : { modules : List(Build.Module), browser : List({ key : Str, value : Str }), main : Bool, paged : List({ name : Str, content : Str }), sheets : List({ name : Str, css : Str }), order : List(Str) }

	## The modules under Generated/ for an app's routes: Routes, a dev build's Stories, Paths,
	## Styles, Api and Handlers (an app with endpoints), Root (one with pages) and App; and each
	## mounted tree's own under Generated/<Tree>/ (D-167): its Routes, Paths, Mount, Styles, Root,
	## Api and Handlers. With the browser's copy (`client`), what goes in it.
	route_modules : { dir : Str, table : Routes.Table, trees : List(Routes.Tree), found : Build.RouteFacts, placed : [Some(List(Stories.Placed)), None], lowered : Build.Lowered, inputs : { build : Str, migrations : List(Str), tags : List(Str) }, files : List(Str), client : Bool, dev : Bool, render : Str } -> Build.RouteModules
	route_modules = |made| {
		dir = made.dir
		table = made.table
		trees = made.trees
		sources = made.found.sources
		# A mounted tree's pages are the app's too (D-167): its Root renders them, by the path.
		paged = trees.keep_if(|tree| Routes.has_pages(tree.table))
		pages = Build.has_pages(table, trees)
		# Each of a dev build's stories is a test (D-224): Generated/App lists them.
		story_tests =
			match made.placed {
				Some(ids) => ids
				None => []
			}
		title = Fs.basename(dir)
		endpoints = !table.servers.is_empty()
		stories_page =
			match made.placed {
				Some(ids) => [{ name: "Stories", content: Stories.stories_module(ids, title, dir, made.render) }]
				None => []
			}
		# The contract (Api), and each of its endpoints with its handler (Handlers, the server's alone).
		api = if (endpoints) [{ name: "Api", content: Routes.api_module(table, sources, { client: Bool.False, tags: made.inputs.tags, title, openapi: made.found.openapi_package }) }, { name: "Handlers", content: Routes.handlers_module(table, sources) }] else []
		# An app with two or more pages (D-226): each root says its pages' numbers (the app's own first,
		# then a dev build's stories as one, then each mounted tree's), and the browser's copy has a
		# paged root beside each, which the browser's wasm is built from.
		own_numbers = table.pages.len() + (if (story_tests.is_empty()) 0 else 1)
		numbered = table.pages.len() + paged.fold(0, |sum, tree| sum + tree.table.pages.len()) >= 2
		tree_numbers = paged.fold({ next: own_numbers, firsts: [] }, |so_far, tree| { next: so_far.next + tree.table.pages.len(), firsts: so_far.firsts.append({ dir: tree.dir, first: so_far.next, index: so_far.firsts.len() }) }).firsts
		mounted = paged.map(|tree| tree.mount.parts)
		wants_paged = made.client and numbered
		root_told = { build: made.inputs.build, dev: made.dev, variants: made.lowered.varied, trees: paged.map(|tree| { dir: tree.dir, parts: tree.mount.parts }), first: if (numbered) Some(0) else None, mounted, tree: None }
		root_page = if (pages) [{ name: Build.root_module_name, content: Routes.root_module(table, sources, story_tests, root_told) }] else []
		own_paged = if (pages and wants_paged) [{ name: Routes.paged_name, content: Routes.paged_module(table, sources, story_tests, root_told) }] else []
		# The stylesheet is a file the browser keeps (its name its content's hash) when there is a
		# browser's copy to put it in, beside start.js; a build without one has it inline.
		css = Build.stylesheet(made.lowered.styles)
		sheet_of = |text| if (made.client and pages and !text.is_empty()) Some({ name: Build.stylesheet_name(text), css: text }) else None
		sheet = sheet_of(css)
		tree_sheets = trees.map(
			|tree| {
				text = Build.stylesheet(made.lowered.tree_styles.keep_if(|each| each.dir == tree.dir).map(|each| each.style).concat(made.lowered.package_styles))
				{ dir: tree.dir, css: text, sheet: sheet_of(text) }
			},
		)
		sheets = [sheet].concat(tree_sheets.map(|each| each.sheet)).keep_oks(
			|each|
				match each {
					Some(file) => Ok(file)
					None => Err(NoSheet)
				},
		)
		app_modules =
			[{ name: "Routes", content: Routes.routes_module(table, sources, made.placed, numbered) }]
				.concat(stories_page)
				.concat([{ name: "Paths", content: Routes.paths_module(table, sources) }, { name: "Styles", content: Build.styles_module(css, sheet) }])
				.concat(api)
				.concat(root_page)
				.concat([{ name: Build.app_module_name, content: Routes.app_module({ jobs: made.found.jobs.jobs, actors: made.found.actors.actors, tests: made.found.tests.tests, migrations: made.inputs.migrations, openapi: Build.openapi_link(Routes.route_list(table, sources).map(|row| Routes.row_path(row.path))), jobs_package: made.found.jobs_package, middleware: Routes.root_middleware(table), stories: !stories_page.is_empty(), story_tests: story_tests }) }])
		api_browser = if (endpoints and made.client) [{ key: Fs.join([dir, Build.generated, "Api.rocx"]), value: Routes.api_module(table, sources, { client: Bool.True, tags: [], title: "app", openapi: "" }) }] else []
		# Each tree's own modules (D-167), under Generated/<Tree>/: its Routes, its Root (its pages in its
		# own root layout, built with the app's build id), its Api and Handlers, its Paths, and where it is
		# mounted with what the app gives it (Mount). The browser's copy has its Api's browser half.
		tree_told = |tree| {
			numbers =
				match tree_numbers.find_first(|each| each.dir == tree.dir) {
					Ok(found) if numbered => { first: Some(found.first), tree: Some(found.index) }
					_ => { first: None, tree: None }
				}
			{ build: made.inputs.build, dev: made.dev, variants: made.lowered.varied, trees: [], first: numbers.first, mounted, tree: numbers.tree }
		}
		tree_paged = if (wants_paged) paged.map(|tree| { name: "${tree.dir}/${Routes.paged_name}", content: Routes.paged_module(tree.table, tree.sources, [], tree_told(tree)) }) else []
		tree_modules =
			trees.join_map(
				|tree| {
					in_tree = |name| "${tree.dir}/${name}"
					served = !tree.table.servers.is_empty()
					styled =
						match tree_sheets.find_first(|each| each.dir == tree.dir) {
							Ok(found) => Build.styles_module(found.css, found.sheet)
							Err(_) => Build.styles_module("", None)
						}
					[{ name: in_tree("Routes"), content: Routes.tree_routes_module(tree, numbered) }, { name: in_tree("Paths"), content: Routes.paths_module(tree.table, tree.sources) }, { name: in_tree("Mount"), content: Routes.mount_module(tree) }, { name: in_tree("Styles"), content: styled }]
						.concat(if (Routes.has_pages(tree.table)) [{ name: in_tree(Build.root_module_name), content: Routes.root_module(tree.table, tree.sources, [], tree_told(tree)) }] else [])
						.concat(if (served) [{ name: in_tree("Api"), content: Routes.api_module(tree.table, tree.sources, { client: Bool.False, tags: [], title, openapi: "" }) }, { name: in_tree("Handlers"), content: Routes.handlers_module(tree.table, tree.sources) }] else [])
				},
			)
		tree_browser = if (made.client) trees.keep_if(|tree| !tree.table.servers.is_empty()).map(|tree| { key: Fs.join([dir, Build.generated, tree.dir, "Api.rocx"]), value: Routes.api_module(tree.table, tree.sources, { client: Bool.True, tags: [], title: "app", openapi: "" }) }) else []
		{
			modules: app_modules.concat(tree_modules).map(|each| { out: Fs.join([dir, Build.generated, "${each.name}.roc"]), what: "${Build.generated}/${each.name}", text: Ok(each.content) }),
			browser: api_browser.concat(tree_browser),
			main: pages and made.client,
			paged: own_paged.concat(tree_paged),
			sheets,
			order: Build.sheet_order(
				made.lowered.root_sheets,
				match sheet {
					Some(file) => [file.name]
					None => []
				},
				tree_sheets.keep_oks(
					|each|
						match each.sheet {
							Some(file) => Ok(file.name)
							None => Err(NoSheet)
						},
				),
				made.files,
			),
		}
	}

	## The content collections' modules (D-042): each folder under content/ (`collections`) a module
	## under Generated/Content/, the Markdown files it lists imported as text. One whose frontmatter
	## has a type needs the markdown package (`markdown`: its name in the app's header, or "").
	content_modules : Str, List(Content.Found), Str -> List(Build.Module)
	content_modules = |dir, collections, markdown|
		collections.map(
			|found| {
				typed =
					match found.frontmatter {
						Some(_) => Bool.True
						None => Bool.False
					}
				text = if (typed and markdown.is_empty()) Err(Problem.error(Path(Fs.join([dir, "content", found.name])), Whole, "its frontmatter has a type, and the app's header names no markdown package: add markdown: \"…/packages/markdown/main.roc\" to it")) else Ok(Content.module_text(found, markdown))
				{ out: Fs.join([dir, Build.generated, "Content", "${found.mod}.roc"]), what: "${Build.generated}/Content/${found.mod}", text }
			},
		)

	## The modules written, each unless what keeps it from being written is a problem, or its file
	## is one rocx didn't write: what was wrong, and how many files it wrote.
	write_modules! : List(Build.Module) => { problems : List(Problem), written : U64 }
	write_modules! = |modules| {
		var $problems = []
		var $written = 0
		for each in modules {
			match each.text {
				Err(problem) => {
					$problems = $problems.append(problem)
				}
				Ok(text) =>
					if Fs.exists!(each.out) and !Build.is_generated!(each.out) {
						$problems = $problems.append(Build.foreign(each.out, each.what))
					} else if Build.write!(each.out, text) {
						$written = $written + 1
					}
			}
		}
		{ problems: $problems, written: $written }
	}

	## A .roc file rocx wrote for a .rocx file that is gone is stale, and so is a route's that is
	## gone (a route file's .roc beside it, from a rocx before routes, too: its module is under
	## Generated/); so is a story module's, but in a dev build. Each goes, unless the build wrote it
	## (`kept`).
	sweep! : Str, List(Str), Bool => {}
	sweep! = |dir, kept, dev| {
		for path in Fs.files!(dir, ".roc", |_| Bool.False) {
			rocx = "${path.drop_suffix(".roc")}.rocx"
			stale = !Fs.exists!(rocx) or Build.in_routes(dir, rocx) or (Build.in_stories(dir, path) and !dev)
			if !kept.contains(path) and stale and Build.is_generated!(path) {
				Fs.delete!(path)
			}
		}
		{}
	}

	## The browser's copy of the app in `dir`, written to `target` (`copy`: its files by path, its
	## main.roc's app, its paged roots and stylesheets, and what Api imports, `route_facts!`), then
	## checked: what it reaches but can't compile (a module that imports pf.Db), said where the import
	## that reaches it is, before the browser's build fails far from it.
	client! : Str, Str, { browser : List({ key : Str, value : Str }), main : [Some(Str), None], paged : List({ name : Str, content : Str }), sheets : List({ name : Str, css : Str }), order : List(Str), files : List(Build.HashedFile), contract : List(Routes.ContractImport) }, { client : [Some(Str), None], cwd : Str, dev : Bool, release : Bool, rocx : Str } => Try({ problems : List(Problem), notes : List(Str) }, [Failed(Str)])
	client! = |dir, target, copy, options| {
		Build.write_client!(dir, target, copy.browser, { main: copy.main, paged: copy.paged, sheets: copy.sheets, order: copy.order, files: copy.files, minify: !options.dev }, options.rocx)?
		# From what the browser builds: the main.roc rocx wrote, or the copy's apps on the web platform.
		web = Fs.join([options.rocx, "web", "platform", "main.roc"])
		roots =
			match copy.main {
				Some(_) => [Fs.join([target, "main.roc"])]
				None => ServerOnly.web_apps!(target, web)
			}
		# An app of endpoints alone (and no app of its own on the web platform): nothing for the
		# browser to build, which is no failure, but worth saying.
		notes = if (roots.is_empty()) ["rocx: ${Build.shown(options.cwd, dir)} has no component pages and no app on the web platform, so its browser's copy (${Fs.relative(options.cwd, target)}) has no main.roc: the browser has nothing to build"] else []
		platform_only = ServerOnly.server_only_modules!(Fs.join([options.rocx, "server", "platform", "main.roc"]), web)
		server_only = [{ alias: "pf", modules: platform_only }].concat(Build.server_packages!(dir))
		api_file = Fs.join([target, Build.generated, "Api.roc"])
		var $problems = []
		for reached in ServerOnly.server_only_reached!(target, roots, server_only) {
			match Build.contract_problems(reached, api_file, copy.contract, dir) {
				[] => {
					$problems = $problems.append(ServerOnly.warning!(target, dir, reached))
				}
				problems => {
					$problems = $problems.concat(problems)
				}
			}
		}
		Ok({ problems: $problems, notes })
	}

	## A module the browser's copy reaches through Api, the contract, that imports what only the
	## server has: Api imports what a route's types name, so each route whose type names it is an
	## error, at its handler in the app in `dir`, naming the type and the module. None when Api isn't
	## on the way.
	contract_problems : ServerOnly.Reached, Str, List(Routes.ContractImport), Str -> List(Problem)
	contract_problems = |reached, api_file, uses, dir| {
		server_module = reached.server_module
		# The imports from Api on: its own (the module a type names), then the ones after it.
		after_api =
			if reached.module_file == api_file {
				[]
			} else {
				match reached.chain.find_first_index(|step| step.file == api_file) {
					Ok(i) => reached.chain.drop_first(i).map(|step| step.written)
					Err(_) => return []
				}
			}
		named = after_api.first() ?? server_module
		reaches = |alias|
			if after_api.is_empty() {
				"names ${server_module}"
			} else {
				"names ${alias}, a module that imports ${Str.join_with(after_api.drop_first(1).append(server_module), ", which imports ")}"
			}
		Problem.unique(
			uses
				.keep_if(|each| each.target == named)
				.map(|each| Problem.error(Path(Fs.join([dir, "routes"].concat(each.file.split_on("/")))), Line(each.at), "${Routes.handled_name(each.method)}'s type ${each.type} ${reaches(each.alias)}, which only the server has. The browser's copy of Generated/Api, the app's contract (D-037), imports the modules a route's types name, so the browser's build can't compile it: move the type into a module that doesn't import ${server_module}, and name it from there")),
		)
	}

	## A module of the app's that Api imports for a route's type and that imports Api itself (or a
	## module that does): Roc refuses the cycle, and says so without saying which modules. Each is an
	## error at the import of Api, naming the route's type and saying what to do.
	contract_cycles! : Str, List(Routes.ContractImport) => List(Problem)
	contract_cycles! = |dir, uses| {
		generated_dir = Fs.join([dir, Build.generated])
		api = Fs.join([generated_dir, "Api.roc"])
		var $problems = []
		for target in Text.unique(uses.map(|each| each.target)) {
			if !Routes.package_name(target) {
				start = Fs.resolve(generated_dir, ["${target}.roc"])
				# The shortest way from the module to Api, by its imports: each file, and its line that imports the next.
				var $via = [{ file: start, step: None }]
				var $queue = [start]
				var $found = None
				while !$queue.is_empty() and $found == None {
					file = $queue.first() ?? ""
					$queue = $queue.drop_first(1)
					for each in ServerOnly.imports_of(file, Fs.read_or_empty!(file), []) {
						match each.target {
							File(path) =>
								if path == api and $found == None {
									$found = Some({ file, line: each.line })
								} else if !$via.any(|seen| seen.file == path) and path.starts_with("${dir}/") and !path.starts_with("${generated_dir}/") and Fs.exists!(path) {
									$via = $via.append({ file: path, step: Some({ file, written: each.written }) })
									$queue = $queue.append(path)
								}
							Platform(_) => {}
						}
					}
				}
				match $found {
					None => {}
					Some(at) => {
						var $chain = []
						var $back = at.file
						var $walking = Bool.True
						while $walking {
							match $via.find_first(|each| each.file == $back) {
								Ok({ step: Some(step), .. }) => {
									$chain = $chain.prepend(step.written)
									$back = step.file
								}
								_ => {
									$walking = Bool.False
								}
							}
						}
						module_file = Fs.relative(dir, start)
						way = Str.join_with($chain.append("Generated/Api").map(|written| "imports ${written}"), ", which ")
						for each in uses.keep_if(|use| use.target == target) {
							named = Build.qualified_in(each.type, each.alias)
							$problems = $problems.append(Problem.error(Path(at.file), Line(at.line), "${module_file} ${way}, and Generated/Api imports ${module_file} for routes/${each.file}'s ${Routes.handled_name(each.method)}, whose type ${each.type} names ${named}: a cycle, which Roc refuses. Move ${named} into a module of its own that doesn't import Generated/Api, and name it from there"))
						}
					}
				}
			}
		}
		Problem.unique($problems)
	}

	## The names in a type's text that `alias` qualifies (`News.Said`), or the alias alone.
	qualified_in : Str, Str -> Str
	qualified_in = |type, alias| {
		bytes = type.to_utf8()
		lead = "${alias}.".to_utf8()
		var $names = []
		var $i = 0
		while $i < bytes.len() {
			if Text.starts_with_at(bytes, lead, $i) and ($i == 0 or !Text.is_word(Text.at(bytes, $i - 1))) {
				end = Text.run_end(bytes, $i + lead.len(), Text.is_word)
				$names = $names.append(Text.cut(bytes, $i, end))
				$i = end
			} else {
				$i = $i + 1
			}
		}
		if ($names.is_empty()) alias else Str.join_with(Text.unique($names), ", ")
	}

	## A path as the build's messages show it: relative to `cwd`, `.` for `cwd` itself.
	shown : Str, Str -> Str
	shown = |cwd, path| {
		rel = Fs.relative(cwd, path)
		if (rel.is_empty()) "." else rel
	}

	## What `build_dir!` knows of an app before it writes a file: its packages' components, the
	## contexts and views its modules define, its route table and the trees it mounts, and each route
	## file with the module rocx writes from it. `rocx lsp` lowers one file with them (`lower!`).
	facts! : Str => Try(Facts, [Problem(Problem)])
	facts! = |dir| {
		pkgs = Build.component_packages!(dir)
		var $contexts = []
		var $views = []
		package_paths = pkgs.join_map(|pkg| pkg.paths)
		# A module an app can import whose name starts with `Route_`, which only the modules rocx
		# writes from route files may (D-246): the app's, its packages' components and the modules
		# its packages list. And one named `Lazy`, which rocx's `<Lazy>` would take the place of where
		# it is written as a tag (D-254).
		var $taken = []
		var $lazy = []
		for path in Fs.files!(dir, ".rocx", Build.is_output).concat(package_paths) {
			module_name = Fs.basename(Fs.relative(dir, path).drop_suffix(".rocx"))
			if module_name.starts_with(Routes.route_prefix) {
				$taken = $taken.append(path)
			}
			if module_name == "Lazy" {
				$lazy = $lazy.append(path)
			}
			source = Fs.read_or_empty!(path)
			for found in Transpile.contexts_defined(source) {
				if found.shared {
					$contexts = Build.put($contexts, Transpile.pascal_case(found.name), "${module_name}.${found.name}")
				}
			}
			$views = Build.views_of($views, source)
		}
		not_output = |path| {
			last = Fs.basename(path)
			last == "build" or last == "dist" or last == Build.generated
		}
		for path in Fs.files!(dir, ".roc", not_output) {
			if !Fs.exists!("${path}x") and !Build.is_generated!(path) {
				$views = Build.views_of($views, Fs.read_or_empty!(path))
				if Fs.basename_without(path, ".roc").starts_with(Routes.route_prefix) {
					$taken = $taken.append(path)
				}
				if Fs.basename_without(path, ".roc") == "Lazy" {
					$lazy = $lazy.append(path)
				}
			}
		}
		listed = Build.listed_modules!(dir)
		match $taken.concat(listed.keep_if(|path| Fs.basename_without(path, ".roc").starts_with(Routes.route_prefix))).first() {
			Ok(path) => return Err(Problem(Problem.error(Path(path), Whole, "a module's name can't start with ${Routes.route_prefix}, which rocx gives the modules it writes from route files (D-246): rename it")))
			Err(_) => {}
		}
		match $lazy.concat(listed.keep_if(|path| Fs.basename_without(path, ".roc") == "Lazy")).first() {
			Ok(path) => return Err(Problem(Problem.error(Path(path), Whole, "a module can't be named Lazy, which is rocx's <Lazy> tag, a part whose code loads when it first shows (D-254): rename it")))
			Err(_) => {}
		}
		# Route files (`routes/blog/[slug]/+page.rocx`) are modules rocx writes under Generated/.
		routes = Fs.join([dir, "routes"])
		route_files = Routes.find_route_files!(routes)
		table =
			match Routes.route_table(route_files) {
				Ok(made) => made
				Err(Problem(problem)) => return Err(Problem(Problem.under(problem, dir)))
			}
		# The trees the app's mounts mount (D-167): a package's route files, written under
		# Generated/<Tree>/ as the app's are under Generated/, their paths under the mount's.
		trees =
			match Routes.trees!(dir, table) {
				Ok(found) => found
				Err(Problem(problem)) => return Err(Problem(Problem.under(problem, dir)))
			}
		routed =
			Routes.entries(table)
				.map(|entry| { path: Fs.join([routes].concat(entry.file.split_on("/"))), entry, out: Fs.join([dir, Build.generated, "${entry.module_name}.roc"]), module_path: "${Build.generated}/${entry.module_name}", tree: None })
				.concat(trees.join_map(|tree| Routes.entries(tree.table).map(|entry| { path: Fs.join([tree.routes].concat(entry.file.split_on("/"))), entry, out: Fs.join([dir, Build.generated, tree.dir, "${entry.module_name}.roc"]), module_path: "${Build.generated}/${tree.dir}/${entry.module_name}", tree: Some({ routes: tree.routes, dir: tree.dir, named: tree.named, own: tree.own }) })))
		Ok({ dir, pkgs, contexts: $contexts, views: $views, table, trees, routed, route_files })
	}

	## A route file's source as it is transpiled: its components linked in, and a tree's imports
	## written from its module's place.
	linked_route = |read, each, dir, pkgs| {
		path = each.path
		out = each.out
		match each.tree {
			None => Build.link_components(read, path, dir, pkgs)
			# A tree's file imports its package by its folder's name, as the app's header names it,
			# and its generated modules from beside its routes/ (`../Generated/Api`): the app's.
			Some(tree) => {
				renamed = if (tree.own != tree.named) Build.rename_package_imports(read, tree.own, tree.named) else read
				Build.link_components(Routes.tree_imports(renamed, { path, out, routes: tree.routes, home: dir, dir: tree.dir }), out, dir, pkgs)
			}
		}
	}

	## The Roc rocx writes from the .rocx file at `path` (absolute) when it holds `source`, where it
	## writes it, as the server's copy of a dev build has them, and the transpiler's warnings: what
	## `rocx lsp` gives the Roc compiler's language server for a buffer not saved yet. `NotInApp` for
	## a file the app doesn't build (a package's own, a story's outside a dev build).
	lower! : Facts, Str, Str => Try({ out : Str, code : Str, warnings : List(Problem) }, [Problem(Problem), NotInApp])
	lower! = |facts, path, source| {
		dir = facts.dir
		file = path
		options = |module_path| { module_path, client: Bool.False, contexts: facts.contexts, views: facts.views, route: Bool.False, dev: Bool.True, release: Bool.False, files: [] }
		match facts.routed.find_first(|each| each.path == path) {
			Ok(each) => {
				made =
					match Transpile.transpile_module(Build.linked_route(source, each, dir, facts.pkgs), file, options(each.module_path)) {
						Ok(m) => m
						Err(refusal) => return Err(Problem(Build.refused(path, refusal)))
					}
				place = { name: each.entry.module_name, source: path, generated: each.out }
				code =
					match each.tree {
						None => Routes.route_module(made.code, place)?
						Some(_) => Routes.tree_route_module(made.code, place)?
					}
				Ok({ out: each.out, code, warnings: made.warnings.map(|warning| Build.warned(path, warning)) })
			}
			Err(_) => {
				relative = Fs.relative(dir, path)
				if Build.never_built(dir, path) or relative.starts_with("routes/") {
					return Err(NotInApp)
				}
				match Transpile.transpile_module(Build.link_components(source, path, dir, facts.pkgs), file, options(relative.drop_suffix(".rocx"))) {
					Ok(made) => Ok({ out: "${path.drop_suffix(".rocx")}.roc", code: made.code, warnings: made.warnings.map(|warning| Build.warned(path, warning)) })
					Err(refusal) => Err(Problem(Build.refused(path, refusal)))
				}
			}
		}
	}

	## Whether rocx never builds the .rocx file at `path` as part of the app in `dir`, whatever the
	## app's files say: it is outside the app, or one rocx wrote (under Generated/).
	never_built : Str, Str -> Bool
	never_built = |dir, path| {
		relative = Fs.relative(dir, path)
		relative.starts_with("..") or relative.starts_with("${Build.generated}/")
	}

	## What the transpiler refused in the file at `path`, as a problem there: at its line and column,
	## or the whole file for a crash, which says no place.
	refused : Str, [Rocx(Transpile.RocxError), Crash(Str)] -> Problem
	refused = |path, refusal|
		match refusal {
			Rocx(problem) => Problem.error(Path(path), Spot({ line: problem.line, column: problem.column }), problem.reason)
			Crash(message) => Problem.error(Path(path), Whole, message)
		}

	## A warning the transpiler gave for the file at `path`, at its line and column.
	warned : Str, Transpile.RocxError -> Problem
	warned = |path, warning| Problem.warning(Path(path), Spot({ line: warning.line, column: warning.column }), warning.reason)

	## A .rocx file whose .roc beside it (`out`) is one rocx didn't write, so it can't write its own.
	foreign_beside : Str, Str, Str -> Problem
	foreign_beside = |path, out, cwd| Problem.error(Path(path), Whole, "${Fs.relative(cwd, out)} exists and was not written by rocx; rename one of them")

	## A file where rocx writes `what` (a module of Generated/) that rocx didn't write.
	foreign : Str, Str -> Problem
	foreign = |out, what| Problem.error(Path(out), Whole, "rocx writes ${what} here, and didn't write this file: rename it")

	## A +server file (`file`) that answers nothing.
	answers_nothing : Str -> Problem
	answers_nothing = |file| Problem.error(Path(file), Whole, "a +server answers methods: define one of ${Str.join_with(Routes.answerable.map(Routes.handled_name), ", ")}, or respond!, or a channel (channel!)")

	## What the route files' checks find across them (Routes), each at its file under `routes/`.
	route_problems : Routes.Table, List(Routes.Source) -> List(Problem)
	route_problems = |table, sources| Routes.view_problems(table, sources).concat(Routes.meta_problems(table, sources)).concat(Routes.middleware_problems(table, sources)).concat(Routes.contract_problems(table, sources))

	## D-070: a match arm stays while its value changes, its names getters (`Ok(data) => <PostsView
	## data={data} />`); so does a `.map` row while its item does (D-071). A component given one, whose body reads that prop once, as it runs (`{ now, .. }
	## = data`), never shows the new value: before D-070 the arm was made anew for each, and such a
	## component was written for that. Each such call, a warning at its prop.
	held_once : List({ tag : Str, prop : Str, name : Str, line : U64, column : U64, file : Str, path : Str }), List({ component : Str, prop : Str, line : U64, column : U64, file : Str }) -> List(Problem)
	held_once = |handed, once|
		handed.keep_oks(
			|h| {
				tag = h.tag.split_on(".").last() ?? h.tag
				read = once.find_first(|o| o.component == tag and o.prop == h.prop)?
				reason = "${h.name} changes while the part showing it stays (a match arm's value, or a .map row's item), and ${tag} reads ${h.prop} once, as it runs (${read.file}:${read.line.to_str()}:${read.column.to_str()}), so it won't show the new one: read ${h.prop} where ${tag} uses it (untrack!(|| …) if one read is meant), or, for a part made anew for each value, a row keyed by it: {...[${h.name}].map(|one| <${tag} key={one} …/>)}"
				Ok(Problem.warning(Path(h.path), Spot({ line: h.line, column: h.column }), reason))
			},
		)

	## `list` with `key` set to `value` (replacing what it had).
	put : List({ key : Str, value : Str }), Str, Str -> List({ key : Str, value : Str })
	put = |list, key, value|
		match list.find_first_index(|each| each.key == key) {
			Ok(i) => list.set(i, { key, value }) ?? list
			Err(_) => list.append({ key, value })
		}

	## The value of `key`, if `list` has one.
	get : List({ key : Str, value : Str }), Str -> [Some(Str), None]
	get = |list, key|
		match list.find_first(|each| each.key == key) {
			Ok(found) => Some(found.value)
			Err(_) => None
		}

	## How each component is called, with `source`'s: a name some module defines with `view!` stays `view!`.
	views_of : List({ key : Str, value : Str }), Str -> List({ key : Str, value : Str })
	views_of = |known, source|
		Transpile.views_defined(source).fold(known, |so_far, found| Build.put(so_far, found.key, if (Build.get(so_far, found.key) == Some("view!")) "view!" else found.value))

	## Whether rocx wrote `path`: its last line is the marker (a file that only mentions it, in a string, isn't).
	is_generated! : Str => Bool
	is_generated! = |path| (Text.lines(Text.trim_end(Fs.read_or_empty!(path))).last() ?? "").starts_with(Transpile.marker)

	## Writes `content` to `path` unless it is there already (a watcher that sees the file would
	## rebuild again): whether it wrote it.
	write! : Str, Str => Bool
	write! = |path, content| {
		if Fs.exists!(path) and Fs.read_or_empty!(path) == content {
			Bool.False
		} else {
			_ = Fs.write!(path, content)
			Bool.True
		}
	}

	## A package component's code, its last line naming the package's file (`from`, relative to it).
	reattribute : Str, Str -> Str
	reattribute = |code, from| {
		lines = Text.lines(code)
		# The marker's line, then the empty one after the code's last newline.
		count = lines.len()
		last = if (count >= 2) lines.get(count - 2) ?? "" else ""
		if count >= 2 and last.starts_with("${Transpile.marker} ") and (lines.get(count - 1) ?? "") == "" {
			Str.join_with(lines.take_first(count - 2).append("${Transpile.marker} ${from}: edit that file, not this one. Line N here is line N there.").append(""), "\n")
		} else {
			code
		}
	}

	## `import <own>.X` as `import <name>.X`, at the start of each line.
	rename_package_imports : Str, Str, Str -> Str
	rename_package_imports = |source, own, name|
		Str.join_with(
			Text.lines(source).map(
				|line| {
					bytes = line.to_utf8()
					if line.starts_with("import") {
						after = Text.skip_space(bytes, 6)
						if after > 6 and Text.starts_with_at(bytes, "${own}.".to_utf8(), after) {
							"import ${name}.".concat(Text.rest(bytes, after + own.to_utf8().len() + 1))
						} else {
							line
						}
					} else {
						line
					}
				},
			),
			"\n",
		)

	## The app's stylesheet: every <style>, scoped to the markup it styles (a component's, or a
	## file's), in the order of their files and lines, each after a comment that says whose it is.
	stylesheet : List({ file : Str, line : U64, component : [Some(Str), None], css : Str }) -> Str
	stylesheet = |styles| {
		ordered = styles.sort_with(
			|a, b|
				match Text.order(a.file, b.file) {
					Same => if (a.line < b.line) Before else if (a.line > b.line) After else Same
					other => other
				},
		)
		Str.join_with(
			ordered.map(
				|style| {
					owner =
						match style.component {
							Some(name) => ", ${name}"
							None => ""
						}
					"/* ${style.file}${owner} */\n${style.css}"
				},
			),
			"\n\n",
		)
	}

	## The stylesheet's file name in the browser's copy (`static/rocx/`, served at /rocx/):
	## `styles-`, then its bytes' FNV-1a hash, 64 bits in 16 hex digits, so a change to any <style>
	## is a new name, and the browser may keep a name's file for good (the host says so: `immutable`).
	stylesheet_name : Str -> Str
	stylesheet_name = |css| {
		start : U64
		start = 0xcbf29ce484222325
		prime : U64
		prime = 0x100000001b3
		hash = css.to_utf8().fold(start, |h, b| h.bitwise_xor(b.to_u64()).times_wrap(prime))
		"styles-${Text.pad_start(Text.in_base(hash, 16), 16, "0")}.css"
	}

	## Generated/Styles.roc: the stylesheet (`stylesheet`), which the root layout puts in its <head>
	## (`<NoHydration>{Styles.style}</NoHydration>`): a <link> to its file when the build writes one (`sheet`: a browser's
	## copy, for an app of component pages), or else the stylesheet inline, in a <style>.
	styles_module : Str, [Some({ name : Str, css : Str }), None] -> Str
	styles_module = |css, sheet| {
		literal =
			if css.is_empty() {
				"\tcss = \"\""
			} else {
				lines = Str.join_with(Text.lines(css).map(|line| "\t\t${Text.roc_string(line)},"), "\n")
				"\tcss = Str.join_with([\n${lines}\n\t], \"\\n\")"
			}
		href =
			match sheet {
				Some(file) => "/rocx/${file.name}"
				None => ""
			}
		style_value =
			if css.is_empty() {
				"Html.empty()"
			} else if href.is_empty() {
				"Html.element(\"style\", [], [Html.source_text(css)])"
			} else {
				"Html.void(\"link\", [Html.attr(\"rel\", \"stylesheet\"), Html.attr(\"href\", href)])"
			}
		Str.join_with(
			[
				"## Every <style> in the app's .rocx files, scoped to the markup it styles (a component's, or at a",
				"## file's top level the file's), as one stylesheet, which the root layout puts in its <head>:",
				"## `<NoHydration>{Styles.style}</NoHydration>`. Written by rocx: edit the <style>s.",
				"import pf.Html",
				"",
				"Styles := [].{",
				"\t## The stylesheet's text.",
				"\tcss : Str",
				literal,
				"",
				"\t## Where the browser gets it: a file whose name is its content's hash, beside start.js (`/rocx/styles-<hash>.css`),",
				"\t## which it keeps; empty when the build has no browser's copy to put it in (then `style` is inline).",
				"\thref : Str",
				"\thref = ${Text.roc_string(href)}",
				"",
				"\t## The stylesheet in a page's <head>: a <link> to `href`, or the stylesheet in a <style> when",
				"\t## there is no file; nothing when no file has a <style>.",
				"\tstyle : Html",
				"\tstyle = ${style_value}",
				"}",
				"",
				"${Transpile.marker} every .rocx file's <style>: rocx build writes it.",
				"",
			],
			"\n",
		)
	}

	## start.js as a page loads it (D-158): the engine's page side (web/engine.js), then
	## the bootstrap (web/start.js) without its import of it.
	start_js : Str, Str -> Str
	start_js = |engine, bootstrap| {
		lines = bootstrap.split_on("\n").keep_if(|line| !line.starts_with("import { Engine } from"))
		Str.concat(engine, Str.concat("\n", Str.join_with(lines, "\n")))
	}

	## Relative paths in an app's, a package's or a platform's header, made relative to `to` instead of `from`.
	move_header : Str, Str, Str -> Str
	move_header = |code, from, to| {
		bytes = code.to_utf8()
		start =
			match Build.header_start(bytes) {
				Ok(at) => at
				Err(_) => return code
			}
		open =
			match Text.index_of_byte(bytes, '{', start) {
				Ok(at) => at
				Err(_) => return code
			}
		var $end = open
		var $depth = 0
		var $closed = Bool.False
		while $end < bytes.len() and !$closed {
			c = Text.at(bytes, $end)
			if c == '{' {
				$depth = $depth + 1
				$end = $end + 1
			} else if c == '}' {
				$depth = $depth - 1
				if $depth == 0 {
					$closed = Bool.True
				} else {
					$end = $end + 1
				}
			} else {
				$end = $end + 1
			}
		}
		header = Text.slice(bytes, start, $end)
		# Each "./…" or "../…" string in it.
		var $out = []
		var $i = 0
		while $i < header.len() {
			if Text.at(header, $i) == '"' {
				close = Text.index_of_byte(header, '"', $i + 1) ?? header.len()
				inside = Text.cut(header, $i + 1, close)
				relative_path = inside.starts_with("./") or inside.starts_with("../")
				if relative_path and close < header.len() {
					moved = Fs.relative(Fs.dirname(to), Fs.resolve(Fs.dirname(from), [inside]))
					moved_shown = Fs.dotted(moved)
					$out = $out.concat(Text.json_string(moved_shown).to_utf8())
					$i = close + 1
				} else if close < header.len() {
					$out = $out.concat(Text.slice(header, $i, close + 1))
					$i = close + 1
				} else {
					$out = $out.concat(Text.slice(header, $i, header.len()))
					$i = header.len()
				}
			} else {
				$out = $out.append(Text.at(header, $i))
				$i = $i + 1
			}
		}
		Text.cut(bytes, 0, start).concat(Str.from_utf8_lossy($out)).concat(Text.rest(bytes, $end))
	}

	## Where the first line starting with `app`, `package` or `platform` (a whole word) is.
	header_start : List(U8) -> Try(U64, [NotFound])
	header_start = |bytes| {
		var $at = 0
		while $at <= bytes.len() {
			for word in ["app", "package", "platform"] {
				w = word.to_utf8()
				if Text.starts_with_at(bytes, w, $at) and !Text.is_word(Text.at(bytes, $at + w.len())) {
					return Ok($at)
				}
			}
			match Text.index_of_byte(bytes, '\n', $at) {
				Ok(newline) => {
					$at = newline + 1
				}
				Err(_) => {
					$at = bytes.len() + 1
				}
			}
		}
		Err(NotFound)
	}

	## The browser's copy of the app under `dir`, in `out`: every .roc file, at the same place, but
	## a `<NoHydration>` has no children and a route file no middleware (`client` has the browser's
	## code for each .rocx file, by its path). Build output (`build/`, `dist/`) stays out, and so does
	## an app on the server platform (the app's own main.roc): it is the server's program, which the
	## browser's copy can't compile. `main`: for an app of component pages, the browser's app
	## (main.roc), with the app's directory as the build shows it; an app of endpoints alone has none.
	## `paged`: for an app with two or more pages (D-226), its paged roots (`Generated/Paged.roc`, and
	## a mounted tree's `Generated/<Tree>/Paged.roc`), the copy's alone, with the program the
	## browser's wasm is built from, `paged.roc`; `main.roc` stays what a phone builds.
	## `sheets`: the app's stylesheet and each mounted tree's (D-167), written as files beside start.js
	## (`static/rocx/<name>`).
	write_client! : Str, Str, List({ key : Str, value : Str }), { main : [Some(Str), None], paged : List({ name : Str, content : Str }), sheets : List({ name : Str, css : Str }), order : List(Str), files : List(Build.HashedFile), minify : Bool }, Str => Try({}, [Failed(Str)])
	write_client! = |dir, out, client, wrote, rocx| {
		main = wrote.main
		sheets = wrote.sheets
		root = Fs.resolve(dir, [])
		target = Fs.resolve(out, [])
		if target == root or (Fs.relative(target, root).split_on("/").first() ?? "") != ".." {
			return Err(Failed("--client ${out}: it would hold ${dir} itself"))
		}
		ours = Fs.join([target, ".rocx-client"])
		if Fs.exists!(target) and !Fs.exists!(ours) {
			return Err(Failed("--client ${out}: it exists and rocx didn't write it"))
		}
		# What rocx wrote before goes, but the wasm built from it stays (`static/rocx/*.wasm`): rocx
		# doesn't build it, so a server serving the app goes on serving pages that hydrate until the
		# wasm's own build replaces it.
		Build.clear!(target, "")
		skip = |path| {
			last = Fs.basename(path)
			Fs.resolve(path, []) == target or last == "build" or last == "dist"
		}
		server = Fs.resolve(Fs.join([rocx, "server", "platform", "main.roc"]), [])
		on_server = |path, code|
			match ServerOnly.platform_of(code) {
				Some(named) => Fs.resolve(Fs.dirname(path), [named]) == server
				None => Bool.False
			}
		for path in Fs.files!(dir, ".roc", skip) {
			to = Fs.join([target, Fs.relative(dir, path)])
			code =
				match Build.get(client, "${path.drop_suffix(".roc")}.rocx") {
					Some(browser_code) => browser_code
					None => Fs.read_or_empty!(path)
				}
			if !on_server(path, code) {
				_ = Build.write!(to, Build.move_header(code, path, to))
			}
		}
		# The content collections' files (D-042), which their modules import: the browser's copy has them
		# too, for a component that reads one.
		content = Fs.join([dir, "content"])
		if Fs.is_dir!(content) {
			for path in Fs.files!(content, ".md", skip) {
				_ = Build.write!(Fs.join([target, Fs.relative(dir, path)]), Fs.read_or_empty!(path))
			}
		}
		# An app of component pages: the browser's app (main.roc, its root the app's page), and what
		# a page loads beside the wasm built from it (`static/rocx/`, served at /rocx/): start.js (the
		# engine's page side and the bootstrap) and the stylesheet. start.js is minified but in a dev
		# build (`Minify`).
		match main {
			Some(shown_dir) => {
				main_module = Routes.client_main_module({ web: Build.web_platform!(target, rocx), package_lines: Build.header_packages!(dir, target), dir: shown_dir })
				_ = Build.write!(Fs.join([target, "main.roc"]), main_module)
				if !wrote.paged.is_empty() {
					for each in wrote.paged {
						_ = Build.write!(Fs.join([target, Build.generated, "${each.name}.roc"]), each.content)
					}
					_ = Build.write!(Fs.join([target, Build.browser_program_name]), Routes.paged_main_module({ web: Build.web_platform!(target, rocx), package_lines: Build.header_packages!(dir, target), dir: shown_dir }))
				}
				# The engine's page side (web/engine.js) and the bootstrap in one file, start.js
				# (D-158): one request, kept a year by D-148's version as start.js is.
				bootstrap = Build.start_js(Fs.read_or_empty!(Fs.join([rocx, "web", "engine.js"])), Fs.read_or_empty!(Fs.join([rocx, "web", "start.js"])))
				_ = Build.write!(Fs.join([target, "static", "rocx", "start.js"]), if (wrote.minify) Minify.js(bootstrap) else bootstrap)
				for file in sheets {
					_ = Build.write!(Fs.join([target, "static", "rocx", file.name]), file.css)
				}
				Build.write_files!(dir, target, wrote.files)?
				listed = sheets.map(|file| "/rocx/${file.name}").concat(wrote.files.map(|file| "/${file.name}"))
				_ = Build.write!(Fs.join([target, "static", Hashed.list_file]), Str.join_with(listed.append(""), "\n"))
				_ = Build.write!(Fs.join([target, Build.order_file]), Str.join_with(wrote.order.append(""), "\n"))
			}
			None => {}
		}
		# Where the app is, from here: rocx check points a report about the copy at the app's file.
		_ = Fs.write!(ours, "The browser's copy of an app, written by rocx generate --client: don't edit.\n${Build.client_app_lead}${Fs.relative(target, root)}\n")
		Ok({})
	}

	## A file of the app's static/ served by its content's hash too (D-281): its path there, its name with
	## the hash (`css/theme-<hash>.css`), and where it names others.
	HashedFile : { path : Str, name : Str, refs : List({ from : U64, to : U64, path : Str, suffix : Str }) }

	## The browser's copy's list of the app's stylesheets in the order its pages apply them, for a phone
	## (`sheet_order`): beside its main.roc, not served.
	order_file : Str
	order_file = "sheets.txt"

	## The paths of the app's files, under its static/. `rocx/` there is the platform's.
	static_files! : Str => List(Str)
	static_files! = |dir| {
		root = Fs.join([dir, "static"])
		if Fs.is_dir!(root) {
			Text.sorted(Fs.files!(root, "", |_| Bool.False).map(|path| Fs.relative(root, path)).keep_if(|path| !path.starts_with("rocx/")))
		} else {
			[]
		}
	}

	## The app's own code, as it is written: its .rocx files (`units`, a package's not) and its .roc.
	own_code! : Str, List(Build.Unit) => List(Str)
	own_code! = |dir, units| {
		skip = |path| Build.is_output(path) or Fs.basename(path) == Build.generated
		var $codes = units.keep_oks(
			|unit|
				match (unit.kind, unit.read) {
					(Package(_), _) | (_, Taken) => Err(NotOwn)
					(_, Read(text)) => Ok(text)
				},
		)
		for path in Fs.files!(dir, ".roc", skip) {
			if !Build.is_generated!(path) {
				$codes = $codes.append(Fs.read_or_empty!(path))
			}
		}
		$codes
	}

	## Whether the app's code imports Generated/Files, which is written for it alone.
	names_files : List(Str) -> Bool
	names_files = |codes|
		codes.any(
			|code|
				code.contains("${Build.generated}/Files") and Text.lines(code).any(
					|line| {
						words = Text.trim(line).split_on(" ")
						words.first() == Ok("import") and (words.get(1) ?? "").ends_with("${Build.generated}/Files")
					},
				),
		)

	## Whether Generated/Files, if the app's code asks for it, has what static/ holds now: `rocx dev` builds
	## again when a file there came or went.
	files_listed! : Str => Bool
	files_listed! = |dir| {
		out = Fs.join([dir, Build.generated, "Files.roc"])
		!Fs.exists!(out) or Fs.read_or_empty!(out) == Hashed.module_text(Build.static_files!(dir), [], Transpile.marker)
	}

	## The files of static/ that the app's code takes from Generated/Files.
	taken_files : List(Str), List(Str) -> List(Str)
	taken_files = |statics, codes| if (Build.names_files(codes)) statics.keep_if(|path| codes.any(|code| Hashed.takes_field(code, Hashed.field(path)))) else []

	## The files of static/ (`statics`) the app may name, and those they name, read: a file nothing
	## mentions isn't.
	hashed! : Str, List(Str), List(Str), List(Build.Unit) => List(Hashed.Read)
	hashed! = |dir, statics, codes, units| {
		if statics.is_empty() {
			return []
		}
		mentioned = units.join_map(
			|unit|
				match unit.read {
					Read(text) => Hashed.mentioned(statics, text)
					Taken => []
				},
		)
		var $paths = Text.unique(mentioned.concat(Build.taken_files(statics, codes)))
		var $read = []
		var $i = 0
		while $i < $paths.len() {
			path = $paths.get($i) ?? ""
			$i = $i + 1
			match File.read_bytes!(Fs.join([dir, "static", path])) {
				Ok(bytes) => {
					refs = Hashed.known_refs(statics, path, Hashed.refs(path, bytes).refs)
					$read = $read.append({ path, digest: Hashed.digest(bytes), refs })
					for ref in refs {
						if !$paths.contains(ref.path) {
							$paths = $paths.append(ref.path)
						}
					}
				}
				Err(CantRead(_)) => {}
			}
		}
		$read
	}

	## Of the files read (`read`, `names` their hashed names), those the code rocx wrote names, the ones
	## Generated/Files is asked for, and those they name: the ones to copy.
	named_files : List(Hashed.Read), List({ key : Str, value : Str }), List(Str), List(Str), Build.Lowered -> List(Build.HashedFile)
	named_files = |read, names, statics, codes, made| {
		written = made.codes.concat(made.styles.concat(made.tree_styles.map(|each| each.style)).map(|style| style.css))
		by_code = names.keep_if(
			|each| {
				name = Address.encoded(Fs.basename(each.value))
				written.any(|code| code.contains(name))
			},
		).map(|each| each.key)
		reached = Hashed.reached(read, by_code.concat(Build.taken_files(statics, codes)))
		read.keep_if(|file| reached.contains(file.path)).keep_oks(
			|file| {
				found = names.find_first(|each| each.key == file.path)?
				Ok({ path: file.path, name: found.value, refs: file.refs })
			},
		)
	}

	## A warning at each `import(…)` of a script among `files` whose address only running it can say:
	## it asks for the file as it is, which nobody keeps, where the rest of the script's have their hash.
	computed_imports! : Str, List(Build.HashedFile) => List(Problem)
	computed_imports! = |dir, files| {
		var $problems = []
		for file in files {
			path = Fs.join([dir, "static", file.path])
			bytes = File.read_bytes!(path) ?? []
			for at in Hashed.refs(file.path, bytes).computed {
				$problems = $problems.append(Problem.warning(Path(path), Spot({ line: Text.line_of(bytes, at), column: Text.column(bytes, at) }), "import(…) of an address the script works out: rocx can't give it the file's hash, so the browser loads the file by its plain name, asked for again each time, and as another module than the one an import of its name in quotes loads. Write the name in quotes: import(\"./chart.js\")"))
			}
		}
		$problems
	}

	## The hashed copies written into the browser's copy at `target`, each beside where its file is
	## served: what a stylesheet or a script names by its own hashed name, the rest as it is.
	write_files! : Str, Str, List(Build.HashedFile) => Try({}, [Failed(Str)])
	write_files! = |dir, target, files| {
		names = files.map(|file| { key: file.path, value: file.name })
		for file in files {
			from = Fs.join([dir, "static", file.path])
			to = Fs.join([target, "static", file.name])
			Fs.make_dirs!(Fs.dirname(to))
			if file.refs.is_empty() {
				match File.copy!(from, to) {
					Ok({}) => {}
					Err(CantCopy(why)) => return Err(Failed(why))
				}
			} else {
				bytes =
					match File.read_bytes!(from) {
						Ok(found) => found
						Err(CantRead(why)) => return Err(Failed(why))
					}
				match File.write_bytes!(to, Hashed.rewritten(bytes, file.path, file.refs, names)) {
					Ok({}) => {}
					Err(CantWrite(why)) => return Err(Failed(why))
				}
			}
		}
		Ok({})
	}

	## The app's stylesheets in the order its root layout links them (`linked`), for a phone, which may
	## have no document to read it in: a line each, its address, a tab and its `media`. Those a phone's
	## build has: the components' (`own`; first, where the layout doesn't say), the hashed ones
	## (`files`), then the mounted trees'.
	sheet_order : List(Transpile.Sheet), List(Str), List(Str), List(Str) -> List(Str)
	sheet_order = |linked, own, trees, files| {
		own_lines = own.map(|name| "/rocx/${name}\t")
		says = linked.any(|each| each == Own)
		in_layout = linked.join_map(
			|each|
				match each {
					Own => own_lines
					Linked({ href, media }) => if (files.any(|name| "/${Address.encoded(name)}" == href)) ["${href}\t${media}"] else []
				},
		)
		Text.unique((if (says) [] else own_lines).concat(in_layout).concat(trees.map(|name| "/rocx/${name}\t")))
	}

	## Empties `dir` but for the wasm built from the copy (`static/rocx/*.wasm`, by its path inside it),
	## which stays where it is; a directory left empty goes.
	clear! : Str, Str => {}
	clear! = |dir, inside| {
		if !Fs.exists!(dir) {
			return {}
		}
		for entry in Fs.entries!(dir) {
			path = Fs.join([dir, entry])
			named = if (inside.is_empty()) entry else Fs.join([inside, entry])
			if Fs.is_dir!(path) {
				Build.clear!(path, named)
				if Fs.entries!(path).is_empty() {
					Fs.delete_all!(path)
				}
			} else if !(Fs.dirname(named) == "static/rocx" and named.ends_with(".wasm")) {
				Fs.delete!(path)
			}
		}
		{}
	}

	## A path as Roc resolves it, through symbolic links (`/tmp` is `/private/tmp` on macOS): its
	## nearest directory that is there, resolved, and the rest as it is.
	real! : Str => Str
	real! = |path| {
		var $at = path
		var $rest = []
		while !Fs.exists!($at) and Fs.dirname($at) != $at {
			$rest = $rest.prepend(Fs.basename($at))
			$at = Fs.dirname($at)
		}
		base = if (Fs.exists!($at)) Fs.real!($at) else $at
		Fs.join([base].concat($rest))
	}

	## The web platform's main.roc, as the browser's app at `out` names it.
	web_platform! : Str, Str => Str
	web_platform! = |out, rocx| {
		Fs.dotted(Fs.relative(Build.real!(out), Build.real!(Fs.join([rocx, "web", "platform", "main.roc"]))))
	}

	## The `{ … }` of the first `app [program] { … }` header in `code` (`Header.app_header`).
	app_header : Str, Bool -> Try(Str, [NotFound])
	app_header = |code, program_only| Header.app_header(code, program_only)

	## Each `name: "path"` in a header (`Header.named_paths`).
	named_paths : Str, Bool -> List({ name : Str, is_platform : Bool, path : Str })
	named_paths = |header, with_platform| Header.named_paths(header, with_platform)

	## The packages the app's server half names in its header (main.roc's, or another
	## `app [program]`'s), besides its platform, each as the browser's app at `out` names it.
	header_packages! : Str, Str => List(Str)
	header_packages! = |dir, out| {
		named = if (Fs.exists!(Fs.join([dir, "main.roc"]))) ["main.roc"] else Fs.entries!(dir).keep_if(|entry| entry.ends_with(".roc"))
		for entry in named {
			match Build.app_header(Fs.read_or_empty!(Fs.join([dir, entry])), Bool.True) {
				Err(_) => {}
				Ok(header) => {
					var $lines = []
					for each in Build.named_paths(header, Bool.True) {
						if !each.is_platform {
							if !(each.path.starts_with("./") or each.path.starts_with("../")) {
								$lines = $lines.append("${each.name}: ${Text.json_string(each.path)}")
							} else {
								# A package of the server's half (it names the server platform) is the browser's as
								# its browser.roc says, or not at all.
								resolved = Fs.resolve(dir, [each.path])
								seen =
									match ServerOnly.for_browser!(resolved).seen {
										Same => Some(resolved)
										Browser(browser) => Some(browser)
										Hidden => None
									}
								match seen {
									Some(path) => {
										moved = Fs.relative(Build.real!(out), Build.real!(path))
										$lines = $lines.append("${each.name}: ${Text.json_string(Fs.dotted(moved))}")
									}
									None => {}
								}
							}
						}
					}
					return $lines
				}
			}
		}
		[]
	}

	## What the app's own .roc and .rocx files (route files' too; not one rocx wrote) still use of
	## APIs that are gone (`Retired`): a problem at each line, saying what to write instead. A
	## package is the one its header names, by the folder its main.roc is in.
	retired! : Str => List(Problem)
	retired! = |dir| {
		skip = |path| {
			last = Fs.basename(path)
			last == "build" or last == "dist" or last == Build.generated
		}
		shorthands = Build.header_names!(dir)
		api = Build.renamed_api!(dir)
		var $found = []
		for path in Fs.files!(dir, ".roc", skip).concat(Fs.files!(dir, ".rocx", skip)) {
			code = Fs.read_or_empty!(path)
			if !(Text.lines(Text.trim_end(code)).last() ?? "").starts_with(Transpile.marker) {
				for problem in Retired.problems(code, { rocx: path.ends_with(".rocx"), shorthands, api }) {
					$found = $found.append(Problem.error(Path(path), Line(problem.line), problem.said))
				}
			}
		}
		if Fs.exists!(Fs.join([dir, Mobile.old_file])) {
			$found = $found.append(Problem.error(Path(Fs.join([dir, Mobile.old_file])), Line(1), Mobile.moved))
		}
		$found
	}

	## The Api names the app's endpoints had before D-215 (`get_api_tasks_id`), each with its name
	## now (`get_tasks_id`): none when its routes can't be read, which the build says itself.
	renamed_api! : Str => List({ old : Str, new : Str })
	renamed_api! = |dir| {
		routes = Fs.join([dir, "routes"])
		match Routes.route_table(Routes.find_route_files!(routes)) {
			Ok(table) => {
				var $sources = []
				for server in table.servers {
					$sources = $sources.append({ file: server.file, defs: Routes.definitions(Fs.read_or_empty!(Fs.join([routes].concat(server.file.split_on("/"))))) })
				}
				Routes.renamed_api(table, $sources)
			}
			Err(_) => []
		}
	}

	## What the app's header calls each package, with the folder its main.roc is in
	## (`{ name: "g", folder: "guard" }`), and its platform (`folder: "pf"`): none without a header.
	header_names! : Str => List({ name : Str, folder : Str })
	header_names! = |dir| {
		named = if (Fs.exists!(Fs.join([dir, "main.roc"]))) ["main.roc"] else Fs.entries!(dir)
		for entry in named {
			path = Fs.join([dir, entry])
			if entry.ends_with(".roc") and !Fs.is_dir!(path) {
				match Build.app_header(Fs.read_or_empty!(path), Bool.False) {
					Ok(header) => return Build.named_paths(header, Bool.True).map(|each| { name: each.name, folder: if (each.is_platform) "pf" else Fs.basename(Fs.dirname(Fs.resolve(dir, [each.path]))) })
					Err(_) => {}
				}
			}
		}
		[]
	}

	## The first of the app's own .roc files (a route file's too; not one rocx wrote) whose code has
	## `word` in it, and its first line that has it.
	naming! : Str, Str => [Some({ path : Str, line : U64 }), None]
	naming! = |dir, word| {
		skip = |path| {
			last = Fs.basename(path)
			last == "build" or last == "dist" or last == Build.generated
		}
		for path in Fs.files!(dir, ".roc", skip) {
			code = Fs.read_or_empty!(path)
			if code.contains(word) and !(Text.lines(Text.trim_end(code)).last() ?? "").starts_with(Transpile.marker) {
				line = Text.lines(code).find_first_index(|each| each.contains(word)) ?? 0
				return Some({ path, line: line + 1 })
			}
		}
		None
	}

	## The modules the packages the app's headers name by a path list (`package [Consent,
	## ConsentServer]`), each its file's path. (A package named by a URL isn't read.)
	listed_modules! : Str => List(Str)
	listed_modules! = |dir| {
		var $found = []
		for entry in Fs.entries!(dir) {
			if entry.ends_with(".roc") and !Fs.is_dir!(Fs.join([dir, entry])) {
				header = Build.app_header(Fs.read_or_empty!(Fs.join([dir, entry])), Bool.False) ?? ""
				for each in Build.named_paths(header, Bool.False) {
					if !each.path.contains("://") {
						main = Fs.resolve(dir, [each.path])
						listed = (ServerOnly.package_header(Fs.read_or_empty!(main)) ?? { listed: [], deps: "" }).listed
						$found = $found.concat(listed.map(|name| Fs.join([Fs.dirname(main), "${name}.roc"])))
					}
				}
			}
		}
		Text.unique($found)
	}

	## The name the app's headers give the package whose main.roc lists `wanted` (`jobs`, for the
	## jobs package's `Job`); "" if none does.
	package_with! : Str, Str => Str
	package_with! = |dir, wanted| {
		for entry in Fs.entries!(dir) {
			if entry.ends_with(".roc") and !Fs.is_dir!(Fs.join([dir, entry])) {
				header = Build.app_header(Fs.read_or_empty!(Fs.join([dir, entry])), Bool.False) ?? ""
				for each in Build.named_paths(header, Bool.False) {
					if each.path.starts_with("./") or each.path.starts_with("../") {
						listed = (ServerOnly.package_header(Fs.read_or_empty!(Fs.resolve(dir, [each.path]))) ?? { listed: [], deps: "" }).listed
						if listed.contains(wanted) {
							return each.name
						}
					}
				}
			}
		}
		""
	}

	## The packages the app's headers name that name the server platform, each by the name the app
	## gives it, with the modules only the server's half has (its main.roc's, but those its
	## browser.roc lists too).
	server_packages! : Str => List({ alias : Str, modules : List(Str) })
	server_packages! = |dir| {
		var $found = []
		for entry in Fs.entries!(dir) {
			if entry.ends_with(".roc") and !Fs.is_dir!(Fs.join([dir, entry])) {
				header = Build.app_header(Fs.read_or_empty!(Fs.join([dir, entry])), Bool.False) ?? ""
				for each in Build.named_paths(header, Bool.False) {
					if (each.path.starts_with("./") or each.path.starts_with("../")) and !$found.any(|pkg| pkg.alias == each.name) {
						modules = ServerOnly.for_browser!(Fs.resolve(dir, [each.path])).server_only
						if !modules.is_empty() {
							$found = $found.append({ alias: each.name, modules })
						}
					}
				}
			}
		}
		$found
	}

	## The Roc an app is written in besides its .rocx files: its own .roc files (not rocx's, nor its
	## build output), and the packages' and platforms' its headers name. Where a type an endpoint is
	## sent or answers comes from, so its tags are among their names (`tag_names`).
	roc_code! : Str => List(Str)
	roc_code! = |dir| {
		skip = |path| {
			last = Fs.basename(path)
			last == "build" or last == "dist" or last == Build.generated
		}
		var $codes = []
		var $dirs = []
		for path in Fs.files!(dir, ".roc", skip) {
			code = Fs.read_or_empty!(path)
			ends_marked = (Text.lines(Text.trim_end(code)).last() ?? "").starts_with(Transpile.marker)
			if !ends_marked and !Routes.is_route_file(Fs.basename(path)) {
				$codes = $codes.append(code)
				header = Build.app_header(code, Bool.False) ?? ""
				for named in Build.quoted_relative(header) {
					found = Fs.dirname(Fs.resolve(Fs.dirname(path), [named]))
					if !$dirs.contains(found) {
						$dirs = $dirs.append(found)
					}
				}
			}
		}
		for named in $dirs {
			# Outside the app, or through its link to rocx (`./.rocx/packages/auth/main.roc`).
			first = Fs.relative(dir, named).split_on("/").first() ?? ""
			outside = first == ".." or first == ".rocx"
			if named != dir and outside and Fs.exists!(named) {
				for path in Fs.files!(named, ".roc", skip) {
					$codes = $codes.append(Fs.read_or_empty!(path))
				}
			}
		}
		$codes
	}

	## Each `"./…"` or `"../…"` string in `text` (with something after the slash).
	quoted_relative : Str -> List(Str)
	quoted_relative = |text| {
		bytes = text.to_utf8()
		var $found = []
		var $i = 0
		while $i < bytes.len() {
			if Text.at(bytes, $i) == '"' {
				match Text.index_of_byte(bytes, '"', $i + 1) {
					Ok(close) => {
						inside = Text.cut(bytes, $i + 1, close)
						rest_after = if (inside.starts_with("../")) inside.drop_prefix("../") else inside.drop_prefix("./")
						if (inside.starts_with("./") or inside.starts_with("../")) and !rest_after.is_empty() {
							$found = $found.append(inside)
							$i = close + 1
						} else {
							$i = $i + 1
						}
					}
					Err(_) => {
						$i = bytes.len()
					}
				}
			} else {
				$i = $i + 1
			}
		}
		$found
	}

	## The packages an app's headers name that have components (`components/*.rocx`), such as
	## packages/charts: each as the header names it, as its components import it (`own`, its
	## directory's name), and its components.
	component_packages! : Str => List({ name : Str, own : Str, paths : List(Str), modules : List(Str) })
	component_packages! = |dir| {
		var $found = []
		for entry in Fs.entries!(dir) {
			if entry.ends_with(".roc") and !Fs.is_dir!(Fs.join([dir, entry])) {
				header = Build.app_header(Fs.read_or_empty!(Fs.join([dir, entry])), Bool.False) ?? ""
				for each in Build.named_paths(header, Bool.False) {
					after_slash = if (each.path.starts_with("../")) each.path.drop_prefix("../") else each.path.drop_prefix("./")
					if (each.path.starts_with("./") or each.path.starts_with("../")) and !after_slash.is_empty() {
						root = Fs.dirname(Fs.resolve(dir, [each.path]))
						components = Fs.join([root, "components"])
						if !$found.any(|pkg| pkg.name == each.name) and Fs.exists!(components) {
							paths = Fs.files!(components, ".rocx", |_| Bool.False)
							$found = $found.append({ name: each.name, own: Fs.basename(root), paths, modules: paths.map(|path| Fs.basename_without(path, ".rocx")) })
						}
					}
				}
			}
		}
		$found
	}

	## The build's id (D-040): FNV-1a, 32 bits in 8 hex digits, over what the app's two copies are
	## built from, each file's path and content: the app's `.rocx` files, its `.roc` files rocx
	## didn't write, its content's Markdown, the packages and the platform its headers name, and the
	## web platform with the runtime. The server writes it on each page's bootstrap (`data-build`),
	## and a browser running another build's wasm loads a page it fetched instead of rendering it.
	build_id! : Str, Str, List(Str) => Str
	build_id! = |dir, rocx, files| {
		skip = |path| {
			last = Fs.basename(path)
			last == "build" or last == "dist" or last == Build.generated or last == "targets"
		}
		var $own = Fs.files!(dir, ".rocx", skip)
		for path in Fs.files!(dir, ".roc", skip) {
			if !Fs.exists!("${path}x") and !Build.is_generated!(path) {
				$own = $own.append(path)
			}
		}
		own = $own
		content = Fs.join([dir, "content"])
		markdown = if (Fs.is_dir!(content)) Fs.files!(content, ".md", skip) else []
		var $roots = [Fs.join([rocx, "web", "platform"])]
		for entry in Fs.entries!(dir) {
			if entry.ends_with(".roc") and !Fs.is_dir!(Fs.join([dir, entry])) {
				header = Build.app_header(Fs.read_or_empty!(Fs.join([dir, entry])), Bool.False) ?? ""
				for each in Build.named_paths(header, Bool.True) {
					if each.path.starts_with("./") or each.path.starts_with("../") {
						root = Fs.dirname(Fs.resolve(dir, [each.path]))
						if !$roots.contains(root) and root != Fs.resolve(dir, []) {
							$roots = $roots.append(root)
						}
					}
				}
			}
		}
		var $named = []
		for root in $roots {
			$named = $named.concat(Fs.files!(root, ".rocx", skip)).concat(Fs.files!(root, ".roc", skip))
		}
		named = $named
		runtime = [Fs.join([rocx, "web", "engine.js"]), Fs.join([rocx, "web", "start.js"])]
		start : U32
		start = 0x811c9dc5
		prime : U32
		prime = 0x01000193
		var $hash = start
		for path in Text.sorted(Text.unique(own.concat(markdown).concat(named).concat(runtime))) {
			named_at : Str
			named_at = if (path.starts_with("${dir}/")) Fs.relative(dir, path) else Fs.relative(rocx, path)
			bytes : List(U8)
			bytes = named_at.to_utf8().append(0).concat(Fs.read_or_empty!(path).to_utf8()).append(0)
			for byte in bytes {
				$hash = $hash.bitwise_xor(byte.to_u32()).times_wrap(prime)
			}
		}
		# The app's files by their hashed names (D-281), which are in its code: another stylesheet is another
		# wasm, with other chunks.
		for byte in Str.join_with(files, "\n").to_utf8() {
			$hash = $hash.bitwise_xor(byte.to_u32()).times_wrap(prime)
		}
		Text.pad_start(Text.in_base($hash.to_u64(), 16), 8, "0")
	}

	## `import charts.BarChart`, a package's component, as an import of the app's copy of it
	## (`import ../Generated/charts/BarChart`), relative to the file at `path`: a line for a line.
	link_components : Str, Str, Str, List({ name : Str, own : Str, paths : List(Str), modules : List(Str) }) -> Str
	link_components = |source, path, dir, pkgs| {
		if pkgs.is_empty() {
			return source
		}
		Str.join_with(
			Text.lines(source).map(
				|line| {
					bytes = line.to_utf8()
					if !line.starts_with("import") {
						return line
					}
					name_at = Text.skip_space(bytes, 6)
					if name_at == 6 {
						return line
					}
					first = Text.at(bytes, name_at)
					if !(Text.is_lower(first) or first == '_') {
						return line
					}
					name_end = Text.run_end(bytes, name_at, |b| Text.is_lower(b) or Text.is_digit(b) or b == '_')
					if Text.at(bytes, name_end) != '.' or !Text.is_upper(Text.at(bytes, name_end + 1)) {
						return line
					}
					module_end = Text.run_end(bytes, name_end + 1, Text.is_alnum)
					if Text.is_word(Text.at(bytes, module_end)) and module_end < bytes.len() {
						return line
					}
					name = Text.cut(bytes, name_at, name_end)
					component_name = Text.cut(bytes, name_end + 1, module_end)
					if pkgs.any(|pkg| pkg.name == name and pkg.modules.contains(component_name)) {
						"import ${Fs.relative(Fs.dirname(path), Fs.join([dir, Build.generated, name, component_name]))}${Text.rest(bytes, module_end)}"
					} else {
						line
					}
				},
			),
			"\n",
		)
	}
}

# Outside the app, or under Generated/: never built, whatever the app's files say.
expect Build.never_built("/app", "/app/Generated/Card.rocx") and Build.never_built("/app", "/packages/ui/components/Card.rocx")
expect !Build.never_built("/app", "/app/Ui/Card.rocx") and !Build.never_built("/app", "/app/routes/+page.rocx")

expect Build.openapi_link(["/", "/openapi.json", "/openapi.html"]) == "/openapi.html"
expect Build.openapi_link(["/openapi.json"]) == "/openapi.json" and Build.openapi_link(["/"]) == ""

# Lowering, in the files' order: a module and the browser's copy for each file that transpiles, a
# problem for one whose .roc rocx didn't write and for one the transpiler refuses, at its place.
expect {
	how = { cwd: "/app", dir: "/app", pkgs: [], contexts: [], views: [], client: Bool.True, dev: Bool.False, release: Bool.False, files: [] }
	units = [
		{ path: "/app/Card.rocx", out: "/app/Card.roc", kind: Own, read: Read("x = 1\n") },
		{ path: "/app/Taken.rocx", out: "/app/Taken.roc", kind: Own, read: Taken },
		{ path: "/app/Bad.rocx", out: "/app/Bad.roc", kind: Own, read: Read("x = <main><p>Hi</main>\n") },
	]
	made = Build.lowered(units, how)
	made.modules.map(|each| each.out) == ["/app/Card.roc"]
		and made.browser.map(|each| each.key) == ["/app/Card.rocx"]
		and made.problems.map(|problem| (problem.file, problem.at)) == [(Path("/app/Taken.rocx"), Whole), (Path("/app/Bad.rocx"), Spot({ line: 1, column: 16 }))]
}

# A route file's module goes under Generated/, the browser's copy beside it (as .rocx); a package's
# component is copied under Generated/<package>/, the server's alone, pointed at the package's file.
expect {
	how = { cwd: "/app", dir: "/app", pkgs: [], contexts: [], views: [], client: Bool.True, dev: Bool.False, release: Bool.False, files: [] }
	page = { path: "/app/routes/+page.rocx", entry: { file: "+page.rocx", kind: Page, parts: [], dirs: [], module_name: "Route_RootPage", name: "root" }, out: "/app/Generated/Route_RootPage.roc", module_path: "Generated/Route_RootPage", tree: None }
	units = [
		{ path: page.path, out: page.out, kind: Route(page), read: Read("import pf.Html\n\nview! = |_| <main><p>Hi</p></main>\n") },
		{ path: "/ui/Badge.rocx", out: "/app/Generated/ui/Badge.roc", kind: Package({ name: "ui", own: "ui" }), read: Read("x = 1\n") },
	]
	made = Build.lowered(units, how)
	made.problems == []
		and made.modules.map(|each| each.out) == ["/app/Generated/Route_RootPage.roc", "/app/Generated/ui/Badge.roc"]
		and made.browser.map(|each| each.key) == ["/app/Generated/Route_RootPage.rocx"]
		and (made.modules.last() ?? { out: "", code: "" }).code.contains("../../../ui/Badge.rocx")
}

# The route checks, in the order they are said: the contract's cycles first, a +server that answers
# nothing at its file, the APIs that are gone after the checks across the route files.
expect {
	match Routes.route_table(["+page.rocx", "api/+server.roc"]) {
		Err(_) => Bool.False
		Ok(table) => {
			sources = [{ file: "+page.rocx", defs: Routes.definitions("view! = |_| Html.text(\"Hi\")\n") }, { file: "api/+server.roc", defs: Routes.definitions("x = 1\n") }]
			cycle = Problem.error(Path("/app/A.roc"), Line(1), "a cycle")
			gone = Problem.error(Path("/app/B.roc"), Line(2), "gone")
			found = { sources, contract: [], cycles: [cycle], jobs: { jobs: [], problems: [] }, actors: { actors: [], problems: [] }, tests: { tests: [], problems: [] }, jobs_package: "", retired: [gone], openapi: None, openapi_package: "" }
			Build.route_checks("/app", table, [], found) == [cycle, Build.answers_nothing("/app/routes/api/+server.roc"), gone]
		}
	}
}

# A dev build's stories: none in another; in an app with no pages, each a problem at its line.
expect {
	story = { file: "Card.rocx", module_path: "Card", component: "Card", name: "Plain", def: "plain", line: 3, tested: Bool.False }
	Build.placed_stories("/app", [story], Bool.False, Bool.False) == { problems: [], placed: None }
		and Build.placed_stories("/app", [story], Bool.False, Bool.True).problems == [Problem.error(Path("/app/Card.rocx"), Line(3), "the story \"Plain\" is shown as the app's page, and the app has none: give it routes/ with a +page.rocx")]
		and Build.placed_stories("/app", [story], Bool.True, Bool.True).problems == []
}

# An app of one page: its modules under Generated/, a main.roc of its own in the browser's copy, and
# no paged root (it has fewer than two pages).
expect {
	match Routes.route_table(["+page.rocx"]) {
		Err(_) => Bool.False
		Ok(table) => {
			sources = [{ file: "+page.rocx", defs: Routes.definitions("view! = |_| Html.text(\"Hi\")\n") }]
			found = { sources, contract: [], cycles: [], jobs: { jobs: [], problems: [] }, actors: { actors: [], problems: [] }, tests: { tests: [], problems: [] }, jobs_package: "", retired: [], openapi: None, openapi_package: "" }
			made = Build.route_modules({ dir: "/app", table, trees: [], found, placed: None, lowered: Build.nothing_lowered, inputs: { build: "0", migrations: [], tags: [] }, files: [], client: Bool.True, dev: Bool.False, render: "" })
			made.modules.map(|each| each.what) == ["Generated/Routes", "Generated/Paths", "Generated/Styles", "Generated/Root", "Generated/App"]
				and made.modules.map(|each| each.out).first() == Ok("/app/Generated/Routes.roc")
				and made.main
				and made.browser.is_empty()
				and made.paged.is_empty()
		}
	}
}

# A collection whose frontmatter has a type: its module, given the markdown package; a problem at
# its folder without it.
expect {
	posts = { name: "posts", mod: "Posts", files: ["first.md"], frontmatter: Some("Post") }
	made = |markdown|
		Build.content_modules("/app", [posts], markdown).map(
			|each|
				match each.text {
					Ok(_) => (each.out, "")
					Err(problem) => (problem.place(), problem.reason)
				},
		)
	made("markdown") == [("/app/Generated/Content/Posts.roc", "")]
		and made("") == [("/app/content/posts", "its frontmatter has a type, and the app's header names no markdown package: add markdown: \"…/packages/markdown/main.roc\" to it")]
}

# The root layout's order, the components' styles where it puts them; one linked by an address nothing hashed
# (another site's) is the page's to fetch.
expect Build.sheet_order([Linked({ href: "/theme-00.css", media: "" }), Own, Linked({ href: "/print-11.css", media: "print" }), Linked({ href: "https://example.com/x.css", media: "" })], ["styles-aa.css"], ["styles-bb.css"], ["theme-00.css", "print-11.css"]) == ["/theme-00.css\t", "/rocx/styles-aa.css\t", "/print-11.css\tprint", "/rocx/styles-bb.css\t"]
expect Build.sheet_order([], ["styles-aa.css"], [], []) == ["/rocx/styles-aa.css\t"]
expect Build.names_files(["import pf.Html\nimport ../Generated/Files\n"]) and Build.names_files(["import Generated/Files exposing [x]"])
# A sample in a string, and another module.
expect !Build.names_files(["<Code source={\"import ../Generated/Files\"} />", "import Generated/FilesOf"])
