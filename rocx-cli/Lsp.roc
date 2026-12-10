import pf.Child
import pf.Cmd
import pf.Events
import pf.Stderr
import pf.Stdin
import pf.Stdout
import Build
import Fs
import Hosts
import Lowered
import Problem
import Text
import Value

## `rocx lsp`: a language server for .rocx files, on stdin and stdout (the Language Server
## Protocol). It lowers each open .rocx buffer to the Roc rocx writes from it (`Build.lower!`), as
## the buffer is edited, and gives that Roc to the Roc compiler's own language server (`roc
## experimental-lsp`, the compiler rocx runs) as the text of the file rocx writes it to. What that
## server says comes back pointed at the .rocx: its problems, the type under the pointer, where a
## name is defined and used, and completion. A buffer that doesn't transpile shows rocx's problem
## at its place instead (`problem_diagnostic`); one that does shows the transpiler's warnings at
## theirs, beside the compiler's problems.
##
## In an app whose files rocx can't lower at all (its routes, a module's name: `Build.facts!`), each
## open .rocx file of the app shows what keeps it from lowering instead, and nothing of the
## compiler's: at its place when it is in that file, else named at the file's top (`unlowered`). A
## file rocx wrote (under Generated/) shows nothing: rocx never lowers it. What the app's files
## lower with is worked out again at each change on disk the editor tells of, a save or a file
## made, deleted or moved, never at an edit (`changed!`): for the app the file is in, when it has a
## file open; else (a package's file, a tree an app mounts) for every app with a file open; and for
## every app with a file open that doesn't lower yet. What `rocx check` finds across the app's files
## (its route checks, the contract's, an API that is gone, what only the server has, a value read
## once) is for the editor's check on save to say: rocx lsp doesn't look for it.
##
## One loop over `Events.next!`: a message from the editor, a message from Roc's server, or one of
## them gone. Positions on a line with markup are found by their word (`Lowered`).
Lsp := [].{
	Doc : {
		## As the editor names it, and as a path.
		uri : Str,
		path : Str,
		text : Str,
		root : Str,

		## The Roc it lowers to, last time it did, and where rocx writes it.
		lowered : [Some({ out : Str, code : Str }), None],

		## The version Roc's server has of `lowered`, 0 before it has any.
		version : I64,

		## Whether Roc's server has the Roc of `text`. Only then is what it says of it at the buffer's
		## places: a buffer refused, or in an app that doesn't lower, keeps its last Roc there.
		current : Bool,

		## rocx's problems and the Roc compiler's, each as LSP diagnostics.
		own : List(Value),
		roc : List(Value),
	}

	Kind : [Initialize, Hover, Definition, References, Highlight, Completion, PrepareRename, Rename, InlayHint, Tokens]

	Pending : { ours : I64, theirs : Value, kind : Kind, path : Str }

	## What rocx knows of an app whose files lower (`Build.facts!`), by its directory: what they
	## lower with, kept while one of its files is open. An app whose files don't isn't kept: what
	## keeps them from lowering is found again at the next change on disk the editor tells of.
	Known : { dir : Str, facts : Build.Facts }

	run! : List(Str), Str => Try({}, [Exit(I32)])
	run! = |args, home| {
		# `--log <file>`: Roc's server's stderr, to read when it fails.
		log =
			match args.find_first_index(|a| a == "--log") {
				Ok(i) => args.get(i + 1) ?? ""
				Err(_) => ""
			}
		roc =
			match Hosts.roc!(Hosts.root_of!(Fs.cwd!(), home)) {
				Ok(found) => found
				Err(Failed(why)) => {
					_ = Stderr.line!("rocx lsp: ${why}")
					return Err(Exit(1))
				}
			}
		server =
			match Cmd.new(roc).arg("experimental-lsp").log(log).talk!() {
				Ok(child) => child
				Err(CantStart(why)) => {
					_ = Stderr.line!("rocx lsp: ${why}")
					return Err(Exit(1))
				}
			}
		Stdin.listen!()
		var $docs : List(Doc)
		var $docs = []
		var $facts : List(Known)
		var $facts = []
		var $pending : List(Pending)
		var $pending = []
		var $next = 1
		var $running = Bool.True
		while $running {
			match Events.next!(0) {
				Message(Stdin, text) => {
					message = Value.parse(text) ?? Null
					method = message.field("method").str()
					id = message.field("id")
					params = message.field("params")
					match method {
						"initialize" => {
							# Answered once Roc's server has: its semantic tokens' legend is ours.
							Lsp.ask!(server, $next, "initialize", Object([{ key: "processId", value: Null }, { key: "rootUri", value: Null }, { key: "capabilities", value: Object([]) }]))
							$pending = $pending.append({ ours: $next, theirs: id, kind: Initialize, path: "" })
							$next = $next + 1
							Lsp.tell!(server, "initialized", Object([]))
						}
						"shutdown" => Lsp.reply!(id, Null)
						"exit" => {
							$running = Bool.False
						}
						"textDocument/didOpen" => {
							document = params.field("textDocument")
							uri = document.field("uri").str()
							path = Lsp.path_of(uri)
							if path.ends_with(".rocx") {
								match Lsp.app_of!(path) {
									Some(home_dir) => {
										doc = { uri, path, text: document.field("text").str(), root: home_dir, lowered: None, version: 0, current: Bool.False, own: [], roc: [] }
										known_before = $facts.any(|f| f.dir == home_dir)
										found = Lsp.facts!($facts, home_dir)
										$facts = found.known
										if known_before {
											$docs = $docs.drop_if(|d| d.uri == uri).append(Lsp.lower!(server, found.facts, doc))
										} else {
											# Its app found out now (what blocked it may have gone unseen): its documents open
											# before are lowered again too.
											$docs = Lsp.relowered!(server, $docs.drop_if(|d| d.uri == uri).append(doc), home_dir, found.facts)
										}
									}
									None => {}
								}
							}
						}
						"textDocument/didChange" => {
							uri = params.field("textDocument").field("uri").str()
							changes = params.field("contentChanges").items()
							match (changes.last(), $docs.find_first(|d| d.uri == uri)) {
								(Ok(change), Ok(doc)) => {
									edited = { ..doc, text: change.field("text").str() }
									# What keeps an app's files from lowering is on disk: the buffer waits for a save.
									changed =
										match $facts.find_first(|f| f.dir == doc.root) {
											Ok(known) => Lsp.lower!(server, Ok(known.facts), edited)
											Err(_) => { ..edited, current: Bool.False }
										}
									$docs = $docs.map(|d| if (d.uri == uri) changed else d)
								}
								_ => {}
							}
						}
						"textDocument/didSave" => {
							# A save can change what other files see (a context, a view, a route, a module's name).
							# The editor says when a .roc file is saved too.
							changed = Lsp.changed!(server, [Lsp.path_of(params.field("textDocument").field("uri").str())], { docs: $docs, known: $facts })
							$docs = changed.docs
							$facts = changed.known
						}
						"workspace/didChangeWatchedFiles" => {
							# Files made, deleted or moved (a route file moved to where a problem says): as a save of
							# each.
							paths = params.field("changes").items().map(|change| Lsp.path_of(change.field("uri").str()))
							changed = Lsp.changed!(server, paths, { docs: $docs, known: $facts })
							$docs = changed.docs
							$facts = changed.known
						}
						"textDocument/didClose" => {
							uri = params.field("textDocument").field("uri").str()
							match $docs.find_first(|d| d.uri == uri) {
								Ok(doc) => {
									match doc.lowered {
										Some(lowered) => Lsp.tell!(server, "textDocument/didClose", Object([{ key: "textDocument", value: Object([{ key: "uri", value: Text(Lsp.uri_of(lowered.out)) }]) }]))
										None => {}
									}
									Lsp.publish!(doc.uri, [])
									$docs = $docs.drop_if(|d| d.uri == uri)
									# The app's last document closed: its facts are found again when one opens.
									if !$docs.any(|d| d.root == doc.root) {
										$facts = $facts.drop_if(|f| f.dir == doc.root)
									}
								}
								Err(_) => {}
							}
						}
						_ => {
							kind =
								match method {
									"textDocument/hover" => Some(Hover)
									"textDocument/definition" => Some(Definition)
									"textDocument/references" => Some(References)
									"textDocument/documentHighlight" => Some(Highlight)
									"textDocument/completion" => Some(Completion)
									"textDocument/prepareRename" => Some(PrepareRename)
									"textDocument/rename" => Some(Rename)
									"textDocument/inlayHint" => Some(InlayHint)
									"textDocument/semanticTokens/full" => Some(Tokens)
									_ => None
								}
							forwarding =
								match kind {
									Some(InlayHint) | Some(Tokens) => Lsp.forwarded_document(params, $docs)
									_ => Lsp.forwarded(params, $docs, kind == Some(Completion))
								}
							match (kind, forwarding) {
								(Some(k), Some(forward)) => {
									Lsp.ask!(server, $next, method, forward.params)
									$pending = $pending.append({ ours: $next, theirs: id, kind: k, path: forward.path })
									$next = $next + 1
								}
								_ =>
								# A request rocx lsp doesn't serve, or a place it can't find in the Roc: nothing.
									if !id.is_null() {
										Lsp.reply!(id, Null)
									}
							}
						}
					}
				}
				Message(Child(_), text) => {
					message = Value.parse(text) ?? Null
					method = message.field("method").str()
					id = message.field("id")
					if method == "textDocument/publishDiagnostics" {
						path = Lsp.path_of(message.field("params").field("uri").str())
						# What it says of a document refused, or whose app doesn't lower, is of the Roc lowered
						# before, at places the edited buffer doesn't have: left out until it lowers again.
						match $docs.find_first(|d| d.lowered |> Lsp.out_is(path)) {
							Ok(doc) if doc.current => {
								mapped = { ..doc, roc: message.field("params").field("diagnostics").items().map(|d| Lsp.diagnostic_back(d, doc)) }
								$docs = $docs.map(|d| if (d.uri == doc.uri) mapped else d)
								Lsp.publish!(doc.uri, mapped.own.concat(mapped.roc))
							}
							_ => {}
						}
					} else if !method.is_empty() {
						# A request of Roc's server's own (its configuration, say): answered with nothing.
						if !id.is_null() {
							_ = Child.say!(server, Value.encode(Object([{ key: "jsonrpc", value: Text("2.0") }, { key: "id", value: id }, { key: "result", value: Null }])))
						}
					} else {
						ours = id.int_or(0)
						match $pending.find_first(|p| p.ours == ours) {
							Ok(waiting) => {
								$pending = $pending.drop_if(|p| p.ours == ours)
								Lsp.reply!(waiting.theirs, Lsp.result_back!(waiting, message.field("result"), $docs))
							}
							Err(_) => {}
						}
					}
				}
				Ended(Stdin) => {
					$running = Bool.False
				}
				Exited(_, code) => {
					_ = Stderr.line!("rocx lsp: the Roc compiler's language server ended (exit ${code.to_str()})")
					return Err(Exit(1))
				}
				# Asked to stop (an editor that closes, Ctrl-C): Roc's server stops with it.
				Signal(_) => {
					$running = Bool.False
				}
				Ended(Child(_)) | Changed(_) | Timeout => {}
			}
		}
		Child.terminate!(server)
		Ok({})
	}

	## What rocx lsp offers: the whole buffer on each change, and what Roc's server answers, with
	## its semantic tokens' legend (`legend`, from its answer to `initialize`).
	capabilities : Value -> Value
	capabilities = |legend| Object([
		{
			key: "capabilities",
			value: Object(
				[
					{ key: "textDocumentSync", value: Object([{ key: "openClose", value: Boolean(Bool.True) }, { key: "change", value: Number(1) }, { key: "save", value: Boolean(Bool.True) }]) },
					{ key: "hoverProvider", value: Boolean(Bool.True) },
					{ key: "definitionProvider", value: Boolean(Bool.True) },
					{ key: "referencesProvider", value: Boolean(Bool.True) },
					{ key: "documentHighlightProvider", value: Boolean(Bool.True) },
					{ key: "completionProvider", value: Object([{ key: "triggerCharacters", value: Value.strs(["."]) }]) },
					{ key: "renameProvider", value: Object([{ key: "prepareProvider", value: Boolean(Bool.True) }]) },
					{ key: "inlayHintProvider", value: Boolean(Bool.True) },
				].concat(if (legend.is_null()) [] else [{ key: "semanticTokensProvider", value: Object([{ key: "legend", value: legend }, { key: "full", value: Boolean(Bool.True) }]) }]),
			),
		},
		{ key: "serverInfo", value: Object([{ key: "name", value: Text("rocx") }]) },
	])

	## The app a file is in: the nearest directory above it with routes/ in it.
	app_of! : Str => [Some(Str), None]
	app_of! = |path| {
		var $dir = Fs.dirname(path)
		var $looking = Bool.True
		while $looking {
			if Fs.is_dir!(Fs.join([$dir, "routes"])) {
				return Some($dir)
			}
			up = Fs.dirname($dir)
			$looking = up != $dir
			$dir = up
		}
		None
	}

	## The facts of the app in `dir`, from `known` or found (and kept, when its files lower), with
	## what is known then.
	facts! : List(Known), Str => { known : List(Known), facts : Try(Build.Facts, [Problem(Problem)]) }
	facts! = |known, dir|
		match known.find_first(|f| f.dir == dir) {
			Ok(kept) => { known, facts: Ok(kept.facts) }
			Err(_) =>
				match Build.facts!(dir) {
					Ok(found) => { known: known.append({ dir, facts: found }), facts: Ok(found) }
					Err(Problem(problem)) => { known, facts: Err(Problem(problem)) }
				}
		}

	## What a change on disk does (a file saved, made, deleted or moved, at `paths`). The apps it may
	## change find their facts again, and their open documents are lowered again with them: the app
	## a path is in, when it has a document open; else (a package's file, a tree an app mounts) every
	## app with a document open, as an app's facts have its packages' components and the trees it
	## mounts; and every app with a document open that doesn't lower yet. Only a save or a file event
	## does this, never an edit.
	changed! : Child, List(Str), { docs : List(Doc), known : List(Known) } => { docs : List(Doc), known : List(Known) }
	changed! = |server, paths, state| {
		var $docs = state.docs
		var $known = state.known
		var $roots = []
		var $every = Bool.False
		for path in paths {
			match Lsp.app_of!(path) {
				Some(root) if $docs.any(|d| d.root == root) => {
					if !$roots.contains(root) {
						$roots = $roots.append(root)
					}
				}
				_ => {
					$every = Bool.True
				}
			}
		}
		for doc in $docs {
			if ($every or !$known.any(|f| f.dir == doc.root)) and !$roots.contains(doc.root) {
				$roots = $roots.append(doc.root)
			}
		}
		for root in $roots {
			found = Lsp.facts!($known.drop_if(|f| f.dir == root), root)
			$known = found.known
			$docs = Lsp.relowered!(server, $docs, root, found.facts)
		}
		{ docs: $docs, known: $known }
	}

	## The open documents, those of the app in `root` lowered again with its facts.
	relowered! : Child, List(Doc), Str, Try(Build.Facts, [Problem(Problem)]) => List(Doc)
	relowered! = |server, docs, root, found| {
		var $again = []
		for doc in docs {
			$again = $again.append(if (doc.root == root) Lsp.lower!(server, found, doc) else doc)
		}
		$again
	}

	## The document lowered again with its app's facts, given to Roc's server, and its problems
	## published.
	lower! : Child, Try(Build.Facts, [Problem(Problem)]), Doc => Doc
	lower! = |server, found, doc| {
		match found {
			# A file rocx never builds (one it wrote), whatever the app's files say: nothing of rocx's.
			_ if Build.never_built(doc.root, doc.path) => {
				Lsp.publish!(doc.uri, [])
				{ ..doc, own: [], roc: [], current: Bool.False }
			}
			# What keeps the app's files from lowering: at its place in this file, or named at its top.
			Err(Problem(problem)) => {
				own = [Lsp.unlowered(problem, doc)]
				Lsp.publish!(doc.uri, own)
				{ ..doc, own, roc: [], current: Bool.False }
			}
			Ok(facts) =>
				match Build.lower!(facts, doc.path, doc.text) {
					Ok(lowered) => {
						uri = Lsp.uri_of(lowered.out)
						version = doc.version + 1
						if doc.version == 0 or doc.lowered |> Lsp.out_is(lowered.out) |> Bool.not {
							Lsp.tell!(server, "textDocument/didOpen", Object([{ key: "textDocument", value: Object([{ key: "uri", value: Text(uri) }, { key: "languageId", value: Text("roc") }, { key: "version", value: Number(version) }, { key: "text", value: Text(lowered.code) }]) }]))
						} else {
							Lsp.tell!(server, "textDocument/didChange", Object([{ key: "textDocument", value: Object([{ key: "uri", value: Text(uri) }, { key: "version", value: Number(version) }]) }, { key: "contentChanges", value: Array([Object([{ key: "text", value: Text(lowered.code) }])]) }]))
						}
						changed = { ..doc, lowered: Some({ out: lowered.out, code: lowered.code }), version, current: Bool.True, own: lowered.warnings.map(Lsp.problem_diagnostic) }
						Lsp.publish!(doc.uri, changed.own.concat(changed.roc))
						changed
					}
					# In the buffer itself: what `Build.lower!` refuses is in the file it lowers.
					Err(Problem(problem)) => {
						own = [Lsp.problem_diagnostic(problem)]
						Lsp.publish!(doc.uri, own)
						{ ..doc, own, roc: [], current: Bool.False }
					}
					# A file the app doesn't build (Generated/, a package's own): nothing of rocx's to say.
					Err(NotInApp) => {
						Lsp.publish!(doc.uri, [])
						{ ..doc, own: [], roc: [], current: Bool.False }
					}
				}
		}
	}

	## What keeps the app's files from lowering, as the open document `doc` shows it: at its place
	## when it is in this file; when it is in another, at this file's top, naming that file (from the
	## app) as rocx says it.
	unlowered : Problem, Doc -> Value
	unlowered = |problem, doc|
		if problem.file == Path(doc.path) {
			Lsp.problem_diagnostic(problem)
		} else {
			elsewhere = Problem.relative_to(problem, doc.root)
			Lsp.problem_diagnostic(Problem.error(Path(doc.path), Whole, "${elsewhere.place()}: ${problem.reason} (rocx lowers this file once that is fixed)"))
		}

	## A problem rocx found, as the editor shows it: at its line and column, over its line, or at the
	## file's start; an error, or a warning.
	problem_diagnostic : Problem -> Value
	problem_diagnostic = |problem| {
		at = |line, character| Object([{ key: "line", value: Number(line.to_i64_wrap()) }, { key: "character", value: Number(character.to_i64_wrap()) }])
		range =
			match problem.at {
				Spot(spot) => { start: at(spot.line - 1, spot.column - 1), end: at(spot.line - 1, spot.column - 1) }
				Line(line) => { start: at(line - 1, 0), end: at(line, 0) }
				Whole => { start: at(0, 0), end: at(0, 0) }
			}
		severity = if (Problem.is_error(problem)) 1 else 2
		Object([{ key: "range", value: Object([{ key: "start", value: range.start }, { key: "end", value: range.end }]) }, { key: "severity", value: Number(severity) }, { key: "source", value: Text("rocx") }, { key: "message", value: Text(problem.reason) }])
	}

	out_is : [Some({ out : Str, code : Str }), None], Str -> Bool
	out_is = |lowered, path|
		match lowered {
			Some(l) => l.out == path
			None => Bool.False
		}

	## A request's params with its document and position moved into the Roc it lowers to, and the
	## .rocx's path; `None` when the position isn't on a name there.
	forwarded : Value, List(Doc), Bool -> [Some({ params : Value, path : Str }), None]
	forwarded = |params, docs, cursor| {
		uri = params.field("textDocument").field("uri").str()
		doc =
			match docs.find_first(|d| d.uri == uri) {
				Ok(d) => d
				Err(_) => return None
			}
		lowered =
			match doc.lowered {
				Some(l) => l
				None => return None
			}
		position = params.field("position")
		line = position.field("line").int_or(0).to_u64_wrap()
		character = position.field("character").int_or(0).to_u64_wrap()
		rocx_line = Text.lines(doc.text).get(line) ?? ""
		lowered_line = Text.lines(lowered.code).get(line) ?? ""
		match (if (cursor) Lowered.cursor_in else Lowered.column_in)(rocx_line, lowered_line, character) {
			None => None
			Some(column) => {
				moved =
					params.fields()
						.map(
							|f|
								if f.key == "textDocument" {
									{ key: f.key, value: Object([{ key: "uri", value: Text(Lsp.uri_of(lowered.out)) }]) }
								} else if f.key == "position" {
									{ key: f.key, value: Object([{ key: "line", value: Number(line.to_i64_wrap()) }, { key: "character", value: Number(column.to_i64_wrap()) }]) }
								} else {
									f
								},
						)
				Some({ params: Object(moved), path: doc.path })
			}
		}
	}

	## A request's params with its document moved to the Roc it lowers to, and a range in it (an
	## inlay hint's) widened to whole lines, which are the same there; `None` before it lowers.
	forwarded_document : Value, List(Doc) -> [Some({ params : Value, path : Str }), None]
	forwarded_document = |params, docs| {
		uri = params.field("textDocument").field("uri").str()
		doc =
			match docs.find_first(|d| d.uri == uri) {
				Ok(d) => d
				Err(_) => return None
			}
		lowered =
			match doc.lowered {
				Some(l) => l
				None => return None
			}
		at = |line| Object([{ key: "line", value: Number(line) }, { key: "character", value: Number(0) }])
		moved =
			params.fields().map(
				|f|
					if f.key == "textDocument" {
						{ key: f.key, value: Object([{ key: "uri", value: Text(Lsp.uri_of(lowered.out)) }]) }
					} else if f.key == "range" {
						{ key: f.key, value: Object([{ key: "start", value: at(f.value.field("start").field("line").int_or(0)) }, { key: "end", value: at(f.value.field("end").field("line").int_or(0) + 1) }]) }
					} else {
						f
					},
			)
		Some({ params: Object(moved), path: doc.path })
	}

	## Roc's server's answer, pointed back at the .rocx files.
	result_back! : Pending, Value, List(Doc) => Value
	result_back! = |waiting, result, docs|
		match waiting.kind {
			Initialize => Lsp.capabilities(result.field("capabilities").field("semanticTokensProvider").field("legend"))
			PrepareRename =>
				match docs.find_first(|d| d.path == waiting.path) {
					Ok(doc) if !result.is_null() => {
						range = if (result.field("range").is_null()) result else result.field("range")
						back = Lsp.range_back(range, doc)
						if (Lsp.text_at(doc.text, back) == Lsp.text_at(Lsp.code_of(doc), range)) Object([{ key: "range", value: back }, { key: "placeholder", value: Text(Lsp.text_at(doc.text, back)) }]) else Null
					}
					_ => Null
				}
			Rename => Lsp.edit_back!(result, docs)
			InlayHint =>
				match docs.find_first(|d| d.path == waiting.path) {
					Ok(doc) => Array(result.items().keep_oks(|hint| Lsp.hint_back(hint, doc)))
					Err(_) => Null
				}
			Tokens =>
				match docs.find_first(|d| d.path == waiting.path) {
					Ok(doc) => Object([{ key: "data", value: Array(Lsp.tokens_back(result.field("data").items().map(|n| n.int_or(0)), doc).map(|n| Number(n))) }])
					Err(_) => Null
				}
			# The editor finds the word's range itself.
			Hover if result.is_null() => Null
			Hover => Object([{ key: "contents", value: result.field("contents") }])
			Definition =>
				match result {
					Array(each) => {
						var $back = []
						for location in each {
							$back = $back.append(Lsp.location_back!(location, docs))
						}
						Array($back)
					}
					Object(_) => Lsp.location_back!(result, docs)
					_ => Null
				}
			References => {
				var $back = []
				for location in result.items() {
					$back = $back.append(Lsp.location_back!(location, docs))
				}
				Array($back)
			}
			Highlight =>
				match docs.find_first(|d| d.path == waiting.path) {
					Ok(doc) => Array(result.items().map(|h| Lsp.with_range(h, Lsp.range_back(h.field("range"), doc))))
					Err(_) => Null
				}
			Completion => {
				# Each item's edit is a place in the Roc: what it inserts stays, where is the editor's.
				items = (if (result.field("items").is_null()) result else result.field("items")).items()
				plain = items.map(
					|item| {
						edit = item.field("textEdit")
						kept = item.fields().drop_if(|f| f.key == "textEdit" or f.key == "additionalTextEdits" or f.key == "insertText")
						Object(if (edit.is_null()) kept.concat(item.fields().keep_if(|f| f.key == "insertText")) else kept.append({ key: "insertText", value: edit.field("newText") }))
					},
				)
				Object([{ key: "isIncomplete", value: Boolean(result.field("isIncomplete").bool_or(Bool.False)) }, { key: "items", value: Array(plain) }])
			}
		}

	## The Roc a document lowered to, or "".
	code_of : Doc -> Str
	code_of = |doc|
		match doc.lowered {
			Some(l) => l.code
			None => ""
		}

	## The text a range (on one line) covers.
	text_at : Str, Value -> Str
	text_at = |text, range| {
		line = range.field("start").field("line").int_or(0).to_u64_wrap()
		start = range.field("start").field("character").int_or(0).to_u64_wrap()
		end = range.field("end").field("character").int_or(0).to_u64_wrap()
		if range.field("end").field("line").int_or(0).to_u64_wrap() != line or end < start {
			return ""
		}
		Str.from_utf8_lossy((Text.lines(text).get(line) ?? "").to_utf8().sublist({ start, len: end - start }))
	}

	## A document's place for a file Roc's server names: an open one's, else one rocx wrote from a
	## .rocx on disk; `None` for any other file.
	doc_for! : Str, List(Doc) => [Some(Doc), None]
	doc_for! = |path, docs|
		match docs.find_first(|d| d.lowered |> Lsp.out_is(path)) {
			Ok(doc) => Some(doc)
			Err(_) =>
				match Lsp.source_of!(path) {
					Some(rocx) => Some({ uri: Lsp.uri_of(rocx), path: rocx, text: Fs.read_or_empty!(rocx), root: "", lowered: Some({ out: path, code: Fs.read_or_empty!(path) }), version: 0, current: Bool.True, own: [], roc: [] })
					None => None
				}
		}

	## A rename's edits, each at its place in a .rocx file. An edit in Roc rocx wrote from one is
	## kept only where the .rocx has the same text at the place found; one in a module rocx writes
	## from nothing of the app's own (Api, Root) is left out, as the next build writes it again; one in
	## the server platform's copy of a shared module is the browser's.
	edit_back! : Value, List(Doc) => Value
	edit_back! = |result, docs| {
		changes = result.field("changes").fields()
		var $back = []
		for change in changes {
			path = Lsp.path_of(change.key)
			edits = change.value.items()
			match Lsp.doc_for!(path, docs) {
				Some(doc) => {
					code = Lsp.code_of(doc)
					moved = edits.keep_oks(
						|edit| {
							range = Lsp.range_back(edit.field("range"), doc)
							if (Lsp.text_at(doc.text, range) == Lsp.text_at(code, edit.field("range"))) Ok(Lsp.with_range(edit, range)) else Err(Elsewhere)
						},
					)
					$back = $back.append({ key: doc.uri, value: Array(moved) })
				}
				None if Lsp.shared_copy(path) != path => {
					$back = $back.append({ key: Lsp.uri_of(Lsp.shared_copy(path)), value: Array(edits) })
				}
				None if path.ends_with(".roc") and Build.is_generated!(path) => {}
				None => {
					$back = $back.append({ key: change.key, value: Array(edits) })
				}
			}
		}
		Object([{ key: "changes", value: Object($back) }])
	}

	## An inlay hint (a type after a name) at the end of that name in the .rocx; `Err` where the
	## .rocx's line doesn't have it.
	hint_back : Value, Doc -> Try(Value, [Elsewhere])
	hint_back = |hint, doc| {
		line = hint.field("position").field("line").int_or(0)
		column = hint.field("position").field("character").int_or(0).to_u64_wrap()
		rocx_line = Text.lines(doc.text).get(line.to_u64_wrap()) ?? ""
		code_line = Text.lines(Lsp.code_of(doc)).get(line.to_u64_wrap()) ?? ""
		match Lowered.end_back(code_line, rocx_line, column) {
			Some(at) => Ok(Object(hint.fields().map(|f| if (f.key == "position") { key: f.key, value: Object([{ key: "line", value: Number(line) }, { key: "character", value: Number(at.to_i64_wrap()) }]) } else f)))
			None => Err(Elsewhere)
		}
	}

	## Semantic tokens (each five numbers: the line and start, relative to the token before, its
	## length, type and modifiers) of the Roc, as the .rocx's: each found at its place there (the same
	## text), the rest left out.
	tokens_back : List(I64), Doc -> List(I64)
	tokens_back = |data, doc| {
		rocx_lines = Text.lines(doc.text)
		code_lines = Text.lines(Lsp.code_of(doc))
		var $line = 0
		var $start = 0
		var $placed = []
		var $i = 0
		while $i + 5 <= data.len() {
			delta_line = data.get($i) ?? 0
			delta_start = data.get($i + 1) ?? 0
			$start = if (delta_line == 0) $start + delta_start else delta_start
			$line = $line + delta_line
			length = (data.get($i + 2) ?? 0).to_u64_wrap()
			row = $line.to_u64_wrap()
			match Lowered.token_back(code_lines.get(row) ?? "", rocx_lines.get(row) ?? "", $start.to_u64_wrap(), length) {
				Some(at) => {
					$placed = $placed.append({ line: row, start: at, length, kind: data.get($i + 3) ?? 0, modifiers: data.get($i + 4) ?? 0 })
				}
				None => {}
			}
			$i = $i + 5
		}
		sorted = $placed.sort_with(|a, b| if (a.line < b.line or (a.line == b.line and a.start < b.start)) Before else if (a.line == b.line and a.start == b.start) Same else After)
		var $out = []
		var $last_line = 0
		var $last_start = 0
		var $last_end = 0
		for token in sorted {
			fresh = token.line != $last_line
			if fresh or token.start >= $last_end {
				delta_line = token.line - $last_line
				delta_start = if (fresh) token.start else token.start - $last_start
				$out = $out.concat([delta_line.to_i64_wrap(), delta_start.to_i64_wrap(), token.length.to_i64_wrap(), token.kind, token.modifiers])
				$last_line = token.line
				$last_start = token.start
				$last_end = token.start + token.length
			}
		}
		$out
	}

	## A location in Roc rocx wrote from a .rocx file, as the place in that file; any other as it is.
	location_back! : Value, List(Doc) => Value
	location_back! = |location, docs| {
		path = Lsp.path_of(location.field("uri").str())
		match docs.find_first(|d| d.lowered |> Lsp.out_is(path)) {
			Ok(doc) => Object([{ key: "uri", value: Text(doc.uri) }, { key: "range", value: Lsp.range_back(location.field("range"), doc) }])
			Err(_) =>
				match Lsp.source_of!(path) {
					None if Lsp.shared_copy(path) != path and Fs.exists!(Lsp.shared_copy(path)) => Object([{ key: "uri", value: Text(Lsp.uri_of(Lsp.shared_copy(path))) }, { key: "range", value: location.field("range") }])
					Some(rocx) => {
						doc = { uri: Lsp.uri_of(rocx), path: rocx, text: Fs.read_or_empty!(rocx), root: "", lowered: Some({ out: path, code: Fs.read_or_empty!(path) }), version: 0, current: Bool.True, own: [], roc: [] }
						Object([{ key: "uri", value: Text(doc.uri) }, { key: "range", value: Lsp.range_back(location.field("range"), doc) }])
					}
					None => location
				}
		}
	}

	## A module the server's platform has as a copy of the browser's (`Hosts.shared_modules`, which
	## git ignores): the browser's, which is the one to edit. Any other path as it is.
	shared_copy : Str -> Str
	shared_copy = |path|
		match path.split_last("/server/platform/") {
			Ok({ before, after }) if Hosts.shared_modules.contains(after.drop_suffix(".roc")) => "${before}/web/platform/${after}"
			_ => path
		}

	## The .rocx file rocx wrote `path` from, when it did.
	source_of! : Str => [Some(Str), None]
	source_of! = |path| {
		if !path.ends_with(".roc") or !Build.is_generated!(path) {
			return None
		}
		last = Text.lines(Text.trim_end(Fs.read_or_empty!(path))).last() ?? ""
		named = (last.drop_prefix("# rocx: generated from ").split_on(": ").first() ?? "")
		if (named.ends_with(".rocx")) Some(Fs.resolve(Fs.dirname(path), [named])) else None
	}

	## A diagnostic of the Roc's, at its place in the .rocx; its message without the lines of Roc it
	## quotes (the editor shows the .rocx's) and their carets.
	diagnostic_back : Value, Doc -> Value
	diagnostic_back = |diagnostic, doc| {
		code =
			match doc.lowered {
				Some(l) => Text.lines(l.code).map(Text.trim).drop_if(|line| line.is_empty())
				None => []
			}
		quoted = |line| {
			trimmed = Text.trim(line)
			!trimmed.is_empty() and (code.contains(trimmed) or Text.all_of(trimmed, |c| c == '^' or c == ' '))
		}
		message = Str.join_with(Text.lines(diagnostic.field("message").str()).drop_if(quoted), "\n")
		placed = Lsp.with_range(diagnostic, Lsp.range_back(diagnostic.field("range"), doc))
		Object(placed.fields().map(|f| if (f.key == "message") { key: f.key, value: Text(Text.trim(message)) } else f))
	}

	with_range : Value, Value -> Value
	with_range = |value, range| Object(value.fields().map(|f| if (f.key == "range") { key: f.key, value: range } else f))

	## A range in the Roc as one in the .rocx: the same lines, each end's column by its word.
	range_back : Value, Doc -> Value
	range_back = |range, doc| {
		code =
			match doc.lowered {
				Some(l) => l.code
				None => ""
			}
		rocx_lines = Text.lines(doc.text)
		code_lines = Text.lines(code)
		back = |at| {
			line = at.field("line").int_or(0).to_u64_wrap()
			column = Lowered.column_back(code_lines.get(line) ?? "", rocx_lines.get(line) ?? "", at.field("character").int_or(0).to_u64_wrap())
			Object([{ key: "line", value: Number(line.to_i64_wrap()) }, { key: "character", value: Number(column.to_i64_wrap()) }])
		}
		end_line = range.field("end").field("line").int_or(0)
		same_line = end_line == range.field("start").field("line").int_or(0)
		width = range.field("end").field("character").int_or(0) - range.field("start").field("character").int_or(0)
		start =
			if same_line and width > 0 {
				line = end_line.to_u64_wrap()
				from = range.field("start").field("character").int_or(0).to_u64_wrap()
				column = Lowered.span_back(code_lines.get(line) ?? "", rocx_lines.get(line) ?? "", from, from + width.to_u64_wrap())
				Object([{ key: "line", value: Number(end_line) }, { key: "character", value: Number(column.to_i64_wrap()) }])
			} else {
				back(range.field("start"))
			}
		end =
			if same_line and width >= 0 {
				Object([{ key: "line", value: Number(end_line) }, { key: "character", value: Number(start.field("character").int_or(0) + width) }])
			} else {
				back(range.field("end"))
			}
		Object([{ key: "start", value: start }, { key: "end", value: end }])
	}

	publish! : Str, List(Value) => {}
	publish! = |uri, diagnostics| Lsp.send!(Object([{ key: "jsonrpc", value: Text("2.0") }, { key: "method", value: Text("textDocument/publishDiagnostics") }, { key: "params", value: Object([{ key: "uri", value: Text(uri) }, { key: "diagnostics", value: Array(diagnostics) }]) }]))

	reply! : Value, Value => {}
	reply! = |id, result| Lsp.send!(Object([{ key: "jsonrpc", value: Text("2.0") }, { key: "id", value: id }, { key: "result", value: result }]))

	send! : Value => {}
	send! = |message| {
		_ = Stdout.message!(Value.encode(message))
		{}
	}

	ask! : Child, I64, Str, Value => {}
	ask! = |server, id, method, params| {
		_ = Child.say!(server, Value.encode(Object([{ key: "jsonrpc", value: Text("2.0") }, { key: "id", value: Number(id) }, { key: "method", value: Text(method) }, { key: "params", value: params }])))
		{}
	}

	tell! : Child, Str, Value => {}
	tell! = |server, method, params| {
		_ = Child.say!(server, Value.encode(Object([{ key: "jsonrpc", value: Text("2.0") }, { key: "method", value: Text(method) }, { key: "params", value: params }])))
		{}
	}

	## A `file://` URI's path, its `%XX`s decoded.
	path_of : Str -> Str
	path_of = |uri| {
		bytes = uri.drop_prefix("file://").to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			c = bytes.get($i) ?? 0
			if c == '%' and $i + 2 < bytes.len() {
				$out = $out.append(Lsp.hex_digit(bytes.get($i + 1) ?? 0) * 16 + Lsp.hex_digit(bytes.get($i + 2) ?? 0))
				$i = $i + 3
			} else {
				$out = $out.append(c)
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	hex_digit : U8 -> U8
	hex_digit = |c|
		if c >= '0' and c <= '9' {
			c - '0'
		} else if c >= 'a' and c <= 'f' {
			c - 'a' + 10
		} else if c >= 'A' and c <= 'F' {
			c - 'A' + 10
		} else {
			0
		}

	## A path as a `file://` URI: what a URI may not hold as it is, `%XX`.
	uri_of : Str -> Str
	uri_of = |path| {
		hexes = "0123456789ABCDEF".to_utf8()
		var $out = "file://".to_utf8()
		for c in path.to_utf8() {
			plain = Text.is_alnum(c) or c == '/' or c == '-' or c == '_' or c == '.' or c == '~'
			$out = if (plain) $out.append(c) else $out.concat(['%', hexes.get((c // 16).to_u64()) ?? '0', hexes.get((c % 16).to_u64()) ?? '0'])
		}
		Str.from_utf8_lossy($out)
	}
}

expect Lsp.path_of("file:///Users/a/Application%20Support/routes/%2Bpage.rocx") == "/Users/a/Application Support/routes/+page.rocx"

expect Lsp.uri_of("/a b/routes/+page.rocx") == "file:///a%20b/routes/%2Bpage.rocx"
