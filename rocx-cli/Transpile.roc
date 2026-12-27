## rocx: JSX-like markup in Roc. A .rocx file is Roc in which markup may
## stand wherever an expression can; `transpile_module` turns it into plain Roc that calls the
## platform's Html (web/platform/Html.roc: components, Solid-style), line for line, so that line N of
## the output is line N of the input and the compiler's line numbers point into the .rocx file.
## The docs site's syntax page (site/routes/syntax) describes the syntax.
##
## The source is scanned by its bytes (every character rocx reads is ASCII; the rest is copied as it
## is, a whole character at a time); a problem's column is counted in UTF-16 units, as the
## JavaScript's was.
import Address
import RocLex
import Text
import Value
import Styles
import Getters
import Flow

Transpile := [].{

	## A problem in a .rocx file, at a line and column (both from 1).
	RocxError : { reason : Str, file : Str, line : U64, column : U64 }

	## How a file is transpiled: `module_path` names it (`Demos/Echo`, the file's path in its app without
	## `.rocx`; `""` for the file's name); with `client`, the code is the browser's copy, in which each
	## `<NoHydration>` has no children, the imports only those used dropped. `contexts` are the contexts other modules define, by their providers'
	## tags (`PicksContext` → `Picks.picks_context`), and `views` how other modules' components are
	## called (`Heading` → `view`: pure, called where written; `view!`, put off in `Html.component`).
	## A `release` build (`rocx build`, `--static`) refuses a component with variants (D-209).
	## `files`: the app's files served by their content's hash, each one's path in static/ and its hashed
	## name (`Address`, D-281), which the addresses in markup are given; none in a dev build.
	Options : { module_path : Str, client : Bool, contexts : List({ key : Str, value : Str }), views : List({ key : Str, value : Str }), route : Bool, dev : Bool, release : Bool, files : List({ key : Str, value : Str }) }

	## What a file is, transpiled: its code; how many `<NoHydration>`s it has; its <style>s, scoped (a
	## component's, or the file's when `component` is `None`); its stories (`<story>` in a component's
	## block).
	##
	## For D-070's check across files (`Build.held_once`): `once`, the props a component's body reads
	## once, as it runs (its tag's, the first read of each); `handed`, a match arm's names given to a
	## component's value props, where the arm stays while its value changes.
	##
	## `rpc`'s `transpileModule` gives every field, and test/corpus.mjs records each one that says
	## something, so a field added here goes in `transpileModule` too, and the corpus records it.
	Module : { code : Str, regions : U64, styles : List({ css : Str, line : U64, component : [Some(Str), None] }), stories : List({ component : Str, name : Str, def : Str, line : U64, tested : Bool }), varied : Bool, warnings : List(RocxError), once : List(Once), handed : List(Handed), sheets : List(Sheet) }

	## A stylesheet the file's markup links whatever is shown (D-281): by an address written in it, for
	## a `media` or every one, or the app's own (`{Styles.style}`). A phone is told the root layout's, as
	## it may have no document to read them in.
	Sheet : [Linked({ href : Str, media : Str }), Own]

	## A prop a component's body reads once (D-052's read, D-070's check): the component's tag, the
	## prop, where.
	Once : { component : Str, prop : Str, line : U64, column : U64 }

	## A part of a .rocx file, as byte offsets (`markup_spans`, `code_spans`): its markup, a
	## stylesheet, a story, a `<variant>` block, or the code in markup (a hole's or an attribute's
	## `{…}`, inside its braces).
	Span : { kind : [Markup, Style, Story, Variant, Code], from : U64, to : U64 }

	## A match arm's name (`data`) given to a component's value prop (`<PostsView data={data} />`).
	Handed : { tag : Str, prop : Str, name : Str, line : U64, column : U64 }

	## What a transpiler knows of the file, which doesn't change as it reads.
	Cfg : {
		src : List(U8),
		file : Str,
		module_path : Str,
		client : Bool,
		# A dev build's (`rocx generate --dev`): accessors a component's body calls say where they are
		# (`Html.read_at!`, D-052).
		dev : Bool,
		# A release build's (`rocx build`): a component with variants is refused (D-209).
		release : Bool,
		# The app's files served by their content's hash, by path (`Options`).
		files : List({ key : Str, value : Str }),
		# Each <style>'s class and the bytes it styles, less those of the variants in it (D-209).
		scopes : List(Scope),
		# The components with variants, as the first read found them: the second writes each one's
		# `view!` as Html.variants!, on its first `<variant>`'s line (D-209).
		varied : List(Varied),
		modules : List(Str),
		packaged : List(Str),
		contexts : List({ key : Str, value : Str }),
		pure : List(Str),
		# D-039: the views whose value props are getters, and the code written otherwise for them.
		getters : List(Getters.View),
		swaps : List(Getters.Swap),
		# The names of the match arms and `.map` rows around (D-070, D-071): getters, their part kept
		# while their value changes.
		arms : List(Str),
		# Where the `key` of the `.map` row being read is (D-071): the row's key, which can't change
		# while the row is there (another key is another row), so an element's is written once.
		row_key : [At(U64), Nowhere],
		# Whether the element being read is one of a `.map` row's own (its root, and the elements
		# written inside it, not those in its holes): its parts are marked as they are written
		# (`marked_attrs`, `marked_children`), for `row_template` to write them apart (D-201).
		row_parts : Bool,
		# Whether a capitalised tag must name a component this file knows (D-169): not for `rocx fmt`,
		# which knows no other file's contexts, and asks only where markup is.
		tags_checked : Bool,
	}

	## Where a transpiler is in the file, and what it has found so far.
	St : {
		pos : U64,
		styles : List({ css : Str, line : U64, component : [Some(Str), None], scope : Str, from : U64, owner : [File, Block(U64), Variant(U64)] }),
		# The `<variant>`s read (D-209), and the one being read.
		variants : List(Variant),
		in_variant : [In(Variant), Out],
		stories : List({ component : Str, name : Str, def : Str, line : U64, tested : Bool }),
		preformatted : U64,
		spans : List(Span),
		effects : U64,
		regions : U64,
		in_region : U64,
		closed : List({ id : U64, to : U64 }),
		next_block : U64,
		# The closures being read, innermost last (D-039): where a prop's read goes.
		frames : List(Frame),
		# Where a lambda starts that is known to be an effect's (a handler's, a function child's).
		effectful_at : List(U64),
		warnings : List({ reason : Str, at : U64 }),
		# A component's body's reads of its props, made once (by its tag), and match arms' names given to
		# components' props (`Module`'s `once` and `handed`).
		once : List({ component : Str, prop : Str, at : U64 }),
		handed : List({ tag : Str, prop : Str, name : Str, at : U64 }),
		# The components given a `key` (where their tag and the key are), and where each `.map` row's
		# outermost markup starts: a component's key is its row's (D-071), and one that is no row's root
		# is refused (D-169).
		keyed : List({ tag : Str, at : U64, key_at : U64 }),
		rows : List(U64),
		# The code in markup: each hole's and each attribute's `{…}`, inside its braces (`code_spans`).
		holes : List({ from : U64, to : U64 }),
		# The stylesheets linked (`Sheet`), and where.
		sheets : List({ sheet : Sheet, at : U64 }),
		# The props read through their getters (D-039), by key, as rocx writes each read (`read_prop`),
		# and a match arm's or a row's getters named with their `!` (`found!`), as written: which of a
		# match arm's or a `.map` row's names its code reads.
		read : List(Str),
	}

	## A closure being read, for a prop's reads (D-039). An effectful one (a hole's, an attribute's, a
	## getter's that rocx writes; `|| …`; a handler; a function child; a lambda given to an effect)
	## reads a prop where it is written: `label!()`. One that may be pure (a lambda given to `.map`)
	## can't call a getter: its reads go to its `root`, the outermost of the pure ones above an
	## effectful one, which reads them where it is made, `(|label| |x| …)(label!())`; `level` tells
	## nested roots' names apart (`label_2`), and `names` are the props its run read.
	Frame : { pure : Bool, root : Bool, level : U64, names : List(Str) }

	## An item of a Roc list or record, as rocx reads it from markup: a newline (with the indentation the
	## next source line has), an element's attribute, a component's prop, a record spread into a
	## component's props (`{...rest}`, written as Roc's record update, `..rest`), a child, a component's
	## function child (`{|post, index!| …}`), or a part of a `.map` row's, marked (D-201). `render_items`
	## writes them as Roc, and nothing reads one back from what it writes.
	Part : [Line(Str), Attr(Attr), Prop({ name : Str, value : Str }), Spread(Str), Child(Child), Fn(Str), Marked({ mark : Mark, code : Str })]

	## An element's attribute, as its family makes it (`attribute`), its code read already; each is one
	## of `Html`'s (`render_attr`). `Literal`, a value written in the file (a Roc string), the only one
	## a row's skeleton holds (D-201); `Static`, one read once (`Html.attr`, `Bool.True` for a name
	## alone); `Computed`, one that reads what changes (`Html.attr_of`); `Optional`, `name??={…}`, left
	## out while it is empty; `Class` and `Style`, `class:name={…}` and `style:name={…}`; the `Key`;
	## a `Handler`, its name as `handler_name` reads it; a `Transition`; what a drag carries
	## (`DragData`) and the element it shows (`DragImage`); and `Enhanced`, an `<img enhanced:src>`'s
	## mark (D-125), its `src` an attribute beside it.
	Attr : [
		Literal({ name : Str, value : Str }),
		Static({ name : Str, code : Str }),
		Computed({ name : Str, code : Str }),
		Optional({ name : Str, code : Str, computed : Bool }),
		Class({ name : Str, code : Str, computed : Bool }),
		Style({ name : Str, code : Str, computed : Bool }),
		Key({ code : Str, computed : Bool }),
		Handler({ event : Str, takes : Str, key : [Some(Str), None], code : Str }),
		Transition({ way : [In, Out, Both, Move], code : Str, computed : Bool }),
		DragData({ code : Str, computed : Bool }),
		DragImage({ code : Str, computed : Bool }),
		Enhanced,
	]

	## The families of an element's attributes, as their names say (`family_of`): a handler (`on:…`,
	## read as `handler_name` reads it), what a drag carries or shows (`drag:`), an `<img>`'s photo
	## (`enhanced:`), a transition (`transition`, `transition:…`), the key, a class or a style property
	## from data (`class:`, `style:`), and any other attribute. What each takes is a table: `unhydrated`,
	## `refusal` and `attribute`, a `match` on the family each.
	Family : [Handler({ event : Str, takes : Str, key : [Some(Str), None] }), Drag, Enhanced, Transition, Key, Class, Style, Plain]

	## What follows an attribute's name (and its `??=`): nothing, `="…"`, `={…}`, or a value with no
	## quotes, which is refused.
	Form : [Alone, Quoted, Braced, Unquoted]

	## An element's attribute as it is written, before its value is read: its name, its element's tag,
	## whether it is `name??=`, what follows (`form`), whether that is a list of pairs (`={[(…`), and
	## whether it is the `.map` row's own key, on the row's root (D-071).
	Written : { name : Str, tag : Str, optional : Bool, form : Form, pairs : Bool, row_key : Bool }

	## An attribute's value, read (`read_value`): none, the text of a string (its entities decoded), or
	## code: what rocx made of it, the code as the file has it, and whether it reads what changes.
	Given : [Alone, Quoted(Str), Braced({ code : Str, written : Str, computed : Bool })]

	## A child, as rocx writes it, and what it is to a `.map` row's template (D-201): `Skeleton`, an
	## element or a text written in the file, which the row's skeleton holds; `Kept`, what is never an
	## element or a text (a hole, a value shown, a component put off, rows, a fragment, an `if`'s or a
	## `match`'s part); `Either`, what may be either (a pure component's call, a platform's, a context's
	## provider): the runtime takes it as one part, whatever it turns out to be (`Html.slot_at`).
	Child : { code : Str, kind : Made }
	Made : [Skeleton, Kept, Either]

	## How a row's part is marked for `row_template` (D-201): an attribute of a `tag` element, or a
	## child that is never an element or a text (`Kept`) or may be either (`Either`).
	Mark : [AttrOf(Str), Kept, Either]

	## A type's block (`Counter := [].{`), open: where a <style> styles that component.
	Open : { name : Str, from : U64, items_indent : Str, id : U64 }

	## A <style>'s class and the bytes whose markup it styles: its component's block, or its variant's,
	## or the file; a component's leaves out its variants' blocks (`except`, D-209).
	Scope : { scope : Str, from : U64, to : U64, except : List({ from : U64, to : U64 }) }

	## A `<variant name="Behind">…</variant>` in a component's block (D-209): its component, its name,
	## the definition its `view!` is written as (`variant_behind!`), where it starts and ends, and how
	## deep its contents are indented (its `view!`'s line).
	Variant : { component : Str, block : U64, name : Str, def : Str, from : U64, to : U64, indent : U64 }

	## A component with variants, for the second read: its variants' names and definitions in order,
	## and where the first one starts (its line holds the component's `view!`).
	Varied : { component : Str, names : List(Str), defs : List(Str), first : U64 }

	## The last lines of every generated file start with this; tools tell generated files by it.
	marker : Str
	marker = "# rocx: generated from"

	zero : I64
	zero = 0

	void_elements : List(Str)
	void_elements = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]

	## Elements whose text keeps its whitespace as written.
	preformatted_elements : List(Str)
	preformatted_elements = ["pre", "textarea"]

	## Words after which an expression begins, so a `<` after them starts markup (and a `|`, a lambda).
	## `??` too: a default is a value (`fallback : Html ?? <></>`), where a lone `?` (`x? < y`) ends one.
	keywords_before_expression : List(Str)
	keywords_before_expression = ["else", "return", "crash", "expect", "dbg", "in", "??"]

	## A component's handlers: `on:event={handler!}` runs an effect; `on:event.value={…}` and the others
	## give it what the event says (`.keys`: the key and the modifier keys held; `.point`: where the
	## pointer is over the element; `.turn`: how far the wheel turned over it; `.visible`: whether the page shows; `.data` and `.files`: what a
	## drop or a paste carries, and a file input's files); `on:event.prevent={…}` takes over what the
	## browser would do.
	handler_fn : Str -> [Some(Str), None]
	handler_fn = |takes|
		if takes == "" {
			Some("on")
		} else if takes == "value" {
			Some("on_value")
		} else if takes == "checked" {
			Some("on_checked")
		} else if takes == "keys" {
			Some("on_keys")
		} else if takes == "prevent" {
			Some("on_prevent")
		} else if takes == "point" {
			Some("on_point")
		} else if takes == "turn" {
			Some("on_turn")
		} else if takes == "visible" {
			Some("on_visible")
		} else if takes == "data" {
			Some("on_data")
		} else if takes == "files" {
			Some("on_files")
		} else {
			None
		}

	## Which way each transition attribute plays (`Html.transition`'s first argument).
	transition_way : Str -> [In, Out, Both, Move]
	transition_way = |attr| if (attr == "transition:in") In else if (attr == "transition:out") Out else if (attr == "transition:move") Move else Both

	## What an HTML entity stands for: these names, and no others (any other is refused).
	entity_value : Str -> [Some(Str), None]
	entity_value = |entity|
		match entity {
			"amp" => Some("&")
			"lt" => Some("<")
			"gt" => Some(">")
			"quot" => Some("\"")
			"apos" => Some("'")
			"nbsp" => Some("\u(a0)")
			"copy" => Some("\u(a9)")
			"reg" => Some("\u(ae)")
			"trade" => Some("\u(2122)")
			"mdash" => Some("\u(2014)")
			"ndash" => Some("\u(2013)")
			"hellip" => Some("\u(2026)")
			"middot" => Some("\u(b7)")
			"bull" => Some("\u(2022)")
			"lsquo" => Some("\u(2018)")
			"rsquo" => Some("\u(2019)")
			"ldquo" => Some("\u(201c)")
			"rdquo" => Some("\u(201d)")
			"laquo" => Some("\u(ab)")
			"raquo" => Some("\u(bb)")
			"times" => Some("\u(d7)")
			"divide" => Some("\u(f7)")
			"rarr" => Some("\u(2192)")
			"larr" => Some("\u(2190)")
			"uarr" => Some("\u(2191)")
			"darr" => Some("\u(2193)")
			"check" => Some("\u(2713)")
			"deg" => Some("\u(b0)")
			"euro" => Some("\u(20ac)")
			"pound" => Some("\u(a3)")
			"sect" => Some("\u(a7)")
			"para" => Some("\u(b6)")
			"shy" => Some("\u(ad)")
			"thinsp" => Some("\u(2009)")
			_ => None
		}

	is_ident_start : U8 -> Bool
	is_ident_start = |b| Text.is_letter(b) or b == '_' or b == '$'

	is_ident_part : U8 -> Bool
	is_ident_part = |b| Text.is_alnum(b) or b == '_' or b == '$' or b == '!'

	is_space_or_tab : U8 -> Bool
	is_space_or_tab = |b| b == ' ' or b == '\t'

	is_lower_digit_under : U8 -> Bool
	is_lower_digit_under = |b| Text.is_lower(b) or Text.is_digit(b) or b == '_'

	is_alnum_under : U8 -> Bool
	is_alnum_under = |b| Text.is_alnum(b) or b == '_'

	## How many bytes the UTF-8 character starting with `b` has.
	char_len : U8 -> U64
	char_len = |b| if (b < 0xC0) 1 else if (b < 0xE0) 2 else if (b < 0xF0) 3 else 4

	## The whole character at `i`, as text.
	char_at : List(U8), U64 -> Str
	char_at = |src, i| Text.cut(src, i, i + Transpile.char_len(Text.at(src, i)))

	## A problem at `pos`.
	fail : Cfg, Str, U64 -> [Rocx(RocxError), Crash(Str)]
	fail = |cfg, reason, pos| Rocx({ reason, file: cfg.file, line: Text.line_of(cfg.src, pos), column: Text.column(cfg.src, pos) })

	## Whether `server!(` at `pos` in `src` can be D-023's server function, which is gone: a bare call
	## (not a module's `Remote.server!(…)` nor a value's `client.server!(…)`) in a module whose code
	## names `server!` nowhere but in bare calls. The removed form was the transpiler's own, never
	## defined, taken or imported, so a module that defines one (`server! = |…| …`), takes one
	## (`|server!|`) or imports one (`import Remote exposing [server!]`) calls its own.
	removed_server_call : List(U8), U64 -> Bool
	removed_server_call = |src, pos| {
		if pos > 0 and Text.at(src, pos - 1) == '.' {
			return Bool.False
		}
		code = RocLex.blank(src, [])
		word = "server!".to_utf8()
		var $i = 0
		while $i + word.len() <= code.len() {
			before = if ($i == 0) ' ' else Text.at(code, $i - 1)
			if Text.starts_with_at(code, word, $i) and !(Text.is_word(before) or before == '.') and Text.at(code, $i + word.len()) != '(' {
				return Bool.False
			}
			$i = $i + 1
		}
		Bool.True
	}

	## The value of `key` in `pairs`.
	lookup : List({ key : Str, value : Str }), Str -> [Some(Str), None]
	lookup = |pairs, key|
		match pairs.find_first(|p| p.key == key) {
			Ok(found) => Some(found.value)
			Err(_) => None
		}

	## `pairs` with `key` set to `value`: in its place if it is there, else at the end.
	set_key : List({ key : Str, value : Str }), Str, Str -> List({ key : Str, value : Str })
	set_key = |pairs, key, value|
		if pairs.any(|p| p.key == key) {
			pairs.map(|p| if (p.key == key) { key, value } else p)
		} else {
			pairs.append({ key, value })
		}

	## Where each line starts: 0, and after each newline.
	line_starts : List(U8) -> List(U64)
	line_starts = |src| {
		var $starts = [0]
		var $i = 0
		while $i < src.len() {
			if Text.at(src, $i) == '\n' {
				$starts = $starts.append($i + 1)
			}
			$i = $i + 1
		}
		$starts
	}

	## A path's last part (`file.split("/").pop()`).
	last_part : Str -> Str
	last_part = |path| path.split_on("/").last() ?? path

	## The spaces and tabs at `pos`.
	indent_at : List(U8), U64 -> Str
	indent_at = |src, pos| Text.cut(src, pos, Text.run_end(src, pos, Transpile.is_space_or_tab))

	## `str` with the spaces and tabs at its end gone (`/[ \t]*$/` → ``).
	trim_spaces_end : Str -> Str
	trim_spaces_end = |str| {
		bytes = str.to_utf8()
		var $end = bytes.len()
		while $end > 0 and Transpile.is_space_or_tab(Text.at(bytes, $end - 1)) {
			$end = $end - 1
		}
		Text.cut(bytes, 0, $end)
	}

	## Whether `bytes` at `i` say `word` in any case (ASCII).
	caseless_at : List(U8), Str, U64 -> Bool
	caseless_at = |bytes, word, i| {
		w = word.to_utf8()
		var $k = 0
		while $k < w.len() {
			b = Text.at(bytes, i + $k)
			lowered = if (Text.is_upper(b)) b + 32 else b
			if i + $k >= bytes.len() or lowered != Text.at(w, $k) {
				return Bool.False
			}
			$k = $k + 1
		}
		Bool.True
	}

	## The first `</name\s*>` (any case) at `from` or after: where it starts and ends.
	closing_tag : List(U8), U64, Str -> Try({ at : U64, end : U64 }, [NotFound])
	closing_tag = |src, from, tag_name| {
		var $i = from
		while $i < src.len() {
			match Text.index_of(src, "</".to_utf8(), $i) {
				Ok(k) => {
					if Transpile.caseless_at(src, tag_name, k + 2) {
						after = Text.skip_space(src, k + 2 + tag_name.to_utf8().len())
						if Text.at(src, after) == '>' and after < src.len() {
							return Ok({ at: k, end: after + 1 })
						}
					}
					$i = k + 1
				}
				Err(_) => return Err(NotFound)
			}
		}
		Err(NotFound)
	}

	## `StatusPill` → `status_pill`: the function a tag that names no component may mean (D-169).
	snake_case : Str -> Str
	snake_case = |tag_name| {
		bytes = tag_name.to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			b = Text.at(bytes, $i)
			if Text.is_upper(b) {
				$out = if ($i > 0) $out.concat(['_', b + 32]) else $out.append(b + 32)
			} else {
				$out = $out.append(b)
			}
			$i = $i + 1
		}
		Str.from_utf8_lossy($out)
	}

	## `picks_context` → `PicksContext`: the tag of a context's provider, as Solid spells it.
	pascal_case : Str -> Str
	pascal_case = |snake| {
		bytes = snake.to_utf8()
		up = |b| if (Text.is_lower(b)) b - 32 else b
		is_word_char = |b| Text.is_lower(b) or Text.is_digit(b)
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			b = Text.at(bytes, $i)
			if $i == 0 and is_word_char(b) {
				$out = $out.append(up(b))
				$i = 1
			} else if b == '_' and is_word_char(Text.at(bytes, $i + 1)) and $i + 1 < bytes.len() {
				$out = $out.append(up(Text.at(bytes, $i + 1)))
				$i = $i + 2
			} else {
				$out = $out.append(b)
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	## The contexts a file defines (`picks_context = create_context()`, `/^(\t?)([a-z_][a-z0-9_]*)[ \t]*=[ \t]*create_context\(/gm`):
	## their names, and whether each is in the file's module (indented by a tab), where other modules
	## can name it.
	contexts_defined : Str -> List({ name : Str, shared : Bool })
	contexts_defined = |source| {
		src = source.to_utf8()
		definition_at = |p| {
			if Transpile.is_lower_digit_under(Text.at(src, p)) and !Text.is_digit(Text.at(src, p)) and p < src.len() {
				name_end = Text.run_end(src, p + 1, Transpile.is_lower_digit_under)
				q = Text.run_end(src, name_end, Transpile.is_space_or_tab)
				if Text.at(src, q) == '=' {
					r = Text.run_end(src, q + 1, Transpile.is_space_or_tab)
					if (Text.starts_with_at(src, "create_context(".to_utf8(), r)) Ok(Text.cut(src, p, name_end)) else Err(NoMatch)
				} else {
					Err(NoMatch)
				}
			} else {
				Err(NoMatch)
			}
		}
		Transpile.line_starts(src).fold(
			[],
			|found, ls|
				if Text.at(src, ls) == '\t' {
					match definition_at(ls + 1) {
						Ok(found_name) => found.append({ name: found_name, shared: Bool.True })
						Err(_) => found
					}
				} else {
					match definition_at(ls) {
						Ok(found_name) => found.append({ name: found_name, shared: Bool.False })
						Err(_) => found
					}
				},
		)
	}

	## The types a file defines with a block, `Counter := [].{ … }`: their names, where their line starts
	## and its indentation (`/^([ \t]*)([A-Z][A-Za-z0-9_]*)(?:\([^)\n]*\))?[ \t]*:=(?:(?!\n\1[^\s\])}])[^])*?\.\{/gm`).
	type_blocks : List(U8) -> List({ name : Str, at : U64, indent : Str })
	type_blocks = |src| {
		var $found = []
		var $next = 0
		for ls in Transpile.line_starts(src) {
			if ls >= $next {
				indent_end = Text.run_end(src, ls, Transpile.is_space_or_tab)
				if Text.is_upper(Text.at(src, indent_end)) and indent_end < src.len() {
					name_end = Text.run_end(src, indent_end + 1, Transpile.is_alnum_under)
					after_params =
						if Text.at(src, name_end) == '(' {
							close = Text.run_end(src, name_end + 1, |b| b != ')' and b != '\n')
							if (Text.at(src, close) == ')' and close < src.len()) close + 1 else name_end
						} else {
							name_end
						}
					p = Text.run_end(src, after_params, Transpile.is_space_or_tab)
					if Text.starts_with_at(src, ":=".to_utf8(), p) {
						indent = Text.slice(src, ls, indent_end)
						var $j = p + 2
						var $result = NoMatch
						while $j < src.len() and $result == NoMatch {
							if Text.starts_with_at(src, ".{".to_utf8(), $j) {
								$result = Ends($j + 2)
							} else if Text.at(src, $j) == '\n' and Text.starts_with_at(src, indent, $j + 1) and $j + 1 + indent.len() < src.len() and !Text.is_space_at(src, $j + 1 + indent.len()) and !([')', ']', '}'].contains(Text.at(src, $j + 1 + indent.len()))) {
								$result = Stopped
							} else {
								$j = $j + 1
							}
						}
						match $result {
							Ends(end) => {
								$found = $found.append({ name: Text.cut(src, indent_end, name_end), at: ls, indent: Str.from_utf8_lossy(indent) })
								$next = end
							}
							_ => {}
						}
					}
				}
			}
		}
		$found
	}

	## The components a file defines, each a type with a block (`Heading := [].{ … }`), and how each is
	## called: `view!`, a component that may make signals and read contexts, run where it is rendered
	## (`Html.component`); or `view`, a pure one (no `!`), called where it is written, like a function.
	## A block with neither isn't there.
	views_defined : Str -> List({ key : Str, value : Str })
	views_defined = |source| {
		var $views = []
		for line in Transpile.view_lines(source.to_utf8()) {
			if Transpile.lookup($views, line.owner) != Some("view!") {
				$views = Transpile.set_key($views, line.owner, if (line.bang) "view!" else "view")
			}
		}
		$views
	}

	## Each line that starts a component's `view` or `view!` (first on its line, followed by `:` or
	## `=`): the component's name, whether it is `view!`, whether the line is its type (`Annotation`)
	## or its definition, and where the line's `view` is. The component is the type block it is a
	## direct member of: the innermost one opened before it whose indentation is less than its own.
	view_lines : List(U8) -> List({ owner : Str, bang : Bool, kind : [Annotation, Definition], at : U64 })
	view_lines = |src| {
		blocks = Transpile.type_blocks(src)
		var $lines = []
		for ls in Transpile.line_starts(src) {
			indent_end = Text.run_end(src, ls, Transpile.is_space_or_tab)
			if indent_end > ls and Text.starts_with_at(src, "view".to_utf8(), indent_end) {
				bang = Text.at(src, indent_end + 4) == '!'
				q = Text.run_end(src, indent_end + 4 + (if (bang) 1 else 0), Transpile.is_space_or_tab)
				c = Text.at(src, q)
				if (c == ':' or c == '=') and q < src.len() {
					indent = Text.cut(src, ls, indent_end)
					indent_len = indent_end - ls
					owner = blocks.fold(
						None,
						|best, b|
							if b.at < ls and indent_len > b.indent.to_utf8().len() and indent.starts_with(b.indent) {
								match best {
									Some(chosen) => if (b.indent.to_utf8().len() >= chosen.indent.to_utf8().len()) Some(b) else best
									None => Some(b)
								}
							} else {
								best
							},
					)
					match owner {
						Some(b) => {
							$lines = $lines.append({ owner: b.name, bang, kind: if (c == ':') Annotation else Definition, at: indent_end })
						}
						None => {}
					}
				}
			}
		}
		$lines
	}

	## Why a component is refused for its view's missing type, if one is: its props are the type of
	## `view`'s (or `view!`'s) argument, written above it, so a component says what it takes. Where
	## the first component without one defines its view.
	view_untyped : List(U8) -> [Untyped({ reason : Str, at : U64 }), Typed]
	view_untyped = |src| {
		lines = Transpile.view_lines(src)
		for line in lines {
			if line.kind == Definition and !lines.any(|l| l.owner == line.owner and l.kind == Annotation) {
				name = if (line.bang) "view!" else "view"
				arrow = if (line.bang) "=>" else "->"
				return Untyped({ reason: "${line.owner}'s ${name} has no type: write its props above it, as in `${name} : { title : Str } ${arrow} Html` (`{}` when it takes none, D-217)", at: line.at })
			}
		}
		Typed
	}

	## `^import\s+(?:([a-z_][a-z0-9_]*)\.)?(?:\.{0,2}\/)*(?:[A-Za-z0-9_]+\/)*([A-Z][A-Za-z0-9]*)(?:\s+as\s+([A-Z][A-Za-z0-9]*))?`
	## at `i`: the module's package, name and alias, and where the match ends.
	import_at : List(U8), U64 -> Try({ pkg : [Some(Str), None], name : Str, alias : [Some(Str), None], end : U64 }, [NoMatch])
	import_at = |src, i| {
		if !Text.starts_with_at(src, "import".to_utf8(), i) {
			return Err(NoMatch)
		}
		k = Text.skip_space(src, i + 6)
		if k == i + 6 {
			return Err(NoMatch)
		}
		pkg_part =
			if Transpile.is_lower_digit_under(Text.at(src, k)) and !Text.is_digit(Text.at(src, k)) and k < src.len() {
				e = Text.run_end(src, k + 1, Transpile.is_lower_digit_under)
				if (Text.at(src, e) == '.') { pkg: Some(Text.cut(src, k, e)), at: e + 1 } else { pkg: None, at: k }
			} else {
				{ pkg: None, at: k }
			}
		# `(?:\.{0,2}\/)*`
		var $p = pkg_part.at
		var $prefixing = Bool.True
		while $prefixing {
			dots = if (Text.at(src, $p) == '.') (if (Text.at(src, $p + 1) == '.') 2 else 1) else 0
			if Text.at(src, $p + dots) == '/' and $p + dots < src.len() {
				$p = $p + dots + 1
			} else if dots == 2 and Text.at(src, $p + 1) == '/' {
				$p = $p + 2
			} else {
				$prefixing = Bool.False
			}
		}
		# `(?:[A-Za-z0-9_]+\/)*`, most segments first, then the name.
		var $starts = [$p]
		var $q = $p
		var $segmenting = Bool.True
		while $segmenting {
			e = Text.run_end(src, $q, Transpile.is_alnum_under)
			if e > $q and Text.at(src, e) == '/' and e < src.len() {
				$q = e + 1
				$starts = $starts.append($q)
			} else {
				$segmenting = Bool.False
			}
		}
		match $starts.find_last(|s| Text.is_upper(Text.at(src, s)) and s < src.len()) {
			Ok(name_start) => {
				name_end = Text.run_end(src, name_start + 1, Text.is_alnum)
				s = Text.skip_space(src, name_end)
				aliased =
					if s > name_end and Text.starts_with_at(src, "as".to_utf8(), s) {
						t = Text.skip_space(src, s + 2)
						if t > s + 2 and Text.is_upper(Text.at(src, t)) and t < src.len() {
							alias_end = Text.run_end(src, t + 1, Text.is_alnum)
							Some({ alias: Text.cut(src, t, alias_end), end: alias_end })
						} else {
							None
						}
					} else {
						None
					}
				match aliased {
					Some(a) => Ok({ pkg: pkg_part.pkg, name: Text.cut(src, name_start, name_end), alias: Some(a.alias), end: a.end })
					None => Ok({ pkg: pkg_part.pkg, name: Text.cut(src, name_start, name_end), alias: None, end: name_end })
				}
			}
			Err(_) => Err(NoMatch)
		}
	}

	## Whether the file imports the platform's Context (`/^import\s+[a-z_][a-z0-9_]*\.Context\b/m`).
	has_context_import : List(U8) -> Bool
	has_context_import = |src|
		Transpile.line_starts(src).any(
			|ls| {
				if Text.starts_with_at(src, "import".to_utf8(), ls) {
					k = Text.skip_space(src, ls + 6)
					if k > ls + 6 and Transpile.is_lower_digit_under(Text.at(src, k)) and !Text.is_digit(Text.at(src, k)) and k < src.len() {
						e = Text.run_end(src, k + 1, Transpile.is_lower_digit_under)
						Text.starts_with_at(src, ".Context".to_utf8(), e) and !Text.is_word(Text.at(src, e + 8))
					} else {
						Bool.False
					}
				} else {
					Bool.False
				}
			},
		)

	## What a transpiler knows of the file; or the problem with how it imports Html.
	new_cfg : Str, Str, Options, List(Scope), List(Varied) -> Try(Cfg, [Rocx(RocxError), Crash(Str)])
	new_cfg = |source, file, opts, scopes, varied| {
		src = source.to_utf8()
		file_name = Transpile.last_part(file)
		module_path = if (opts.module_path == "") (if (file_name.ends_with(".rocx")) file_name.drop_suffix(".rocx") else file_name) else opts.module_path
		base = { src, file, module_path, client: opts.client, dev: opts.dev, release: opts.release, files: opts.files, scopes, varied, modules: [], packaged: [], contexts: [], pure: [], getters: [], swaps: [], arms: [], row_key: Nowhere, row_parts: Bool.False, tags_checked: Bool.True }
		starts = Transpile.line_starts(src)
		# Markup is components, written with the platform's Html (both platforms have it): there is no
		# other (the html package, which rendered static pages, is gone).
		foreign = starts.fold(
			None,
			|seen, ls|
				match seen {
					Some(_) => seen
					None =>
						if Text.starts_with_at(src, "import".to_utf8(), ls) {
							k = Text.run_end(src, ls + 6, Transpile.is_space_or_tab)
							if k > ls + 6 and Transpile.is_lower_digit_under(Text.at(src, k)) and !Text.is_digit(Text.at(src, k)) and k < src.len() {
								e = Text.run_end(src, k + 1, Transpile.is_lower_digit_under)
								if Text.starts_with_at(src, ".Html".to_utf8(), e) and !Text.is_word(Text.at(src, e + 5)) {
									Some({ ls, pkg: Text.cut(src, k, e), end: e + 5 })
								} else {
									None
								}
							} else {
								None
							}
						} else {
							None
						}
				},
		)
		match foreign {
			Some(f) if f.pkg != "pf" => {
				offset = Text.index_of(Text.slice(src, f.ls, f.end), f.pkg.to_utf8(), 0) ?? 0
				return Err(Transpile.fail(base, "import ${f.pkg}.Html: markup is components, written with the platform's Html, which the server renders and the browser hydrates: import pf.Html", f.ls + offset))
			}
			_ => {}
		}
		# D-169: a component's view is `view!` (or `view`), a function child its `children`: there is no
		# `view_with!` (D-053's, for <Show>'s and <For>'s function children).
		for ls in starts {
			p = Text.run_end(src, ls, Transpile.is_space_or_tab)
			if p > ls and Text.starts_with_at(src, "view_with!".to_utf8(), p) {
				q = Text.run_end(src, p + 10, Transpile.is_space_or_tab)
				if Text.at(src, q) == ':' or Text.at(src, q) == '=' {
					return Err(Transpile.fail(base, "view_with! is view! now: a function child is the children view! is given (D-169)", p))
				}
			}
		}
		# Modules imported by name: a component tag with one of these names calls its `view`; those
		# imported from a package (`import pf.Show`) are a platform's components, which are markup.
		var $modules = []
		var $packaged = []
		var $next = 0
		for ls in starts {
			if ls >= $next {
				match Transpile.import_at(src, ls) {
					Ok(m) => {
						name = match m.alias {
							Some(a) => a
							None => m.name
						}
						$modules = $modules.append(name)
						match m.pkg {
							Some(_) => {
								$packaged = $packaged.append(name)
							}
							None => {}
						}
						$next = m.end
					}
					Err(_) => {}
				}
			}
		}
		# And the components this file defines, each a type with a block: a file may have several.
		for b in Transpile.type_blocks(src) {
			$modules = $modules.append(b.name)
		}
		# The contexts a provider's tag may name: this file's, and those of the modules it imports.
		var $contexts = []
		for c in opts.contexts {
			owner = c.value.split_on(".").first() ?? ""
			if $modules.contains(owner) {
				$contexts = Transpile.set_key($contexts, c.key, c.value)
			}
		}
		for d in Transpile.contexts_defined(source) {
			$contexts = Transpile.set_key($contexts, Transpile.pascal_case(d.name), d.name)
		}
		# The components that are pure (`view`, no `!`): called where they are written, not put off.
		known = Transpile.views_defined(source).fold(opts.views, |all, v| Transpile.set_key(all, v.key, v.value))
		var $pure = []
		for name in $modules {
			if Transpile.lookup(known, name) == Some("view") and !$packaged.contains(name) {
				$pure = $pure.append(name)
			}
		}
		match Transpile.view_untyped(src) {
			Untyped(u) => return Err(Transpile.fail(base, u.reason, u.at))
			Typed => {}
		}
		found =
			match Getters.find(src, Transpile.type_blocks(src)) {
				Ok(f) => f
				Err(Problem(problem)) => return Err(Transpile.fail(base, problem.reason, problem.at))
			}
		Ok({ ..base, modules: $modules, packaged: $packaged, contexts: $contexts, pure: $pure, getters: found.views, swaps: found.swaps })
	}

	## A transpiler at the start of the file.
	fresh : St
	fresh = { pos: 0, styles: [], variants: [], in_variant: Out, stories: [], preformatted: 0, spans: [], effects: 0, regions: 0, in_region: 0, closed: [], next_block: 0, frames: [], effectful_at: [], warnings: [], once: [], handed: [], keyed: [], rows: [], holes: [], sheets: [], read: [] }

	## A `.map` row's attributes, each one not written in the file marked as a part of its `tag`'s
	## (D-201): between bytes no file has (`row_template` reads them, `unmarked` takes them out), `A`
	## and the tag before its code. One written in the file (`Literal`) is the skeleton's.
	marked_attrs : Str, List(Part) -> List(Part)
	marked_attrs = |tag, attrs|
		attrs.map(
			|part|
				match part {
					Attr(Literal(_)) => part
					Attr(attr) => Marked({ mark: AttrOf(tag), code: Transpile.render_attr(attr) })
					_ => part
				},
		)

	## The same for its children: an element or a text written in the file is the skeleton's; any
	## other child is a part, `K` when what rocx wrote for it is never an element or a text, `C` when
	## it may be either (`Child`'s kinds).
	marked_children : List(Part) -> List(Part)
	marked_children = |children|
		children.map(
			|part|
				match part {
					Child(child) =>
						match child.kind {
							Skeleton => part
							Kept => Marked({ mark: Kept, code: child.code })
							Either => Marked({ mark: Either, code: child.code })
						}
					_ => part
				},
		)

	## The mark that a row can't be written with its parts apart (`row_template` then writes it
	## whole, `Html.template`): it holds a `<script>` or a `<style>`, which no skeleton holds, or an
	## `<input>` whose `value` the runtime may leave out (`Html.unfilled`: a password's), which only
	## it knows as the row is made.
	row_whole : Str
	row_whole = "\u(4)"

	## Whether an `<input>`'s attributes may lose its `value` as it is made (`Html.unfilled`): it has
	## one, and its `type` isn't written in the file as something other than a password.
	value_at_risk : List(Part) -> Bool
	value_at_risk = |attrs| {
		named = |name| attrs.keep_if(|part| Transpile.attribute_named(part) == Some(name))
		safe = |part|
			match part {
				Attr(Literal(written)) => !Text.lower(written.value).contains("password")
				_ => Bool.False
			}
		!named("value").is_empty() and !named("type").all(safe)
	}

	## The name of the attribute a part of an element's sets, if it sets one, as `Html.unfilled` reads
	## it: a value written in the file, read once or computed, or one that may be left out. A class
	## named so (`class:value`) sets none.
	attribute_named : Part -> [Some(Str), None]
	attribute_named = |part|
		match part {
			Attr(Literal(a)) => Some(a.name)
			Attr(Static(a)) => Some(a.name)
			Attr(Computed(a)) => Some(a.name)
			Attr(Optional(a)) => Some(a.name)
			_ => None
		}

	## A row's body, read with its parts marked, as `Html.template_row!` takes it (D-201): `list`, the
	## parts in the order they are written (an attribute's with its tag, `Html.part`; a child's,
	## `Html.slot`), with every line break the body has, so each part's code is on the line it is
	## written on; and `markup`, the body on one line with each part read from `rocx_row_parts` where
	## it was. `Whole`: the body as it is, its marks taken out, when it can't be written so: its
	## root isn't an element, it has no part, or it is marked `row_whole`.
	row_template : Str -> [Parts({ list : Str, markup : Str }), Whole(Str)]
	row_template = |code| {
		bytes = code.to_utf8()
		var $markup = []
		var $list = []
		var $part = []
		var $kind = []
		var $depth = 0.U64
		var $count = 0.U64
		var $whole = Bool.False
		# After a line break of the markup's, while only its indentation has come: that goes with the
		# break, so a line of the list is indented as its line of the body was (a line that starts in
		# the first column is a definition's, to what reads the module's shape).
		var $indenting = Bool.False
		var $i = 0
		while $i < bytes.len() {
			b = Text.at(bytes, $i)
			if b == 1 {
				sep = Text.index_of_byte(bytes, 2, $i) ?? bytes.len()
				if $depth == 0 {
					$kind = Text.slice(bytes, $i + 1, sep)
					$part = []
					$indenting = Bool.False
				}
				$depth = $depth + 1
				$i = sep + 1
			} else if b == 3 {
				if $depth == 1 {
					at = $count.to_str()
					written = Str.from_utf8_lossy($part)
					wrote =
						match $kind {
							['A', .. as tag] => { item: "Html.part(${Text.roc_string(Str.from_utf8_lossy(tag))}, ${written}), ", read: "Html.part_at(rocx_row_parts, ${at})" }
							['K', ..] => { item: "Html.slot(${written}), ", read: "Html.kept_at(rocx_row_parts, ${at})" }
							_ => { item: "Html.slot(${written}), ", read: "Html.slot_at(rocx_row_parts, ${at})" }
						}
					$list = $list.concat(wrote.item.to_utf8())
					$markup = $markup.concat(wrote.read.to_utf8())
					$count = $count + 1
				}
				$depth = if ($depth > 0) $depth - 1 else 0
				$i = $i + 1
			} else if b == 4 {
				if $depth == 0 {
					$whole = Bool.True
				}
				$i = $i + 1
			} else {
				if $depth > 0 {
					$part = $part.append(b)
				} else if b == '\n' {
					$list = $list.append(b)
					$indenting = Bool.True
				} else if $indenting and (b == ' ' or b == '\t') {
					$list = $list.append(b)
				} else {
					$indenting = Bool.False
					$markup = $markup.append(b)
				}
				$i = $i + 1
			}
		}
		markup = Str.from_utf8_lossy($markup)
		rooted = ["Html.element(", "Html.void("].any(|start| Text.trim(markup).starts_with(start))
		if $whole or $count == 0 or !rooted {
			Whole(Transpile.unmarked(code))
		} else {
			Parts({ list: Str.from_utf8_lossy($list), markup })
		}
	}

	## Code as it is written with no part marked (`marked_attrs`, `marked_children`, `row_whole`).
	unmarked : Str -> Str
	unmarked = |code| {
		bytes = code.to_utf8()
		if !bytes.any(|b| b >= 1 and b <= 4) {
			return code
		}
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			b = Text.at(bytes, $i)
			if b == 1 {
				$i = (Text.index_of_byte(bytes, 2, $i) ?? bytes.len()) + 1
			} else {
				if b != 3 and b != 4 {
					$out = $out.append(b)
				}
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	## Items of a Roc list or record, separated by commas, with newlines where the source had them:
	## where parts become Roc.
	render_items : List(Part) -> Str
	render_items = |list| {
		var $out = ""
		var $pending = Bool.False
		for part in list {
			match part {
				Line(indent) => {
					if $pending {
						$out = $out.concat(",")
					}
					$pending = Bool.False
					$out = $out.concat("\n").concat(indent)
				}
				_ => {
					if $pending {
						$out = $out.concat(", ")
					}
					$out = $out.concat(Transpile.render_part(part))
					$pending = Bool.True
				}
			}
		}
		if ($pending) $out.concat(",") else $out
	}

	## A part as Roc (a line as its break and its indentation).
	render_part : Part -> Str
	render_part = |part|
		match part {
			Line(indent) => "\n${indent}"
			Attr(attr) => Transpile.render_attr(attr)
			Prop(prop) => "${prop.name}: ${prop.value}"
			Spread(record) => "..${record}"
			Child(child) => child.code
			# Never written: each place children are read refuses one, or gives it to a component as its
			# `children`.
			Fn(code) => code
			Marked(marked) => {
				kind =
					match marked.mark {
						AttrOf(tag) => "A${tag}"
						Kept => "K"
						Either => "C"
					}
				"\u(1)${kind}\u(2)${marked.code}\u(3)"
			}
		}

	## An element's attribute as the `Html` call it is.
	render_attr : Attr -> Str
	render_attr = |attr|
		match attr {
			Literal(a) => "Html.attr_literal(${Text.roc_string(a.name)}, ${a.value})"
			Static(a) => "Html.attr(${Text.roc_string(a.name)}, ${Transpile.attribute_value(a.name, a.code)})"
			Computed(a) => "Html.attr_of(${Text.roc_string(a.name)}, || Html.attr_value(${Transpile.attribute_value(a.name, a.code)}))"
			Optional(a) => if (a.computed) "Html.optional_of(${Text.roc_string(a.name)}, || ${a.code})" else "Html.optional(${Text.roc_string(a.name)}, ${a.code})"
			Class(a) => if (a.computed) "Html.class_of(${Text.roc_string(a.name)}, || ${a.code})" else "Html.class_if(${Text.roc_string(a.name)}, ${a.code})"
			Style(a) => if (a.computed) "Html.style_of(${Text.roc_string(a.name)}, || ${a.code})" else "Html.style_var(${Text.roc_string(a.name)}, ${a.code})"
			Key(a) => if (a.computed) "Html.key_of(|| ${a.code})" else "Html.key(${a.code})"
			Handler(h) =>
				if h.event == "viewport" {
					"Html.on_viewport(${h.code})"
				} else if h.event == "inview" {
					"Html.on_in_view(${h.code})"
				} else if h.event == "passing" {
					"Html.on_passing(${h.code})"
				} else {
					match h.key {
						Some(k) => "Html.on_named_key(${Text.roc_string(h.event)}, ${Text.roc_string(k)}, ${h.code})"
						None => {
							made =
								match Transpile.handler_fn(h.takes) {
									Some(fn_name) => fn_name
									None => "on"
								}
							"Html.${made}(${Text.roc_string(h.event)}, ${h.code})"
						}
					}
				}
			Transition(t) => {
				way =
					match t.way {
						In => "In"
						Out => "Out"
						Both => "Both"
						Move => "Move"
					}
				if (t.computed) "Html.transition_of(${way}, || ${t.code})" else "Html.transition(${way}, ${t.code})"
			}
			DragData(d) => if (d.computed) "Html.drag_data_of(|| ${d.code})" else "Html.drag_data(${d.code})"
			DragImage(d) => if (d.computed) "Html.drag_image_of(|| ${d.code})" else "Html.drag_image(${d.code})"
			Enhanced => "Html.enhanced"
		}

	is_fn : Part -> Bool
	is_fn = |part|
		match part {
			Fn(_) => Bool.True
			_ => Bool.False
		}

	is_line : Part -> Bool
	is_line = |part|
		match part {
			Line(_) => Bool.True
			_ => Bool.False
		}

	is_spread : Part -> Bool
	is_spread = |part|
		match part {
			Spread(_) => Bool.True
			_ => Bool.False
		}

	## Text decoded as HTML would: `&amp;`, `&#39;`, `&#x2014;` (`/&(#x[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);/g`).
	## An unknown entity, or a number past Unicode's last code point, is a problem at `at`.
	decode_entities : Cfg, Str, U64 -> Try(Str, [Rocx(RocxError), Crash(Str)])
	decode_entities = |cfg, text, at| {
		bytes = text.to_utf8()
		if !bytes.contains('&') {
			return Ok(text)
		}
		is_hex = |b| Text.is_digit(b) or (b >= 'a' and b <= 'f') or (b >= 'A' and b <= 'F')
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			found =
				if c != '&' {
					None
				} else if Text.at(bytes, $i + 1) == '#' and Text.at(bytes, $i + 2) == 'x' {
					e = Text.run_end(bytes, $i + 3, is_hex)
					if (e > $i + 3 and Text.at(bytes, e) == ';') Some(Numeric({ digits: Text.slice(bytes, $i + 3, e), base: 16, end: e + 1 })) else None
				} else if Text.at(bytes, $i + 1) == '#' {
					e = Text.run_end(bytes, $i + 2, Text.is_digit)
					if (e > $i + 2 and Text.at(bytes, e) == ';') Some(Numeric({ digits: Text.slice(bytes, $i + 2, e), base: 10, end: e + 1 })) else None
				} else {
					e = Text.run_end(bytes, $i + 1, Text.is_letter)
					if (e > $i + 1 and Text.at(bytes, e) == ';') Some(Named({ name: Text.cut(bytes, $i + 1, e), end: e + 1 })) else None
				}
			match found {
				None => {
					$out = $out.append(c)
					$i = $i + 1
				}
				Some(Named(n)) =>
					match Transpile.entity_value(n.name) {
						Some(value) => {
							$out = $out.concat(value.to_utf8())
							$i = n.end
						}
						None => return Err(Transpile.fail(cfg, "unknown entity &${n.name};; write the character itself", at))
					}
				Some(Numeric(n)) => {
					digit = |b| if (Text.is_digit(b)) (b - '0').to_u64() else if (b >= 'a') (b - 'a' + 10).to_u64() else (b - 'A' + 10).to_u64()
					limit : U64
					limit = 1_000_000_000_000_000
					code = n.digits.fold(0, |acc, b| if (acc > limit) acc else acc * n.base + digit(b))
					if code > 0x10FFFF {
						written = if (n.base == 16) "&#x${Str.from_utf8_lossy(n.digits)};" else "&#${Str.from_utf8_lossy(n.digits)};"
						return Err(Transpile.fail(cfg, "${written} is no character: Unicode's last is &#x10FFFF;", at))
					}
					point = code.to_u32_wrap()
					$out = $out.concat(if (point >= 0xD800 and point <= 0xDFFF) [0xEF, 0xBF, 0xBD] else Text.utf8(point))
					$i = n.end
				}
			}
		}
		Ok(Str.from_utf8_lossy($out))
	}

	## HTML's whitespace rule, as Svelte applies it: each run of spaces, tabs and newlines in text is
	## one space. At the start of an element's children (`first`) and at their end (`last`), a run
	## with a line break in it goes, and one on the same line as the tag stays, a space
	## (`<b>x </b>`). (`&nbsp;` is not whitespace.)
	collapse_whitespace : Str, Bool, Bool -> Str
	collapse_whitespace = |raw, first, last| {
		bytes = raw.to_utf8()
		var $out = []
		var $in_run = Bool.False
		# Whether the run at the start, and the one at the end so far, has a line break in it.
		var $leading_break = Bool.False
		var $trailing_break = Bool.False
		var $started = Bool.False
		for b in bytes {
			if b == ' ' or b == '\t' or b == '\n' or b == '\r' or b == 0x0C {
				if !$in_run {
					$out = $out.append(' ')
					$trailing_break = Bool.False
				}
				$in_run = Bool.True
				if b == '\n' or b == '\r' {
					$trailing_break = Bool.True
					if !$started {
						$leading_break = Bool.True
					}
				}
			} else {
				$out = $out.append(b)
				$in_run = Bool.False
				$started = Bool.True
			}
		}
		collapsed = Str.from_utf8_lossy($out)
		started = if (first and $leading_break) Text.trim_start(collapsed) else collapsed
		if (last and $trailing_break and $in_run) Text.trim_end(started) else started
	}

	## `/^([A-Za-z_][A-Za-z0-9_]*\.)*[a-z_][A-Za-z0-9_]*!$/`: an accessor's name (`title!`, `Store.title!`).
	is_accessor_name : Str -> Bool
	is_accessor_name = |code| {
		if !code.ends_with("!") {
			return Bool.False
		}
		segments = code.drop_suffix("!").split_on(".")
		last_ok =
			match segments.last() {
				Ok(seg) => {
					b = Text.at(seg.to_utf8(), 0)
					Text.is_lower(b) or b == '_'
				}
				Err(_) => Bool.False
			}
		last_ok and segments.all(
			|seg| {
				bytes = seg.to_utf8()
				first = Text.at(bytes, 0)
				!bytes.is_empty() and (Text.is_letter(first) or first == '_') and bytes.all(Transpile.is_alnum_under)
			},
		)
	}

	## A component's static prop: a getter for a component that takes them (D-039), else the value.
	static_prop : Bool, Str, Str -> Str
	static_prop = |getters, name, value| if (getters and Getters.is_value(name)) "|| ${value}" else value

	## Reactive, a component's prop named as an effect (`title!`) is an accessor, as Solid's compiler
	## makes a prop a getter: `title!={user!().name}` passes `|| user!().name`. A prop that already is a
	## function, an accessor's name or a lambda, is passed as it is. Other props are values.
	accessor_prop : Str, Str -> Str
	accessor_prop = |prop, expr| {
		if !prop.ends_with("!") {
			return expr
		}
		code = Text.trim(expr)
		if (Transpile.is_accessor_name(code) or code.starts_with("|")) expr else "|| ${expr}"
	}

	## A closure opened (D-039): effectful, or one that may be pure, which is a root when what is
	## around it is effectful (or the component's body).
	opened : St, Bool -> St
	opened = |st, pure| {
		outer_pure =
			match st.frames.last() {
				Ok(f) => f.pure
				Err(_) => Bool.False
			}
		root = pure and !outer_pure
		level = if (root) st.frames.keep_if(|f| f.root).len() + 1 else 0
		{ ..st, frames: st.frames.append({ pure, root, level, names: [] }) }
	}

	## The root of the pure closures a read is in (the first root below the innermost), if it is in one.
	root_of : List(Frame) -> [Some(U64), None]
	root_of = |frames| {
		var $i = frames.len()
		while $i > 0 {
			match frames.get($i - 1) {
				Ok(f) => {
					if !f.pure {
						return None
					}
					if f.root {
						return Some($i - 1)
					}
				}
				Err(_) => return None
			}
			$i = $i - 1
		}
		None
	}

	## A prop read here (`key`: `label`, or `props.label` for a view that names its whole record): its
	## getter called (`label!()`) where the closure around it is effectful, or it is the body; in one
	## that may be pure, the name its root binds the value to.
	read_prop : St, Str -> { st : St, text : Str }
	read_prop = |st, key|
		match Transpile.root_of(st.frames) {
			Some(at) =>
				match st.frames.get(at) {
					Ok(root) => {
						names = if (root.names.contains(key)) root.names else root.names.append(key)
						{ st: { ..st, frames: st.frames.set(at, { ..root, names }) ?? st.frames, read: st.read.append(key) }, text: Transpile.lent_name(key, root.level) }
					}
					Err(_) => { st, text: key }
				}
			None => { st: { ..st, effects: st.effects + 1, read: st.read.append(key) }, text: Transpile.getter_call(key) }
		}

	## The name a pure root binds a prop's value to: `label`, `props_label`; `label_2` in a root inside
	## another.
	lent_name : Str, U64 -> Str
	lent_name = |key, level| {
		base = key.replace_each(".", "_")
		if (level > 1) "${base}_${level.to_str()}" else base
	}

	## A prop's getter called: `label!()`, or `(props.label)()` (`props.label()` would be a method's call).
	getter_call : Str -> Str
	getter_call = |key| if (key.contains(".")) "(${key})()" else "${key}!()"

	## A prop's getter: `label!`, or `props.label`.
	getter_of : Str -> Str
	getter_of = |key| if (key.contains(".")) key else "${key}!"

	## An accessor called in a component's body, in a dev build (D-052): `Html.read_at!("file:3:9",
	## count!)`, which calls it, telling the runtime where it is, so a read made once, as the component
	## runs, is said with its place (`warnRead`). As long as `count!()` was: lines stay lines.
	read_at : Cfg, U64, Str -> Str
	read_at = |cfg, pos, accessor| {
		place = "${cfg.file}:${Text.line_of(cfg.src, pos).to_str()}:${Text.column(cfg.src, pos).to_str()}"
		"Html.read_at!(${Text.roc_string(place)}, ${accessor})"
	}

	## A prop read in a component's body (no closure around it, and not in a match arm's code) is one
	## it makes once, as it runs: noted by the component's tag, the first read of each prop, for D-070's
	## check across files (`Build.held_once`).
	read_once : Cfg, St, Try(Getters.View, [NotFound]), Str, U64, Bool -> St
	read_once = |cfg, st, in_view, key, at, in_body|
		match in_view {
			Ok(view) if in_body and cfg.arms.is_empty() and view.component != "" and !key.contains(".") and !st.once.any(|o| o.component == view.component and o.prop == key) =>
				{ ..st, once: st.once.append({ component: view.component, prop: key, at }) }
			_ => st
		}

	## A closure closed (D-039): its frame let go of. A pure root whose run read props reads them where
	## it is made: what was written from `out_at` on (`it`) becomes `(|label| it)(label!())`. Made in a
	## component's body (the lambda at `at`), those reads are the body's, said where in a dev build
	## (`read_at`, D-052).
	closed : Cfg, St, Str, U64, U64 -> { st : St, out : Str }
	closed = |cfg, st, out, out_at, at| {
		match st.frames.last() {
			Ok(frame) => {
				st1 = { ..st, frames: st.frames.drop_last(1) }
				if frame.root and !frame.names.is_empty() {
					bytes = out.to_utf8()
					bound = Str.join_with(frame.names.map(|key| Transpile.lent_name(key, frame.level)), ", ")
					in_body = cfg.dev and st1.frames.is_empty() and cfg.getters.any(|v| v.from <= at and at < v.to)
					reads = Str.join_with(frame.names.map(|key| if (in_body) Transpile.read_at(cfg, at, Transpile.getter_of(key)) else Transpile.getter_call(key)), ", ")
					view = Transpile.view_at(cfg, at)
					st2 = frame.names.fold(st1, |so_far, key| Transpile.read_once(cfg, so_far, view, key, at, st1.frames.is_empty()))
					{ st: { ..st2, effects: st2.effects + 1 }, out: "${Text.cut(bytes, 0, out_at)}(|${bound}| ${Text.rest(bytes, out_at)})(${reads})" }
				} else {
					{ st: st1, out }
				}
			}
			Err(_) => { st, out }
		}
	}

	## Every lambda a read opened, closed, the innermost first.
	close_all : Cfg, St, Str, List({ out_at : U64, brackets : U64, line_indent : U64, at : U64, ifs : U64 }) -> { st : St, out : Str }
	close_all = |cfg, st, out, lambdas|
		lambdas.fold_rev(
			{ st, out },
			|lambda, done| Transpile.closed(cfg, done.st, done.out, lambda.out_at, lambda.at),
		)

	## Whether the lambda ends at `pos`, `brackets` being open: at a `,` or a closer of the brackets it
	## is in, at an `else` that isn't one of its own body's (`ifs`: the `if`s its body opened at its
	## own brackets and hasn't met an `else` of; `|x| if a {…} else {…}` goes on past its `else`), or
	## at a line break before a line indented no deeper than the line it began on.
	lambda_ends : List(U8), U64, U64, { out_at : U64, brackets : U64, line_indent : U64, at : U64, ifs : U64 } -> Bool
	lambda_ends = |src, pos, brackets, lambda| {
		if brackets != lambda.brackets {
			return Bool.False
		}
		c = Text.at(src, pos)
		if c == ')' or c == ']' or c == '}' or c == ',' {
			return Bool.True
		}
		if Text.starts_with_at(src, "else".to_utf8(), pos) and !Transpile.is_ident_part(Text.at(src, pos + 4)) and (pos == 0 or !Transpile.is_ident_part(Text.at(src, pos - 1))) {
			return lambda.ifs == 0
		}
		if c != '\n' {
			return Bool.False
		}
		var $ls = pos + 1
		var $first = Text.run_end(src, $ls, Transpile.is_space_or_tab)
		while $first < src.len() and (Text.at(src, $first) == '\n' or Text.at(src, $first) == '\r') {
			$ls = $first + 1
			$first = Text.run_end(src, $ls, Transpile.is_space_or_tab)
		}
		$first >= src.len() or $first - $ls <= lambda.line_indent
	}

	## Whether a `|` after `last` starts a lambda: an expression may begin there (not after a value,
	## where it is a pattern's alternative).
	lambda_here : Str -> Bool
	lambda_here = |last| {
		if last == "" or Transpile.keywords_before_expression.contains(last) {
			return Bool.True
		}
		end = Text.at(last.to_utf8(), last.to_utf8().len() - 1)
		!(Transpile.is_ident_part(end) or end == ')' or end == ']' or end == '}' or end == '"' or end == '\'' or end == '?')
	}

	## Whether a lambda's parameters (`|{ day, x }|`) bind `name`.
	binds : List(U8), Str -> Bool
	binds = |params, name| {
		needle = name.to_utf8()
		var $i = 0
		while $i < params.len() {
			match Text.index_of(params, needle, $i) {
				Ok(k) => {
					e = k + needle.len()
					before = if (k == 0) ' ' else Text.at(params, k - 1)
					after = Text.run_end(params, e, Transpile.is_space_or_tab)
					if !Transpile.is_ident_part(before) and before != '.' and !Transpile.is_ident_part(Text.at(params, e)) and Text.at(params, after) != ':' {
						return Bool.True
					}
					$i = k + 1
				}
				Err(_) => return Bool.False
			}
		}
		Bool.False
	}

	## A view's prop read at `pos` (D-039): the prop (`label`; `props.label` for a view that names its
	## whole record), where its name ends, and whether it is a record's punned field (`{ id, label }`).
	## Not a read: after a `.`, or a record's label (`label: …`). A prop's name bound again is refused.
	prop_at : Cfg, Getters.View, U64, U64, Str, Str, List({ c : U8, bang : Bool }) -> Try([Read({ key : Str, end : U64, punned : Bool }), NotRead], [Rocx(RocxError), Crash(Str)])
	prop_at = |cfg, view, pos, end, word, last, open| {
		src = cfg.src
		before = if (pos > 0) Text.at(src, pos - 1) else ' '
		spread = pos >= 2 and before == '.' and Text.at(src, pos - 2) == '.'
		if before == '.' and !spread {
			return Ok(NotRead)
		}
		match view.record {
			Some(record) =>
				if word == record and Text.at(src, end) == '.' {
					f_end = Text.run_end(src, end + 1, Transpile.is_ident_part)
					field = Text.cut(src, end + 1, f_end)
					return if (Getters.is_value(field) and (view.fields.is_empty() or view.fields.contains(field))) Ok(Read({ key: "${record}.${field}", end: f_end, punned: Bool.False })) else Ok(NotRead)
				}
			None => {}
		}
		if !view.props.contains(word) {
			return Ok(NotRead)
		}
		next = Text.run_end(src, end, Transpile.is_space_or_tab)
		nc = Text.at(src, next)
		if nc == ':' and Text.at(src, next + 1) != ':' and Text.at(src, next + 1) != '=' {
			return Ok(NotRead)
		}
		first_on_line = Text.run_end(src, Text.line_start(src, pos), Transpile.is_space_or_tab) == pos
		if (nc == '=' and Text.at(src, next + 1) != '=' and Text.at(src, next + 1) != '>' and first_on_line) or last == "for" {
			return Err(Transpile.fail(cfg, "${word} is a prop of this component, which rocx reads through its getter: give this another name", pos))
		}
		in_record =
			match open.last() {
				Ok(o) => o.c == '{'
				Err(_) => Bool.False
			}
		na = Text.at(src, Getters.skip_blank(src, end, src.len()))
		punned = in_record and (last == "," or last == "{") and (na == ',' or na == '}') and !(last == "{" and na == '}')
		Ok(Read({ key: word, end, punned }))
	}

	## A swap's text (D-039's props type, or a view's pattern), its props' defaults read as code: markup
	## in one (`fallback : Html ?? <></>`) made calls, as anywhere else.
	swapped : Cfg, St, Getters.Swap -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	swapped = |cfg, st0, swap| {
		text = swap.text.to_utf8()
		var $st = st0
		var $out = ""
		var $copied = 0
		for default in swap.defaults {
			if Text.slice(cfg.src, default.from, default.to).contains('<') {
				# The source up to the default's end, read from its start: all of it, and no further.
				read = Transpile.read_code({ ..cfg, src: Text.slice(cfg.src, 0, default.to) }, { ..$st, pos: default.from }, Bool.False)?
				$out = $out.concat(Text.cut(text, $copied, default.at)).concat(read.out)
				$st = read.st
				$copied = default.at + (default.to - default.from)
			}
		}
		Ok({ st: $st, out: $out.concat(Text.cut(text, $copied, text.len())) })
	}

	## Roc code, with any markup in it turned into calls; up to an unmatched `}` when inside a hole.
	read_code : Cfg, St, Bool -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_code = |cfg, st0, inside_braces| {
		src = cfg.src
		start = st0.pos
		var $st = st0
		var $out = ""
		var $depth = Transpile.zero
		# The last significant token: after a value, `<` is the less-than operator.
		var $last = ""
		# The significant token before it (`x!` in `x! = |…|`).
		var $prev = ""
		# Each open bracket, innermost last, and whether a `(` calls an effect (`create_effect!(`).
		var $open = []
		# The lambdas this read opened and hasn't closed (D-039), innermost last: where each began in
		# `$out`, how many brackets were open there, and its line's indentation.
		var $lambdas = []
		# Whether each open `(` holds an `if` or `while` condition: after its `)`, an expression starts.
		var $parens = []
		# Each open `{`: a type's block (`Counter := [].{`), where a <style> styles that component, or none.
		var $blocks = []
		# The type a `:=` just declared, whose block a `.{` would open.
		var $declared = None
		while $st.pos < src.len() {
			pos = $st.pos
			c = Text.at(src, pos)
			last_before = $last
			var $closing = !$lambdas.is_empty()
			while $closing {
				match $lambdas.last() {
					Ok(lambda) if Transpile.lambda_ends(src, pos, $open.len(), lambda) => {
						done = Transpile.closed(cfg, $st, $out, lambda.out_at, lambda.at)
						$st = done.st
						$out = done.out
						$lambdas = $lambdas.drop_last(1)
					}
					_ => {
						$closing = Bool.False
					}
				}
			}
			if c == '}' and inside_braces and $depth == 0 {
				return Ok({ st: $st, out: $out })
			}
			if (c == '{' or c == '|') and cfg.swaps.any(|swap| swap.from == pos) {
				# Written otherwise (D-039): a view's props type, made of getters, or its pattern.
				swap = cfg.swaps.find_first(|each| each.from == pos) ?? { from: pos, to: pos + 1, text: "", defaults: [] }
				written = Transpile.swapped(cfg, $st, swap)?
				$out = $out.concat(written.out)
				$st = { ..written.st, pos: swap.to }
				$last = if (c == '|') "|" else "}"
			} else if c == '(' {
				$parens = $parens.append($last == "if" or $last == "while")
				$open = $open.append({ c, bang: $last.ends_with("!") and $last != "!" })
				$out = $out.concat("(")
				$st = { ..$st, pos: pos + 1 }
				$last = "("
			} else if c == ')' {
				condition = $parens.last() ?? Bool.False
				$parens = $parens.drop_last(1)
				$open = $open.drop_last(1)
				$out = $out.concat(")")
				$st = { ..$st, pos: pos + 1 }
				$last = if (condition) "(" else ")"
			} else if c == '{' or c == '[' {
				$open = $open.append({ c, bang: Bool.False })
				if c == '{' {
					$depth = $depth + 1
					back = Text.skip_space_back(src, pos)
					opens_block = back > 0 and Text.at(src, back - 1) == '.'
					match $declared {
						Some(declared_name) if opens_block => {
							id = $st.next_block
							$blocks = $blocks.append(Opened({ name: declared_name, from: pos, items_indent: Transpile.item_indent(src, pos), id }))
							$st = { ..$st, next_block: id + 1 }
							$declared = None
						}
						_ => {
							$blocks = $blocks.append(NotABlock)
						}
					}
				}
				$out = $out.concat(if (c == '{') "{" else "[")
				$st = { ..$st, pos: pos + 1 }
				$last = if (c == '{') "{" else "["
			} else if c == ']' {
				$open = $open.drop_last(1)
				$out = $out.concat("]")
				$st = { ..$st, pos: pos + 1 }
				$last = "]"
			} else if c == '|' and Transpile.lambda_here($last) {
				# A lambda (D-039): effectful (`|| …`; a handler's, a function child's; given to an effect,
				# `create_effect!(…, |r| …)`; bound to an effect's name, `ended! = |x| …`, or field), or one
				# that may be pure, which can't call a prop's getter.
				params_end = if (Text.at(src, pos + 1) == '|') pos + 2 else Getters.top_level(src, pos + 1, src.len(), ['|']) + 1
				params = Text.slice(src, pos, params_end)
				match Transpile.view_at(cfg, pos) {
					Ok(view) =>
						match view.props.find_first(|prop| Transpile.binds(params, prop)) {
							Ok(prop) => return Err(Transpile.fail(cfg, "${prop} is a prop of this component, which rocx reads through its getter: give this parameter another name", pos))
							Err(_) => {}
						}
					Err(_) => {}
				}
				bang_arg = ($last == "(" or $last == ",") and (
					match $open.last() {
						Ok(o) => o.c == '(' and o.bang
						Err(_) => Bool.False
					}
				)
				named = ($last == "=" or $last == ":") and $prev.ends_with("!")
				effectful = params_end == pos + 2 or $st.effectful_at.contains(pos) or bang_arg or named
				$lambdas = $lambdas.append({ out_at: $out.to_utf8().len(), brackets: $open.len(), line_indent: Text.run_end(src, Text.line_start(src, pos), Transpile.is_space_or_tab) - Text.line_start(src, pos), at: pos, ifs: 0 })
				$st = Transpile.opened({ ..$st, pos: params_end }, !effectful)
				$out = $out.concat(Str.from_utf8_lossy(params))
				$last = "|"
			} else if c == '}' {
				$open = $open.drop_last(1)
				$depth = $depth - 1
				match $blocks.last() {
					Ok(Opened(b)) => {
						$st = { ..$st, closed: $st.closed.append({ id: b.id, to: pos }) }
					}
					_ => {}
				}
				$blocks = $blocks.drop_last(1)
				$out = $out.concat("}")
				$st = { ..$st, pos: pos + 1 }
				$last = "}"
			} else if c == '#' {
				stop = Text.line_end(src, pos)
				$out = $out.concat(Text.cut(src, pos, stop))
				$st = { ..$st, pos: stop }
			} else if c == '\\' and Text.at(src, pos + 1) == '\\' {
				line = Transpile.read_multiline_line(cfg, $st)?
				$out = $out.concat(line.out)
				$st = line.st
				$last = "\""
			} else if c == '"' {
				string = Transpile.read_string(cfg, $st)?
				$out = $out.concat(string.out)
				$st = string.st
				$last = "\""
			} else if c == '\'' {
				literal = Transpile.read_char_literal(cfg, $st)?
				$out = $out.concat(literal.out)
				$st = literal.st
				$last = "'"
			} else if c == '<' and !inside_braces and !Transpile.in_variant($st) and Transpile.directive_here(cfg, $st, "variant", $depth, $parens, $blocks) != Elsewhere {
				# A component's variant (D-209): what follows, to its `</variant>`, is its own definitions.
				begun = Transpile.read_variant(cfg, $st, Transpile.directive_here(cfg, $st, "variant", $depth, $parens, $blocks))?
				$out = $out.concat(begun.out)
				$st = begun.st
				$last = ")"
			} else if c == '<' and Transpile.in_variant($st) and Text.starts_with_at(src, "</variant>".to_utf8(), pos) {
				# The whole <variant>, one span: rocx fmt keeps it as written, as a story.
				began =
					match $st.in_variant {
						In(v) => v.from
						Out => pos
					}
				$st = Transpile.variant_closed($st, pos)
				$st = { ..$st, pos: pos + 10, spans: $st.spans.append({ kind: Variant, from: began, to: pos + 10 }) }
				$last = ")"
			} else if c == '<' and !inside_braces and Transpile.variant_style_here(cfg, $st, $depth, $parens, $blocks) != Elsewhere {
				sheet = Transpile.read_stylesheet(cfg, $st, Transpile.variant_style_here(cfg, $st, $depth, $parens, $blocks))?
				$out = Transpile.trim_spaces_end($out).concat(sheet.out)
				$st = { ..sheet.st, spans: sheet.st.spans.append({ kind: Style, from: pos, to: sheet.st.pos }) }
			} else if Transpile.is_ident_start(c) and Transpile.view_renamed(cfg, $st, pos, $depth, $blocks) != Kept {
				# The view of a component with variants (D-209): its own is `variant_default!`, a variant's
				# `variant_<name>!`; the component's `view!` is Html.variants!, on its first variant's line.
				end = Text.run_end(src, pos, Transpile.is_ident_part)
				match Transpile.view_renamed(cfg, $st, pos, $depth, $blocks) {
					Renamed(name) => {
						$out = $out.concat(name)
						$st = { ..$st, pos: end }
						$last = Text.cut(src, pos, end)
					}
					_ => return Err(Transpile.fail(cfg, "a component with variants writes view! (an effect) as its own view and in each <variant>, so the variant picked can be switched in place (D-209)", pos))
				}
			} else if c == '<' and !inside_braces and Transpile.directive_here(cfg, $st, "story", $depth, $parens, $blocks) != Elsewhere {
				owner = Transpile.directive_here(cfg, $st, "story", $depth, $parens, $blocks)
				story = Transpile.read_story(cfg, $st, owner)?
				$out = $out.concat(story.out)
				$st = { ..story.st, spans: story.st.spans.append({ kind: Story, from: pos, to: story.st.pos }) }
				$last = ")"
			} else if c == '<' and !inside_braces and Transpile.directive_here(cfg, $st, "style", $depth, $parens, $blocks) != Elsewhere {
				owner = Transpile.directive_here(cfg, $st, "style", $depth, $parens, $blocks)
				sheet = Transpile.read_stylesheet(cfg, $st, owner)?
				$out = Transpile.trim_spaces_end($out).concat(sheet.out)
				$st = { ..sheet.st, spans: sheet.st.spans.append({ kind: Style, from: pos, to: sheet.st.pos }) }
			} else if c == '<' and Transpile.markup_starts(src, pos, $last) {
				markup = Transpile.read_markup(cfg, $st)?
				$out = $out.concat(markup.out)
				$st = { ..markup.st, spans: markup.st.spans.append({ kind: Markup, from: pos, to: markup.st.pos }) }
				$last = ")"
			} else if Transpile.is_ident_start(c) or Text.is_digit(c) {
				end = Text.run_end(src, pos, Transpile.is_ident_part)
				word = Text.cut(src, pos, end)
				if word == "create_context" and Text.at(src, end) == '(' {
					made = Transpile.read_context(cfg, { ..$st, pos: end }, $out, pos)?
					$out = $out.concat(made.out)
					$st = made.st
					if made.open {
						$parens = $parens.append(Bool.False)
						$open = $open.append({ c: '(', bang: Bool.False })
					}
					$last = if (made.open) "(" else ")"
				} else {
					if word == "server!" and Text.at(src, end) == '(' and Transpile.removed_server_call(src, pos) {
						return Err(Transpile.fail(cfg, "server!(…) is gone (D-023): define a GET endpoint (get! in a route's +server.roc) and read it with Api.get_…(params).read!()", pos))
					}
					in_view = Transpile.view_at(cfg, pos)
					read =
						match in_view {
							Ok(view) => Transpile.prop_at(cfg, view, pos, end, word, $last, $open)?
							Err(_) => NotRead
						}
					# In a dev build, a read in a component's body (no closure around it) says where it is,
					# for the browser's warning of a read made once (D-052).
					in_body = cfg.dev and in_view.is_ok() and $st.frames.is_empty()
					match read {
						Read(prop) => {
							# A prop, read through its getter (D-039).
							given = Transpile.read_prop($st, prop.key)
							text = if (in_body) Transpile.read_at(cfg, pos, Transpile.getter_of(prop.key)) else given.text
							$out = $out.concat(if (prop.punned) "${word}: ${text}" else text)
							$st = { ..Transpile.read_once(cfg, given.st, in_view, prop.key, pos, $st.frames.is_empty()), pos: prop.end }
							$last = ")"
						}
						NotRead => {
							if Text.is_upper(c) and Transpile.declares_type(src, end) {
								$declared = Some(word)
							}
							# An `if` the innermost lambda's body opens at its own brackets, and the `else` that
							# answers it (`lambda_ends`).
							if word == "if" or word == "else" {
								match $lambdas.last() {
									Ok(lambda) if lambda.brackets == $open.len() => {
										ifs = if (word == "if") lambda.ifs + 1 else if (lambda.ifs > 0) lambda.ifs - 1 else 0
										$lambdas = $lambdas.set($lambdas.len() - 1, { ..lambda, ifs }) ?? $lambdas
									}
									_ => {}
								}
							}
							if word.ends_with("!") {
								$st = { ..$st, effects: $st.effects + 1 }
							}
							# A match arm's or a row's getter named with its `!` (`found!={found!}`), as written:
							# a read of its name, which the arm or the row binds (`read_arms`, `read_rows`).
							named = word.drop_suffix("!")
							if word.ends_with("!") and (pos == 0 or Text.at(src, pos - 1) != '.') and cfg.arms.contains(named) {
								$st = { ..$st, read: $st.read.append(named) }
							}
							called = word.ends_with("!") and Text.at(src, end) == '(' and Text.at(src, end + 1) == ')' and (pos == 0 or Text.at(src, pos - 1) != '.')
							if called {
								# An accessor (an accessor prop: `found!`) called in the body: read once.
								$st = Transpile.read_once(cfg, $st, in_view, word, pos, $st.frames.is_empty())
							}
							if in_body and called {
								# An accessor called (`count!()`), the body's.
								$out = $out.concat(Transpile.read_at(cfg, pos, word))
								$st = { ..$st, pos: end + 2 }
								$last = ")"
							} else {
								$out = $out.concat(word)
								$st = { ..$st, pos: end }
								$last = word
							}
						}
					}
				}
			} else {
				spaced = Text.space_at(src, pos)
				if spaced > 0 {
					$out = $out.concat(Text.cut(src, pos, pos + spaced))
					$st = { ..$st, pos: pos + spaced }
				} else if c == '?' and Text.at(src, pos + 1) == '?' {
					# `??` is one token: what follows it is a value, not a comparison after `x?`.
					$out = $out.concat("??")
					$st = { ..$st, pos: pos + 2 }
					$last = "??"
				} else {
					character = Transpile.char_at(src, pos)
					$out = $out.concat(character)
					$st = { ..$st, pos: pos + Transpile.char_len(c) }
					$last = character
				}
			}
			if $last != last_before {
				$prev = last_before
			}
		}
		if inside_braces {
			return Err(Transpile.fail(cfg, "this { is never closed", start - 1))
		}
		done = Transpile.close_all(cfg, $st, $out, $lambdas)
		Ok({ st: done.st, out: done.out })
	}

	## Whether a type is declared after a capitalised word ending at `end` (`/^[ \t]*(\([^)\n]*\))?[ \t]*:=/`).
	declares_type : List(U8), U64 -> Bool
	declares_type = |src, end| {
		p = Text.run_end(src, end, Transpile.is_space_or_tab)
		after_params =
			if Text.at(src, p) == '(' {
				close = Text.run_end(src, p + 1, |b| b != ')' and b != '\n')
				if (Text.at(src, close) == ')' and close < src.len()) close + 1 else p
			} else {
				p
			}
		Text.starts_with_at(src, ":=".to_utf8(), Text.run_end(src, after_params, Transpile.is_space_or_tab))
	}

	## `name = create_context(default)`, or `create_context()` with none: Solid's context, named after
	## its module and definition (`Picks.picks_context`): `Context.define("Picks.picks_context", default)`,
	## or `Context.required(…)`. `st.pos` is at the `(`.
	read_context : Cfg, St, Str, U64 -> Try({ st : St, out : Str, open : Bool }, [Rocx(RocxError), Crash(Str)])
	read_context = |cfg, st0, so_far, begin| {
		src = cfg.src
		said = so_far.to_utf8()
		line = Text.slice(said, Text.line_start(said, said.len()), said.len())
		i = Text.skip_space(line, 0)
		first = Text.at(line, i)
		defined =
			if (Text.is_lower(first) or first == '_') and i < line.len() {
				e = Text.run_end(line, i + 1, Transpile.is_alnum_under)
				j = Text.skip_space(line, e)
				if (Text.at(line, j) == '=' and j < line.len() and Text.skip_space(line, j + 1) >= line.len()) Some(Text.cut(line, i, e)) else None
			} else {
				None
			}
		name =
			match defined {
				Some(n) => n
				None => return Err(Transpile.fail(cfg, "create_context(…) defines a context: write it as a definition, `name = create_context(…)`", begin))
			}
		if !Transpile.has_context_import(src) {
			return Err(Transpile.fail(cfg, "create_context(…) needs `import pf.Context` in this file", begin))
		}
		named = Text.roc_string("${cfg.module_path}.${name}")
		pos = st0.pos + 1
		after = Text.run_end(src, pos, |b| b == ' ')
		if Text.at(src, after) == ')' {
			Ok({ st: { ..st0, pos: after + 1 }, out: "Context.required(${named})", open: Bool.False })
		} else {
			Ok({ st: { ..st0, pos }, out: "Context.define(${named}, ", open: Bool.True })
		}
	}

	## `<PicksContext value={…}>…</PicksContext>`: Solid 2.0's provider, the context's own tag. What is
	## inside gets `value` for the context: `Context.provide!(picks_context, value, [what is inside])`.
	read_provider : Cfg, St, Str, List(Part), U64 -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_provider = |cfg, st0, tag, attrs, start| {
		inside = Transpile.read_children(cfg, st0, tag, start)?
		if inside.parts.any(Transpile.is_fn) {
			return Err(Transpile.fail(cfg, "a function child is a component's: <${tag}> can't take one", start))
		}
		fields = attrs.drop_if(Transpile.is_line)
		value_ok =
			match fields {
				[Prop(prop)] => prop.name == "value"
				_ => Bool.False
			}
		if !value_ok {
			return Err(Transpile.fail(cfg, "<${tag}> gives its context a value: write <${tag} value={…}>, and nothing else", start))
		}
		if !Transpile.has_context_import(cfg.src) {
			return Err(Transpile.fail(cfg, "<${tag}> needs `import pf.Context` in this file", start))
		}
		value = attrs.fold(
			"",
			|acc, field|
				match field {
					Line(indent) => acc.concat("\n").concat(indent)
					Prop(prop) => acc.concat(prop.value)
					_ => acc
				},
		)
		defined =
			match Transpile.lookup(cfg.contexts, tag) {
				Some(d) => d
				None => "undefined"
			}
		Ok({ st: inside.st, out: "Context.provide!(${defined}, ${value}, [${Transpile.render_items(inside.parts)}])" })
	}

	## The indentation of the first line with something on it after `pos`: a block's items'
	## (`/\n([ \t]*)(?=\S)/`).
	item_indent : List(U8), U64 -> Str
	item_indent = |src, pos| {
		var $i = pos
		while $i < src.len() {
			match Text.index_of_byte(src, '\n', $i) {
				Ok(nl) => {
					indent_end = Text.run_end(src, nl + 1, Transpile.is_space_or_tab)
					if indent_end < src.len() and !Text.is_space_at(src, indent_end) {
						return Text.cut(src, nl + 1, indent_end)
					}
					$i = nl + 1
				}
				Err(_) => return ""
			}
		}
		""
	}

	## Whether the `<tag` here is that directive (`<style>`, `<story>`), and whose: first on its line,
	## either in a type's block where its definitions go (that component's), or at the file's top level,
	## at the start of the line (the file's). Elsewhere (a definition's body, deeper in), it is markup.
	directive_here : Cfg, St, Str, I64, List(Bool), List([Opened(Open), NotABlock]) -> [Elsewhere, TopLevel, Owner(Open)]
	directive_here = |cfg, st, tag, depth, parens, blocks| {
		src = cfg.src
		pos = st.pos
		tag_bytes = tag.to_utf8()
		next = pos + 1 + tag_bytes.len()
		if !parens.is_empty() or !Text.starts_with_at(src, "<".to_utf8().concat(tag_bytes), pos) or (next < src.len() and Text.is_word(Text.at(src, next))) {
			return Elsewhere
		}
		indent = Text.slice(src, Text.line_start(src, pos), pos)
		if Text.skip_space(indent, 0) < indent.len() {
			return Elsewhere
		}
		if depth == 0 {
			return if (indent.is_empty()) TopLevel else Elsewhere
		}
		match blocks.last() {
			Ok(Opened(b)) =>
				if blocks.len().to_i64_wrap() == depth and Text.utf16_units(indent) <= b.items_indent.to_utf8().len() {
					Owner(b)
				} else {
					Elsewhere
				}
			_ => Elsewhere
		}
	}

	## The byte `units` UTF-16 units after `from`.
	after_units : List(U8), U64, U64 -> U64
	after_units = |src, from, units| {
		var $i = from
		var $count = 0
		while $count < units and $i < src.len() {
			b = Text.at(src, $i)
			$count = $count + (if (b >= 0xF0) 2 else 1)
			$i = $i + Transpile.char_len(b)
		}
		$i
	}

	## A <style> that is a stylesheet: its component's, or the file's. Its CSS is scoped to the markup
	## it styles and kept for the stylesheet rocx build writes (Generated/Styles.roc); here, the lines
	## it took, blank. (A <style> in markup is an element, its text as written.)
	read_stylesheet : Cfg, St, [Elsewhere, TopLevel, Owner(Open)] -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_stylesheet = |cfg, st0, owner| {
		src = cfg.src
		start = st0.pos
		# A variant's <style> (D-209) is its own: scoped to its block alone.
		variant =
			match (owner, st0.in_variant) {
				(Owner(b), In(v)) if v.block == b.id => Some(v)
				_ => None
			}
		owner_name =
			match (owner, variant) {
				(Owner(b), Some(v)) => Some("${b.name}.${v.name}")
				(Owner(b), None) => Some(b.name)
				_ => None
			}
		if st0.styles.any(|s| s.component == owner_name) {
			reason =
				match owner_name {
					Some(n) => "${n} has a <style> already: put all its CSS in the first"
					None => "a file has one <style> at its top level: put all its CSS in the first"
				}
			return Err(Transpile.fail(cfg, reason, start))
		}
		tag_end = Text.skip_space(src, start + 6)
		if Text.at(src, tag_end) != '>' or tag_end >= src.len() {
			whose =
				match owner_name {
					Some(n) => "${n}'s"
					None => "a file's"
				}
			return Err(Transpile.fail(cfg, "${whose} <style> takes no attributes: write <style>", start))
		}
		from = tag_end + 1
		closing =
			match Transpile.closing_tag(src, from, "style") {
				Ok(found) => found
				Err(_) => return Err(Transpile.fail(cfg, "<style> is never closed", start))
			}
		css = Text.cut(src, from, closing.at)
		scope = Styles.scope_class(
			match owner_name {
				Some(n) => "${cfg.module_path}.${n}"
				None => cfg.module_path
			},
		)
		scoped =
			match Styles.scope_css(css, scope) {
				Ok(done) => done
				Err(Css(problem)) => return Err(Transpile.fail(cfg, "in <style>: ${problem.reason}", Transpile.after_units(src, from, problem.offset)))
			}
		style = {
			css: scoped,
			line: Text.line_of(src, start),
			component: owner_name,
			scope,
			from: match (owner, variant) {
				(_, Some(v)) => v.from
				(Owner(b), None) => b.from
				_ => 0
			},
			owner: match (owner, variant) {
				(_, Some(v)) => Variant(v.from)
				(Owner(b), None) => Block(b.id)
				_ => File
			},
		}
		Ok({ st: { ..st0, pos: closing.end, styles: st0.styles.append(style) }, out: "\n".repeat(Text.newlines(src, start, closing.end)) })
	}

	## `text` as JavaScript's `toLowerCase()` makes it, as far as a story's name needs it: ASCII, and the
	## two characters whose lower case is ASCII (K, the Kelvin sign; İ).
	story_lower : Str -> Str
	story_lower = |text| text.with_ascii_lowercased().replace_each("\u(212a)", "k").replace_each("\u(130)", "i\u(307)")

	## `<story name="Tip">…</story>`, beside a component's definitions: a way it looks, for the dev
	## build's catalog (`/__rocx/stories`), as a definition in its place (`story_tip!`) that renders what
	## is inside, so every build checks it and only a dev build calls it.
	##
	## A story is a test too (D-224): `rocx test` asks the app's server for its page. One that says
	## what the page must have, `<story name="Tip" test={|page| { expect … }}>`, is a record in its
	## place, `story_tip = { test: |page| { … }, view!: || … }`: the function as written, on the lines
	## it was written on, so a failed `expect` names its line.
	read_story : Cfg, St, [Elsewhere, TopLevel, Owner(Open)] -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_story = |cfg, st0, owner| {
		src = cfg.src
		start = st0.pos
		b =
			match owner {
				Owner(open) => open
				_ => return Err(Transpile.fail(cfg, "a <story> goes in a component's block, beside its definitions: `Card := [].{ … <story name=\"Tip\">…</story> }`", start))
			}
		shape = "a <story> is named, and may say what its page must have: <story name=\"Tip\"> or <story name=\"Tip\" test={|page| { expect … }}>"
		# `/^<story\s+name="([^"\n]*)"/`, each on the tag's line or a line of its own.
		blank = |c| c == ' ' or c == '\t' or c == '\n' or c == '\r'
		spaced = Text.run_end(src, start + 6, blank)
		value_start = spaced + 6
		value_end = Text.run_end(src, value_start, |c| c != '"' and c != '\n')
		named = spaced > start + 6 and Text.starts_with_at(src, "name=\"".to_utf8(), spaced) and Text.at(src, value_end) == '"' and value_end < src.len()
		if !named {
			return Err(Transpile.fail(cfg, shape, start))
		}
		# Then `test={…}`, or nothing; then `>`.
		after_name = Text.run_end(src, value_end + 1, blank)
		check =
			if Text.starts_with_at(src, "test={".to_utf8(), after_name) {
				open = after_name + 5
				close = RocLex.matching(src, open, src.len())
				if close >= src.len() {
					return Err(Transpile.fail(cfg, "this { is never closed", open))
				}
				if Text.is_blank(Text.cut(src, open + 1, close)) {
					return Err(Transpile.fail(cfg, "a story's test is a function of its page: test={|page| { expect … }}", open))
				}
				Some({ open, close })
			} else {
				None
			}
		tag_end =
			match check {
				Some(found) => Text.run_end(src, found.close + 1, blank)
				None => after_name
			}
		if Text.at(src, tag_end) != '>' or tag_end >= src.len() {
			return Err(Transpile.fail(cfg, shape, start))
		}
		name = Text.trim(Text.cut(src, value_start, value_end))
		words = Transpile.words_of(name)
		if !Text.is_lower(Text.at(words.to_utf8(), 0)) {
			return Err(Transpile.fail(cfg, "a story's name starts with a letter: \"${name}\"", start))
		}
		# A component's story is an effect's name, as its view is, and run where it is rendered (`Root`).
		# One with a `test` is a record of the two, and takes no `!`.
		def =
			match check {
				Some(_) => "story_${words}"
				None => "story_${words}!"
			}
		match st0.stories.find_first(|s| s.component == b.name and Transpile.words_of(s.name) == words) {
			Ok(twin) => return Err(Transpile.fail(cfg, "${b.name} has a story \"${twin.name}\" already, which \"${name}\" would be named like (story_${words})", start))
			Err(_) => {}
		}
		inside = Transpile.read_children(cfg, { ..st0, pos: tag_end + 1 }, "story", start)?
		if inside.parts.any(Transpile.is_fn) {
			return Err(Transpile.fail(cfg, "a function child is a component's: <story> can't take one", start))
		}
		# It is given nothing: what it needs, it asks for, as a component does (`Router.location!`).
		view = "|| Html.join([${Transpile.render_items(inside.parts)}])"
		tested =
			match check {
				Some(_) => Bool.True
				None => Bool.False
			}
		told = { component: b.name, name, def, line: Text.line_of(src, start), tested }
		# The tag's line breaks stay where they were, around the function as written.
		breaks = |from, to| Str.repeat("\n", Text.cut(src, from, to).to_utf8().count_if(|c| c == '\n'))
		out =
			match check {
				Some(found) => "${def} = {${breaks(start, found.open)} test: ${Text.cut(src, found.open + 1, found.close)},${breaks(found.close, tag_end)} view!: ${view} }"
				None => "${def} =${breaks(start, tag_end)} ${view}"
			}
		Ok({ st: { ..inside.st, stories: inside.st.stories.append(told) }, out })
	}

	## The classes of the <style>s whose markup the element at `pos` is in.
	scopes_at : Cfg, U64 -> List(Str)
	scopes_at = |cfg, pos| cfg.scopes.keep_if(|s| s.from <= pos and pos <= s.to and !s.except.any(|e| e.from <= pos and pos <= e.to)).map(|s| s.scope)

	## Whether a `<variant>` is being read (D-209).
	in_variant : St -> Bool
	in_variant = |st|
		match st.in_variant {
			In(_) => Bool.True
			Out => Bool.False
		}

	## A story's or a variant's name as a definition's words (`Tip top` → `tip_top`): lower case,
	## letters and digits, each run of anything else one `_`.
	words_of : Str -> Str
	words_of = |name| {
		lowered = Transpile.story_lower(name).to_utf8()
		var $words = []
		var $in_gap = Bool.False
		for c in lowered {
			if Text.is_lower(c) or Text.is_digit(c) {
				$words = $words.append(c)
				$in_gap = Bool.False
			} else {
				if !$in_gap {
					$words = $words.append('_')
				}
				$in_gap = Bool.True
			}
		}
		words_start = Text.run_end($words, 0, |c| c == '_')
		var $words_end = $words.len()
		while $words_end > words_start and Text.at($words, $words_end - 1) == '_' {
			$words_end = $words_end - 1
		}
		Text.cut($words, words_start, $words_end)
	}

	## `<variant name="Behind">`, beside a component's definitions (D-209): another version of it, its
	## own `view!` (written `variant_behind!`) and `<style>` up to `</variant>`. Its line holds the
	## component's `view!` (Html.variants!) when it is the component's first variant; otherwise
	## nothing. A release build refuses it.
	read_variant : Cfg, St, [Elsewhere, TopLevel, Owner(Open)] -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_variant = |cfg, st0, owner| {
		src = cfg.src
		start = st0.pos
		b =
			match owner {
				Owner(open) => open
				_ => return Err(Transpile.fail(cfg, "a <variant> goes in a component's block, beside its view!: `Card := [].{ view! = … <variant name=\"Wide\"> view! = … </variant> }`", start))
			}
		# `/^<variant[ \t]+name="([^"\n]*)"[ \t]*>/`
		spaced = Text.run_end(src, start + 8, Transpile.is_space_or_tab)
		value_start = spaced + 6
		value_end = Text.run_end(src, value_start, |c| c != '"' and c != '\n')
		tag_end = Text.run_end(src, value_end + 1, Transpile.is_space_or_tab)
		tagged = spaced > start + 8 and Text.starts_with_at(src, "name=\"".to_utf8(), spaced) and Text.at(src, value_end) == '"' and value_end < src.len() and Text.at(src, tag_end) == '>' and tag_end < src.len()
		if !tagged {
			return Err(Transpile.fail(cfg, "a <variant> is named, and takes nothing else: <variant name=\"Wide\">", start))
		}
		name = Text.trim(Text.cut(src, value_start, value_end))
		words = Transpile.words_of(name)
		if !Text.is_lower(Text.at(words.to_utf8(), 0)) {
			return Err(Transpile.fail(cfg, "a variant's name starts with a letter: \"${name}\"", start))
		}
		if words == "default" {
			return Err(Transpile.fail(cfg, "\"${name}\" is the name of ${b.name}'s own view!, the default: give this variant another", start))
		}
		def = "variant_${words}!"
		match st0.variants.find_first(|v| v.component == b.name and v.def == def) {
			Ok(twin) => return Err(Transpile.fail(cfg, "${b.name} has a variant \"${twin.name}\" already, which \"${name}\" would be named like (${def})", start))
			Err(_) => {}
		}
		if cfg.release {
			return Err(Transpile.fail(cfg, "${b.name} has variants (\"${name}\" here): a release build has one version of each component, so keep one first: its view! and <style> in place of ${b.name}'s own, the <variant> blocks gone (D-209)", start))
		}
		line_from = Text.line_start(src, start)
		begun = { component: b.name, block: b.id, name, def, from: start, to: 0, indent: start - line_from }
		out =
			match cfg.varied.find_first(|v| v.component == b.name and v.first == start) {
				Ok(varied) => Transpile.variants_view(cfg, varied)
				Err(_) => ""
			}
		Ok({ st: { ..st0, pos: tag_end + 1, in_variant: In(begun) }, out })
	}

	## A component's `view!` when it has variants (D-209): the one picked, by index (0: its own).
	variants_view : Cfg, Varied -> Str
	variants_view = |cfg, varied| {
		c = varied.component
		picks = Str.join_with(varied.defs.map_with_index(|def, i| "if (at == ${(i + 1).to_str()}) ${c}.${def}(props) else "), "")
		names = "[${Str.join_with(varied.names.map(Text.roc_string), ", ")}]"
		"view! = |props| Html.variants!(${Text.roc_string("${cfg.module_path}.${c}")}, ${Text.roc_string(c)}, ${names}, |at| ${picks}${c}.variant_default!(props))"
	}

	## The `<variant>` being read, ended at its `</variant>` (D-209).
	variant_closed : St, U64 -> St
	variant_closed = |st, at|
		match st.in_variant {
			In(v) => { ..st, in_variant: Out, variants: st.variants.append({ ..v, to: at }) }
			Out => st
		}

	## Whether a `<style>` here is a variant's (D-209): first on its line, in a `<variant>`, directly in
	## its component's block.
	variant_style_here : Cfg, St, I64, List(Bool), List([Opened(Open), NotABlock]) -> [Elsewhere, TopLevel, Owner(Open)]
	variant_style_here = |cfg, st, depth, parens, blocks| {
		src = cfg.src
		pos = st.pos
		next = pos + 6
		if !Transpile.in_variant(st) or !parens.is_empty() or !Text.starts_with_at(src, "<style".to_utf8(), pos) or (next < src.len() and Text.is_word(Text.at(src, next))) {
			return Elsewhere
		}
		indent = Text.slice(src, Text.line_start(src, pos), pos)
		if Text.skip_space(indent, 0) < indent.len() {
			return Elsewhere
		}
		match blocks.last() {
			Ok(Opened(b)) => if (blocks.len().to_i64_wrap() == depth) Owner(b) else Elsewhere
			_ => Elsewhere
		}
	}

	## A `view!` (or `view`) defined at the start of its line, directly in the block of a component
	## with variants (D-209): what it is written as. Its own (at its definitions' indentation) is
	## `variant_default!`, a variant's (deeper, inside its `<variant>`) that variant's definition; a
	## pure `view` is refused (`Pure`). Anything else is `Kept`.
	view_renamed : Cfg, St, U64, I64, List([Opened(Open), NotABlock]) -> [Renamed(Str), Pure, Kept]
	view_renamed = |cfg, st, pos, depth, blocks| {
		src = cfg.src
		end = Text.run_end(src, pos, Transpile.is_ident_part)
		word = Text.cut(src, pos, end)
		if word != "view!" and word != "view" {
			return Kept
		}
		line_from = Text.line_start(src, pos)
		if Text.skip_space(Text.slice(src, line_from, pos), 0) < pos - line_from {
			return Kept
		}
		after = Text.run_end(src, end, Transpile.is_space_or_tab)
		defined = (Text.at(src, after) == '=' and Text.at(src, after + 1) != '=') or (Text.at(src, after) == ':' and Text.at(src, after + 1) != ':' and Text.at(src, after + 1) != '=')
		if !defined {
			return Kept
		}
		b =
			match blocks.last() {
				Ok(Opened(open)) if blocks.len().to_i64_wrap() == depth => open
				_ => return Kept
			}
		if !cfg.varied.any(|v| v.component == b.name) {
			return Kept
		}
		renamed =
			match st.in_variant {
				In(v) if v.block == b.id and pos - line_from > v.indent => v.def
				In(_) => return Kept
				Out => if (Text.utf16_units(Text.slice(src, line_from, pos)) <= b.items_indent.to_utf8().len()) "variant_default!" else return Kept
			}
		if (word == "view") Pure else Renamed(renamed)
	}

	## Whether the `<` at `pos` starts markup: an expression may begin here, and a tag follows.
	markup_starts : List(U8), U64, Str -> Bool
	markup_starts = |src, pos, last| {
		next = Text.at(src, pos + 1)
		window_end = if (pos + 10 < src.len()) pos + 10 else src.len()
		doctype = Text.starts_with_at(src, "<!".to_utf8(), pos) and Transpile.caseless_at(src, "doctype", pos + 2) and (pos + 9 >= window_end or !Text.is_word(Text.at(src, pos + 9)))
		tag_follows = (pos + 1 < src.len() and (Text.is_letter(next) or next == '>')) or doctype
		if !tag_follows {
			Bool.False
		} else if last == "" or Transpile.keywords_before_expression.contains(last) {
			Bool.True
		} else {
			# First on its line: a block's last expression after a statement that ended in `}` or `)`.
			var $back = pos
			while $back > 0 and Transpile.is_space_or_tab(Text.at(src, $back - 1)) {
				$back = $back - 1
			}
			if $back == 0 or Text.at(src, $back - 1) == '\n' {
				Bool.True
			} else {
				end = Text.at(last.to_utf8(), last.to_utf8().len() - 1)
				!(Transpile.is_ident_part(end) or end == ')' or end == ']' or end == '}' or end == '"' or end == '\'' or end == '?')
			}
		}
	}

	read_string : Cfg, St -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_string = |cfg, st0| {
		src = cfg.src
		start = st0.pos
		var $st = { ..st0, pos: start + 1 }
		var $out = "\""
		var $going = Bool.True
		while $going {
			pos = $st.pos
			c = Text.at(src, pos)
			if pos >= src.len() or c == '\n' {
				return Err(Transpile.fail(cfg, "this string is never closed", start))
			}
			if c == '\\' {
				# The backslash and the character after it (JavaScript's next unit: a whole character, or half
				# of one whose other half is copied next, which comes to the same).
				size = if (pos + 1 < src.len()) Transpile.char_len(Text.at(src, pos + 1)) else 1
				$out = $out.concat(Text.cut(src, pos, pos + 1 + size))
				$st = { ..$st, pos: pos + 1 + size }
			} else if c == '$' and Text.at(src, pos + 1) == '{' {
				inner = Transpile.read_code(cfg, { ..$st, pos: pos + 2 }, Bool.True)?
				$out = $out.concat("\${").concat(inner.out).concat("}")
				$st = { ..inner.st, pos: inner.st.pos + 1 }
			} else if c == '"' {
				return Ok({ st: { ..$st, pos: pos + 1 }, out: $out.concat("\"") })
			} else {
				run = Text.run_end(src, pos, |b| b != '\\' and b != '$' and b != '"' and b != '\n')
				stop = if (run == pos) pos + 1 else run
				$out = $out.concat(Text.cut(src, pos, stop))
				$st = { ..$st, pos: stop }
			}
		}
		Ok({ st: $st, out: $out })
	}

	read_multiline_line : Cfg, St -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_multiline_line = |cfg, st0| {
		src = cfg.src
		var $st = st0
		var $out = ""
		while $st.pos < src.len() and Text.at(src, $st.pos) != '\n' {
			pos = $st.pos
			if Text.at(src, pos) == '$' and Text.at(src, pos + 1) == '{' {
				inner = Transpile.read_code(cfg, { ..$st, pos: pos + 2 }, Bool.True)?
				$out = $out.concat("\${").concat(inner.out).concat("}")
				$st = { ..inner.st, pos: inner.st.pos + 1 }
			} else {
				run = Text.run_end(src, pos, |b| b != '$' and b != '\n')
				stop = if (run == pos) pos + 1 else run
				$out = $out.concat(Text.cut(src, pos, stop))
				$st = { ..$st, pos: stop }
			}
		}
		Ok({ st: $st, out: $out })
	}

	read_char_literal : Cfg, St -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_char_literal = |cfg, st0| {
		src = cfg.src
		start = st0.pos
		var $pos = start + 1
		while Text.at(src, $pos) != '\'' or $pos >= src.len() {
			if $pos >= src.len() or Text.at(src, $pos) == '\n' {
				return Err(Transpile.fail(cfg, "this character literal is never closed", start))
			}
			if Text.at(src, $pos) == '\\' {
				$pos = $pos + 1
			}
			$pos = $pos + 1
		}
		Ok({ st: { ..st0, pos: $pos + 1 }, out: Text.cut(src, start, $pos + 1) })
	}

	## `/^<!doctype\s+html\s*>/i` in the 40 characters at `pos`: where it ends.
	doctype_end : List(U8), U64 -> Try(U64, [NoMatch])
	doctype_end = |src, pos| {
		window = Text.slice(src, pos, pos + 40)
		if !(Text.starts_with_at(window, "<!".to_utf8(), 0) and Transpile.caseless_at(window, "doctype", 2)) {
			return Err(NoMatch)
		}
		spaced = Text.skip_space(window, 9)
		if spaced == 9 or !Transpile.caseless_at(window, "html", spaced) {
			return Err(NoMatch)
		}
		closing = Text.skip_space(window, spaced + 4)
		if (Text.at(window, closing) == '>' and closing < window.len()) Ok(pos + closing + 1) else Err(NoMatch)
	}

	## One element, component, fragment or doctype, as a Roc expression, and what it is as a child
	## (`Child`'s kinds).
	read_markup : Cfg, St -> Try({ st : St, out : Str, kind : Made }, [Rocx(RocxError), Crash(Str)])
	read_markup = |given, st0| {
		# A `.map` row's own elements have their parts marked (`Cfg`'s `row_parts`, D-201): this one's,
		# and the elements written in it (its children are read as it is), not what its attributes'
		# values, its holes or a component's children hold.
		marks = given.row_parts
		cfg = { ..given, row_parts: Bool.False }
		src = cfg.src
		start = st0.pos
		match Transpile.doctype_end(src, start) {
			Ok(end) => return Ok({ st: { ..st0, pos: end }, out: "Html.doctype()", kind: Either })
			Err(_) => {}
		}
		pos = start + 1
		if Text.at(src, pos) == '>' and pos < src.len() {
			parts = Transpile.read_children(cfg, { ..st0, pos: pos + 1 }, "", start)?
			if parts.parts.any(Transpile.is_fn) {
				return Err(Transpile.fail(cfg, "a function child is a component's: <> can't take one", start))
			}
			return Ok({ st: parts.st, out: "Html.join([${Transpile.render_items(parts.parts)}])", kind: Kept })
		}
		if !Text.is_letter(Text.at(src, pos)) or pos >= src.len() {
			return Err(Transpile.fail(cfg, "expected a tag name after <", pos))
		}
		name_end = Text.run_end(src, pos + 1, |b| Text.is_alnum(b) or b == '-')
		name = Text.cut(src, pos, name_end)
		name_bytes = name.to_utf8()
		lowered = Text.lower(name)
		# `<DIV>` is an HTML tag in capitals, not a component: a component's name has lower case in it.
		if name_bytes.len() > 1 and name == Text.upper(name) and name_bytes.any(Text.is_upper) {
			return Err(Transpile.fail(cfg, "write HTML tags in lower case: <${lowered}>", start))
		}
		component = Text.is_upper(Text.at(name_bytes, 0))
		if component and name_bytes.contains('-') {
			return Err(Transpile.fail(cfg, "a component's name is a Roc name: <${name}> has a -", start))
		}
		if !component and name != lowered and !Transpile.svg_names.contains(name) {
			return Err(Transpile.fail(cfg, "write HTML tags in lower case: <${lowered}>, and SVG's as SVG names them (<linearGradient>, <clipPath>)", start))
		}
		# `<Document on:keydown.Mod+K={…} />`, `<Window on:resize={…} />`: handlers on the whole document
		# or window, written as an element's are; unless the file has a module of that name.
		listener = Transpile.is_listener(cfg, name)
		# `<Meta name="description" content={…} />`, `<Link rel="canonical" href={…} />`,
		# `<Style>…</Style>` (@solidjs/meta's, D-054): an element in the document's <head>, written as
		# one; unless the file has a module of that name.
		head = Transpile.is_head(cfg, name)
		# How a component is given its props (D-039). A platform's (`<Loading>`) and a context's provider
		# take what their types say, where they are written; a pure one (`view`), values, its call a hole
		# of its own when one is read from what changes; any other, getters.
		packaged = component and cfg.packaged.contains(name)
		# D-070: `<Show>`, `<Switch>` and `<Match>` are gone; a hole's `if` and `match` are what they were.
		# The platform's (an old `import pf.Show`) or none: the app's own module by that name is the app's.
		gone = ["Show", "Switch", "Match"].contains(name) and (cfg.packaged.contains(name) or !cfg.modules.contains(name))
		if component and gone {
			return Err(Transpile.fail(cfg, "<${name}> is gone (D-070): write a hole's if or match, which makes only the branch that holds and keeps it while it does: {if (ready!()) <p>Ready</p> else <p>Waiting</p>}, {match card!() { Ok(card) => <Card card={card} />, Err(_) => <></> }}", start))
		}
		# D-071: `<For>` is gone too; a hole's `.map` is what it was.
		if component and name == "For" and (cfg.packaged.contains(name) or !cfg.modules.contains(name)) {
			return Err(Transpile.fail(cfg, "<For> is gone (D-071): write a hole's .map, a row per key, kept as the list changes: {...todos!().map(|todo| <li key={todo.id}>{todo.title}</li>)}; for a row per position, .map_with_index(|name, i| <li key={i}>{name}</li>)", start))
		}
		provider = component and Transpile.lookup(cfg.contexts, name) != None
		# The tags rocx writes itself, which no module names: `<Document>`, `<Window>`, `<Meta>`, `<Link>`,
		# `<Style>`, `<NoHydration>` and `<Lazy>`.
		own = listener or head or name == "NoHydration" or name == "Lazy"
		# D-169: a component is a type with a block (`Card := [].{ view! = … }`), in this file or
		# imported; a function is called in a hole, never written as a tag.
		if component and !own and !provider and !cfg.modules.contains(name) and cfg.tags_checked {
			return Err(Transpile.fail(cfg, "<${name}> isn't a component here: a component is a type with a view! in its block (${name} := [].{ view! = |props| … }), in this file or imported (import ${name}, or import pf.${name} for the platform's); a function is called in a hole: {${Transpile.snake_case(name)}({ … })} (D-169)", start))
		}
		pure = component and cfg.pure.contains(name)
		getters = component and !own and !packaged and !provider and !pure
		read = Transpile.read_attributes(cfg, { ..st0, pos: name_end }, if (head) lowered else name, component and !listener and !head, getters, component and !listener and !head and !packaged and !provider, start)?
		attrs = read.attrs
		self_closing = read.self_closing
		if name == "NoHydration" {
			made = Transpile.read_no_hydration(cfg, read.st, attrs, self_closing, start)?
			return Ok({ st: made.st, out: made.out, kind: Either })
		}
		if name == "Lazy" {
			# `Html.lazy` is an `if`'s part (`Html.branched`), never an element or a text.
			made = Transpile.read_lazy(cfg, read.st, attrs, self_closing, start)?
			return Ok({ st: made.st, out: made.out, kind: Kept })
		}
		if listener {
			made = Transpile.read_listener(cfg, read.st, name, attrs, self_closing, start)?
			return Ok({ st: made.st, out: made.out, kind: Either })
		}
		if head {
			made = Transpile.read_head(cfg, read.st, name, attrs, self_closing, start)?
			return Ok({ st: made.st, out: made.out, kind: Either })
		}
		# A component is an effect (`Picks.view!`), and so is a provider (`Context.provide!`); a pure one
		# (`Heading.view`) isn't.
		st1 = if (component and !pure) { ..read.st, effects: read.st.effects + 1 } else read.st
		if component and Transpile.lookup(cfg.contexts, name) != None {
			if self_closing {
				return Err(Transpile.fail(cfg, "<${name}> gives its context to what is inside: it needs children", start))
			}
			made = Transpile.read_provider(cfg, st1, name, attrs, start)?
			return Ok({ st: made.st, out: made.out, kind: Either })
		}
		if component {
			# A function child (`<Repeat count!={n!()}>{|index| …}</Repeat>`): the `children` its `view!` is given.
			var $fields = attrs
			var $st = st1
			if !self_closing {
				inside = Transpile.read_children(cfg, $st, name, start)?
				$st = inside.st
				if inside.parts.any(Transpile.is_fn) {
					if inside.parts.drop_if(Transpile.is_line).len() > 1 {
						return Err(Transpile.fail(cfg, "<${name}>'s function child must be its only child", start))
					}
					$fields = $fields.concat(
						inside.parts.map(
							|part|
								match part {
									Fn(code) => Prop({ name: "children", value: code })
									other => other
								},
						),
					)
				} else if inside.parts.any(|part| !Transpile.is_line(part)) {
					$fields = $fields.append(Prop({ name: "children", value: "[${Transpile.render_items(inside.parts)}]" }))
				} else {
					$fields = $fields.concat(inside.parts)
				}
			}
			# A component may make signals, as in Solid: it is an effect. A pure one (`view`, no `!`) can't.
			effect = if (pure) "" else "!"
			callee = "${name}.view${effect}"
			fields = Transpile.merged(cfg, $fields, name, start)?
			rendered = Transpile.render_items(fields)
			# A record rocx doesn't know the fields of, alone, is passed as it is.
			items = fields.keep_if(|part| !Transpile.is_line(part))
			alone =
				match items {
					[Spread(record)] => Some(record)
					_ => None
				}
			call =
				match alone {
					Some(record) => "${callee}(${record})"
					None => "${callee}({ ${rendered} })".replace_first("({  })", "({})")
				}
			# A component runs where it is rendered, and once, as in Solid, so it sees the contexts
			# provided above that place: its call is put off (`Html.component`), and its value props are
			# getters, read where it reads them (D-039). A platform's (`<Loading>`, `<Errored>`…) is markup, made
			# now, and so is a pure one's: given a value read from what changes, that call is a hole of
			# its own, made anew when the value changes.
			out =
				if packaged {
					{ out: call, kind: Either }
				} else if pure {
					if (read.reads_props) { out: "Html.html_of(|| ${call})", kind: Kept } else { out: call, kind: Either }
				} else {
					{ out: "Html.component(|| ${call})", kind: Kept }
				}
			return Ok({ st: $st, out: out.out, kind: out.kind })
		}
		function_child = |list|
			if list.any(Transpile.is_fn) {
				Err(Transpile.fail(cfg, "a function child is a component's: <${name}> can't take one", start))
			} else {
				Ok(list)
			}
		quoted = Text.roc_string(name)
		# In a row, its attributes with those that are parts marked.
		row_attrs = |list| if (marks) Transpile.marked_attrs(name, list) else list
		if Transpile.void_elements.contains(name) {
			if !self_closing {
				return Err(Transpile.fail(cfg, "<${name}> has no children or closing tag: write <${name} />", start))
			}
			whole = if (marks and name == "input" and Transpile.value_at_risk(attrs)) Transpile.row_whole else ""
			return Ok({ st: st1, out: "Html.void(${quoted}, [${Transpile.render_items(row_attrs(attrs))}])${whole}", kind: Skeleton })
		}
		# A `<script>` or a `<style>` is no skeleton's: a row that holds one is written whole.
		unparsed = if (marks and (name == "script" or name == "style")) Transpile.row_whole else ""
		if self_closing {
			# A `<script … />` is the file's too, its text none (D-079: a script is written only with
			# its text as the file has it).
			empty_text = if (name == "script") "Html.source_text(\"\")" else ""
			return Ok({ st: st1, out: "Html.element(${quoted}, [${Transpile.render_items(row_attrs(attrs))}], [${empty_text}])${unparsed}", kind: Skeleton })
		}
		if name == "script" or name == "style" {
			raw = Transpile.read_raw_text(cfg, st1, name, start)?
			return Ok({ st: raw.st, out: "Html.element(${quoted}, [${Transpile.render_items(row_attrs(attrs))}], [${Transpile.render_items([Child({ code: raw.out, kind: Skeleton })])}])${unparsed}", kind: Skeleton })
		}
		keeps = Transpile.preformatted_elements.contains(name)
		inside = Transpile.read_children(if (marks) given else cfg, if (keeps) { ..st1, preformatted: st1.preformatted + 1 } else st1, name, start)?
		children = function_child(inside.parts)?
		after = if (keeps) { ..inside.st, preformatted: inside.st.preformatted - 1 } else inside.st
		Ok({ st: after, out: "Html.element(${quoted}, [${Transpile.render_items(row_attrs(attrs))}], [${Transpile.render_items(if (marks) Transpile.marked_children(children) else children)}])", kind: Skeleton })
	}

	## SVG's elements whose names have capitals (the HTML spec's list, which its parser keeps the case
	## of inside `<svg>`): written as SVG names them, `<linearGradient>`, not lowered.
	svg_names : List(Str)
	svg_names = ["altGlyph", "altGlyphDef", "altGlyphItem", "animateColor", "animateMotion", "animateTransform", "clipPath", "feBlend", "feColorMatrix", "feComponentTransfer", "feComposite", "feConvolveMatrix", "feDiffuseLighting", "feDisplacementMap", "feDistantLight", "feDropShadow", "feFlood", "feFuncA", "feFuncB", "feFuncG", "feFuncR", "feGaussianBlur", "feImage", "feMerge", "feMergeNode", "feMorphology", "feOffset", "fePointLight", "feSpecularLighting", "feSpotLight", "feTile", "feTurbulence", "foreignObject", "glyphRef", "linearGradient", "radialGradient", "textPath"]

	## Whether `<name>` is the platform's `<Document>` or `<Window>`: handlers on the whole document or
	## window. A module of the file's own by that name (`import Document`) is a component instead.
	is_listener : Cfg, Str -> Bool
	is_listener = |cfg, name| (name == "Document" or name == "Window") and !cfg.modules.contains(name)

	## `<Document on:keydown.Escape={close!} />` (or `<Window …>`): handlers on the whole document (or
	## window) while what renders it is there (`Html.on_document`, `Html.on_window`), written as an
	## element's are, and nothing else: it renders nothing.
	read_listener : Cfg, St, Str, List(Part), Bool, U64 -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_listener = |cfg, st, name, attrs, self_closing, start| {
		if !self_closing {
			return Err(Transpile.fail(cfg, "<${name}> renders nothing, so it has no children: write <${name} on:keydown.Escape={…} />", start))
		}
		if attrs.any(|part| !Transpile.is_handler_part(part)) {
			return Err(Transpile.fail(cfg, "<${name}> takes handlers only (on:keydown.Mod+K={…}, on:click={…}): it renders nothing", start))
		}
		made = if (name == "Window") "Html.on_window" else "Html.on_document"
		Ok({ st, out: "${made}([${Transpile.render_items(attrs)}])" })
	}

	## Whether `<name>` is the platform's `<Meta>`, `<Link>` or `<Style>` (@solidjs/meta's, D-054): an
	## element in the document's `<head>`. A module of the file's own by that name is a component
	## instead.
	is_head : Cfg, Str -> Bool
	is_head = |cfg, name| (name == "Meta" or name == "Link" or name == "Style") and !cfg.modules.contains(name)

	## `<Meta … />`, `<Link … />` (attributes as a `<meta>`'s and a `<link>`'s, holes and all) or
	## `<Style>…</Style>` (its CSS static, as a `<style>`'s): the element in the document's `<head>`
	## while what renders it is there (`Html.document_head`), rendering nothing where it is.
	read_head : Cfg, St, Str, List(Part), Bool, U64 -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_head = |cfg, st, name, attrs, self_closing, start| {
		# Any handler: the runtime's own of an element's place on the screen (`on:inview`) too, as a head
		# element is never there.
		handler = |part|
			match part {
				Attr(Handler(_)) => Bool.True
				_ => Bool.False
			}
		if attrs.any(handler) {
			return Err(Transpile.fail(cfg, "<${name}> is an element in the document's <head>: it takes no handlers", start))
		}
		if name == "Style" {
			if self_closing {
				return Err(Transpile.fail(cfg, "<Style> holds its CSS: write <Style>p { … }</Style>", start))
			}
			raw = Transpile.read_raw_text(cfg, st, "style", start)?
			return Ok({ st: raw.st, out: "Html.document_head(Html.element(\"style\", [${Transpile.render_items(attrs)}], [${raw.out}]))" })
		}
		if !self_closing {
			return Err(Transpile.fail(cfg, "<${name}> has no children: write <${name} … />", start))
		}
		Ok({ st, out: "Html.document_head(Html.void(\"${Text.lower(name)}\", [${Transpile.render_items(attrs)}]))" })
	}

	## Whether an attribute is a handler `<Document>` takes (a line between them is): one of an event
	## the page has, not of the runtime's own of an element's place on the screen (`on:viewport`,
	## `on:inview`, `on:passing`).
	is_handler_part : Part -> Bool
	is_handler_part = |part|
		match part {
			Attr(Handler(h)) => !(h.event == "viewport" or h.event == "inview" or h.event == "passing")
			Line(_) => Bool.True
			_ => Bool.False
		}

	## `<NoHydration>…</NoHydration>` (Solid's): what is inside is rendered on the server only, as static
	## markup (`Html.no_hydration`), and the browser keeps the server's nodes there. The browser's copy
	## has no children in its place (its lines kept as lines), so none of it, nor an import only it
	## used, is in the wasm.
	read_no_hydration : Cfg, St, List(Part), Bool, U64 -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_no_hydration = |cfg, st0, attrs, self_closing, start| {
		if attrs.any(|a| !Transpile.is_line(a)) {
			return Err(Transpile.fail(cfg, "<NoHydration> takes no attributes: write <NoHydration>…</NoHydration>", start))
		}
		if self_closing {
			return Err(Transpile.fail(cfg, "<NoHydration> holds what the server alone renders: write <NoHydration>…</NoHydration>", start))
		}
		inside = Transpile.read_children(cfg, { ..st0, in_region: st0.in_region + 1 }, "NoHydration", start)?
		st1 = { ..inside.st, in_region: inside.st.in_region - 1 }
		if inside.parts.any(Transpile.is_fn) {
			return Err(Transpile.fail(cfg, "a function child is a component's: <NoHydration> can't take one", start))
		}
		st2 = { ..st1, regions: st1.regions + 1 }
		rendered = Transpile.render_items(inside.parts)
		if cfg.client {
			# The browser's copy: each line what it begins with (its indentation), none of the code.
			kept = rendered.split_on("\n").map_with_index(|line, i| if (i == 0) "" else Text.indent(line))
			Ok({ st: st2, out: "Html.no_hydration([${Str.join_with(kept, "\n")}])" })
		} else {
			Ok({ st: st2, out: "Html.no_hydration([${rendered}])" })
		}
	}

	## `<Lazy>…</Lazy>` (D-254): a part of the page whose code a split build (`rocx build`) loads when
	## the part first renders. What is inside is boxed (`Html.lazy`), so its code is reached through
	## the box alone; the box's function names `lazy_mark` and the part's name (`lazy_name`), by which
	## the split finds it.
	read_lazy : Cfg, St, List(Part), Bool, U64 -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_lazy = |cfg, st0, attrs, self_closing, start| {
		if attrs.any(|a| !Transpile.is_line(a)) {
			return Err(Transpile.fail(cfg, "<Lazy> takes no attributes: write <Lazy>…</Lazy>, inside a <Loading> to show something while its code loads", start))
		}
		holds = "<Lazy> holds the part whose code loads when it first shows: write <Lazy><Editor /></Lazy>"
		if self_closing {
			return Err(Transpile.fail(cfg, holds, start))
		}
		if st0.in_region > 0 {
			return Err(Transpile.fail(cfg, "<Lazy> is inside <NoHydration>, which the browser never runs, so its code would never load: drop the <Lazy>", start))
		}
		inside = Transpile.read_children(cfg, st0, "Lazy", start)?
		# `<Lazy></Lazy>`, or only whitespace and comments: no part, as `<Lazy />` is none.
		if inside.parts.all(Transpile.is_line) {
			return Err(Transpile.fail(cfg, holds, start))
		}
		if inside.parts.any(Transpile.is_fn) {
			return Err(Transpile.fail(cfg, "a function child is a component's: <Lazy> can't take one", start))
		}
		name = Transpile.lazy_name(cfg.module_path, start)
		Ok({ st: inside.st, out: "Html.lazy(\"${name}\", Box.box(|| { mark: \"${Transpile.lazy_mark}${name}\", children: [${Transpile.render_items(inside.parts)}] }))" })
	}

	## What a `<Lazy>` part's box names before its name (D-254): how `rocx build`'s split finds the
	## part's function (split/'s `pages::PART_MARKER`, the same text). With the name, longer than the
	## eleven bytes Roc keeps inside a string's own words, so the linker places it as data.
	lazy_mark : Str
	lazy_mark = "rocx:lazy part "

	## A `<Lazy>` part's name in the app (D-254): FNV-1a, 32 bits in 8 hex digits, of its file's path
	## in the app and where in the file it starts, the same in the server's copy and the browser's.
	## Eight bytes: Roc keeps it inside the string's own words, so it is no data of its own.
	lazy_name : Str, U64 -> Str
	lazy_name = |module_path, at| {
		start : U32
		start = 0x811c9dc5
		prime : U32
		prime = 0x01000193
		hash = "${module_path}:${at.to_str()}".to_utf8().fold(start, |h, byte| h.bitwise_xor(byte.to_u32()).times_wrap(prime))
		Text.pad_start(Text.hex(hash), 8, "0")
	}

	## `JSON.stringify` of the UTF-16 unit at `pos` (for a problem's message).
	json_unit : List(U8), U64 -> Str
	json_unit = |src, pos| {
		b = Text.at(src, pos)
		if b >= 0xF0 {
			code = Text.code_points(Transpile.char_at(src, pos)).first() ?? 0
			high = 0xD800 + (code - 0x10000) // 0x400
			"\"\\u${Text.hex(high)}\""
		} else {
			Text.json_string(Transpile.char_at(src, pos))
		}
	}

	## `/^[a-z_][A-Za-z0-9_]*!?$/`: a component's prop, a Roc field name.
	is_prop_name : Str -> Bool
	is_prop_name = |prop| {
		bytes = prop.drop_suffix("!").to_utf8()
		first = Text.at(bytes, 0)
		!bytes.is_empty() and (Text.is_lower(first) or first == '_') and bytes.all(Transpile.is_alnum_under)
	}

	## `/^style:--[A-Za-z0-9_-]+$/` (a custom property) or `/^style:[A-Za-z-]+$/` (a property): one
	## property of an element's `style`, its value from data.
	is_style_property : Str -> Bool
	is_style_property = |attr| {
		custom = attr.to_utf8().drop_first(8)
		plain = attr.to_utf8().drop_first(6)
		if attr.starts_with("style:--") {
			!custom.is_empty() and custom.all(|b| Transpile.is_alnum_under(b) or b == '-')
		} else {
			attr.starts_with("style:") and !plain.is_empty() and plain.all(|b| Text.is_letter(b) or b == '-')
		}
	}

	## Why a `style:` attribute's name is refused.
	style_name_refused : Str -> Str
	style_name_refused = |attr| "${attr}: a style property's name is letters and dashes (style:color={…}), or a custom property's (style:--size={…})"

	## An `<img enhanced:src>`'s attributes besides what is written (D-125): `loading="lazy"` unless
	## it says how it loads (`loading`, or `fetchpriority`), and `decoding="async"` unless it says how
	## it decodes. Its `src` and `srcset` are the server's to write: writing them too is refused.
	enhanced_defaults : Cfg, List(Str), U64 -> Try(List(Part), [Rocx(RocxError), Crash(Str)])
	enhanced_defaults = |cfg, names, at_pos| {
		for refused in ["src", "srcset"] {
			if names.contains(refused) {
				return Err(Transpile.fail(cfg, "<img> has enhanced:src and ${refused}: enhanced:src is its src, and the server writes its srcset", at_pos))
			}
		}
		loading = if (names.contains("loading") or names.contains("fetchpriority")) [] else [Attr(Literal({ name: "loading", value: Text.roc_string("lazy") }))]
		decoding = if (names.contains("decoding")) [] else [Attr(Literal({ name: "decoding", value: Text.roc_string("async") }))]
		Ok(loading.concat(decoding))
	}

	## Why an element's attribute name is refused (D-169), if it is: one that starts with `@` or `_`,
	## which no page may have (D-079's renderer would leave it out without a word), and one in a
	## namespace rocx doesn't know (`bind:value`, `use:x`, `in:`), which would be a plain attribute,
	## doing nothing. rocx's own are `on:`, `class:`, `style:`, `transition:`, `drag:` and
	## `enhanced:`; SVG's and XML's (`xlink:href`, `xml:lang`, `xmlns:xlink`) are written as they are.
	name_refused : Str -> [Some(Str), None]
	name_refused = |name| {
		bytes = name.to_utf8()
		first = Text.at(bytes, 0)
		rest = Str.from_utf8_lossy(bytes.drop_first(1))
		if first == '@' {
			Some("${name}: write on:${rest}={…}, a handler")
		} else if first == '_' {
			Some("${name}: an attribute's name starts with a letter, or the page can't have it (D-079)")
		} else {
			match name.split_first(":") {
				Ok({ before, after }) =>
					if ["on", "class", "style", "transition", "drag", "enhanced", "xlink", "xml", "xmlns"].contains(before) {
						None
					} else if before == "bind" {
						Some(
							if after == "checked" {
								"${name}: rocx binds nothing both ways: give the value and take its changes, checked={on!()} on:change.checked={set_on!}"
							} else {
								"${name}: rocx binds nothing both ways: give the value and take its changes, ${after}={draft!()} on:input.value={set_draft!}"
							},
						)
					} else if before == "in" or before == "out" {
						Some("${name}: write transition:${before}={…}, a Transition")
					} else if before == "animate" {
						Some("${name}: write transition:move={…}, which glides the element to its new place")
					} else if before == "use" {
						Some("${name}: rocx has no directives: what it would do goes in a handler (on:event={…}), or in the page's own script, which a handler calls (Browser.call!)")
					} else if before == "prop" or before == "attr" or before == "bool" {
						Some("${name}: write ${after}={…}")
					} else {
						Some("${name}: rocx knows no ${before}: namespace, so this would be a plain attribute doing nothing: write on:, class:, style:, transition:, drag: or enhanced:, or a name with no colon (SVG's xlink:, xml: and xmlns: are written as they are)")
					}
				Err(_) => None
			}
		}
	}

	## Attributes up to `>` or `/>`: an element's (`Attr`s, each as its family's rules say: `family_of`,
	## `unhydrated`, `refusal`, `attribute`), or a component's props (`read_component_prop`) and
	## record spreads (`read_spread`). With `framed`, a component's value props are read as a
	## computation's code is (a getter's, or a pure component's call in a hole of its own).
	read_attributes : Cfg, St, Str, Bool, Bool, Bool, U64 -> Try({ st : St, attrs : List(Part), self_closing : Bool, reads_props : Bool }, [Rocx(RocxError), Crash(Str)])
	read_attributes = |cfg, st0, tag, component, getters, framed, at_pos| {
		src = cfg.src
		# Inside a component with a <style> (or a file with one), the element's classes end with its
		# (`rx-k3j9qa`): joined to its `class`, or a `class` of its own.
		scopes = if (component or Styles.unscoped_elements.contains(tag) or Transpile.is_listener(cfg, tag)) "" else Str.join_with(Transpile.scopes_at(cfg, at_pos), " ")
		scoped = scopes != ""
		var $classed = Bool.False
		var $reads_props = Bool.False
		var $attrs = []
		# The names written on an element, and whether one is `enhanced:src` (D-125).
		var $names = []
		var $enhanced = Bool.False
		# What each attribute written as a string says, for what the element loads (`Address.loads`).
		var $written = []
		var $st = st0
		var $going = Bool.True
		while $going {
			spaced = Transpile.read_whitespace(src, $st.pos)
			$attrs = $attrs.concat(spaced.lines)
			$st = { ..$st, pos: spaced.pos }
			pos = $st.pos
			if pos >= src.len() {
				return Err(Transpile.fail(cfg, "<${tag}> is never closed", pos))
			}
			closing =
				if Text.starts_with_at(src, "/>".to_utf8(), pos) {
					Some({ end: pos + 2, self_closing: Bool.True })
				} else if Text.at(src, pos) == '>' {
					Some({ end: pos + 1, self_closing: Bool.False })
				} else {
					None
				}
			match closing {
				Some(done) => {
					class_attr = if (scoped and !$classed) [Attr(Literal({ name: "class", value: Text.roc_string(scopes) }))] else []
					enhanced_attrs = if ($enhanced) Transpile.enhanced_defaults(cfg, $names, at_pos)? else []
					said = $written
					st = if (component) $st else Transpile.with_sheet($st, tag, said, cfg.files, at_pos)
					own = if (component or cfg.files.is_empty()) $attrs else $attrs.map(|part| Transpile.hashed(part, tag, said, cfg.files))
					return Ok({ st: { ..st, pos: done.end }, attrs: own.concat(class_attr).concat(enhanced_attrs), self_closing: done.self_closing, reads_props: $reads_props })
				}
				None => {}
			}
			# A record spread on a component (`{...rest}`, D-052): its fields passed on as they are.
			if component and Text.at(src, pos) == '{' and Text.starts_with_at(src, "...".to_utf8(), pos + 1) {
				spread = Transpile.read_spread(cfg, $st, tag, getters, pos)?
				$attrs = $attrs.concat(spread.attrs)
				$st = spread.st
			} else {
				name_start = pos
				first = Text.at(src, pos)
				if !(Text.is_letter(first) or first == '_' or first == '@') {
					return Err(Transpile.fail(cfg, "unexpected ${Transpile.json_unit(src, pos)} in <${tag}>", pos))
				}
				name_end = Text.run_end(src, pos + 1, |b| Transpile.is_alnum_under(b) or b == ':' or b == '.' or b == '-' or b == '+')
				# A component's prop may be an effect, named as Roc names one: `title!={title!}`.
				banged = component and Text.at(src, name_end) == '!'
				name = if (banged) Text.cut(src, pos, name_end + 1) else Text.cut(src, pos, name_end)
				after_name = if (banged) name_end + 1 else name_end
				# `name??={str}` is an attribute left out when the string is empty. `name?={bool}` was a
				# boolean attribute: `name={…}` is one when its value is a `Bool` (D-180).
				optional = Text.starts_with_at(src, "??=".to_utf8(), after_name)
				eq = if (optional) after_name + 2 else after_name
				form = Transpile.form_at(src, eq)
				oops = |reason| Transpile.fail(cfg, reason, name_start)
				if !optional and Text.starts_with_at(src, "?=".to_utf8(), after_name) {
					return Err(oops("${name}?= is gone: write ${name}={…}, which is there while a Bool is true and left out while it is false, as in Solid (D-180)"))
				}
				if component {
					prop = Transpile.read_component_prop(cfg, $st, { tag, at: at_pos, getters, framed, name, name_start, eq, optional, form })?
					$st = prop.st
					$attrs = $attrs.concat(prop.attrs)
					$reads_props = $reads_props or prop.reads_props
				} else {
					match Transpile.name_refused(name) {
						Some(reason) => return Err(oops(reason))
						None => {}
					}
					family = Transpile.family_of(cfg, name, name_start)?
					# Inside a <NoHydration>, nothing is ever hydrated: what would only work in the browser is refused.
					if $st.in_region > 0 {
						match Transpile.unhydrated(family, name, tag) {
							Some(reason) => return Err(oops(reason))
							None => {}
						}
					}
					listed = Text.skip_space(src, eq + 2)
					written = { name, tag, optional, form, pairs: Text.at(src, listed) == '[' and Text.at(src, Text.skip_space(src, listed + 1)) == '(', row_key: cfg.row_key == At(name_start) }
					match Transpile.refusal(family, written) {
						Some(reason) => return Err(oops(reason))
						None => {}
					}
					$names = $names.append(name)
					$enhanced = $enhanced or family == Enhanced
					# Where a prop read in its value goes (D-039): an attribute that computes is a computation; a
					# handler is what is around it, and a lambda given as one is an effect's.
					handler =
						match family {
							Handler(_) => Bool.True
							_ => Bool.False
						}
					read = Transpile.read_value(cfg, $st, { name, name_start, eq, form, effect: handler, framed: !handler })?
					$st = read.st
					match read.given {
						Quoted(text) if family == Plain or family == Enhanced => {
							$written = $written.append({ name: if (family == Enhanced) "src" else name, text })
						}
						_ => {}
					}
					given =
						match read.given {
							Quoted(text) if scoped and name == "class" => {
								$classed = Bool.True
								trimmed = Text.trim(text)
								Quoted(if (trimmed != "") "${trimmed} ${scopes}" else scopes)
							}
							# A computed class is the whole attribute, set again when it changes: the file's class goes in it,
							# with `??=` too (left out while empty, it would be a second class beside the file's).
							Braced(b) if scoped and name == "class" => {
								$classed = Bool.True
								Braced({ ..b, code: "Str.concat(${b.code}, ${Text.roc_string(" ${scopes}")})" })
							}
							other => other
						}
					made =
						match Transpile.attribute(family, written, given) {
							Ok(attrs) => attrs
							Err(reason) => return Err(oops(reason))
						}
					$attrs = $attrs.concat(made.map(|attr| Attr(attr)))
				}
			}
		}
		Ok({ st: $st, attrs: $attrs, self_closing: Bool.False, reads_props: $reads_props })
	}

	## An element's attribute with the address of a file of the app's static/ as a release serves it, its
	## content's hash in it (D-281), where the attribute names what the page loads (`Address.loads`) and
	## its value is written in the file (`written`: what each such attribute says).
	hashed : Part, Str, List({ name : Str, text : Str }), List({ key : Str, value : Str }) -> Part
	hashed = |part, tag, written, files|
		match part {
			Attr(Literal(attr)) if Address.loads(tag, written, attr.name) =>
				match written.find_first(|each| each.name == attr.name) {
					Ok(found) => Attr(Literal({ name: attr.name, value: Text.roc_string(if (attr.name.ends_with("srcset")) Address.srcset(files, found.text) else Address.address(files, found.text)) }))
					Err(_) => part
				}
			_ => part
		}

	## `st` with the stylesheet a `<link rel="stylesheet">` names, if the element is one with its address
	## written in it.
	with_sheet : St, Str, List({ name : Str, text : Str }), List({ key : Str, value : Str }), U64 -> St
	with_sheet = |st, tag, written, files, at| {
		value = |name| (written.find_first(|each| each.name == name) ?? { name, text: "" }).text
		rels = Text.lower(value("rel")).split_on(" ")
		if tag == "link" and rels.contains("stylesheet") and !rels.contains("alternate") and !value("href").is_empty() {
			href = if (Address.loads(tag, written, "href")) Address.address(files, value("href")) else value("href")
			{ ..st, sheets: st.sheets.append({ sheet: Linked({ href, media: value("media") }), at }) }
		} else {
			st
		}
	}

	## A component's prop, `name` at `name_start` (its `=` at `eq`): `Prop`, its value as the component
	## takes it (a getter's, D-039, when it takes getters), and whether that reads the props of the
	## view it is in. A component's `key` is a `.map` row's (D-071), when the component is the row's
	## root: rocx's, never a prop (on a list that doesn't change, it says nothing), passed over here
	## and read where its rows are (`read_rows`); on a component that is no row's root, it is refused
	## (`transpile_module`, D-169).
	read_component_prop : Cfg, St, { tag : Str, at : U64, getters : Bool, framed : Bool, name : Str, name_start : U64, eq : U64, optional : Bool, form : Form } -> Try({ st : St, attrs : List(Part), reads_props : Bool }, [Rocx(RocxError), Crash(Str)])
	read_component_prop = |cfg, st, at| {
		src = cfg.src
		name = at.name
		tag = at.tag
		getters = at.getters
		oops = |reason| Transpile.fail(cfg, reason, at.name_start)
		if name.contains("+") {
			return Err(oops(Transpile.combination_refused(name)))
		}
		if !Transpile.is_prop_name(name) {
			return Err(oops("a component's props are Roc field names: ${name}"))
		}
		# `??=` leaves an element's attribute out while its string is empty; a prop is passed as it is.
		if at.optional {
			return Err(oops(if (name == "key") "key is never left out: write key={…}" else "${name} is a prop of <${tag}>, passed as it is: write ${name}={…} (??= leaves an element's attribute out while its string is empty)"))
		}
		if name == "key" {
			if at.form != Braced {
				return Err(oops("key on a component takes {…}: the key of the .map row it is the root of (D-071)"))
			}
			return Ok({ st: { ..st, pos: RocLex.matching(src, at.eq + 1, src.len()) + 1, keyed: st.keyed.append({ tag, at: at.at, key_at: at.name_start }) }, attrs: [], reads_props: Bool.False })
		}
		# Where a prop read in its value goes (D-039): a getter's code is a computation (and so is a
		# pure component's call, `framed`); a platform's component's value is what is around it. A
		# lambda given as an effect's prop (`pick!={|id| …}`) is an effect's.
		effect = name.ends_with("!")
		read = Transpile.read_value(cfg, st, { name, name_start: at.name_start, eq: at.eq, form: at.form, effect, framed: effect or at.framed })?
		var $st = read.st
		var $reads_props = Bool.False
		value =
			match read.given {
				Alone => Transpile.static_prop(getters, name, "Bool.True")
				Quoted(text) => Transpile.static_prop(getters, name, Text.roc_string(text))
				Braced(b) => {
					if b.computed and !effect and !Text.trim_start(b.code).starts_with("|") and !Transpile.is_accessor_name(Text.trim(b.code)) {
						$reads_props = Bool.True
					}
					# A match arm's name given to a component's value prop, or as its accessor prop
					# (`found!={found}`): D-070's check across files.
					if !cfg.arms.is_empty() {
						handed =
							if effect {
								if (cfg.arms.contains(b.written.drop_suffix("!"))) [b.written.drop_suffix("!")] else []
							} else if getters and Getters.is_value(name) {
								Flow.used_in(b.written, cfg.arms)
							} else {
								[]
							}
						for arm_name in handed {
							$st = { ..$st, handed: $st.handed.append({ tag, prop: name, name: arm_name, at: at.name_start }) }
						}
					}
					# An accessor named through a prop (`left!={clock.left!}`, `clock` a getter now: D-039) is
					# called by an accessor of its own, so it follows the prop.
					through_prop = effect and Transpile.is_accessor_name(b.written) and Text.trim(b.code) != b.written
					if (getters and Getters.is_value(name)) "|| ${b.code}" else if (through_prop) "|| (${Text.trim(b.code)})()" else Transpile.accessor_prop(name, b.code)
				}
			}
		Ok({ st: $st, attrs: [Prop({ name, value })], reads_props: $reads_props })
	}

	## What follows an attribute's name and its `??=` (`eq` is where its `=` is, if it has one).
	form_at : List(U8), U64 -> Form
	form_at = |src, eq| {
		value = Text.at(src, eq + 1)
		if Text.at(src, eq) != '=' or eq >= src.len() {
			Alone
		} else if (value == '"' or value == '\'') and eq + 1 < src.len() {
			Quoted
		} else if value == '{' {
			Braced
		} else {
			Unquoted
		}
	}

	## Why a `+` in an attribute's name is refused: a `+` joins the keys of a handler's combination.
	combination_refused : Str -> Str
	combination_refused = |name| "unexpected + in ${name}: a + joins the keys of a combination, as in on:keydown.Shift+Enter"

	## The family of an element's attribute, by its name: an `on:` name read as `handler_name` reads it
	## (or refused as it refuses it); any other name with a `+` refused.
	family_of : Cfg, Str, U64 -> Try(Family, [Rocx(RocxError), Crash(Str)])
	family_of = |cfg, name, name_start|
		if name.starts_with("on:") {
			Ok(Handler(Transpile.handler_name(cfg, name, name_start)?))
		} else if name.contains("+") {
			Err(Transpile.fail(cfg, Transpile.combination_refused(name), name_start))
		} else if name.starts_with("drag:") {
			# `drag:data={…}` (what a drag carries for other pages) and `drag:image={…}` (what it shows): D-055.
			Ok(Drag)
		} else if name.starts_with("enhanced:") {
			# `enhanced:src={…}` (D-125): an `<img>`'s photo, which the server makes smaller copies of.
			Ok(Enhanced)
		} else if name == "transition" or name.starts_with("transition:") {
			# `transition={…}`, `transition:in={…}`, `transition:out={…}`: a Transition the element plays.
			Ok(Transition)
		} else if name == "key" {
			Ok(Key)
		} else if name.starts_with("class:") {
			Ok(Class)
		} else if name.starts_with("style:") {
			Ok(Style)
		} else {
			Ok(Plain)
		}

	## Why an attribute of a family is refused inside a `<NoHydration>`, which the browser never
	## hydrates, if it is: what only works in the browser.
	unhydrated : Family, Str, Str -> [Some(Str), None]
	unhydrated = |family, name, tag| {
		never = "<NoHydration>, which the browser never hydrates"
		match family {
			Handler(_) => Some("${name} is inside ${never}, so this handler would never run: put <${tag}> outside <NoHydration>")
			Key => Some("key is inside ${never}: nothing keeps <${tag}> by it there; drop it, or put <${tag}> outside <NoHydration>")
			Transition => Some("${name} is inside ${never}, so nothing there comes or goes: put <${tag}> outside <NoHydration>")
			Drag => Some("${name} is inside ${never}, so no drag of it starts: put <${tag}> outside <NoHydration>")
			Enhanced | Class | Style | Plain => None
		}
	}

	## The first half of the families' table: why an element's attribute is refused as it is written
	## (its name, its `??=`, what follows its `=`), before its value is read, if it is; each family's
	## rules in the order they are checked.
	refusal : Family, Written -> [Some(Str), None]
	refusal = |family, w| {
		name = w.name
		match family {
			Handler(_) =>
				if w.optional {
					Some("${name} takes {a handler}: write ${name}={…}")
				} else {
					match w.form {
						Alone => Some("${name} needs {a handler}: write ${name}={…}")
						Quoted => Some("${name} needs {a handler}, not a string: a handler is Roc, never script")
						Braced | Unquoted => None
					}
				}
			Drag => {
				image = name == "drag:image"
				if !(name == "drag:data" or image) {
					Some("${name}: write drag:data={[{ type, value }, …]} (what a drag of it carries) or drag:image={id} (the element it shows)")
				} else if w.optional or !(w.form == Braced or (image and w.form == Quoted)) {
					Some(if (image) "drag:image needs an element's id: write drag:image=\"ghost\" or drag:image={id}" else "drag:data needs {a list of { type, value }}: write drag:data={[{ type: \"text/plain\", value: title }]}")
				} else if !image and w.pairs {
					# A list of pairs, as drag:data took before D-216.
					Some("drag:data takes { type, value } records now, as on:drop.data gives them (D-216): write drag:data={[{ type: \"text/plain\", value: title }]}")
				} else {
					None
				}
			}
			Enhanced =>
				if name != "enhanced:src" {
					Some("${name}: write enhanced:src={…}, an <img>'s photo the server makes smaller copies of")
				} else if w.tag != "img" {
					Some("enhanced:src is an <img>'s: <${w.tag}> has no photo to make copies of")
				} else if w.optional or !(w.form == Braced or w.form == Quoted) {
					Some("enhanced:src needs a path of this site: write enhanced:src=\"/images/harbour.jpg\" or enhanced:src={photo}")
				} else {
					None
				}
			Transition =>
				if !(name == "transition" or name == "transition:in" or name == "transition:out" or name == "transition:move") {
					Some("${name}: write transition={…} (both ways), transition:in={…}, transition:out={…} or transition:move={…}")
				} else if w.optional or w.form != Braced {
					Some("${name} needs {a Transition}: write ${name}={Transition.fade}")
				} else {
					None
				}
			# `??=` leaves an attribute out while its string is empty: a key, a class and a style's property
			# are none, and each says what to write.
			Key =>
				if w.optional {
					Some("key is never left out: write key={…}")
				} else if w.form == Alone {
					Some("key needs {a Str}: write key={…}")
				} else {
					None
				}
			Class =>
				if w.optional {
					Some("${name} takes {a Bool}: write ${name}={…}, which has the class while it is true")
				} else {
					match w.form {
						Alone => Some("${name} needs {a Bool}: write ${name}={…}")
						Quoted => Some("${name} needs {a Bool}")
						Braced | Unquoted => None
					}
				}
			Style =>
				if w.optional {
					Some("${name} is left out while its value is empty already: write ${name}={…}")
				} else {
					match w.form {
						Alone => Some("${name} needs {a value}: write ${name}={…}")
						Quoted => Some("${name} needs {a value}; a static one belongs in style=\"…\"")
						Braced | Unquoted => None
					}
				}
			# `on:click={…}` is a component's Roc handler; `onclick="…"` would be a script in an attribute.
			# A `??=` given a string is a value that is always there, given as one that may be left out (a
			# `??=` has its `=`, so it is never alone).
			Plain =>
				if Transpile.caseless_at(name.to_utf8(), "on", 0) {
					Some("inline event handlers (${name}) aren't allowed: in a component, write on:${Text.lower(Text.cut(name.to_utf8(), 2, name.to_utf8().len()))}={…}")
				} else if w.optional and name == "style" {
					# A whole style from data, as `style={…}` would be (`attribute` refuses that).
					Some("style takes a static value, with ??= too: change classes, not styles, with data")
				} else if w.optional and w.form == Quoted {
					Some("${name}??= needs {a Str}; a static value is always there")
				} else if w.form == Alone and Transpile.spelled_out(name) {
					Some("${name} takes its state spelled out, never on its own: write ${name}=\"true\" (D-180)")
				} else {
					None
				}
		}
	}

	## The second half of the families' table: what an element's attribute of each family is, from its
	## value (in braces, in quotes, or none), or why it is refused. A family written a way `refusal`
	## refuses never comes here, as its value is read only after `refusal`.
	attribute : Family, Written, Given -> Try(List(Attr), Str)
	attribute = |family, w, given| {
		name = w.name
		# What `refusal` refuses before the value is read, so never comes: a value in quotes, or none,
		# given to a family that takes neither.
		unwritten = Err("${name} can't be written so")
		match given {
			Braced(b) =>
				match family {
					Handler(h) => Ok([Handler({ event: h.event, takes: h.takes, key: h.key, code: b.code })])
					Drag => Ok([if (name == "drag:data") DragData({ code: b.code, computed: b.computed }) else DragImage({ code: b.code, computed: b.computed })])
					# `Html.enhanced` is an attribute of its own beside the `src`: a part of a row's (D-201), as a
					# skeleton holds it as a slot.
					Enhanced => Ok([if (b.computed) Computed({ name: "src", code: b.code }) else Static({ name: "src", code: b.code }), Enhanced])
					Transition => Ok([Transition({ way: Transpile.transition_way(name), code: b.code, computed: b.computed })])
					# The row's own key, on its root, is read once, as the row is made (D-071).
					Key => Ok([Key({ code: b.code, computed: b.computed and !w.row_key })])
					Class => Ok([Class({ name: name.drop_prefix("class:"), code: b.code, computed: b.computed })])
					Style =>
						if Transpile.is_style_property(name) {
							Ok([Style({ name: name.drop_prefix("style:"), code: b.code, computed: b.computed })])
						} else {
							Err(Transpile.style_name_refused(name))
						}
					Plain =>
						if w.optional {
							Ok([Optional({ name, code: b.code, computed: b.computed })])
						} else if name == "style" {
							Err("style takes a static value: change classes, not styles, with data")
						} else if b.computed {
							Ok([Computed({ name, code: b.code })])
						} else {
							Ok([Static({ name, code: b.code })])
						}
				}
			Quoted(text) =>
				match family {
					Drag => Ok([DragImage({ code: Text.roc_string(text), computed: Bool.False })])
					Enhanced => Ok([Literal({ name: "src", value: Text.roc_string(text) }), Enhanced])
					Key => Ok([Key({ code: Text.roc_string(text), computed: Bool.False })])
					Plain => Ok([Literal({ name, value: Text.roc_string(text) })])
					Handler(_) | Transition | Class | Style => unwritten
				}
			Alone =>
				match family {
					Plain => Ok([Static({ name, code: "Bool.True" })])
					Handler(_) | Drag | Enhanced | Transition | Key | Class | Style => unwritten
				}
		}
	}

	## An attribute's value after its `=` (`form`; `eq` is where the `=` is): nothing, for a name alone;
	## `"…"`, its text with its entities decoded; or `{…}`, its code, read as markup's code is (D-039):
	## `framed`, as a computation's of its own; `effect`, as an effect's, so a lambda there is effectful.
	read_value : Cfg, St, { name : Str, name_start : U64, eq : U64, form : Form, effect : Bool, framed : Bool } -> Try({ st : St, given : Given }, [Rocx(RocxError), Crash(Str)])
	read_value = |cfg, st, at| {
		src = cfg.src
		name = at.name
		oops = |reason| Transpile.fail(cfg, reason, at.name_start)
		vpos = at.eq + 1
		match at.form {
			Alone => Ok({ st: { ..st, pos: at.eq }, given: Alone })
			Quoted => {
				end =
					match Text.index_of_byte(src, Text.at(src, vpos), vpos + 1) {
						Ok(e) => e
						Err(_) => return Err(oops("the value of ${name} is never closed"))
					}
				raw = Text.slice(src, vpos + 1, end)
				if raw.contains('\n') {
					return Err(oops("the value of ${name} can't span lines"))
				}
				text = Transpile.decode_entities(cfg, Str.from_utf8_lossy(raw), at.name_start)?
				Ok({ st: { ..st, pos: end + 1 }, given: Quoted(text) })
			}
			Braced => {
				code_at = Text.skip_space(src, vpos + 1)
				marked = if (at.effect and Text.at(src, code_at) == '|') { ..st, effectful_at: st.effectful_at.append(code_at) } else st
				entered = if (at.framed) Transpile.opened(marked, Bool.False) else marked
				inner = Transpile.read_code(cfg, { ..entered, pos: vpos + 1 }, Bool.True)?
				left = if (at.framed) { ..inner.st, frames: inner.st.frames.drop_last(1) } else inner.st
				after = { ..left, pos: inner.st.pos + 1, holes: left.holes.append({ from: vpos + 1, to: inner.st.pos }) }
				if Text.trim(inner.out) == "" {
					return Err(oops("${name}={} is empty"))
				}
				# An expression that calls nothing named with `!` reads nothing that changes: static.
				Ok({ st: after, given: Braced({ code: inner.out, written: Text.trim(Text.cut(src, vpos + 1, inner.st.pos)), computed: after.effects > st.effects }) })
			}
			Unquoted => Err(oops("${name}= needs \"a value\" or {an expression}: unquoted values aren't allowed"))
		}
	}

	## A record spread on a component (`<Base {...rest} size={3} />`, D-052): what JSX's spread is, and
	## Solid's `merge` is to a props object, the fields of a record passed on as they are, so a record
	## of getters (a view's `|props|`, or the `..rest` of its pattern: Solid's `omit`) stays live in the
	## component given it. Where rocx knows the record's fields (the view's props are annotated), each
	## is written out (`label: rest.label`), so attributes may add or replace some (the last of each
	## wins, as in JSX); else it is Roc's record update, `{ ..rest, size: || 3 }`, and the component's
	## props must be the record's type. `pos` is at the `{`.
	read_spread : Cfg, St, Str, Bool, U64 -> Try({ st : St, attrs : List(Part) }, [Rocx(RocxError), Crash(Str)])
	read_spread = |cfg, st, tag, getters, pos| {
		src = cfg.src
		close = RocLex.matching(src, pos, src.len())
		if close >= src.len() {
			return Err(Transpile.fail(cfg, "this { is never closed", pos))
		}
		expr = Text.trim(Text.cut(src, pos + 4, close))
		if !Transpile.is_record_name(expr) {
			return Err(Transpile.fail(cfg, "spread a record by its name: {...rest} (a view's |{ kind, ..rest }|, or |props|)", pos))
		}
		if !getters {
			return Err(Transpile.fail(cfg, "<${tag}> takes its props as they are written: {...${expr}} passes a component's getters on, to a component written in rocx (view!)", pos))
		}
		fields =
			match Transpile.view_at(cfg, pos) {
				Ok(view) if view.record == Some(expr) => view.all
				_ => []
			}
		attrs = if (fields.is_empty()) [Spread(expr)] else fields.map(|field| Prop({ name: field, value: "${expr}.${field}" }))
		Ok({ st: { ..st, pos: close + 1 }, attrs })
	}

	## `/^[a-z_][A-Za-z0-9_]*(\.[a-z_][A-Za-z0-9_]*)*$/`: a record by its name (`rest`, `card.props`).
	is_record_name : Str -> Bool
	is_record_name = |name|
		!name.is_empty() and name.split_on(".").all(
			|part| {
				bytes = part.to_utf8()
				first = Text.at(bytes, 0)
				!bytes.is_empty() and (Text.is_lower(first) or first == '_') and bytes.all(Transpile.is_alnum_under)
			},
		)

	## A component's fields, a spread's among them (D-052): of two of a name, the last, as JSX's spread
	## and Solid's `merge` have it; a spread rocx doesn't know the fields of (`..rest`) first, as Roc's
	## record update writes it. Two of those can't be merged: Roc has no record made of two.
	merged : Cfg, List(Part), Str, U64 -> Try(List(Part), [Rocx(RocxError), Crash(Str)])
	merged = |cfg, fields, tag, start| {
		name_of = |part|
			match part {
				Prop(prop) => prop.name
				_ => ""
			}
		updates = fields.keep_if(Transpile.is_spread)
		if updates.len() > 1 {
			return Err(Transpile.fail(cfg, "<${tag}> is given two records whose fields rocx doesn't know, which Roc can't merge: spread one, and give the other's fields as attributes", start))
		}
		var $kept = []
		var $i = 0
		for part in fields {
			name = name_of(part)
			later = name != "" and fields.drop_first($i + 1).any(|other| name_of(other) == name)
			if !later {
				$kept = $kept.append(part)
			}
			$i = $i + 1
		}
		Ok(updates.concat($kept.drop_if(Transpile.is_spread)))
	}

	## `on:input.value` → the event (`input`) and what its handler is given (`value`; "" for nothing).
	## `on:viewport` is the runtime's own event, once the element shows and each time it scrolls or
	## changes size; so are `on:inview`, whether any of it is on the screen, and `on:passing`, how far
	## it has gone through the screen as the page scrolls (D-198) (`on:frame` is gone: frames are `on_frame!`, a hook, D-183); `on:keydown.ArrowUp` (a key's
	## name: capitalised, or one letter or digit; `.Space` for the space bar) runs its handler for that
	## key only, with no modifier key held; `on:keydown.Shift+Enter`, with exactly those held (`Shift`,
	## `Ctrl`, `Alt`, `Meta`, and `Mod`: ⌘ on macOS, Ctrl elsewhere), each once, before the key.
	handler_name : Cfg, Str, U64 -> Try({ event : Str, takes : Str, key : [Some(Str), None] }, [Rocx(RocxError), Crash(Str)])
	handler_name = |cfg, attr, name_start| {
		bytes = attr.to_utf8()
		event_end = Text.run_end(bytes, 3, Text.is_lower)
		parsed =
			if !attr.starts_with("on:") or event_end == 3 {
				None
			} else if event_end == bytes.len() {
				Some({ event: Text.cut(bytes, 3, event_end), takes: "" })
			} else if Text.at(bytes, event_end) == '.' and event_end + 1 < bytes.len() and Text.run_end(bytes, event_end + 1, |b| Text.is_alnum(b) or b == '+') == bytes.len() {
				Some({ event: Text.cut(bytes, 3, event_end), takes: Text.cut(bytes, event_end + 1, bytes.len()) })
			} else {
				None
			}
		match parsed {
			None => Err(Transpile.fail(cfg, "${attr}: write on:event={a handler}, e.g. on:click={save!}", name_start))
			Some({ event, takes }) =>
				if event == "frame" or takes == "ms" {
					Err(Transpile.fail(cfg, "${attr} is gone (D-183): frames are a hook in the component's body, on_frame!(|ms| …) for as long as it lives, or create_effect!(moving!, |on| if on { on_frame!(|ms| …) }) while moving!() is true (import pf.Solid exposing [create_effect!, on_frame!])", name_start))
				} else if event == "viewport" {
					if (takes != "") Err(Transpile.fail(cfg, "${attr}: write on:viewport={|view| …}, which gets what of the element shows (an Html.Viewport)", name_start)) else Ok({ event, takes, key: None })
				} else if event == "inview" {
					if (takes != "") Err(Transpile.fail(cfg, "${attr}: write on:inview={|shown| …}, which gets whether any of the element is on the screen (a Bool)", name_start)) else Ok({ event, takes, key: None })
				} else if event == "passing" {
					if (takes != "") Err(Transpile.fail(cfg, "${attr}: write on:passing={|passing| …}, which gets how far the element has gone through the screen (an Html.Passing)", name_start)) else Ok({ event, takes, key: None })
				} else if takes == "key" {
					Err(Transpile.fail(cfg, "${attr}: write on:${event}.keys={|keys| …}, which gets the key (keys.key) and the modifier keys held", name_start))
				} else if takes == "visible" and event != "visibilitychange" {
					Err(Transpile.fail(cfg, "${attr}: .visible goes with on:visibilitychange (on <Document>), which says whether the page shows", name_start))
				} else if takes == "turn" and event != "wheel" {
					Err(Transpile.fail(cfg, "${attr}: .turn goes with on:wheel, which says how far the wheel turned over the element", name_start))
				} else if (takes == "data" or takes == "files") and event != "drop" and event != "paste" and !(takes == "files" and (event == "change" or event == "input")) {
					Err(Transpile.fail(cfg, "${attr}: .${takes} goes with on:drop or on:paste${if (takes == "files") ", or a file input's on:change" else ""}, which carry it", name_start))
				} else if Transpile.handler_fn(takes) != None {
					Ok({ event, takes, key: None })
				} else {
					# A key's name, after the modifier keys held with it: `Mod+Shift+K`.
					parts = takes.split_on("+")
					held = parts.take_first(parts.len() - 1)
					key = parts.get(parts.len() - 1) ?? ""
					t = key.to_utf8()
					named_key = !t.is_empty() and ((Text.is_upper(Text.at(t, 0)) and t.all(Text.is_alnum)) or (t.len() == 1 and (Text.is_lower(Text.at(t, 0)) or Text.is_digit(Text.at(t, 0)))))
					modifiers = ["Shift", "Ctrl", "Alt", "Meta", "Mod"]
					unknown = held.keep_if(|name| !modifiers.contains(name))
					if !named_key {
						Err(Transpile.fail(cfg, "${attr}: a handler takes .value, .checked, .keys, .point, .turn, .visible, .data or .files, a key's name (.Enter, .ArrowUp, .w) after any modifier keys (.Shift+Enter, .Mod+K), or .prevent, not .${takes}", name_start))
					} else if event != "keydown" and event != "keyup" {
						Err(Transpile.fail(cfg, "${attr}: a key's name goes with on:keydown or on:keyup", name_start))
					} else if !unknown.is_empty() {
						Err(Transpile.fail(cfg, "${attr}: ${Str.join_with(unknown, ", ")} isn't a modifier key: the keys held are Shift, Ctrl, Alt, Meta and Mod (⌘ on macOS, Ctrl elsewhere), before the key", name_start))
					} else if held.any(|name| held.count_if(|other| other == name) > 1) {
						Err(Transpile.fail(cfg, "${attr}: each modifier key goes in once", name_start))
					} else if held.contains("Mod") and (held.contains("Ctrl") or held.contains("Meta")) {
						Err(Transpile.fail(cfg, "${attr}: Mod is ⌘ on macOS and Ctrl elsewhere, so it goes with Shift and Alt, not Ctrl or Meta", name_start))
					} else {
						Ok({ event, takes, key: Some(Str.join_with(held.append(if (key == "Space") " " else key), "+")) })
					}
				}
		}
	}

	## Whitespace in a tag, as newlines (spaces between attributes become the comma).
	read_whitespace : List(U8), U64 -> { pos : U64, lines : List(Part) }
	read_whitespace = |src, start| {
		var $pos = start
		var $lines = []
		var $n = Text.space_at(src, $pos)
		while $n > 0 {
			if Text.at(src, $pos) == '\n' {
				$lines = $lines.append(Line(Transpile.indent_at(src, $pos + 1)))
			}
			$pos = $pos + $n
			$n = Text.space_at(src, $pos)
		}
		{ pos: $pos, lines: $lines }
	}

	## Children up to `</name>` (`</>` for a fragment): items for a Roc list.
	read_children : Cfg, St, Str, U64 -> Try({ st : St, parts : List(Part) }, [Rocx(RocxError), Crash(Str)])
	read_children = |cfg, st0, tag, opened_at| {
		src = cfg.src
		var $st = st0
		var $parts = []
		# The source of the text so far (from `text_start`), and what it says: comments in it say nothing
		# but their line breaks, so the whitespace around one is a single run.
		var $has_text = Bool.False
		var $said = []
		var $text_start = st0.pos
		var $going = Bool.True
		while $going {
			pos = $st.pos
			if pos >= src.len() {
				return Err(Transpile.fail(cfg, "<${tag}> is never closed", opened_at))
			}
			c = Text.at(src, pos)
			# The text so far, as items: on the first line that has some, so output lines stay source lines.
			# `last`: the closing tag follows, so trailing whitespace goes.
			flushed = |last| {
				if !$has_text {
					return Ok($parts)
				}
				first = $parts.all(Transpile.is_line)
				said = Str.from_utf8_lossy($said)
				kept = if ($st.preformatted > 0) said else Transpile.collapse_whitespace(said, first, last)
				content = Transpile.decode_entities(cfg, kept, $text_start)?
				text_lines = Text.cut(src, $text_start, pos).split_on("\n")
				home = text_lines.find_first_index(|line| Text.trim(line) != "") ?? 0
				var $out = $parts
				var $at = $text_start
				var $i = 0
				for line in text_lines {
					if $i > 0 {
						$out = $out.append(Line(Transpile.indent_at(src, $at)))
					}
					if $i == home and content != "" {
						$out = $out.append(Child({ code: "Html.text(${Text.roc_string(content)})", kind: Skeleton }))
					}
					$at = $at + line.to_utf8().len() + 1
					$i = $i + 1
				}
				Ok($out)
			}
			if Text.starts_with_at(src, "</".to_utf8(), pos) {
				$parts = flushed(Bool.True)?
				end =
					match Text.index_of_byte(src, '>', pos) {
						Ok(e) => e
						Err(_) => return Err(Transpile.fail(cfg, "this closing tag is never closed", pos))
					}
				closing = Text.trim(Text.cut(src, pos + 2, end))
				if closing != tag {
					reason = if (tag != "") "<${tag}> is closed by </${closing}>" else "<> is closed by </${closing}>"
					return Err(Transpile.fail(cfg, reason, pos))
				}
				return Ok({ st: { ..$st, pos: end + 1 }, parts: $parts })
			}
			comment =
				if Text.starts_with_at(src, "<!--".to_utf8(), pos) {
					Some({ closer: "-->", unclosed: "this comment is never closed" })
				} else if Text.starts_with_at(src, "{#".to_utf8(), pos) {
					Some({ closer: "}", unclosed: "this {# comment} is never closed" })
				} else {
					None
				}
			match comment {
				Some(cm) => {
					closer = cm.closer.to_utf8()
					end =
						match Text.index_of(src, closer, pos) {
							Ok(e) => e + closer.len()
							Err(_) => return Err(Transpile.fail(cfg, cm.unclosed, pos))
						}
					if !$has_text {
						$text_start = pos
						$has_text = Bool.True
					}
					$said = $said.concat(List.repeat('\n', Text.newlines(src, pos, end)))
					$st = { ..$st, pos: end }
				}
				None =>
					if c == '<' {
						if !Transpile.markup_starts(src, pos, "") {
							return Err(Transpile.fail(cfg, "a < in text starts a tag: write &lt; or {\"<\"}", pos))
						}
						$parts = flushed(Bool.False)?
						$has_text = Bool.False
						$said = []
						markup = Transpile.read_markup(cfg, $st)?
						$parts = $parts.append(Child({ code: markup.out, kind: markup.kind }))
						$st = markup.st
						$text_start = $st.pos
					} else if c == '{' {
						$parts = flushed(Bool.False)?
						$has_text = Bool.False
						$said = []
						# What a hole holds is its own: none of a row's elements (`Cfg`'s `row_parts`).
						hole = Transpile.read_hole({ ..cfg, row_parts: Bool.False }, $st)?
						$parts = $parts.concat(hole.parts)
						$st = hole.st
						$text_start = $st.pos
					} else if c == '}' {
						return Err(Transpile.fail(cfg, "a } in text: write {\"}\"}", pos))
					} else if c == '>' {
						return Err(Transpile.fail(cfg, "a > in text: write &gt; or {\">\"}", pos))
					} else {
						if !$has_text {
							$text_start = pos
							$has_text = Bool.True
						}
						run = Text.run_end(src, pos, |b| b != '<' and b != '{' and b != '}' and b != '>')
						stop = if (run == pos) pos + 1 else run
						$said = $said.concat(Text.slice(src, pos, stop))
						$st = { ..$st, pos: stop }
					}
			}
		}
		Ok({ st: $st, parts: $parts })
	}

	## Whether an attribute takes its state spelled out (`"true"`, `"false"`, `"mixed"`), never a
	## `Bool` (D-180): an `aria-*` one, and the enumerated ones Solid's lint names (`draggable`,
	## `spellcheck`, `contenteditable`, `translate`). Solid's `false` leaves an attribute out and its
	## `true` writes it empty, which for these is another state than the one meant.
	spelled_out : Str -> Bool
	spelled_out = |name| {
		lower = Text.lower(name)
		lower.starts_with("aria-") or ["draggable", "spellcheck", "contenteditable", "translate"].contains(lower)
	}

	## An attribute's value as rocx writes it (`Html.attr`'s): as it is, or through `Html.token` for
	## one that takes its state spelled out, so a `Bool` there is a compile error at its line.
	attribute_value : Str, Str -> Str
	attribute_value = |name, expr| if (Transpile.spelled_out(name)) "Html.token(${expr})" else expr

	## `{x}` or `{...list}` among children.
	read_hole : Cfg, St -> Try({ st : St, parts : List(Part) }, [Rocx(RocxError), Crash(Str)])
	read_hole = |cfg, st0| {
		src = cfg.src
		start = st0.pos
		# D-070 made `{=x}` the same hole as `{x}`; D-169 dropped it.
		if Text.at(src, start + 1) == '=' {
			return Err(Transpile.fail(cfg, "{=…} is gone: write {…}, the same hole (D-070, D-169)", start))
		}
		kind =
			if Text.starts_with_at(src, "...".to_utf8(), start + 1) {
				{ name: "list", skip: 3 }
			} else {
				{ name: "text", skip: 0 }
			}
		# A hole is a computation of its own, or markup made where it is: either way, a prop read in it is
		# read there (D-039). A function child (`{|post!, index!| …}`) is an effect's lambda.
		code_at = Text.skip_space(src, start + 1 + kind.skip)
		marked = if (kind.name == "text" and Text.at(src, code_at) == '|') { ..st0, effectful_at: st0.effectful_at.append(code_at) } else st0
		inner = Transpile.read_code(cfg, Transpile.opened({ ..marked, pos: start + 1 + kind.skip }, Bool.False), Bool.True)?
		# A `.map`'s rows' outermost markup, where a component's key is its row's (D-071, D-169).
		roots =
			if kind.name == "list" {
				in_hole = inner.st.spans.keep_if(|span| span.from >= code_at and span.to <= inner.st.pos).map(|span| { from: span.from, to: span.to })
				match Flow.mapped(src, code_at, inner.st.pos, in_hole) {
					Ok(mapped) => Flow.roots(src, mapped.body, in_hole)
					Err(NotMapped) => []
				}
			} else {
				[]
			}
		sheets = if (Text.trim(inner.out) == "Styles.style") inner.st.sheets.append({ sheet: Own, at: start }) else inner.st.sheets
		st1 = { ..inner.st, sheets, pos: inner.st.pos + 1, frames: inner.st.frames.drop_last(1), rows: inner.st.rows.concat(roots), holes: inner.st.holes.append({ from: start + 1 + kind.skip, to: inner.st.pos }) }
		expr = inner.out
		trimmed = Text.trim(expr)
		if trimmed == "" {
			return Err(Transpile.fail(cfg, "this {} is empty", start))
		}
		# A function where a child goes is a component's function child (`{|post, index!| …}`).
		if kind.name == "text" and trimmed.starts_with("|") {
			return Ok({ st: st1, parts: [Fn(expr)] })
		}
		# A list whose `.map` reads a list that changes: its rows, kept by key (D-071).
		if kind.name == "list" and st1.effects > st0.effects {
			listed = inner.st.spans.keep_if(|span| span.from >= code_at and span.to <= inner.st.pos).map(|span| { from: span.from, to: span.to })
			match Transpile.read_rows(cfg, Transpile.opened({ ..marked, pos: code_at, rows: marked.rows.concat(roots) }, Bool.False), code_at, inner.st.pos, listed)? {
				Rowed(done) => return Ok({ st: { ..done.st, pos: inner.st.pos + 1, frames: done.st.frames.drop_last(1) }, parts: [Child({ code: done.out, kind: Kept })] })
				Plain => {}
			}
		}
		# An `if` or a `match` that reads what changes: its branch's part (D-070); an `if` with no `else`,
		# its empty one.
		if kind.name != "list" and (st1.effects > st0.effects or Flow.starts_with_word(src, { from: code_at, to: inner.st.pos }, "if")) {
			spans = inner.st.spans.keep_if(|span| span.from >= code_at and span.to <= inner.st.pos).map(|span| { from: span.from, to: span.to })
			flowed = Transpile.read_flow(cfg, Transpile.opened({ ..marked, pos: code_at }, Bool.False), start + 1 + kind.skip, inner.st.pos, spans)?
			match flowed {
				Flowed(done) => return Ok({ st: { ..done.st, pos: inner.st.pos + 1, frames: done.st.frames.drop_last(1) }, parts: [Child({ code: done.out, kind: done.kind })] })
				Plain => {}
			}
		}
		# A hole that calls something named with `!` is a computation; one that calls nothing so named
		# can't change after its component ran, as in Solid: static, written once. `{x}` is text, a
		# number or markup, as the compiler finds `x`'s type (`Html.hole`, D-070); `{...x}` a list of
		# markup.
		out =
			if kind.name == "list" {
				if (st1.effects > st0.effects) "Html.list_of(|| ${expr})" else "Html.join(${expr})"
			} else if st1.effects > st0.effects {
				"Html.hole_of(|| Html.hole(${expr}))"
			} else {
				"Html.shown(${expr})"
			}
		Ok({ st: st1, parts: [Child({ code: out, kind: Kept })] })
	}

	## D-070: a hole whose code is an `if` (its `else if`s too) or a `match`, whose conditions or
	## value read what changes, is the part its branch makes (`Html.branched`, as Solid's `<Show>` and
	## `<Switch>`): made when it holds, once, as a component is, and made again only when another
	## branch does, not each time what the conditions read changes. Each branch is a hole of its own,
	## so what it reads itself still follows. A `match` arm's names are getters (D-039's, read where
	## the arm's code reads them), so the arm stays while its value changes. `Plain` for any other
	## hole, and for one whose conditions read nothing that changes (run once, as before).
	read_flow : Cfg, St, U64, U64, List(Flow.Piece) -> Try([Flowed({ st : St, out : Str, kind : Made }), Plain], [Rocx(RocxError), Crash(Str)])
	read_flow = |cfg, st0, from, to, spans|
		match Flow.chain(cfg.src, from, to, spans) {
			Ok(chain) => Transpile.read_chain(cfg, st0, from, to, chain, spans)
			Err(NotFlow) =>
				match Flow.arms(cfg.src, from, to, spans) {
					Ok(found) => Transpile.read_arms(cfg, st0, from, to, found, spans)
					Err(NotFlow) => Ok(Plain)
				}
		}

	## The view whose body `pos` is in (D-039): the innermost, a match arm's (D-070) inside its component's.
	view_at : Cfg, U64 -> Try(Getters.View, [NotFound])
	view_at = |cfg, pos|
		cfg.getters.fold(
			Err(NotFound),
			|found, view|
				if view.from <= pos and pos < view.to {
					match found {
						Ok(outer) if outer.from > view.from => found
						_ => Ok(view)
					}
				} else {
					found
				},
		)

	## Whether a piece is a string literal and nothing else (`"settled"`, `"${n} left"`).
	is_text_literal : List(U8), Flow.Piece -> Bool
	is_text_literal = |src, piece| {
		at = Text.skip_space(src, piece.from)
		at < piece.to and Text.at(src, at) == '"' and Text.is_blank(Text.cut(src, RocLex.string_end(src, at, piece.to), piece.to))
	}

	## A piece of a hole's code read on its own: what it is, and whether it reads what changes.
	read_piece : Cfg, St, Flow.Piece -> Try({ st : St, out : Str, reads : Bool }, [Rocx(RocxError), Crash(Str)])
	read_piece = |cfg, st, piece| {
		read = Transpile.read_code({ ..cfg, src: Text.slice(cfg.src, 0, piece.to) }, { ..st, pos: piece.from }, Bool.False)?
		Ok({ st: { ..read.st, pos: piece.to }, out: read.out, reads: read.st.effects > st.effects })
	}

	## A branch: a hole of its own (`Html.hole_of`, or `Html.hole` when it reads nothing that
	## changes), or, when it is an `if` or a `match` of its own that reads, that one's part.
	read_branch : Cfg, St, Flow.Piece, List(Flow.Piece) -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_branch = |cfg, st, piece, spans| {
		read = Transpile.read_piece(cfg, st, piece)?
		if read.reads {
			inside = spans.keep_if(|span| span.from >= piece.from and span.to <= piece.to)
			match Transpile.read_flow(cfg, st, piece.from, piece.to, inside)? {
				Flowed(done) => return Ok({ st: { ..done.st, pos: piece.to }, out: done.out })
				Plain => {}
			}
		}
		Ok({ st: read.st, out: if (read.reads) "Html.hole_of(|| Html.hole(${read.out}))" else "Html.shown(${read.out})" })
	}

	## The source's line ends from `from` up to `to`, as they are, and then the indentation of the
	## line `to` is on: what keeps a piece's lines, and where they start, when what is between pieces
	## is written otherwise (a line at a definition's place would read as one).
	newlines_in : List(U8), U64, U64 -> Str
	newlines_in = |src, from, to| {
		count = Text.newlines(src, from, to)
		if count == 0 {
			""
		} else {
			start = Text.line_start(src, to)
			"\n".repeat(count).concat(Text.cut(src, start, Text.run_end(src, start, |c| c == ' ' or c == '\t')))
		}
	}

	## Code on one line, written again where it isn't (a condition in the part's case): not when it
	## has a comment, which would hide what follows.
	one_line : Str -> Try(Str, [HasComment])
	one_line = |code| if (code.contains("#")) Err(HasComment) else Ok(code.replace_each("\n", " "))

	read_chain : Cfg, St, U64, U64, Flow.Chain, List(Flow.Piece) -> Try([Flowed({ st : St, out : Str, kind : Made }), Plain], [Rocx(RocxError), Crash(Str)])
	read_chain = |cfg, st0, from, to, chain, spans| {
		src = cfg.src
		# Text in each branch (`"refreshing"`, `"settled"`): a text hole, patched, as before.
		literal =
			match chain.otherwise {
				Else(piece) => chain.branches.map(|branch| branch.body).append(piece).all(|each| Transpile.is_text_literal(src, each))
				NoElse => Bool.False
			}
		if literal {
			return Ok(Plain)
		}
		var $st = st0
		var $reads = Bool.False
		# Whether the conditions go on one line, for the part's case (a comment in one doesn't).
		var $cased = Bool.True
		var $case = ""
		var $made = ""
		var $at = from
		var $index = 0.U64
		for branch in chain.branches {
			read = Transpile.read_piece(cfg, $st, branch.condition)?
			$st = read.st
			$reads = $reads or read.reads
			condition = if (branch.parens) read.out else "(${read.out})"
			match Transpile.one_line(condition) {
				Ok(line) => {
					$case = $case.concat("if ${line} \"${$index.to_str()}\" else ")
				}
				Err(_) => {
					$cased = Bool.False
				}
			}
			body = Transpile.read_branch(cfg, $st, branch.body, spans)?
			$st = body.st
			$made = $made.concat(Transpile.newlines_in(src, $at, branch.condition.from)).concat("if ${condition} ").concat(Transpile.newlines_in(src, branch.condition.to, branch.body.from)).concat(body.out).concat(" else ")
			$at = branch.body.to
			$index = $index + 1
		}
		match chain.otherwise {
			Else(piece) => {
				# Run once, or not on one line: the hole as it is written.
				if !$reads or !$cased {
					return Ok(Plain)
				}
				last = Transpile.read_branch(cfg, $st, piece, spans)?
				made = $made.concat(Transpile.newlines_in(src, $at, piece.from)).concat(last.out).concat(Transpile.newlines_in(src, piece.to, to))
				case = $case.concat("\"${$index.to_str()}\"")
				Ok(Flowed({ st: last.st, out: "Html.branched(|| Ok(${case}), || ${made})", kind: Kept }))
			}
			NoElse => {
				# No `else`, in a hole: nothing shows otherwise. Each branch is a hole, so an empty one fits
				# whatever the branches show.
				made = $made.concat("Html.empty()").concat(Transpile.newlines_in(src, $at, to))
				if !$reads {
					# Its branches' holes, or nothing: either may be what shows.
					Ok(Flowed({ st: $st, out: "(${made})", kind: Either }))
				} else if !$cased {
					Ok(Flowed({ st: $st, out: "Html.hole_of(|| ${made})", kind: Kept }))
				} else {
					case = $case.concat("\"${$index.to_str()}\"")
					Ok(Flowed({ st: $st, out: "Html.branched(|| Ok(${case}), || ${made})", kind: Kept }))
				}
			}
		}
	}

	read_arms : Cfg, St, U64, U64, Flow.Arms, List(Flow.Piece) -> Try([Flowed({ st : St, out : Str, kind : Made }), Plain], [Rocx(RocxError), Crash(Str)])
	read_arms = |cfg, st0, from, to, found, spans| {
		src = cfg.src
		if found.arms.all(|arm| Transpile.is_text_literal(src, arm.body)) {
			return Ok(Plain)
		}
		read = Transpile.read_piece(cfg, st0, found.value)?
		value =
			match Transpile.one_line(read.out) {
				Ok(line) if read.reads => line
				_ => return Ok(Plain)
			}
		var $st = read.st
		var $cases = []
		var $made = Transpile.newlines_in(src, from, found.value.from).concat("match ${read.out}")
		var $at = found.value.to
		var $index = 0.U64
		for arm in found.arms {
			pattern_text = Text.trim(Text.cut(src, arm.pattern.from, arm.pattern.to))
			names = Flow.bound_names(pattern_text)
			(guard, guard_names) =
				match arm.guard {
					Guard(piece) => {
						g = Transpile.read_piece(cfg, $st, piece)?
						$st = g.st
						match Transpile.one_line(g.out) {
							Ok(line) => (" if ${line}", Flow.used_in(Text.cut(src, piece.from, piece.to), names))
							Err(_) => return Ok(Plain)
						}
					}
					NoGuard => ("", [])
				}
			pattern = Transpile.one_line(Flow.keeping(pattern_text, guard_names)) ?? return Ok(Plain)
			$cases = $cases.append("${pattern}${guard} => \"${$index.to_str()}\"")
			# The arm's code, its names read through getters, as a component's props are (D-039).
			# Inside a component, its own props are still read through theirs.
			view =
				match Transpile.view_at(cfg, arm.body.from) {
					Ok(outer) => { ..outer, from: arm.body.from, to: arm.body.to, props: outer.props.keep_if(|prop| !names.contains(prop)).concat(names) }
					Err(_) => { from: arm.body.from, to: arm.body.to, props: names, record: None, fields: [], all: [], component: "" }
				}
			body = Transpile.read_branch({ ..cfg, getters: cfg.getters.append(view), arms: cfg.arms.concat(names) }, $st, arm.body, spans)?
			# The arm's names its code reads, through their getters or by name (`found!`).
			read_here = body.st.read.drop_first($st.read.len())
			$st = body.st
			used = names.keep_if(|name| read_here.contains(name))
			irrefutable = Text.trim(Flow.keeping(pattern_text, [])) == "_" and guard == ""
			getters = used.map(
				|name| {
					binding = Transpile.one_line(Flow.keeping(pattern_text, guard_names.append(name))) ?? pattern
					gone = if (irrefutable) "" else ", _ => Html.unmatched!(\"${name} is read after its match arm stopped matching\")"
					"|| match ${value} { ${binding}${guard} => ${name}${gone} }"
				},
			)
			code = if (used.is_empty()) body.out else "(|${Str.join_with(used.map(|name| "${name}!"), ", ")}| ${body.out})(${Str.join_with(getters, ", ")})"
			between = Transpile.newlines_in(src, $at, arm.pattern.from)
			separator = if ($index > 0 and between == "") ", " else ""
			$made = $made.concat(if ($index == 0) " {" else "").concat(separator).concat(between).concat("${pattern}${guard} => ").concat(Transpile.newlines_in(src, arm.pattern.from, arm.body.from)).concat(code)
			$at = arm.body.to
			$index = $index + 1
		}
		made = $made.concat(Transpile.newlines_in(src, $at, to)).concat(" }")
		case = "match ${value} { ${Str.join_with($cases, ", ")} }"
		Ok(Flowed({ st: $st, out: "Html.branched(|| Ok(${case}), || ${made})", kind: Kept }))
	}

	## D-071: a hole's `.map` whose list reads what changes (`{...todos!().map(|todo| <li
	## key={todo.id}>…</li>)}`) is its rows, kept as Solid 2.0's `<For>` keeps them: `Html.rows!`, a
	## row per key, or, keyed by the index (`.map_with_index(|name, i| <li key={i}>…`), `Html.rows_at!`,
	## a row per position. Roc's values have no identity, so the row's root says its key. The row's
	## name and its index's are getters, as a match arm's are (D-070): a row stays while its item
	## changes, and reads the newest. `Plain` for any other hole, and for a `.map` whose list reads
	## nothing that changes (made once, as before).
	read_rows : Cfg, St, U64, U64, List(Flow.Piece) -> Try([Rowed({ st : St, out : Str }), Plain], [Rocx(RocxError), Crash(Str)])
	read_rows = |cfg, st0, from, to, spans| {
		src = cfg.src
		found =
			match Flow.mapped(src, from, to, spans) {
				Ok(mapped) => mapped
				Err(NotMapped) => return Ok(Plain)
			}
		list = Transpile.read_piece(cfg, st0, found.list)?
		# Inside a <NoHydration>, nothing is kept: the list as it is.
		if !list.reads or st0.in_region > 0 {
			return Ok(Plain)
		}
		index_name =
			match found.index {
				Index(name) => name
				NoIndex => ""
			}
		inside = spans.keep_if(|span| span.from >= found.body.from and span.to <= found.body.to)
		way = "give the row's root its key, as in <li key={${found.item}.id}> (where the row is an if, each branch's), or, for a row per position, write .map_with_index(|${found.item}, i| …) and key={i}"
		root =
			match Flow.root(src, found.body, inside) {
				Ok(r) => r
				Err(NoRoot) => return Err(Transpile.fail(cfg, "a list that changes is a row per key, and this row has no markup to say its key: make it an element or a component (a <li> around it, say), and ${way}", Text.skip_space(src, found.body.from)))
			}
		key =
			match root.key {
				Key(k) => k
				NoKey => return Err(Transpile.fail(cfg, "a list that changes is a row per key, kept as the list changes, and Roc's values have no identity: ${way}", root.at))
			}
		key_text = Text.trim(Text.cut(src, key.code.from, key.code.to))
		by_position = index_name != "" and key_text == index_name
		if !by_position and index_name != "" and !Flow.used_in(key_text, [index_name]).is_empty() {
			return Err(Transpile.fail(cfg, "a key made from the index is a row per position: write key={${index_name}} alone", key.name_at))
		}
		# The row's names, getters: its item's, and, in a row per key, its index's, which changes as the row
		# moves (a row per position's is its position: a value).
		names = [found.item].concat(if (index_name == "" or by_position) [] else [index_name])
		# The key, the row's item a value in it (`|todo| todo.id`).
		keyed = Transpile.read_piece(cfg, list.st, key.code)?
		key_line =
			match Transpile.one_line(keyed.out) {
				Ok(line) => line
				Err(_) => return Err(Transpile.fail(cfg, "a row's key is one line", key.name_at))
			}
		# The row, its names getters (a component's key is passed over where it is read: the row's).
		view =
			match Transpile.view_at(cfg, found.body.from) {
				Ok(outer) => { ..outer, from: found.body.from, to: found.body.to, props: outer.props.keep_if(|prop| !names.contains(prop)).concat(names) }
				Err(_) => { from: found.body.from, to: found.body.to, props: names, record: None, fields: [], all: [], component: "" }
			}
		# The row's own elements read with their parts marked (D-201), unless the file has the marks'
		# bytes itself.
		marking = !Text.slice(src, found.body.from, found.body.to).any(|b| b >= 1 and b <= 4)
		marked = Transpile.read_piece({ ..cfg, getters: cfg.getters.append(view), arms: cfg.arms.concat(names), row_key: At(key.name_at), row_parts: marking }, keyed.st, found.body)?
		body = { ..marked, out: Transpile.unmarked(marked.out) }
		# A name the row doesn't read (`_`, `_item`, or one never read: its getter not called, nor named
		# with its `!`) is `_`. A row per position's index is a value, and its key (`key={i}`): read.
		read_here = marked.st.read.drop_first(keyed.st.read.len())
		param = |name| if (name == "" or name.starts_with("_") or !read_here.contains(name)) "_" else "${name}!"
		item_param = param(found.item)
		index_param = if (by_position) index_name else param(index_name)
		head =
			if by_position {
				"Html.rows_at!(|| ${list.out}, |${item_param}, ${index_param}|"
			} else {
				"Html.rows!(|| ${list.out}, |${found.item}| ${key_line}, |${item_param}, ${index_param}|"
			}
		# The row a template (D-084), named by its module and how many `.map`s come before it there
		# (which formatting doesn't change, as it does where in the file it is). A template is one
		# skeleton for every row: a row whose value isn't markup written in the file (an `if` or a
		# `match`, as the row or as a block's last expression) may be one shape or another, row by row,
		# and is built node by node (`Flow.fixed_shape`).
		site = Text.roc_string("${cfg.module_path}:${Transpile.maps_before(src, found.list.from).to_str()}")
		# A row whose root is an element is written with its parts apart from its markup (D-201,
		# `row_template`): where the runtime has the site's skeleton, Roc then makes a row's parts and
		# none of the markup every row shares. Any other is its markup, whole.
		templated =
			if !Flow.fixed_shape(src, found.body, inside) {
				" ${body.out}"
			} else {
				match Transpile.row_template(marked.out) {
					Parts(apart) => " Html.template_row!(${site}, [${apart.list}], |rocx_row_parts| ${apart.markup})"
					Whole(code) => " Html.template(${site}, ${code})"
				}
			}
		out = head.concat(Transpile.newlines_in(src, found.list.to, found.body.from)).concat(templated).concat(Transpile.newlines_in(src, found.body.to, to)).concat(")")
		Ok(Rowed({ st: body.st, out }))
	}

	## How many `.map`s (`.map(`, `.map_with_index(`) come before `at`.
	maps_before : List(U8), U64 -> U64
	maps_before = |src, at| {
		word = ".map".to_utf8()
		var $count = 0
		var $from = 0
		while $from < at {
			match Text.index_of(src, word, $from) {
				Ok(i) if i < at => {
					$count = $count + 1
					$from = i + 1
				}
				_ => {
					$from = at
				}
			}
		}
		$count
	}

	## A <script> or <style> body: static, as written, its lines kept as lines.
	read_raw_text : Cfg, St, Str, U64 -> Try({ st : St, out : Str }, [Rocx(RocxError), Crash(Str)])
	read_raw_text = |cfg, st0, tag, opened_at| {
		src = cfg.src
		start = st0.pos
		closing =
			match Transpile.closing_tag(src, start, tag) {
				Ok(found) => found
				Err(_) => return Err(Transpile.fail(cfg, "<${tag}> is never closed", opened_at))
			}
		content = Text.cut(src, start, closing.at)
		st1 = { ..st0, pos: closing.end }
		content_lines = content.split_on("\n")
		if content_lines.len() == 1 {
			return Ok({ st: st1, out: "Html.source_text(${Text.roc_string(content)})" })
		}
		var $at = start
		var $pieces = []
		var $i = 0
		for line in content_lines {
			indent = if ($i == 0) "" else "\n${Transpile.indent_at(src, $at)}"
			$at = $at + line.to_utf8().len() + 1
			$pieces = $pieces.append("${indent}${Text.roc_string(line)}")
			$i = $i + 1
		}
		Ok({ st: st1, out: "Html.source_text(Str.join_with([${Str.join_with($pieces, ", ")}], \"\\n\"))" })
	}

	## Whether `code` (its lines but its imports) uses `name.` (`/(^|[^A-Za-z0-9_.])name\./m`).
	uses_name : List(U8), Str -> Bool
	uses_name = |code, name| {
		needle = name.concat(".").to_utf8()
		var $i = 0
		while $i < code.len() {
			match Text.index_of(code, needle, $i) {
				Ok(k) => {
					before = Text.at(code, k - 1)
					if k == 0 or !(Transpile.is_alnum_under(before) or before == '.') {
						return Bool.True
					}
					$i = k + 1
				}
				Err(_) => return Bool.False
			}
		}
		Bool.False
	}

	## The lines of `code` that aren't imports (`/^import\s/`), joined.
	without_imports : Str -> List(U8)
	without_imports = |code|
		Str.join_with(code.split_on("\n").drop_if(|line| line.starts_with("import") and Text.is_space_at(line.to_utf8(), 6)), "\n").to_utf8()

	## The browser's copy without the imports only what it drops (a `<NoHydration>`'s children) used:
	## each such line left empty, so lines stay lines. `server` is the server's
	## copy; an import its code doesn't use either is kept, for the compiler to warn about. A module a
	## comment or a string names (`## Behind Middlewares.member`) isn't used by that.
	without_server_imports : Str, Str -> Str
	without_server_imports = |browser, server| {
		browser_code = RocLex.blank(Transpile.without_imports(browser), [])
		server_code = RocLex.blank(Transpile.without_imports(server), [])
		kept = browser.split_on("\n").map(
			|line| {
				match Transpile.import_at(line.to_utf8(), 0) {
					Ok(m) => {
						name =
							match m.alias {
								Some(a) => a
								None => m.name
							}
						if (!Transpile.uses_name(browser_code, name) and Transpile.uses_name(server_code, name)) "" else line
					}
					Err(_) => line
				}
			},
		)
		Str.join_with(kept, "\n")
	}

	## The browser's copy with each name that only what it drops used (a `<NoHydration>`'s children)
	## rewritten where it is bound, so the compiler doesn't warn that it is unused (a warning is
	## `roc build`'s exit code 2, which a script reads as a failure): a field of a record pattern,
	## `|{ params }|`, is `params: _`; a lambda's parameter, `|props|`, or a definition, `lang = …`,
	## takes a `_` (`_props`, `_lang = …`). Only a name the server's copy uses, whose one occurrence
	## left in the browser's is where it is bound; one in a place this can't tell is left as it is.
	without_server_bindings : Str, Str -> Str
	without_server_bindings = |browser, server| {
		code = RocLex.blank(browser.to_utf8(), [])
		server_code = RocLex.blank(server.to_utf8(), [])
		var $out = browser.to_utf8()
		# How far what was rewritten so far moved the rest: a rewrite may be shorter (`params!` → `_`).
		var $shift = 0.I64
		for name in Transpile.bound_names(code) {
			found = Transpile.occurrences(code, name)
			if found.len() == 1 and Transpile.occurrences(server_code, name).len() > 1 {
				at = found.first() ?? 0
				match Transpile.unbound(code, at, name) {
					Ok(rewritten) => {
						moved = (at.to_i64_wrap() + $shift).to_u64_wrap()
						$out = $out.take_first(moved).concat(rewritten.to_utf8()).concat($out.drop_first(moved + name.count_utf8_bytes()))
						$shift = $shift + rewritten.count_utf8_bytes().to_i64_wrap() - name.count_utf8_bytes().to_i64_wrap()
					}
					Err(Unsure) => {}
				}
			}
		}
		Str.from_utf8_lossy($out)
	}

	## Where `name` occurs in `code` (`RocLex.blank`'s, so not in a string's text or a comment) as a
	## name: not part of a longer one (`params` isn't in `params2`, `intl` isn't `intl!`) and not a
	## field read (`.params`), in the order it occurs.
	occurrences : List(U8), Str -> List(U64)
	occurrences = |code, name| {
		needle = name.to_utf8()
		size = needle.len()
		var $found = []
		var $i = 0
		while $i < code.len() {
			match Text.index_of(code, needle, $i) {
				Ok(k) => {
					before = if (k == 0) ' ' else Text.at(code, k - 1)
					after = Text.at(code, k + size)
					longer = Transpile.is_alnum_under(after) or (after == '!' and Text.at(code, k + size + 1) != '=' and !name.ends_with("!"))
					if !(Transpile.is_alnum_under(before) or before == '.' or before == '$') and !longer {
						$found = $found.append(k)
					}
					$i = k + 1
				}
				Err(_) => {
					$i = code.len()
				}
			}
		}
		$found
	}

	## The names the code binds that a rewrite may touch: each lowercase word followed, past spaces,
	## by `,`, `}`, `|` or a lone `=` (a pattern's field, a parameter, a definition), each once.
	bound_names : List(U8) -> List(Str)
	bound_names = |code| {
		var $names = []
		var $i = 0
		while $i < code.len() {
			b = Text.at(code, $i)
			before = if ($i == 0) ' ' else Text.at(code, $i - 1)
			if Text.is_lower(b) and !(Transpile.is_alnum_under(before) or before == '.' or before == '$' or before == '"') {
				var $j = $i
				while $j < code.len() and Transpile.is_alnum_under(Text.at(code, $j)) {
					$j = $j + 1
				}
				if Text.at(code, $j) == '!' and Text.at(code, $j + 1) != '=' {
					$j = $j + 1
				}
				name = Str.from_utf8_lossy(code.sublist({ start: $i, len: $j - $i }))
				next = Text.at(code, Text.skip_space(code, $j))
				single = next == '=' and Text.at(code, Text.skip_space(code, $j) + 1) != '='
				if (next == ',' or next == '}' or next == '|' or single) and !$names.contains(name) {
					$names = $names.append(name)
				}
				$i = $j
			} else {
				$i = $i + 1
			}
		}
		$names
	}

	## `name` at `at`, rewritten so it binds nothing the compiler would call unused: in a record
	## pattern, `name: _`; a lambda's parameter or a definition at the start of its line, `_name`.
	## `Unsure` anywhere else.
	unbound : List(U8), U64, Str -> Try(Str, [Unsure])
	unbound = |code, at, name| {
		end = at + name.count_utf8_bytes()
		next_at = Text.skip_space(code, end)
		next = Text.at(code, next_at)
		var $start = at
		while $start > 0 and Text.at(code, $start - 1) != '\n' {
			$start = $start - 1
		}
		lead = code.sublist({ start: $start, len: at - $start })
		if lead.all(|b| b == ' ' or b == '\t') {
			# A definition: a local in a function's body (the nearest line above, less indented, has a
			# lambda), never a member of a block or the module, which another module may read.
			definition = next == '=' and Text.at(code, next_at + 1) != '='
			return if (definition and !lead.is_empty() and Transpile.in_lambda(code, $start, lead.len())) Ok("_${name}") else Err(Unsure)
		}
		# Inside what, on its own line: the nearest `{` or `|` before it that isn't closed.
		var $depth = 0
		var $k = at
		var $inside = Nothing
		while $k > $start and $inside == Nothing {
			$k = $k - 1
			c = Text.at(code, $k)
			if c == '}' {
				$depth = $depth + 1
			} else if c == '{' and $depth == 0 {
				$inside = Braces
			} else if c == '{' {
				$depth = $depth - 1
			} else if c == '|' and $depth == 0 {
				$inside = Bars
			}
		}
		# A field bound to a name of its own (`{ params: params! }`, a prop's getter, D-039): `_` alone.
		back = Text.skip_space_back(code, at)
		renamed = back > 0 and Text.at(code, back - 1) == ':'
		match $inside {
			Braces if (next == ',' or next == '}') and renamed => Ok("_")
			Braces if next == ',' or next == '}' => Ok("${name}: _")
			Bars if next == ',' or next == '|' => Ok("_${name}")
			_ => Err(Unsure)
		}
	}

	## Whether the nearest line above the one at `start` that isn't blank and is indented less than
	## `indent` has a lambda (`|`): a definition there is a local of its body.
	in_lambda : List(U8), U64, U64 -> Bool
	in_lambda = |code, start, indent| {
		var $end = start
		while $end > 0 {
			var $begin = $end - 1
			while $begin > 0 and Text.at(code, $begin - 1) != '\n' {
				$begin = $begin - 1
			}
			line = code.sublist({ start: $begin, len: $end - 1 - $begin })
			lead = line.take_first(line.find_first_index(|b| b != ' ' and b != '\t') ?? line.len())
			if lead.len() < line.len() and lead.len() < indent {
				return line.contains('|')
			}
			$end = $begin
		}
		Bool.False
	}

	## `transpile`, and what the file has besides its code (`Module`). A <style> may come after the markup
	## it styles: a first run finds them, and a second, when there are any, gives each element the classes
	## of those whose markup it is in.
	transpile_module : Str, Str, Options -> Try(Module, [Rocx(RocxError), Crash(Str)])
	transpile_module = |source, file, opts| {
		cfg1 = Transpile.new_cfg(source, file, opts, [], [])?
		first = Transpile.read_code(cfg1, Transpile.fresh, Bool.False)?
		match first.st.in_variant {
			In(open) => return Err(Transpile.fail(cfg1, "<variant name=\"${open.name}\"> is never closed: end it with </variant>", open.from))
			Out => {}
		}
		len = cfg1.src.len()
		variants = first.st.variants
		styles = first.st.styles.map(
			|s| {
				to =
					match s.owner {
						File => len
						Block(id) =>
							match first.st.closed.find_first(|c| c.id == id) {
								Ok(c) => c.to
								Err(_) => len
							}
						Variant(at) =>
							match variants.find_first(|v| v.from == at) {
								Ok(v) => v.to
								Err(_) => len
							}
					}
				# A component's <style> styles none of its variants' markup (D-209).
				except =
					match s.owner {
						Block(id) => variants.keep_if(|v| v.block == id).map(|v| { from: v.from, to: v.to })
						_ => []
					}
				{ css: s.css, line: s.line, component: s.component, scope: s.scope, from: s.from, to, except }
			},
		)
		scopes = styles.map(|s| { scope: s.scope, from: s.from, to: s.to, except: s.except })
		# Each component with variants, its variants in order (D-209).
		varied = variants.fold(
			[],
			|all, v|
				if all.any(|one| one.component == v.component) {
					all.map(|one| if (one.component == v.component) { ..one, names: one.names.append(v.name), defs: one.defs.append(v.def) } else one)
				} else {
					all.append({ component: v.component, names: [v.name], defs: [v.def], first: v.from })
				},
		)
		second =
			if scopes.is_empty() and varied.is_empty() {
				first
			} else {
				cfg2 = Transpile.new_cfg(source, file, opts, scopes, varied)?
				Transpile.read_code(cfg2, Transpile.fresh, Bool.False)?
			}
		body0 = second.out
		body =
			if opts.client and second.st.regions > 0 {
				server_cfg = Transpile.new_cfg(source, file, { ..opts, client: Bool.False }, scopes, varied)?
				server = Transpile.read_code(server_cfg, Transpile.fresh, Bool.False)?
				Transpile.without_server_bindings(Transpile.without_server_imports(body0, server.out), server.out)
			} else {
				body0
			}
		body_bytes = body.to_utf8()
		var $end = body_bytes.len()
		while $end > 0 and Text.at(body_bytes, $end - 1) == '\n' {
			$end = $end - 1
		}
		name = Transpile.last_part(file)
		code = "${Text.cut(body_bytes, 0, $end)}\n\n${Transpile.marker} ${name}: edit that file, not this one. Line N here is line N there.\n"
		# A key on a component that is no `.map` row's root keeps nothing by it (D-169).
		match first.st.keyed.find_first(|keyed| !first.st.rows.contains(keyed.at)) {
			Ok(keyed) => return Err(Transpile.fail(cfg1, "key on <${keyed.tag}> is the key of the .map row it is the root of (D-071), and this <${keyed.tag}> is no row's root, so nothing keeps it by its key: drop it; or, to make it anew when a value changes, write {...[value].map(|value| <${keyed.tag} key={value.id} … />)}", keyed.key_at))
			Err(_) => {}
		}
		warnings = first.st.warnings.map(|w| { reason: w.reason, file, line: Text.line_of(cfg1.src, w.at), column: Text.column(cfg1.src, w.at) })
		once = first.st.once.map(|o| { component: o.component, prop: o.prop, line: Text.line_of(cfg1.src, o.at), column: Text.column(cfg1.src, o.at) })
		# A link in a hole's code may not be shown (an `if`'s, a row's): only what is always there counts.
		sheets = first.st.sheets.keep_if(|each| !first.st.holes.any(|hole| hole.from <= each.at and each.at < hole.to)).map(|each| each.sheet)
		handed = first.st.handed.map(|h| { tag: h.tag, prop: h.prop, name: h.name, line: Text.line_of(cfg1.src, h.at), column: Text.column(cfg1.src, h.at) })
		Ok({ code, regions: second.st.regions, styles: styles.map(|s| { css: s.css, line: s.line, component: s.component }), stories: first.st.stories, varied: !first.st.variants.is_empty(), warnings, once, handed, sheets })
	}

	## Where a .rocx file's markup is, for rocx fmt: each markup expression its Roc has, those in holes too
	## (`Markup`), each stylesheet (`Style`), each story (`Story`) and each variant (`Variant`), as byte
	## offsets.
	markup_spans : Str, Str, Options -> Try(List(Span), [Rocx(RocxError), Crash(Str)])
	markup_spans = |source, file, opts| {
		cfg = Transpile.new_cfg(source, file, opts, [], [])?
		read = Transpile.read_code({ ..cfg, tags_checked: Bool.False }, Transpile.fresh, Bool.False)?
		Ok(read.st.spans)
	}

	## Where a .rocx file's code is, for Retired: its markup, stylesheets and stories (`markup_spans`),
	## and in them each hole's and attribute's code, inside its braces (`Code`), which is Roc
	## again and may hold markup of its own.
	code_spans : Str, Str -> Try(List(Span), [Rocx(RocxError), Crash(Str)])
	code_spans = |source, file| {
		cfg = Transpile.new_cfg(source, file, { module_path: "", client: Bool.False, contexts: [], views: [], route: Bool.False, dev: Bool.False, release: Bool.False, files: [] }, [], [])?
		read = Transpile.read_code({ ..cfg, tags_checked: Bool.False }, Transpile.fresh, Bool.False)?
		Ok(read.st.spans.concat(read.st.holes.map(|hole| { kind: Code, from: hole.from, to: hole.to })))
	}

	## The options rocx internal is given (`{ module?, client?, contexts?, views?, route? }`).
	options_of : Value -> Options
	options_of = |given| {
		pairs = |v| Value.fields(v).map(|f| { key: f.key, value: Value.str(f.value) })
		{
			module_path: Value.str_or(Value.field(given, "module"), ""),
			client: Value.bool_or(Value.field(given, "client"), Bool.False),
			contexts: pairs(Value.field(given, "contexts")),
			views: pairs(Value.field(given, "views")),
			route: Value.bool_or(Value.field(given, "route"), Bool.False),
			dev: Value.bool_or(Value.field(given, "dev"), Bool.False),
			release: Value.bool_or(Value.field(given, "release"), Bool.False),
			files: pairs(Value.field(given, "files")),
		}
	}

	## A transpiler's problem, as `rocx internal` answers it.
	problem_value : [Rocx(RocxError), Crash(Str)] -> Value
	problem_value = |problem|
		match problem {
			Rocx(e) => Value.rocx_problem(e)
			Crash(message) => Value.problem(message)
		}

	## `rocx internal`'s calls of this module's functions (rocx-cli/rocx.mjs names them), by name.
	rpc : Str, List(Value) -> Try(Value, [Failed(Value), Unknown(Str)])
	rpc = |name, args| {
		arg = |i| args.get(i) ?? Null
		file_arg = Value.str_or(arg(1), "input.rocx")
		match name {
			"transpile" =>
				match Transpile.transpile_module(Value.str(arg(0)), file_arg, Transpile.options_of(arg(2))) {
					Ok(m) => Ok(Text(m.code))
					Err(problem) => Err(Failed(Transpile.problem_value(problem)))
				}
			"transpileModule" =>
				match Transpile.transpile_module(Value.str(arg(0)), file_arg, Transpile.options_of(arg(2))) {
					Ok(m) =>
						Ok(
							Object([
								{ key: "code", value: Text(m.code) },
								{ key: "regions", value: Value.count(m.regions) },
								{ key: "styles", value: Array(m.styles.map(|s| Object([{ key: "css", value: Text(s.css) }, { key: "line", value: Value.count(s.line) }, { key: "component", value: Value.text_or_null(s.component) }]))) },
								{ key: "stories", value: Array(m.stories.map(|s| Object([{ key: "component", value: Text(s.component) }, { key: "name", value: Text(s.name) }, { key: "def", value: Text(s.def) }, { key: "line", value: Value.count(s.line) }, { key: "tested", value: Boolean(s.tested) }]))) },
								{ key: "varied", value: Boolean(m.varied) },
								{ key: "warnings", value: Array(m.warnings.map(|w| Object([{ key: "reason", value: Text(w.reason) }, { key: "line", value: Value.count(w.line) }, { key: "column", value: Value.count(w.column) }]))) },
								{ key: "once", value: Array(m.once.map(|o| Object([{ key: "component", value: Text(o.component) }, { key: "prop", value: Text(o.prop) }, { key: "line", value: Value.count(o.line) }, { key: "column", value: Value.count(o.column) }]))) },
								{ key: "handed", value: Array(m.handed.map(|h| Object([{ key: "tag", value: Text(h.tag) }, { key: "prop", value: Text(h.prop) }, { key: "name", value: Text(h.name) }, { key: "line", value: Value.count(h.line) }, { key: "column", value: Value.count(h.column) }]))) },
							]),
						)
					Err(problem) => Err(Failed(Transpile.problem_value(problem)))
				}
			"viewsDefined" => Ok(Object(Transpile.views_defined(Value.str(arg(0))).map(|v| { key: v.key, value: Text(v.value) })))
			"contextsDefined" => Ok(Array(Transpile.contexts_defined(Value.str(arg(0))).map(|c| Object([{ key: "name", value: Text(c.name) }, { key: "shared", value: Boolean(c.shared) }]))))
			"pascalCase" => Ok(Text(Transpile.pascal_case(Value.str(arg(0)))))
			_ => Err(Unknown(name))
		}
	}
}

# D-023's server function is a bare `server!(…)` in a module that names `server!` nowhere else: one
# the module defines, takes or imports is its own, and so is another module's or a value's.
expect Transpile.removed_server_call("x! = server!(|_, m| m)\nsaid = \"server! = 1\" # server! = 2\n".to_utf8(), 5)
expect !Transpile.removed_server_call("server! = |n| n\n\nx = server!(1)\n".to_utf8(), 21)
expect !Transpile.removed_server_call("start! = |server!| server!(1)\n".to_utf8(), 19)
expect !Transpile.removed_server_call("x = Remote.server!(1)\n".to_utf8(), 11)

# The views a file defines, by their types' names: pure (`view`) or put off (`view!`); a type with
# no view has none. A type nested above the view leaves it the outer block's; each type its own.
expect Transpile.views_defined("Heading := [].{\n\tview : { id : Str } -> Html\n\tview = |_| x\n}\n\nCounter := [].{\n\tview! = |_| x\n\tview_with = 1\n}\n\nOther := [].{\n\tx = 1\n}\n") == [{ key: "Heading", value: "view" }, { key: "Counter", value: "view!" }]
expect Transpile.views_defined("Icon := [].{\n\tName := [Check, Cross].{\n\t\tis_eq : Name, Name -> Bool\n\t\tis_eq = |a, b| a == b\n\t}\n\n\tview! : { name : Name } => Html\n\tview! = |_| x\n}\n") == [{ key: "Icon", value: "view!" }]
expect Transpile.views_defined("Card := [].{\n\tPart := [Head].{\n\t\tview = |_| y\n\t}\n\n\tview = |_| x\n}\n") == [{ key: "Part", value: "view" }, { key: "Card", value: "view" }]

# A provider's tag is its context's name as Solid spells a component (`picks_context` →
# `PicksContext`); a tag that names no component may mean the function of its name in snake case.
expect Transpile.pascal_case("picks_context") == "PicksContext"
expect Transpile.pascal_case("theme2_x") == "Theme2X"
expect Transpile.snake_case("StatusPill") == "status_pill"
expect Transpile.snake_case("LocalThing") == "local_thing"

# Parts become Roc in one place: each its call or its field, a line its break (the item before it
# takes its comma there).
expect Transpile.render_items([Attr(Literal({ name: "src", value: "\"/a.jpg\"" })), Line("\t\t"), Attr(Enhanced), Prop({ name: "label", value: "|| x" }), Spread("rest")]) == "Html.attr_literal(\"src\", \"/a.jpg\"),\n\t\tHtml.enhanced, label: || x, ..rest,"
expect Transpile.render_attr(Handler({ event: "keydown", takes: "Shift+Enter", key: Some("Shift+Enter"), code: "send!" })) == "Html.on_named_key(\"keydown\", \"Shift+Enter\", send!)"
expect Transpile.render_attr(Handler({ event: "input", takes: "value", key: None, code: "set!" })) == "Html.on_value(\"input\", set!)"
expect Transpile.render_attr(Static({ name: "aria-hidden", code: "hidden" })) == "Html.attr(\"aria-hidden\", Html.token(hidden))"

# In a `.map` row (D-201), an attribute written in the file is the skeleton's, any other a part of its
# element's; a child that isn't an element or a text written in the file is a part, marked as what
# it may turn out to be.
expect Transpile.marked_attrs("li", [Attr(Literal({ name: "class", value: "\"row\"" })), Attr(Key({ code: "x.id", computed: Bool.False }))]) == [Attr(Literal({ name: "class", value: "\"row\"" })), Marked({ mark: AttrOf("li"), code: "Html.key(x.id)" })]
expect Transpile.marked_children([Child({ code: "Html.text(\"a\")", kind: Skeleton }), Child({ code: "Heading.view({})", kind: Either }), Child({ code: "Html.shown(n)", kind: Kept })]) == [Child({ code: "Html.text(\"a\")", kind: Skeleton }), Marked({ mark: Either, code: "Heading.view({})" }), Marked({ mark: Kept, code: "Html.shown(n)" })]

# An <input>'s value may be left out as it is made (a password's) unless its type is written in the
# file as another; a class named type or value is no attribute so named.
expect Transpile.value_at_risk([Attr(Literal({ name: "type", value: "\"Password\"" })), Attr(Static({ name: "value", code: "v" }))])
expect Transpile.value_at_risk([Attr(Computed({ name: "type", code: "kind!()" })), Attr(Optional({ name: "value", code: "v", computed: Bool.False }))])
expect !Transpile.value_at_risk([Attr(Literal({ name: "type", value: "\"text\"" })), Attr(Class({ name: "type", code: "on", computed: Bool.False })), Attr(Computed({ name: "value", code: "v!()" }))])
expect !Transpile.value_at_risk([Attr(Static({ name: "type", code: "kind" })), Attr(Class({ name: "value", code: "on", computed: Bool.False }))])

# The runtime's own events (`on:inview`) are of an element's place on the screen: no handler
# <Document> takes.
expect !Transpile.is_handler_part(Attr(Handler({ event: "inview", takes: "", key: None, code: "f" })))
expect Transpile.is_handler_part(Attr(Handler({ event: "keydown", takes: "Escape", key: Some("Escape"), code: "f" })))

# The families' table: what each refuses as it is written, and what it makes of its value. A class
# from data takes a Bool; written `??=`, it is an attribute left out while it is empty. A row's own
# key is read once, as the row is made, though it reads what changes (D-071). An attribute alone is
# there as a Bool, but one that takes its state spelled out can't be.
expect Transpile.refusal(Class, { name: "class:on", tag: "p", optional: Bool.False, form: Quoted, pairs: Bool.False, row_key: Bool.False }) == Some("class:on needs {a Bool}")
expect Transpile.refusal(Class, { name: "class:on", tag: "p", optional: Bool.True, form: Braced, pairs: Bool.False, row_key: Bool.False }) == Some("class:on takes {a Bool}: write class:on={…}, which has the class while it is true")
expect Transpile.refusal(Key, { name: "key", tag: "li", optional: Bool.True, form: Braced, pairs: Bool.False, row_key: Bool.True }) == Some("key is never left out: write key={…}")
expect Transpile.attribute(Key, { name: "key", tag: "li", optional: Bool.False, form: Braced, pairs: Bool.False, row_key: Bool.True }, Braced({ code: "x!().id", written: "x.id", computed: Bool.True })) == Ok([Key({ code: "x!().id", computed: Bool.False })])
expect Transpile.attribute(Plain, { name: "hidden", tag: "p", optional: Bool.False, form: Alone, pairs: Bool.False, row_key: Bool.False }, Alone) == Ok([Static({ name: "hidden", code: "Bool.True" })])
expect Transpile.refusal(Plain, { name: "aria-hidden", tag: "p", optional: Bool.False, form: Alone, pairs: Bool.False, row_key: Bool.False }) == Some("aria-hidden takes its state spelled out, never on its own: write aria-hidden=\"true\" (D-180)")
expect Transpile.refusal(Handler({ event: "click", takes: "", key: None }), { name: "on:click", tag: "button", optional: Bool.False, form: Quoted, pairs: Bool.False, row_key: Bool.False }) == Some("on:click needs {a handler}, not a string: a handler is Roc, never script")
expect Transpile.attribute(Enhanced, { name: "enhanced:src", tag: "img", optional: Bool.False, form: Quoted, pairs: Bool.False, row_key: Bool.False }, Quoted("/a.jpg")) == Ok([Literal({ name: "src", value: "\"/a.jpg\"" }), Enhanced])
