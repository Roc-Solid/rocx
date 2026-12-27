import Address
import Fs
import Minify
import Styles
import Text

## The files of an app's `static/` that a release serves at an address with their content's hash
## (D-281: `/theme.css` as `/theme-0123456789abcdef.css`), so a browser and a CDN keep them for good and a
## deploy's file is another address. What names one is rewritten as the app is built: an address
## written in markup (`Transpile`), `Generated/Files`' definitions (`module_text`), and the `url()`s,
## `@import`s and `import`s of the stylesheets and scripts among them (`rewritten`). `Build` reads the
## files and writes their copies beside start.js's folder in the browser's copy; the server knows them
## by the list the build writes (`list_file`).
Hashed := [].{

	## A file of `static/`, read: its path there (`css/theme.css`), its bytes' hash, and where it names
	## another file of `static/`.
	Read : { path : Str, digest : U64, refs : List({ from : U64, to : U64, path : Str, suffix : Str }) }

	## Where a stylesheet or a script names a file: the bytes to write in place of (a string with its
	## quotes, or what is in `url(…)`), and the address.
	Ref : { from : U64, to : U64, url : Str }

	## The build's list of the files whose address changes with their content (the hashed copies and the
	## components' stylesheets), an address a line, which the server reads as it starts: in the
	## browser's copy's `static/`.
	list_file : Str
	list_file = "rocx/files.txt"

	# ---- Names ----

	fnv : U64, List(U8) -> U64
	fnv = |start, bytes| {
		prime : U64
		prime = 0x100000001b3
		bytes.fold(start, |h, b| h.bitwise_xor(b.to_u64()).times_wrap(prime))
	}

	## Bytes' FNV-1a hash, 64 bits.
	digest : List(U8) -> U64
	digest = |bytes| Hashed.fnv(0xcbf29ce484222325, bytes)

	## A hash as a file's name has it: 16 hex digits.
	hex : U64 -> Str
	hex = |hash| Text.pad_start(Text.in_base(hash, 16), 16, "0")

	## `css/theme.min.css` with a hash: `css/theme.min-<hash>.css`. The server takes it out again for a
	## name from another release (server/host's `without_hash`).
	with_hash : Str, U64 -> Str
	with_hash = |path, hash| {
		parts = path.split_on("/")
		name = parts.last() ?? ""
		folder = Str.join_with(parts.drop_last(1).append(""), "/")
		pieces = name.split_on(".")
		stem = Str.join_with(pieces.drop_last(1), ".")
		if (stem.is_empty()) "${folder}${name}-${Hashed.hex(hash)}" else "${folder}${stem}-${Hashed.hex(hash)}.${pieces.last() ?? ""}"
	}

	## Each file's name with its hash, of what it holds and of what every file it names holds, however
	## far: another font is another stylesheet. Two that name each other have the same files under
	## them, and differ by their own path, first. `rewritten`'s way of writing is in it too (the 1).
	names : List(Hashed.Read) -> List({ key : Str, value : Str })
	names = |files|
		files.map(
			|file| {
				held = Text.sorted(Hashed.reached(files, [file.path])).map(
					|path| {
						inside =
							match files.find_first(|each| each.path == path) {
								Ok(found) => Hashed.hex(found.digest)
								Err(_) => ""
							}
						"${path} ${inside}"
					},
				)
				{ key: file.path, value: Hashed.with_hash(file.path, Hashed.digest(Str.join_with(["1", file.path].concat(held), "\n").to_utf8())) }
			},
		)

	## The files reached from `from`, through what each names, `from`'s own among them.
	reached : List(Hashed.Read), List(Str) -> List(Str)
	reached = |files, from| {
		var $found = Text.unique(from)
		var $i = 0
		while $i < $found.len() {
			path = $found.get($i) ?? ""
			$i = $i + 1
			match files.find_first(|each| each.path == path) {
				Ok(file) => {
					for ref in file.refs {
						if !$found.contains(ref.path) {
							$found = $found.append(ref.path)
						}
					}
				}
				Err(_) => {}
			}
		}
		$found
	}

	# ---- What markup and code name ----

	## The files of `static/` some text may name by their address: every run after a quote, a space, a
	## comma or a `(` that begins with `/`. More than markup names (a link to a download, too), never
	## fewer: which of them are named is known once the code is written (`Build`).
	mentioned : List(Str), Str -> List(Str)
	mentioned = |paths, text| {
		bytes = text.to_utf8()
		var $found = []
		var $i = 0
		var $last = 0.U8
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '/' and ($last == '"' or $last == '\'' or $last == '(' or $last == ',' or Address.is_blank($last)) {
				# As a string has it, with spaces, and as a list has it, up to one.
				quoted = Text.run_end(bytes, $i, |b| b != '"' and b != '\'' and b != '\n' and b != ')')
				spaced = Text.run_end(bytes, $i, |b| b != '"' and b != '\'' and b != ')' and b != ',' and !Address.is_blank(b))
				for end in [quoted, spaced] {
					match Address.resolved(paths, "", Text.cut(bytes, $i, end)) {
						Ok(found) if !$found.contains(found.path) => {
							$found = $found.append(found.path)
						}
						_ => {}
					}
				}
			}
			$last = c
			$i = $i + 1
		}
		$found
	}

	## Whether some code takes a field by this name (`Files.theme_css`, by whatever name it imported
	## the module).
	takes_field : Str, Str -> Bool
	takes_field = |code, name|
		code.split_on(".${name}").drop_first(1).any(|after| !Text.is_word(Text.at(after.to_utf8(), 0)))

	## `Generated/Files`: a definition for each file of `static/`, its address: hashed for the ones in
	## `names`, as it is for the rest.
	module_text : List(Str), List({ key : Str, value : Str }), Str -> Str
	module_text = |paths, names_, marker| {
		all = paths.map(|path| { path, field: Hashed.field(path) })
		shared = |name| all.keep_if(|each| each.field == name).len() > 1
		definitions = all.join_map(
			|each|
				if shared(each.field) {
					["\t# static/${each.path} has none: another file's would be ${each.field} too.", ""]
				} else {
					["\t## static/${each.path}", "\t${each.field} : Str", "\t${each.field} = ${Text.roc_string(Address.url_of(names_, each.path) ?? "/${Address.encoded(each.path)}")}", ""]
				},
		)
		Str.join_with(
			[
				"## Written by rocx build from the app's static/: each file's address, so one that isn't there doesn't",
				"## compile. A release's has the file's hash in it (`/theme-0123456789abcdef.css`), so it is kept for",
				"## good. An address written in markup (`href=\"/theme.css\"`) is given its hash without it.",
				"Files := [].{",
			]
				.concat(definitions)
				.concat(["}", "", "${marker} the files in static/: rocx build writes it.", ""]),
			"\n",
		)
	}

	## A file's name in `Generated/Files`: `images/Dark logo.svg` is `images_dark_logo_svg`.
	field : Str -> Str
	field = |path| {
		var $out = []
		for byte in Text.lower(path).to_utf8() {
			$out = if (Text.is_alnum(byte)) $out.append(byte) else if ($out.last() == Ok('_')) $out else $out.append('_')
		}
		name = Str.from_utf8_lossy($out).drop_prefix("_").drop_suffix("_")
		if name.is_empty() or Text.is_digit(Text.at(name.to_utf8(), 0)) or ["and", "as", "break", "crash", "dbg", "else", "expect", "for", "if", "import", "in", "is", "match", "or", "return", "var", "where", "while"].contains(name) {
			"file_${name}"
		} else {
			name
		}
	}

	# ---- References in files ----

	## Where the file at `path` names others, by its name: a stylesheet's (`css_refs`), a script's
	## (`js_refs`), none for the rest. `computed`: where a script imports what only running it can
	## say.
	refs : Str, List(U8) -> { refs : List(Hashed.Ref), computed : List(U64) }
	refs = |path, bytes| {
		name = Text.lower(path)
		if name.ends_with(".css") {
			{ refs: Hashed.css_refs(bytes), computed: [] }
		} else if name.ends_with(".js") or name.ends_with(".mjs") {
			Hashed.js_refs(bytes)
		} else {
			{ refs: [], computed: [] }
		}
	}

	## The references that name a file of `static/`.
	known_refs : List(Str), Str, List(Hashed.Ref) -> List({ from : U64, to : U64, path : Str, suffix : Str })
	known_refs = |paths, from, found|
		found.keep_oks(
			|ref| {
				named = Address.resolved(paths, from, ref.url)?
				Ok({ from: ref.from, to: ref.to, path: named.path, suffix: named.suffix })
			},
		)

	## The file at `from`, each reference to one of `names` its hashed name, by the way from one to the
	## other: the copy is beside the file, so it holds wherever the site is served (`--base`).
	rewritten : List(U8), Str, List({ from : U64, to : U64, path : Str, suffix : Str }), List({ key : Str, value : Str }) -> List(U8)
	rewritten = |bytes, from, found, names_| {
		folder = Fs.dirname("/${from}")
		var $out = []
		var $at = 0
		for ref in found {
			match names_.find_first(|each| each.key == ref.path) {
				Ok(name) => {
					way = Fs.dotted(Fs.relative(folder, "/${name.value}"))
					$out = $out.concat(Text.slice(bytes, $at, ref.from)).concat("\"${Address.encoded(way)}${ref.suffix}\"".to_utf8())
					$at = ref.to
				}
				Err(_) => {}
			}
		}
		$out.concat(Text.slice(bytes, $at, bytes.len()))
	}

	## A component's `<style>`, which is served in `/rocx/`, as `rewritten` writes a file.
	style : Str, List({ key : Str, value : Str }) -> Str
	style = |css, names_|
		if names_.is_empty() {
			css
		} else {
			bytes = css.to_utf8()
			at = "rocx/styles.css"
			Str.from_utf8_lossy(Hashed.rewritten(bytes, at, Hashed.known_refs(names_.map(|each| each.key), at, Hashed.css_refs(bytes)), names_))
		}

	## A string's text, without its quotes and its backslashes.
	unquoted : List(U8) -> Str
	unquoted = |string| Str.from_utf8_lossy(Text.slice(string, 1, string.len() - 1).keep_if(|b| b != '\\'))

	## Where a stylesheet names files: `url(…)`, quoted or not, `@import "…"`, and `image-set("…")`'s.
	css_refs : List(U8) -> List(Hashed.Ref)
	css_refs = |src| {
		var $refs = []
		# The functions being read, innermost last, and whether an `@import`'s address comes next.
		var $inside = []
		var $import = Bool.False
		var $i = 0
		while $i < src.len() {
			c = Text.at(src, $i)
			if c == '/' and Text.at(src, $i + 1) == '*' {
				$i = (Text.index_of(src, "*/".to_utf8(), $i + 2) ?? src.len()) + 2
			} else if c == '"' or c == '\'' {
				end = Styles.string_end(src, $i)
				innermost = $inside.last() ?? ""
				if $import or innermost == "image-set" or innermost == "-webkit-image-set" {
					$refs = $refs.append({ from: $i, to: end, url: Hashed.unquoted(Text.slice(src, $i, end)) })
				}
				$import = Bool.False
				$i = end
			} else if c == '@' or c == '-' or Text.is_word(c) or c >= 0x80 {
				end = Text.run_end(src, $i + 1, |b| b == '-' or Text.is_word(b) or b >= 0x80)
				word = Text.lower(Text.cut(src, $i, end))
				if word == "@import" {
					$import = Bool.True
					$i = end
				} else if word == "url" and Text.at(src, end) == '(' {
					start = Text.skip_space(src, end + 1)
					quote = Text.at(src, start)
					close =
						if quote == '"' or quote == '\'' {
							Styles.string_end(src, start)
						} else {
							Text.run_end(src, start, |b| b != ')' and !Address.is_blank(b))
						}
					url = if (quote == '"' or quote == '\'') Hashed.unquoted(Text.slice(src, start, close)) else Str.from_utf8_lossy(Text.slice(src, start, close).keep_if(|b| b != '\\'))
					$refs = $refs.append({ from: start, to: close, url })
					$import = Bool.False
					$inside = $inside.append("url")
					$i = close
				} else if Text.at(src, end) == '(' {
					$inside = $inside.append(word)
					$i = end + 1
				} else {
					$i = end
				}
			} else {
				if c == '(' {
					$inside = $inside.append("")
				} else if c == ')' {
					$inside = $inside.drop_last(1)
				} else if c == ';' or c == '{' or c == '}' {
					$inside = []
					$import = Bool.False
				}
				$i = $i + 1
			}
		}
		$refs
	}

	## Where a script names modules: `import … from "…"`, `import "…"`, `export … from "…"` and
	## `import("…")`; and where it imports what it works out (`import(name)`). Strings, comments,
	## regular expressions and template literals are told from code as `Minify` tells them. An address
	## in another string (`fetch("/data.json")`) is the script's own, and stays.
	js_refs : List(U8) -> { refs : List(Hashed.Ref), computed : List(U64) }
	js_refs = |src| {
		var $refs = []
		var $computed = []
		var $last = 0.U8
		var $word = []
		var $templates = []
		var $i = 0
		while $i < src.len() {
			c = Text.at(src, $i)
			skipped = Hashed.js_space(src, $i)
			if skipped > $i {
				$i = skipped
			} else if c == '"' or c == '\'' {
				$i = Minify.string_end(src, $i)
				$last = c
				$word = []
			} else if c == '`' or (c == '}' and $templates.last() == Ok(0.U64)) {
				if c == '}' {
					$templates = $templates.drop_last(1)
				}
				ends = Minify.template_end(src, $i + 1)
				if ends.code {
					$templates = $templates.append(0.U64)
				}
				# After a `${`, code begins.
				$last = if (ends.code) '{' else '`'
				$word = []
				$i = ends.at
			} else if c == '/' and Minify.starts_regex($last, $word) {
				$i = Minify.regex_end(src, $i)
				$last = '/'
				$word = []
			} else if Minify.word_byte(c) {
				end = Text.run_end(src, $i, Minify.word_byte)
				word = Text.cut(src, $i, end)
				next = Hashed.js_space(src, end)
				quote = Text.at(src, next)
				quoted = quote == '"' or quote == '\''
				if $last != '.' and (word == "import" or word == "from") and quoted {
					close = Minify.string_end(src, next)
					$refs = Hashed.with_module($refs, src, next, close)
				} else if $last != '.' and word == "import" and quote == '(' {
					start = Hashed.js_space(src, next + 1)
					opens = Text.at(src, start)
					close = if (opens == '"' or opens == '\'') Minify.string_end(src, start) else start
					after = Text.at(src, Hashed.js_space(src, close))
					if close > start and (after == ')' or after == ',') {
						$refs = Hashed.with_module($refs, src, start, close)
					} else {
						$computed = $computed.append($i)
					}
				}
				$last = Text.at(src, end - 1)
				$word = Text.slice(src, $i, end)
				$i = end
			} else {
				if !$templates.is_empty() and (c == '{' or c == '}') {
					open = $templates.last() ?? 0
					$templates = $templates.drop_last(1).append(if (c == '{') open + 1 else open - 1)
				}
				$last = c
				$word = []
				$i = $i + 1
			}
		}
		{ refs: $refs, computed: $computed }
	}

	## `found` with the module named by the string at `from`, unless it is a bare name (`"react"`),
	## which an import map gives an address.
	with_module : List(Hashed.Ref), List(U8), U64, U64 -> List(Hashed.Ref)
	with_module = |found, src, from, to| {
		url = Hashed.unquoted(Text.slice(src, from, to))
		if (url.starts_with("/") or url.starts_with("./") or url.starts_with("../")) found.append({ from, to, url }) else found
	}

	## Past a script's spaces and comments.
	js_space : List(U8), U64 -> U64
	js_space = |src, start| {
		var $i = start
		var $going = Bool.True
		while $going {
			at = Text.run_end(src, $i, Address.is_blank)
			$i =
				if Text.at(src, at) == '/' and Text.at(src, at + 1) == '/' {
					Text.run_end(src, at, |b| b != '\n')
				} else if Text.at(src, at) == '/' and Text.at(src, at + 1) == '*' {
					close = (Text.index_of(src, "*/".to_utf8(), at + 2) ?? src.len()) + 2
					if (close > src.len()) src.len() else close
				} else {
					$going = Bool.False
					at
				}
		}
		$i
	}
}

example_refs : List(Hashed.Ref) -> List(Str)
example_refs = |found| found.map(|ref| ref.url)

expect example_refs(Hashed.css_refs("@import 'a.css'; @import url(b.css) screen; /* url(c.png) */ .x { background: URL( \"d.png\" ), url(e.png#f); content: \"url(g.png)\" }".to_utf8())) == ["a.css", "b.css", "d.png", "e.png#f"]
expect example_refs(Hashed.css_refs(".x { background: image-set(\"a.avif\" type(\"image/avif\"), url(b.png) 2x); }".to_utf8())) == ["a.avif", "b.png"]
expect example_refs(Hashed.js_refs("import { a } from './a.js'; import '/b.js'; export * from \"../c.js\"; import d from 'd';".to_utf8()).refs) == ["./a.js", "/b.js", "../c.js"]
expect example_refs(Hashed.js_refs("// import './a.js'\nconst s = \"import './b.js'\", r = /import '.\\/c.js'/; x.import('./d.js'); import(/* now */ './e.js').then(f)".to_utf8()).refs) == ["./e.js"]
expect example_refs(Hashed.js_refs("t = `import './a.js' \${ { b: import('./b.js') } } import './c.js'`; import './d.js'".to_utf8()).refs) == ["./b.js", "./d.js"]
expect Hashed.js_refs("import(name); import('./a' + b); import.meta.url; import('./c.js', { with: {} })".to_utf8()).computed.len() == 2
expect Hashed.with_hash("css/theme.min.css", 1) == "css/theme.min-0000000000000001.css"
expect Hashed.with_hash("LICENSE", 1) == "LICENSE-0000000000000001"
expect Hashed.field("images/Dark logo.svg") == "images_dark_logo_svg"
expect Hashed.field("404.html") == "file_404_html"
expect Hashed.takes_field("href={Files.theme_css}", "theme_css") and !Hashed.takes_field("Files.theme_css_2", "theme_css")
expect Hashed.mentioned(["a.png", "b c.png", "d.css"], "src=\"/a.png\" x='/b c.png' url(/d.css) 1/2") == ["a.png", "b c.png", "d.css"]
expect {
	css = "@import '/b.css'; .x { background: url(../a.png) }".to_utf8()
	named = [{ key: "a.png", value: "a-00.png" }, { key: "b.css", value: "b-11.css" }]
	found = Hashed.known_refs(["a.png", "b.css"], "css/x.css", Hashed.css_refs(css))
	Str.from_utf8_lossy(Hashed.rewritten(css, "css/x.css", found, named)) == "@import \"../b-11.css\"; .x { background: url(\"../a-00.png\") }"
}

## Two scripts that name each other, and a stylesheet with a font: `font` is what the font holds.
example_names : U64 -> List(Str)
example_names = |font| {
	ref = |path| { from: 0, to: 0, path, suffix: "" }
	Hashed.names([{ path: "a.js", digest: 1, refs: [ref("b.js")] }, { path: "b.js", digest: 2, refs: [ref("a.js")] }, { path: "x.css", digest: 3, refs: [ref("f.woff2")] }, { path: "f.woff2", digest: font, refs: [] }]).map(|each| each.value)
}

expect example_names(4) == example_names(4)
expect Text.unique(example_names(4)).len() == 4
expect example_names(4).take_first(2) == example_names(5).take_first(2)
# Another font, another stylesheet.
expect example_names(4).get(2) != example_names(5).get(2)
