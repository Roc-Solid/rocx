## `rocx check --sql` (D-058): an app's SQL checked by its own database engine. rocx finds each
## `Db.all!`, `Db.one!`, `Db.maybe!` and `Db.run!` whose SQL is a string literal at the call
## (`scan`), the app's server describes those statements on a scratch database built from its
## migrations (`--describe-sql`, which rocx-cli/CheckSql.roc runs), and rocx reports what the engine
## refused and parameters that don't match what the call gives (`report`). What it can't check (SQL
## interpolated, in a variable, or marked `Db.unchecked`), and rows whose type it can't read or name
## (`Unread`), are counted, and listed with `--verbose`.
import Value
import Text
import Fs
import Remap
import Build
import Routes
import Problem

Sql := [].{

	## A call as the scan finds it: where it is (its file as given, its line and column from 1), its
	## function (`Call`), its SQL (a literal's text, unescaped; or why there is none to check), how
	## many parameters it gives, when they are a list literal, and the type of its rows (`RowType`).
	Found : { file : Str, line : U64, column : U64, call : Call, sql : [Literal(Str), Interpolated, Variable, Unchecked], given : [Count(U64), Unknown], row : RowType }

	## The type of a call's rows as the scan reads it (`row_type`): `Typed`, its text as the check app
	## writes it, and whether that names a type of the call's own module, `Store.Row` for `Row`
	## (`qualified`); `Untyped`, and why, for rows the check can't have the type of; `NoRows` for
	## `Db.run!`, which answers a count; `SqlNotChecked` for a call whose SQL isn't checked, whose rows
	## aren't looked at either.
	RowType : [Typed({ text : Str, qualified : Bool }), Untyped(Unread), NoRows, SqlNotChecked]

	## Why the type of a call's rows can't be read (`unread_said` says each):
	## - `NotAnnotated`: the binding the call is the value of, or the function it is the body of, has
	##   no annotation;
	## - `InExpression`: the call isn't the whole value of a binding or a function's body, so its
	##   rows go into code around it (`Ok(…)`, a helper, `.map_ok(…)`, a match's arm);
	## - `NotItsShape`: the annotation there (its text) doesn't show the rows as `list_item`,
	##   `one_item` or `maybe_item` reads them (a type of another module's that stands for them);
	## - `Private`: the type names one the module keeps to itself that rocx can't write out in its
	##   place: one with parameters, a nominal one, an alias more than `written_out`'s depth deep, or
	##   one whose text rocx can't read;
	## - `NotImportable`: a type of the call's own file, which the check app can't import (a route's
	##   `+server.roc`, a `.rocx`).
	Unread : [NotAnnotated, InExpression, NotItsShape(Str), Private(Str, [Parameters, Nominal, TooDeep, Unreadable]), NotImportable]

	## Which of `Db`'s functions a call is: `Db.all!`, `Db.one!`, `Db.maybe!` (D-242) or `Db.run!`.
	## The first three read rows, each of a type its annotation names its own way (`row_type`).
	Call : [All, One, Maybe, Run]

	## Each function the scan finds, as the source writes it before its `(`.
	calls : List({ name : Str, call : Call })
	calls = [{ name: "Db.all!", call: All }, { name: "Db.one!", call: One }, { name: "Db.maybe!", call: Maybe }, { name: "Db.run!", call: Run }]

	## The directories under an app that hold no source of its own: rocx's output, the build's, and
	## its tests'.
	skipped_dirs : List(Str)
	skipped_dirs = ["Generated", "build", "dist", "test", "node_modules"]

	## Every call in the app at `dir`: its .roc and .rocx files outside `skipped_dirs`, but those rocx
	## wrote (a component's .roc beside its .rocx), each file named as `dir` joined with its path.
	scan! : Str => List(Found)
	scan! = |dir| {
		skip = |path| Sql.skipped_dirs.contains(Fs.basename(path))
		var $found = []
		for path in Fs.files!(dir, ".roc", skip).concat(Fs.files!(dir, ".rocx", skip)) {
			text = Fs.read_or_empty!(path)
			if !Sql.is_generated(text) {
				$found = $found.concat(Sql.scan_text(path, text))
			}
		}
		$found
	}

	## Whether rocx wrote `text`: its last line is the marker.
	is_generated : Str -> Bool
	is_generated = |text| (Remap.trim_end(text).split_on("\n").last() ?? "").starts_with(Remap.marker)

	## The calls in one file's `text`. A call is one of `calls` and its `(`, not inside a comment or
	## a string, nor after a letter, a digit, `_` or `.`.
	scan_text : Str, Str -> List(Found)
	scan_text = |file, text| {
		bytes = text.to_utf8()
		var $found = []
		var $from = 0
		var $going = Bool.True
		while $going {
			next = Sql.next_call(bytes, $from)
			match next {
				Ok({ at, call, open }) => {
					if Sql.is_code(bytes, at) {
						$found = $found.append(Sql.found_at(file, bytes, at, call, open))
					}
					$from = open + 1
				}
				Err(NotFound) => {
					$going = Bool.False
				}
			}
		}
		$found
	}

	## The next of `calls` and its `(` at or after `from`: where it starts, its function, and where
	## its `(` is.
	next_call : List(U8), U64 -> Try({ at : U64, call : Call, open : U64 }, [NotFound])
	next_call = |bytes, from| {
		var $i = from
		while $i < bytes.len() {
			at = Text.index_of(bytes, "Db.".to_utf8(), $i)?
			before = if (at == 0) ' ' else Text.at(bytes, at - 1)
			if !(Text.is_word(before) or before == '.') {
				for each in Sql.calls {
					if Text.starts_with_at(bytes, "${each.name}(".to_utf8(), at) {
						return Ok({ at, call: each.call, open: at + each.name.count_utf8_bytes() })
					}
				}
			}
			$i = at + 3
		}
		Err(NotFound)
	}

	## Whether the byte at `at` is code: not in a comment (`#` before it on its line, outside a
	## string) nor in a string on its line.
	is_code : List(U8), U64 -> Bool
	is_code = |bytes, at| {
		var $i = Text.line_start(bytes, at)
		var $quoted = Bool.False
		while $i < at {
			c = Text.at(bytes, $i)
			if $quoted {
				if c == '\\' {
					$i = $i + 1
				} else if c == '"' {
					$quoted = Bool.False
				}
			} else if c == '"' {
				$quoted = Bool.True
			} else if c == '#' {
				return Bool.False
			}
			$i = $i + 1
		}
		!$quoted
	}

	## The call at `at`, its `(` at `open`: its SQL, and the parameters it gives.
	found_at : Str, List(U8), U64, Call, U64 -> Found
	found_at = |file, bytes, at, call, open| {
		start = Text.skip_space(bytes, open + 1)
		line = Text.line_of(bytes, at)
		column = Text.column(bytes, at)
		place = |sql, given| {
			row =
				match Sql.item_of(call) {
					Ok(_) => SqlNotChecked
					Err(NoRows) => NoRows
				}
			{ file, line, column, call, sql, given, row }
		}
		if Text.starts_with_at(bytes, "Db.unchecked(".to_utf8(), start) {
			return place(Unchecked, Unknown)
		}
		if Text.at(bytes, start) != '"' or Text.starts_with_at(bytes, "\"\"\"".to_utf8(), start) {
			return place(Variable, Unknown)
		}
		quoted = Sql.literal(bytes, start + 1)
		after = Text.skip_space(bytes, quoted.end)
		given =
			if Text.at(bytes, after) == ',' and Text.at(bytes, Text.skip_space(bytes, after + 1)) == '[' {
				match Sql.list_items(bytes, Text.skip_space(bytes, after + 1)) {
					Ok(count) => Count(count)
					Err(Unclosed) => Unknown
				}
			} else {
				Unknown
			}
		if quoted.interpolated {
			place(Interpolated, given)
		} else {
			match Sql.item_of(call) {
				Ok(item) => { ..place(Literal(quoted.text), given), row: Sql.row_type(file, bytes, at, open, item) }
				Err(NoRows) => place(Literal(quoted.text), given)
			}
		}
	}

	## How a call's annotation names its row (`list_item`, `one_item`, `maybe_item`), for a call
	## that reads rows; `NoRows` for `Db.run!`, which answers a count.
	item_of : Call -> Try((Str -> Str), [NoRows])
	item_of = |call|
		match call {
			All => Ok(Sql.list_item)
			One => Ok(Sql.one_item)
			Maybe => Ok(Sql.maybe_item)
			Run => Err(NoRows)
		}

	## The type of the rows of the `Db.all!`, `Db.one!` or `Db.maybe!` at `at` (its `(` at `open`)
	## in the file `file`, `bytes`, read by `item` from the annotation of the binding (`rows :
	## List(T)` before `rows = Db.all!(…)`, `list_item`; `row : T` before `row = Db.one!(…)?`,
	## `one_item`; `row : [Found(T), Missing]` before `row = Db.maybe!(…)?`, `maybe_item`; or a
	## `Try` of each, without the `?`; the call on that line or the next), or of the result of the
	## function whose whole body the call is (`name! = |…| Db.all!(…)`, on that line or the next, or
	## the last expression of its `{ … }`). An alias of what the rows come in is written out first
	## (`unwrapped`). Then a name the module declares (`Row` in `Store := [].{ Row : … }`) is
	## qualified with the module's (`Store.Row`), and a plain alias it keeps to itself (`Row : …`
	## outside it) written out (`written_out`). `Untyped`, and why (`Unread`), when that can't be.
	row_type : Str, List(U8), U64, U64, (Str -> Str) -> RowType
	row_type = |file, bytes, at, open, item| {
		line_start = Text.line_start(bytes, at)
		prefix = Text.trim(Text.cut(bytes, line_start, at))
		indent = Sql.indent_of(bytes, line_start)
		local = Sql.declared(bytes)
		# The rows' type in an annotation (`typed`, the binding's or the function's result).
		read = |typed|
			if typed.is_empty() {
				Err(NotAnnotated)
			} else {
				taken = item(Sql.unwrapped(typed, local, 8))
				if (taken.is_empty()) Err(NotItsShape(typed)) else Ok(taken)
			}
		whole = Sql.ends_expression(bytes, open)
		found =
			if prefix.is_empty() {
				# The call starts its line: a function's result (the last expression of its block, or
				# its whole body on the lines after `name = |…|`), or a binding's value (after `name =`).
				match Sql.enclosing_def(bytes, line_start, indent) {
					Ok(def) =>
						match def.body {
							Block => if (Sql.ends_block(bytes, open)) read(Sql.result_of(Sql.annotation(bytes, def.start, def.indent, def.name))) else Err(InExpression)
							Expression => if (whole) read(Sql.result_of(Sql.annotation(bytes, def.start, def.indent, def.name))) else Err(InExpression)
							Binding => if (whole) read(Sql.annotation(bytes, def.start, def.indent, def.name)) else Err(InExpression)
						}
					Err(None) => Err(InExpression)
				}
			} else if prefix.ends_with("=") and !prefix.contains("|") {
				name = Text.trim(prefix.drop_suffix("="))
				if !Text.all_of(name, |c| Text.is_word(c)) {
					Err(NotAnnotated)
				} else if whole {
					read(Sql.annotation(bytes, line_start, indent, name))
				} else {
					Err(InExpression)
				}
			} else {
				match Sql.lambda_name(prefix) {
					Ok(name) if whole => read(Sql.result_of(Sql.annotation(bytes, line_start, indent, name)))
					_ => Err(InExpression)
				}
			}
		owner = Fs.basename(file).drop_suffix(".roc").drop_suffix(".rocx")
		match found {
			Err(why) => Untyped(why)
			Ok(annotated) =>
				match Sql.written_out(annotated, owner, local, 8) {
					Err(Private(name, why)) => Untyped(Private(name, why))
					Ok(written) => {
						# The module may name its own types qualified already (`Store.Person` in Store.roc).
						itself = written.qualified or Sql.words(written.text).any(|word| word == Other(owner))
						if itself and !(file.ends_with(".roc") and Text.all_of(owner, |c| Text.is_word(c))) {
							Untyped(NotImportable)
						} else {
							Typed({ text: written.text, qualified: itself })
						}
					}
				}
		}
	}

	## An annotation (`typed`) with an alias of what a call's rows come in written out, so that
	## `list_item`, `one_item` and `maybe_item` find them there: a name the module declares (`local`,
	## in its nominal type or kept to itself) that stands for a `List(…)`, a `Try(…)` or a
	## `[Found(…), Missing]`, whole or as a `Try`'s first part (`Rows : List(Row)` before `rows :
	## Rows`), `depth` aliases deep at most. Any other name, the row's own type among them, stays as
	## it is, for `written_out`.
	unwrapped : Str, Declared, U64 -> Str
	unwrapped = |typed, local, depth| {
		text = Text.trim(typed)
		if depth == 0 {
			return text
		}
		if text.starts_with("Try(") and text.ends_with(")") {
			parts = Sql.top_level(text.drop_prefix("Try(").drop_suffix(")"))
			first = Sql.unwrapped(parts.first() ?? "", local, depth - 1)
			return "Try(${Str.join_with([first].concat(parts.drop_first(1)), ", ")})"
		}
		match local.inside.concat(local.outside).find_first(|each| each.name == text) {
			Ok(named) =>
				match named.is {
					Alias(stands_for) if Sql.is_wrapper(stands_for) => Sql.unwrapped(stands_for, local, depth - 1)
					Alias(_) => text
					Parameters => text
					Nominal => text
					Unreadable => text
				}
			Err(NotFound) => text
		}
	}

	## Whether a type's text is what a call's rows come in: a `List(…)`, a `Try(…)`, or a
	## `[Found(…), Missing]`.
	is_wrapper : Str -> Bool
	is_wrapper = |text| text.starts_with("List(") or text.starts_with("Try(") or !Sql.maybe_item(text).is_empty()

	## A type's text (`typed`, in the module `owner`, which declares `local`) as the check app can name
	## it: the module's own type (`Store`) and each name it declares in it qualified (`Store.Row` for
	## `Row`), each plain alias it keeps to itself (`Row : …` outside it) written out, and what that
	## names in turn (`depth` aliases deep at most); with whether it named any of the module's own
	## (`qualified`). `Private`, its name and why, for a type the module keeps to itself that can't be
	## written out.
	written_out : Str, Str, Declared, U64 -> Try({ text : Str, qualified : Bool }, [Private(Str, [Parameters, Nominal, TooDeep, Unreadable])])
	written_out = |typed, owner, local, depth| {
		var $out = []
		var $qualified = Bool.False
		for word in Sql.words(typed) {
			match word {
				Name(name) if name == owner => {
					$out = $out.append(name)
					$qualified = Bool.True
				}
				Name(name) if local.inside.any(|each| each.name == name) => {
					$out = $out.append("${owner}.${name}")
					$qualified = Bool.True
				}
				Name(name) => {
					match local.outside.find_first(|each| each.name == name) {
						Ok(kept) =>
							match kept.is {
								Alias(stands_for) if depth > 0 => {
									inner = Sql.written_out(stands_for, owner, local, depth - 1)?
									$out = $out.append(inner.text)
									$qualified = $qualified or inner.qualified
								}
								Alias(_) => return Err(Private(name, TooDeep))
								Parameters => return Err(Private(name, Parameters))
								Nominal => return Err(Private(name, Nominal))
								Unreadable => return Err(Private(name, Unreadable))
							}
						Err(NotFound) => {
							$out = $out.append(name)
						}
					}
				}
				Other(text) => {
					$out = $out.append(text)
				}
			}
		}
		Ok({ text: Str.join_with($out, ""), qualified: $qualified })
	}

	## How many spaces and tabs start the line at `start`.
	indent_of : List(U8), U64 -> U64
	indent_of = |bytes, start| {
		var $i = start
		while Text.at(bytes, $i) == ' ' or Text.at(bytes, $i) == '\t' {
			$i = $i + 1
		}
		$i - start
	}

	## The start of the line before the one at `start` (none before the first).
	previous_line : List(U8), U64 -> Try(U64, [None])
	previous_line = |bytes, start| if (start == 0) Err(None) else Ok(Text.line_start(bytes, start - 1))

	## Whether the line at `start` holds no code: blank, or a comment.
	is_blank_line : List(U8), U64 -> Bool
	is_blank_line = |bytes, start| {
		text = Text.trim(Text.cut(bytes, start, Text.line_end(bytes, start)))
		text.is_empty() or text.starts_with("#")
	}

	## The annotation of `name` in the block whose lines start at `indent`, looking up from the line
	## at `start`: what follows `name :`, over as many lines as its brackets take; `""` if the block
	## begins first.
	annotation : List(U8), U64, U64, Str -> Str
	annotation = |bytes, start, indent, name| {
		var $at = Sql.previous_line(bytes, start)
		while Bool.True {
			match $at {
				Err(None) => return ""
				Ok(line) => {
					if !Sql.is_blank_line(bytes, line) {
						here = Sql.indent_of(bytes, line)
						if here < indent {
							return ""
						}
						text = Text.trim(Text.cut(bytes, line, Text.line_end(bytes, line)))
						if here == indent and text.starts_with("${name} :") {
							return Sql.balanced(bytes, line + here + name.count_utf8_bytes() + 2)
						}
					}
					$at = Sql.previous_line(bytes, line)
				}
			}
		}
	}

	## The text from `start` to the end of its line, or further while its brackets stay open: on one
	## line, as the check app writes it, its comments left out and each run of space one space.
	balanced : List(U8), U64 -> Str
	balanced = |bytes, start| {
		var $depth = 0
		var $out = []
		var $i = start
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '\n' and $depth <= 0 {
				return Text.trim(Str.from_utf8_lossy($out))
			} else if c == '#' {
				$i = Text.line_end(bytes, $i)
			} else {
				if c == '(' or c == '[' or c == '{' {
					$depth = $depth + 1
				} else if c == ')' or c == ']' or c == '}' {
					$depth = $depth - 1
				}
				spaced = c == ' ' or c == '\t' or c == '\n' or c == '\r'
				if !spaced {
					$out = $out.append(c)
				} else if $out.last() != Ok(' ') {
					$out = $out.append(' ')
				}
				$i = $i + 1
			}
		}
		Text.trim(Str.from_utf8_lossy($out))
	}

	## The definition the line at `start` (indented `indent`) is in, looking up: the first line above
	## it indented less, when that is `name = |…| {` (the line is in its block, `Block`), `name =
	## |…|` (the line starts its body, one expression on the lines after, `Expression`) or `name =`
	## (the line starts the binding's value, `Binding`).
	enclosing_def : List(U8), U64, U64 -> Try({ start : U64, indent : U64, name : Str, body : [Block, Expression, Binding] }, [None])
	enclosing_def = |bytes, start, indent| {
		var $at = Sql.previous_line(bytes, start)
		while Bool.True {
			line = $at?
			here = Sql.indent_of(bytes, line)
			if !Sql.is_blank_line(bytes, line) and here < indent {
				text = Text.trim(Text.cut(bytes, line, Text.line_end(bytes, line)))
				bound = Text.trim(text.drop_suffix("="))
				if text.ends_with("{") {
					return Sql.lambda_name(Text.trim(text.drop_suffix("{"))).map_ok(|name| { start: line, indent: here, name, body: Block })
				} else if text.ends_with("|") {
					return Sql.lambda_name(text).map_ok(|name| { start: line, indent: here, name, body: Expression })
				} else if text.ends_with("=") and !bound.is_empty() and Text.all_of(bound, |c| Text.is_word(c)) {
					return Ok({ start: line, indent: here, name: bound, body: Binding })
				} else {
					return Err(None)
				}
			}
			$at = Sql.previous_line(bytes, line)
		}
	}

	## The name a line's text (`text`, trimmed) defines a function by, `name! = |…|`: only its own
	## `|…|` after the `=`, not a lambda passed to a call (`name! = |x| each(|y|`), whose result isn't
	## the function's. `None` for another text.
	lambda_name : Str -> Try(Str, [None])
	lambda_name = |text| {
		split = text.split_first("=") ?? { before: "", after: "" }
		name = Text.trim(split.before)
		header = Text.trim(split.after)
		pipes = header.to_utf8().keep_if(|c| c == '|').len()
		if !name.is_empty() and Text.all_of(name, |c| Text.is_word(c) or c == '!') and header.starts_with("|") and header.ends_with("|") and pipes == 2 {
			Ok(name)
		} else {
			Err(None)
		}
	}

	## Where the call whose `(` is at `open` ends: after its `)`, strings and brackets inside counted.
	call_end : List(U8), U64 -> U64
	call_end = |bytes, open| {
		var $depth = 0
		var $i = open
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '"' {
				$i = Sql.literal(bytes, $i + 1).end
			} else {
				if c == '(' or c == '[' or c == '{' {
					$depth = $depth + 1
				} else if c == ')' or c == ']' or c == '}' {
					$depth = $depth - 1
					if $depth == 0 {
						return $i + 1
					}
				}
				$i = $i + 1
			}
		}
		$i
	}

	## Whether the expression the call whose `(` is at `open` starts gives its rows as they are: what
	## follows it, on its line or the lines after, is only `?` and `.map_err(…)`, which leave its
	## `Ok` alone. A `.` goes on with it even on the next line (`.map_ok(…)`), and a `(` or `[` only
	## right after it: one after a space or on the next line starts what comes next (`(a, b) = …`).
	ends_expression : List(U8), U64 -> Bool
	ends_expression = |bytes, open| {
		var $i = Sql.call_end(bytes, open)
		while Bool.True {
			before = $i
			$i = Text.skip_space(bytes, $i)
			if Text.at(bytes, $i) == '?' {
				$i = $i + 1
			} else if Text.starts_with_at(bytes, ".map_err(".to_utf8(), $i) {
				$i = Sql.call_end(bytes, $i + 8)
			} else if Text.at(bytes, $i) == '#' {
				$i = Text.line_end(bytes, $i)
			} else {
				next = Text.at(bytes, $i)
				return !(next == '.' or ((next == '(' or next == '[') and $i == before))
			}
		}
	}

	## Whether the call whose `(` is at `open` is its block's last expression: `ends_expression`,
	## and the next line with code closes the block (`}`).
	ends_block : List(U8), U64 -> Bool
	ends_block = |bytes, open| {
		if !Sql.ends_expression(bytes, open) {
			return Bool.False
		}
		var $i = Sql.call_end(bytes, open)
		while Bool.True {
			$i = Text.skip_space(bytes, $i)
			if Text.at(bytes, $i) == '?' {
				$i = $i + 1
			} else if Text.starts_with_at(bytes, ".map_err(".to_utf8(), $i) {
				$i = Sql.call_end(bytes, $i + 8)
			} else if Text.at(bytes, $i) == '#' {
				$i = Text.line_end(bytes, $i)
			} else {
				return Text.at(bytes, $i) == '}'
			}
		}
	}

	## `T` in an annotation `List(T)`, or `Try(List(T), …)`; `""` for another.
	list_item : Str -> Str
	list_item = |typed| {
		text = Text.trim(typed)
		inner = |wrapper|
			if text.starts_with("${wrapper}(") and text.ends_with(")") {
				Ok(text.drop_prefix("${wrapper}(").drop_suffix(")"))
			} else {
				Err(None)
			}
		match inner("Try") {
			Ok(args) => Sql.list_item(Sql.top_level(args).first() ?? "")
			Err(_) =>
				match inner("List") {
					Ok(item) if Sql.top_level(item).len() == 1 => Text.trim(item)
					_ => ""
				}
		}
	}

	## `T` in the annotation of a `Db.one!`'s row: `T` itself (`row : T`, before `row =
	## Db.one!(…)?`), or `Try(T, …)`; `""` for a `List(…)`, which no row is.
	one_item : Str -> Str
	one_item = |typed| {
		text = Text.trim(typed)
		if text.starts_with("Try(") and text.ends_with(")") {
			Sql.top_level(text.drop_prefix("Try(").drop_suffix(")")).first() ?? ""
		} else if text.starts_with("List(") {
			""
		} else {
			text
		}
	}

	## `T` in the annotation of a `Db.maybe!`'s answer: `[Found(T), Missing]` (`row : …`, before
	## `row = Db.maybe!(…)?`), its tags in either order, or a `Try` of it; `""` for another.
	maybe_item : Str -> Str
	maybe_item = |typed| {
		text = Text.trim(Sql.one_item(typed))
		if text.starts_with("[") and text.ends_with("]") {
			tags = Sql.top_level(text.drop_prefix("[").drop_suffix("]"))
			found = tags.find_first(|tag| tag.starts_with("Found(") and tag.ends_with(")"))
			if tags.len() == 2 and tags.contains("Missing") {
				found.map_ok(|tag| Text.trim(tag.drop_prefix("Found(").drop_suffix(")"))) ?? ""
			} else {
				""
			}
		} else {
			""
		}
	}

	## A function's result type, from its annotation: what follows its last `=>` or `->` (outside
	## brackets); `""` for an annotation that isn't a function's.
	result_of : Str -> Str
	result_of = |typed| {
		bytes = typed.to_utf8()
		var $depth = 0
		var $after = Err(None)
		var $i = 0
		while $i + 1 < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '(' or c == '[' or c == '{' {
				$depth = $depth + 1
			} else if c == ')' or c == ']' or c == '}' {
				$depth = $depth - 1
			} else if $depth == 0 and (c == '=' or c == '-') and Text.at(bytes, $i + 1) == '>' {
				$after = Ok($i + 2)
			}
			$i = $i + 1
		}
		match $after {
			Ok(at) => Text.trim(Text.rest(bytes, at))
			Err(_) => ""
		}
	}

	## `text` split at its commas outside brackets, each part trimmed.
	top_level : Str -> List(Str)
	top_level = |text| {
		bytes = text.to_utf8()
		var $parts = []
		var $depth = 0
		var $start = 0
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '(' or c == '[' or c == '{' {
				$depth = $depth + 1
			} else if c == ')' or c == ']' or c == '}' {
				$depth = $depth - 1
			} else if c == ',' and $depth == 0 {
				$parts = $parts.append(Text.trim(Text.cut(bytes, $start, $i)))
				$start = $i + 1
			}
			$i = $i + 1
		}
		$parts.append(Text.trim(Text.rest(bytes, $start))).keep_if(|part| !part.is_empty())
	}

	## A type a module declares (`declared`): its name, and what it is: a plain alias and what it
	## stands for (on one line), one with parameters, a nominal type, or an alias whose text rocx can't
	## read.
	Named : { name : Str, is : [Alias(Str), Parameters, Nominal, Unreadable] }

	## The types a module declares (`declared`): inside its nominal type's `.{ … }`, which others name
	## `Module.Row`; and at its top level, which only it can name.
	Declared : { inside : List(Named), outside : List(Named) }

	## The types a module declares: inside its nominal type's `.{ … }` (indented once: `Row :`,
	## `Kind :=`), and at its top level, each with what it is (`declared_as`).
	declared : List(U8) -> Declared
	declared = |bytes| {
		var $inside = []
		var $outside = []
		var $start = 0
		for line in Str.from_utf8_lossy(bytes).split_on("\n") {
			once = line.starts_with("\t") and !line.starts_with("\t\t")
			top = !line.starts_with("\t") and !line.starts_with(" ")
			text = Text.trim(line)
			name = Str.from_utf8_lossy(text.to_utf8().take_first(Text.run_end(text.to_utf8(), 0, Text.is_word)))
			after = Text.trim(text.drop_prefix(name))
			type_like = Text.is_upper(text.to_utf8().first() ?? 0) and (after.starts_with(":") or after.starts_with("("))
			if type_like and once {
				$inside = $inside.append({ name, is: Sql.declared_as(bytes, $start, after) })
			} else if type_like and top {
				$outside = $outside.append({ name, is: Sql.declared_as(bytes, $start, after) })
			}
			$start = $start + line.count_utf8_bytes() + 1
		}
		{ inside: $inside, outside: $outside }
	}

	## What the type declared on the line at `start` is, from what follows its name (`after`): one with
	## parameters (`Pair(a) : …`), a nominal one (`:=`, `::`), or a plain alias and what follows its
	## `:`, read as an annotation is, from the next line when nothing follows it on its own.
	declared_as : List(U8), U64, Str -> [Alias(Str), Parameters, Nominal, Unreadable]
	declared_as = |bytes, start, after|
		if after.starts_with("(") {
			Parameters
		} else if after.starts_with(":=") or after.starts_with("::") {
			Nominal
		} else {
			colon = Text.index_of_byte(bytes, ':', start) ?? start
			on_its_line = Sql.balanced(bytes, colon + 1)
			stands_for = if (on_its_line.is_empty()) Sql.balanced(bytes, Text.line_end(bytes, colon) + 1) else on_its_line
			if (stands_for.is_empty()) Unreadable else Alias(stands_for)
		}

	## A type's text as words: each capitalized name not after a `.` (`Row`, `Db`), and what is
	## between them.
	words : Str -> List([Name(Str), Other(Str)])
	words = |text| {
		bytes = text.to_utf8()
		var $out = []
		var $i = 0
		var $start = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			starts = Text.is_upper(c) and ($i == 0 or !(Text.is_word(Text.at(bytes, $i - 1)) or Text.at(bytes, $i - 1) == '.'))
			if starts {
				end = Text.run_end(bytes, $i, Text.is_word)
				if $i > $start {
					$out = $out.append(Other(Text.cut(bytes, $start, $i)))
				}
				$out = $out.append(if (Text.at(bytes, end) == '.') Other(Text.cut(bytes, $i, end)) else Name(Text.cut(bytes, $i, end)))
				$i = end
				$start = end
			} else {
				$i = $i + 1
			}
		}
		if $start < bytes.len() {
			$out = $out.append(Other(Text.rest(bytes, $start)))
		}
		$out
	}

	## The string literal whose text starts at `start` (just after its `"`): its text, unescaped
	## (`\"`, `\\`, `\$`, `\n`, `\r`, `\t`), whether it interpolates (`${…}`), and where it ends
	## (after its closing `"`).
	literal : List(U8), U64 -> { text : Str, interpolated : Bool, end : U64 }
	literal = |bytes, start| {
		var $out = []
		var $interpolated = Bool.False
		var $i = start
		while $i < bytes.len() and Text.at(bytes, $i) != '"' {
			c = Text.at(bytes, $i)
			if c == '\\' {
				escaped = Text.at(bytes, $i + 1)
				$out = $out.append(
					if escaped == 'n' {
						'\n'
					} else if escaped == 'r' {
						'\r'
					} else if escaped == 't' {
						'\t'
					} else {
						escaped
					},
				)
				$i = $i + 2
			} else if c == '$' and Text.at(bytes, $i + 1) == '{' {
				$interpolated = Bool.True
				$i = Sql.interpolation_end(bytes, $i + 2)
			} else {
				$out = $out.append(c)
				$i = $i + 1
			}
		}
		{ text: Str.from_utf8_lossy($out), interpolated: $interpolated, end: $i + 1 }
	}

	## Where an interpolation that starts at `start` (after its `${`) ends: after its `}`, braces and
	## strings inside it counted.
	interpolation_end : List(U8), U64 -> U64
	interpolation_end = |bytes, start| {
		var $depth = 1
		var $i = start
		while $i < bytes.len() and $depth > 0 {
			c = Text.at(bytes, $i)
			if c == '"' {
				$i = Sql.literal(bytes, $i + 1).end
			} else {
				if c == '{' {
					$depth = $depth + 1
				} else if c == '}' {
					$depth = $depth - 1
				}
				$i = $i + 1
			}
		}
		$i
	}

	## How many items the list literal at `open` (its `[`) has: its commas outside brackets and
	## strings, a trailing comma not counted.
	list_items : List(U8), U64 -> Try(U64, [Unclosed])
	list_items = |bytes, open| {
		var $depth = 0
		var $items = 0
		var $pending = Bool.False
		var $i = open
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '"' {
				$pending = Bool.True
				$i = Sql.literal(bytes, $i + 1).end
			} else {
				if c == '[' or c == '(' or c == '{' {
					$depth = $depth + 1
					if $depth > 1 {
						$pending = Bool.True
					}
				} else if c == ']' or c == ')' or c == '}' {
					$depth = $depth - 1
					if $depth == 0 {
						return Ok(if ($pending) $items + 1 else $items)
					}
				} else if c == ',' and $depth == 1 {
					$items = $items + 1
					$pending = Bool.False
				} else if c == '#' {
					$i = Text.line_end(bytes, $i) - 1
				} else if !Text.is_space_at(bytes, $i) {
					$pending = Bool.True
				}
				$i = $i + 1
			}
		}
		Err(Unclosed)
	}

	## The statements to describe: each literal's SQL, in the order found.
	statements : List(Found) -> List(Str)
	statements = |found|
		found.keep_oks(
			|each|
				match each.sql {
					Literal(text) => Ok(text)
					_ => Err(NoSql)
				},
		)

	## The engine the server checked the statements on, as its answer to `--describe-sql` names it
	## (`engine_of`): one rocx doesn't know is `Other`, as it is named.
	Engine : [Sqlite, Turso, Postgres, Other(Str)]

	## What the server said of the app's statements, its answer to `--describe-sql` read once
	## (`described_of`): the engine it checked them on, and what it said of each, in their order.
	Described : { engine : Engine, statements : List(Value) }

	## The server's answer to `--describe-sql` (`{ engine, statements }`), read.
	described_of : Value -> Described
	described_of = |value| { engine: Sql.engine_of(Value.str(Value.field(value, "engine"))), statements: Value.items(Value.field(value, "statements")) }

	## An engine, from the server's answer (`"sqlite"`).
	engine_of : Str -> Engine
	engine_of = |named|
		match named {
			"sqlite" => Sqlite
			"turso" => Turso
			"postgres" => Postgres
			other => Other(other)
		}

	## An engine as people write it (`SQLite`).
	engine_name : Engine -> Str
	engine_name = |engine|
		match engine {
			Sqlite => "SQLite"
			Turso => "Turso"
			Postgres => "Postgres"
			Other(named) => named
		}

	## An engine as a description names it for `DbCheck.description` (`sqlite`), which reads it.
	engine_word : Engine -> Str
	engine_word = |engine|
		match engine {
			Sqlite => "sqlite"
			Turso => "turso"
			Postgres => "postgres"
			Other(named) => named
		}

	## What is wrong with each literal statement, given what the engine said of each (`described`,
	## the server's answer to `--describe-sql`: `{ engine, statements }`, in the order of
	## `statements`): a problem at each call (D-255), then lines that say what stopped the check app
	## (`checked_rows`) and, last, sum up: the rows checked and those not read (their type unread, or
	## one the check app couldn't name), then the calls whose SQL isn't checked; with `verbose`, each
	## of those, and why, listed before it. `ok` when there is no problem, and the check app compiled.
	report : List(Found), Described, Rows, Bool -> { problems : List(Problem), lines : List(Str), ok : Bool }
	report = |found, described, checked_rows, verbose| {
		engine = Sql.engine_name(described.engine)
		answers = described.statements
		var $problems = []
		var $listed = []
		var $unchecked = 0.U64
		var $unread = 0.U64
		var $index = 0
		var $checked = 0
		for each in found {
			at = "${each.file}:${each.line.to_str()}:${each.column.to_str()}"
			match each.sql {
				Literal(_) => {
					answer = answers.get($index) ?? Null
					$index = $index + 1
					$checked = $checked + 1
					spot = Spot({ line: each.line, column: each.column })
					for problem in Sql.problems(answer, each.given, engine) {
						$problems = $problems.append(Problem.error(Path(each.file), spot, problem))
					}
					for refused in checked_rows.refused.keep_if(|row| row.at == at) {
						$problems = $problems.append(Problem.error(Path(each.file), spot, refused.said))
					}
					# Rows not read are said, never passed over: those the scan has no type for (of a
					# statement the engine took; one it refused is said as that), and those whose type
					# the check app couldn't name.
					match each.row {
						Typed(_) => {
							for skipped in checked_rows.skipped.keep_if(|row| row.at == at) {
								$unread = $unread + 1
								$listed = $listed.append("${at}: rows not read: ${skipped.said}")
							}
						}
						Untyped(why) => {
							if Value.is_null(Value.field(answer, "error")) {
								$unread = $unread + 1
								$listed = $listed.append("${at}: rows not read: ${Sql.unread_said(why, each)}")
							}
						}
						NoRows => {}
						# A literal's SQL is checked: `found_at` gives it a row type, or `NoRows`.
						SqlNotChecked => {}
					}
				}
				Interpolated => {
					$unchecked = $unchecked + 1
					$listed = $listed.append("${at}: not checked: its SQL is interpolated")
				}
				Variable => {
					$unchecked = $unchecked + 1
					$listed = $listed.append("${at}: not checked: its SQL isn't a string literal at the call")
				}
				Unchecked => {
					$unchecked = $unchecked + 1
					$listed = $listed.append("${at}: not checked: Db.unchecked")
				}
			}
		}
		wrong = $problems.len()
		said = if (wrong == 0) "no problems" else Sql.counted(wrong, "problem", "problems")
		failed = checked_rows.failed
		# Rows not read are counted in the parenthesis, unless the check app didn't compile, which
		# the parenthesis says instead.
		unread_rows = if (failed.is_empty()) $unread else 0
		# `--verbose` is pointed at once, after the last count of what wasn't checked: the calls', and
		# the rows not read named there too, or else the rows'.
		left =
			if $unchecked == 0 {
				""
			} else {
				and_rows = if (unread_rows == 0) "" else ", and the rows not read"
				", ${Sql.counted($unchecked, "call", "calls")} not checked (--verbose lists them${and_rows})"
			}
		# `rows` says each call it couldn't name the rows of once.
		skipped = checked_rows.skipped.len()
		read = if (checked_rows.checked > skipped) checked_rows.checked - skipped else 0
		not_read =
			if unread_rows == 0 {
				""
			} else if $unchecked == 0 {
				", ${unread_rows.to_str()} not read; --verbose lists them"
			} else {
				", ${unread_rows.to_str()} not read"
			}
		against =
			if !failed.is_empty() {
				" (not every row checked: the check app didn't compile)"
			} else if read == 0 and unread_rows == 0 {
				""
			} else {
				" (the rows of ${read.to_str()} against their records${not_read})"
			}
		summary = if ($checked == 0) "rocx check --sql: no statements to check${left}" else "rocx check --sql: ${Sql.counted($checked, "statement", "statements")} checked on ${engine}${against}: ${said}${left}"
		listed = if (verbose) $listed else []
		# rocx's own app not compiling is an error, whatever the app's statements are: a check that
		# can't run says so, and fails, so that no app's rows go unchecked unseen.
		broken = failed.map(|why| "rocx check --sql: the check app didn't compile, so not every row was checked: ${why}")
		{ problems: $problems, lines: broken.concat(listed).append(summary), ok: wrong == 0 and failed.is_empty() }
	}

	## Why the type of a call's rows wasn't read (`Unread`), as `--verbose` says it.
	unread_said : Unread, Found -> Str
	unread_said = |why, found| {
		file = Fs.basename(found.file)
		shape = Sql.annotated_as(found.call)
		match why {
			NotAnnotated => "the binding the call is the value of, or the function it is the body of, has no annotation (${shape})"
			InExpression => "the call isn't a binding's whole value (${shape}) nor a function's body, and the check doesn't follow its rows' type through the code around it (`Ok(…)` or a helper around it, `.map_ok(…)` after it, a match's arm)"
			NotItsShape(typed) => "their annotation, `${typed}`, doesn't show them as ${shape} does (a type of another module's that stands for them, say)"
			Private(name, Parameters) => "their type names ${name}, which ${file} keeps to itself and which takes parameters: rocx writes out only a plain alias"
			Private(name, Nominal) => "their type names ${name}, a nominal type ${file} keeps to itself, which the check app can't name"
			Private(name, TooDeep) => "their type names ${name}, which ${file} keeps to itself through more aliases than rocx writes out"
			Private(name, Unreadable) => "their type names ${name}, which ${file} keeps to itself, and rocx can't read what it stands for"
			NotImportable => "their type is one of ${file}'s own, and the check app can't import ${file}"
		}
	}

	## The annotation a call's rows are read from, as `unread_said` shows it.
	annotated_as : Call -> Str
	annotated_as = |call|
		match call {
			All => "`rows : List(T)`"
			One => "`row : T`"
			Maybe => "`row : [Found(T), Missing]`"
			# No row is read from `Db.run!`'s, a count; said only for the match to be whole.
			Run => "`Db.run!`'s count, no row"
		}

	## What the check app said of the rows (`rows`): how many it checked, those it refused and why,
	## those it couldn't check and why (each at its call, once), and what stopped it compiling (`failed`),
	## which leaves its rows unchecked.
	Rows : { checked : U64, refused : List({ at : Str, said : Str }), skipped : List({ at : Str, said : Str }), failed : List(Str) }

	## No rows checked.
	no_rows : Rows
	no_rows = { checked: 0, refused: [], skipped: [], failed: [] }

	## The check app (D-058, `build/sql/check/main.roc` beside a copy of the app): the app's header
	## (`dir`'s main.roc) with dbcheck added (`dbcheck`: packages/dbcheck/main.roc's path from the
	## app's directory, worked out from where both really are, since from two paths named from the
	## working directory it can't be when the app's starts with more `..` than rocx's), the imports
	## of the modules each call is in, the names a tag union is tried with (`Tags`), and for each
	## call whose rows the scan typed (`Typed`) and whose statement the engine described
	## (`described`), a constant `DbCheck.Rows(T, Tags)` whose string is the description, which the
	## compiler checks (`packages/dbcheck`). `entries`: the line of each constant's string, and its
	## call.
	check_app! : Str, List(Found), Described, Str => { text : Str, entries : List({ line : U64, at : Str }) }
	check_app! = |dir, found, described, dbcheck| {
		main_path = Fs.join([dir, "main.roc"])
		check_path = Fs.join([dir, "build", "sql", "check", "main.roc"])
		deps =
			match Build.app_header(Fs.read_or_empty!(main_path), Bool.True) {
				Ok(text) => Text.trim(text).drop_suffix(",")
				Err(NotFound) => return { text: "", entries: [] }
			}
		shown = Fs.dotted(dbcheck)
		# Moved between absolute paths: from inside the app (`rocx dev` there, `dir` is `.`) a relative
		# `../../packages/…` can't be moved by two relative ones.
		here = Fs.cwd!()
		header = Build.move_header("app [program] { ${deps}, dbcheck: ${Text.roc_string(shown)} }", Fs.resolve(here, [main_path]), Fs.resolve(here, [check_path]))
		engine = described.engine
		answers = described.statements
		var $index = 0
		var $imports = ["import pf.Server", "import dbcheck.DbCheck"]
		var $named = ["Server", "DbCheck"]
		var $lines = []
		var $entries = []
		var $read = []
		for each in found {
			match each.sql {
				Literal(_) => {
					answer = answers.get($index) ?? Null
					$index = $index + 1
					match each.row {
						# A statement the engine refused has no columns to check its rows against.
						Typed(typed) if Value.is_null(Value.field(answer, "error")) => {
							relative = Fs.relative(dir, each.file)
							if !$read.contains((relative, typed.qualified)) {
								$read = $read.append((relative, typed.qualified))
								for line in Sql.imports_of(relative, Fs.read_or_empty!(each.file), typed.qualified) {
									named = Sql.import_name(line)
									if !$imports.contains(line) and !$named.contains(named) {
										$imports = $imports.append(line)
										$named = $named.append(named)
									}
								}
							}
							at = "${each.file}:${each.line.to_str()}:${each.column.to_str()}"
							n = $entries.len() + 1
							$lines = $lines.concat(["", "## ${at}", "q${n.to_str()} : DbCheck.Rows(${typed.text}, Tags)", "q${n.to_str()} = ${Text.roc_string(Sql.description(at, engine, answer))}"])
							$entries = $entries.append({ line: $lines.len(), at })
						}
						Typed(_) => {}
						# `report` says these: rows whose type the scan couldn't read.
						Untyped(_) => {}
						NoRows => {}
						SqlNotChecked => {}
					}
				}
				# `report` says these: calls whose SQL isn't checked, nor their rows.
				Interpolated => {}
				Variable => {}
				Unchecked => {}
			}
		}
		if $entries.is_empty() {
			return { text: "", entries: [] }
		}
		var $codes = []
		for path in Sql.sources!(dir) {
			$codes = $codes.append(Fs.read_or_empty!(path))
		}
		tags = Routes.tag_names($codes)
		quoted = Str.join_with(tags.map(Text.roc_string), ", ")
		before = [
			"## Written by rocx check --sql (D-058): each constant below is a call's rows, its string what",
			"## the database said of the statement's columns, which DbCheck.Rows checks when this compiles.",
			header,
			"",
		].concat($imports).concat([
			"",
			"## The names a tag union in a row is tried with: the capitalized words in the app's code.",
			"Tags := [].{",
			"\tnames : () -> List(Str)",
			"\tnames = || [${quoted}]",
			"}",
		])
		used = Str.join_with($entries.map_with_index(|_, i| "DbCheck.Rows.at(q${(i + 1).to_str()})"), ", ")
		after = [
			"",
			"program = {",
			"\tinit!: |_started| Ok({}),",
			"\trespond!: |_, _| Server.response({ body: Text(Str.join_with([${used}], \"\\n\")) }),",
			"\tdatabase: Sqlite(\"check.db\"),",
			"\tmigrations: [],",
			"\tactors: [],",
			"\tplugins: [],",
			"\troutes: [],",
			"}",
			"",
		]
		header_lines = Str.join_with(before, "\n").split_on("\n").len()
		{
			text: Str.join_with(before.concat($lines).concat(after), "\n"),
			entries: $entries.map(|entry| { ..entry, line: entry.line + header_lines }),
		}
	}

	## The app's own .roc and .rocx files (not those under `skipped_dirs`).
	sources! : Str => List(Str)
	sources! = |dir| {
		skip = |path| Sql.skipped_dirs.contains(Fs.basename(path))
		Fs.files!(dir, ".roc", skip).concat(Fs.files!(dir, ".rocx", skip))
	}

	## A statement's description as `DbCheck.description` reads it: where its call is and the
	## engine, then a line a column (its name, kind, type, origin, `yes`/`no`/`` not null).
	description : Str, Engine, Value -> Str
	description = |at, engine, answer| {
		columns = Value.items(Value.field(answer, "columns")).map(
			|column| {
				text = |key| if (Value.is_null(Value.field(column, key))) "" else Value.str(Value.field(column, key))
				table = text("table")
				origin = if (table.is_empty()) "" else "${table}.${text("column")}"
				not_null =
					match Value.field(column, "not_null") {
						Boolean(yes) => if (yes) "yes" else "no"
						_ => ""
					}
				Str.join_with([text("name"), text("kind"), text("type"), origin, not_null], "\t")
			},
		)
		Str.join_with(["${at}\t${Sql.engine_word(engine)}"].concat(columns), "\n")
	}

	## The imports the check app takes from the module at `relative` (from the app's directory),
	## `code`: its package imports as they are, its modules' with their paths from the app's
	## directory; the module itself too when the row names its types (`qualified`). A file's
	## (`import "…" as … : Str`) and an import that renames (`as`, `exposing`) are left out.
	imports_of : Str, Str, Bool -> List(Str)
	imports_of = |relative, code, qualified| {
		here = Fs.dirname(relative)
		path_of = |target| {
			joined = Fs.normalize(if (here == "." or here.is_empty()) target else "${here}/${target}")
			if (joined.starts_with("..")) Err(Outside) else Ok("import ${joined}")
		}
		var $out = []
		for line in code.split_on("\n") {
			if line.starts_with("import ") and !line.starts_with("import \"") and !line.contains(" as ") and !line.contains(" exposing") {
				target = Text.trim(line.drop_prefix("import "))
				first = (target.split_on("/").first() ?? "")
				is_package = !target.contains("/") and target.contains(".") and !target.starts_with(".")
				if is_package {
					$out = $out.append("import ${target}")
				} else if first != "" {
					match path_of(target) {
						Ok(imported) => {
							$out = $out.append(imported)
						}
						Err(Outside) => {}
					}
				}
			}
		}
		if qualified {
			match path_of(Fs.basename(relative).drop_suffix(".roc")) {
				Ok(itself) => $out.append(itself)
				Err(Outside) => $out
			}
		} else {
			$out
		}
	}

	## The name an import line brings in: `Store` for `import ../Store`, `Db` for `import pf.Db`.
	import_name : Str -> Str
	import_name = |line| {
		target = line.drop_prefix("import ")
		last = target.split_on("/").last() ?? target
		last.split_on(".").last() ?? last
	}

	## What `roc check` said of the check app (`output`; `code`, its exit code; `check`, the check
	## app's directory as the report names it; its `entries`): each constant whose string
	## `DbCheck.Rows` refused, with what it said; each the compiler couldn't check (a type the app
	## can't name there), once; and `failed`, what stopped the check app compiling, so that its rows
	## weren't checked: an error that isn't a row's (in the check app, or in the copy of the app's
	## modules beside it), its title and place and then what the compiler said, indented; or an
	## exit that isn't `roc check`'s 0, 2 (warnings) or 1 with an error rocx read.
	rows : Str, I32, Str, List({ line : U64, at : Str }) -> Rows
	rows = |output, code, check, entries| {
		var $refused = []
		var $skipped = []
		var $failed = []
		var $errors = 0
		for said_of in ("\n${output}").split_on("\n── ") {
			lines = said_of.split_on("\n")
			title_line = (lines.first() ?? "").drop_prefix("── ")
			if title_line.starts_with("✗") {
				$errors = $errors + 1
				said_words = title_line.split_on(" ").keep_if(|word| !word.is_empty() and !word.starts_with("─")).drop_first(1)
				# The last word is where, unless the compiler said nowhere (a package it couldn't load).
				last = said_words.last() ?? ""
				place = if (last.contains(":")) last else ""
				title = Str.join_with(if (place.is_empty()) said_words else said_words.drop_last(1), " ")
				parts = place.split_on(":")
				file = parts.first() ?? ""
				line = U64.from_str(parts.get(1) ?? "") ?? 0
				entry = if (file == "main.roc") entries.find_first(|each| line == each.line or line + 1 == each.line) else Err(NotFound)
				match entry {
					Ok(at) => {
						said = Sql.returned(lines)
						if said.is_empty() {
							# Once a call, however many of its type's names the check app couldn't name.
							if !$skipped.any(|skipped| skipped.at == at.at) {
								$skipped = $skipped.append({ at: at.at, said: "the check couldn't name their type (${title})" })
							}
						} else {
							$refused = $refused.append({ at: at.at, said: Sql.without_place(said, at.at) })
						}
					}
					Err(_) => {
						located = if (place.is_empty()) "" else " at ${check}/${place}"
						$failed = $failed.append(Str.join_with(["${title}${located}"].concat(Sql.indented(lines.drop_first(1))), "\n"))
					}
				}
			}
		}
		if code != 0 and code != 1 and code != 2 {
			$failed = $failed.append(Str.join_with(["roc check stopped (exit code ${code.to_str()})"].concat(Sql.indented(output.split_on("\n").take_last(20))), "\n"))
		} else if code == 1 and $errors == 0 {
			$failed = $failed.append(Str.join_with(["roc check failed, and said no error rocx could read"].concat(Sql.indented(output.split_on("\n").take_last(20))), "\n"))
		}
		{ checked: entries.len(), refused: $refused, skipped: $skipped, failed: $failed }
	}

	## What DbCheck said of a row (`said`, the compiler's wrapped lines joined with a space) without
	## the place it starts with (`place`, the call's) and the `: ` after it. The compiler wraps a long
	## place too, at a `-` as well as a space, so a space in `said` where `place` has none is passed
	## over; `said` as it is when it doesn't start with `place`.
	without_place : Str, Str -> Str
	without_place = |said, place| {
		bytes = said.to_utf8()
		want = "${place}:".to_utf8()
		var $i = 0
		var $j = 0
		while $j < want.len() {
			if $i >= bytes.len() {
				return said
			} else if Text.at(bytes, $i) == Text.at(want, $j) {
				$i = $i + 1
				$j = $j + 1
			} else if Text.at(bytes, $i) == ' ' {
				$i = $i + 1
			} else {
				return said
			}
		}
		Text.trim_start(Text.rest(bytes, $i))
	}

	## A compiler's report's lines, two spaces in, without the blank lines it starts and ends with.
	indented : List(Str) -> List(Str)
	indented = |lines| {
		var $kept = lines
		while ($kept.first() ?? "x").trim().is_empty() and !$kept.is_empty() {
			$kept = $kept.drop_first(1)
		}
		while ($kept.last() ?? "x").trim().is_empty() and !$kept.is_empty() {
			$kept = $kept.drop_last(1)
		}
		$kept.map(|line| if (line.trim().is_empty()) "" else "  ${line}")
	}

	## The message a report quotes after "It returned this error message:", its lines joined.
	returned : List(Str) -> Str
	returned = |lines| {
		var $in = Bool.False
		var $out = []
		for line in lines {
			if $in {
				text = Text.trim(line)
				if !text.is_empty() {
					$out = $out.append(text)
				} else if !$out.is_empty() {
					return Str.join_with($out, " ")
				}
			} else if Text.trim(line) == "It returned this error message:" {
				$in = Bool.True
			}
		}
		Str.join_with($out, " ")
	}

	## `n` things: `1 call`, `2 calls`.
	counted : U64, Str, Str -> Str
	counted = |n, one, many| "${n.to_str()} ${if (n == 1) one else many}"

	## What is wrong with one statement, from what the engine said of it (`answer`) and the
	## parameters its call gives: the engine's error, parameters not named `$1`, `$2`…, one given
	## and not used, one used and not given, or one skipped.
	problems : Value, [Count(U64), Unknown], Str -> List(Str)
	problems = |answer, given, engine| {
		error = Value.field(answer, "error")
		if !Value.is_null(error) {
			return ["${engine} refuses it: ${Value.str(error)}"]
		}
		names = Value.items(Value.field(answer, "params")).map(Value.str)
		var $numbers = []
		var $said = []
		for name in names {
			match U64.from_str(name.drop_prefix("$").drop_prefix("?")) {
				Ok(n) if n >= 1 and (name.starts_with("$") or name.starts_with("?")) => {
					$numbers = $numbers.append(n)
				}
				_ => {
					$said = $said.append("parameter `${name}`: name the parameters $1, $2, …")
				}
			}
		}
		used = $numbers
		highest = used.fold(0, |most, n| if (n > most) n else most)
		match given {
			Count(k) => {
				plural = if (k == 1) "1 parameter is" else "${k.to_str()} parameters are"
				var $out = $said
				for n in used {
					if n > k {
						$out = $out.append("the statement uses $${n.to_str()}, and ${plural} given")
					}
				}
				var $n = 1
				while $n <= k {
					if !used.contains($n) {
						$out = $out.append("parameter $${$n.to_str()} is given, and the statement doesn't use it")
					}
					$n = $n + 1
				}
				$out
			}
			Unknown => {
				var $out = $said
				var $n = 1
				while $n < highest {
					if !used.contains($n) {
						$out = $out.append("the statement uses $${highest.to_str()} and not $${$n.to_str()}: every parameter is given up to the last, and each must be used")
					}
					$n = $n + 1
				}
				$out
			}
		}
	}
}

expect {
	found = Sql.scan_text("Store.roc", "rows = Db.all!(\"select id from notes where author = $1\", [Int(author)])?")
	found == [{ file: "Store.roc", line: 1, column: 8, call: All, sql: Literal("select id from notes where author = $1"), given: Count(1), row: Untyped(NotAnnotated) }]
}

# A binding's whole value though the next line starts with `(` (a tuple bound): that is what comes
# next, not a call of what the query gave. One right after it (`Db.all!(…)(x)`) goes on with it.
expect {
	text = "\tkept : [Found({ a : I64 }), Missing]\n\tkept = Db.maybe!(\n\t\t\"select a from t\",\n\t\t[],\n\t)?\n\t(x, y) =\n\t\tmatch kept {\n"
	found = Sql.scan_text("S.roc", text)
	found.map(|each| each.row) == [Typed({ text: "{ a : I64 }", qualified: Bool.False })]
}
expect Sql.ends_expression("Db.all!(\"select 1\", [])(x)".to_utf8(), 7) == Bool.False
expect Sql.ends_expression("Db.all!(\"select 1\", [])?\n\t[a, b] = c".to_utf8(), 7)

# A literal's escapes; a list over lines with a trailing comma, a comma inside a string, a call inside.
expect {
	text = "\t_ = Db.run!(\n\t\t\"update t set a = $1 where b = \\\"x\\\" and c = $2\",\n\t\t[\n\t\t\tText(\"a, b\"),\n\t\t\tdec(grams),\n\t\t],\n\t)?\n"
	found = Sql.scan_text("S.roc", text)
	found == [{ file: "S.roc", line: 1, column: 6, call: Run, sql: Literal("update t set a = $1 where b = \"x\" and c = $2"), given: Count(2), row: NoRows }]
}

# Interpolated, in a variable, Db.unchecked, a comment, a string, another module's Db.
expect {
	text = "a = Db.all!(\"select \${cols} from t\", [])\nb = Db.all!(sql, params)\nc = Db.run!(Db.unchecked(\"delete from orders\"), [])\n# Db.all!(\"select 1\", [])\nd = \"Db.all!(\"\ne = MyDb.all!(\"x\", [])\n"
	found = Sql.scan_text("S.roc", text)
	found.map(|each| each.sql) == [Interpolated, Variable, Unchecked]
}

# A list that isn't a literal gives no count; an empty one is 0.
expect {
	found = Sql.scan_text("S.roc", "Db.all!(\"select 1\", params)\nDb.run!(\"delete from t\", [])")
	found.map(|each| each.given) == [Unknown, Count(0)]
}

expect Sql.problems(Object([{ key: "error", value: Text("no such column: x") }]), Unknown, "SQLite") == ["SQLite refuses it: no such column: x"]

# Parameters: one too many given, one used and not given, one skipped, one misnamed.
expect {
	described = |names| Object([{ key: "params", value: Value.strs(names) }, { key: "columns", value: Array([]) }])
	Sql.problems(described(["$1"]), Count(2), "SQLite")
		== ["parameter $2 is given, and the statement doesn't use it"]
		and Sql.problems(described(["$1", "$2"]), Count(1), "SQLite")
			== ["the statement uses $2, and 1 parameter is given"]
		and Sql.problems(described(["$1", "$3"]), Unknown, "SQLite")
			== ["the statement uses $3 and not $2: every parameter is given up to the last, and each must be used"]
		and Sql.problems(described([":name"]), Unknown, "SQLite")
			== ["parameter `:name`: name the parameters $1, $2, …"]
		and Sql.problems(described(["$1", "$2"]), Count(2), "Postgres")
			== []
}

# A report: the engine's refusal at its call, a parameter count off, what wasn't checked summed up:
# a call's SQL in a variable, and rows whose binding has no annotation, counted beside those checked.
expect {
	found = Sql.scan_text("S.roc", "a = Db.all!(\"select kcals from foods\", [])\nb = Db.run!(\"delete from t where id = $1\", [Int(1), Int(2)])\nc = Db.all!(sql, [])\nd = Db.all!(\"select 1 as one\", [])\n")
	described = Object([
		{ key: "engine", value: Text("sqlite") },
		{
			key: "statements",
			value: Array([
				Object([{ key: "error", value: Text("no such column: kcals") }]),
				Object([{ key: "params", value: Value.strs(["$1"]) }, { key: "columns", value: Array([]) }]),
				Object([{ key: "params", value: Array([]) }, { key: "columns", value: Array([]) }]),
			]),
		},
	])
	Sql.report(found, Sql.described_of(described), Sql.no_rows, Bool.False)
		== {
			problems: [
				Problem.error(Path("S.roc"), Spot({ line: 1, column: 5 }), "SQLite refuses it: no such column: kcals"),
				Problem.error(Path("S.roc"), Spot({ line: 2, column: 5 }), "parameter $2 is given, and the statement doesn't use it"),
			],
			lines: [
				"rocx check --sql: 3 statements checked on SQLite (the rows of 0 against their records, 1 not read): 2 problems, 1 call not checked (--verbose lists them, and the rows not read)",
			],
			ok: Bool.False,
		}
}

# Row types: a binding's annotation (a List, a Try of one), a function's result when the call is its
# body (one line, or a block's last expression), a module's own type qualified, an alias it keeps to
# itself written out; none for a call whose rows go on into something else, nor for `Db.run!`.
expect {
	text =
		\\Store := [].{
		\\	Row : { id : I64, kind : Kind }
		\\	Kind : [Small, Large]
		\\
		\\	one! = || {
		\\		rows : List({ id : I64, note : Db.Nullable(Str) })
		\\		rows = Db.all!("select id, note from notes", [])?
		\\		tried : Try(List(Plate.Entry), [DbErr(Str), BadRow(Str)])
		\\		tried = Db.all!("select * from entries", [])
		\\		mapped : List(I64)
		\\		mapped = Db.all!("select id from notes", [])?.map(|row| row.id)
		\\		Ok(rows)
		\\	}
		\\
		\\	listed! : () => Try(List(Row), [DbErr(Str), BadRow(Str)])
		\\	listed! = || Db.all!("select id, kind from things", [])
		\\
		\\	last! : Str => Try(List({ kind : Kind }), [DbErr(Str), BadRow(Str)])
		\\	last! = |slug| {
		\\		_ = Db.run!("update things set seen = 1", [])?
		\\		Db.all!(
		\\			"select kind from things where slug = $1",
		\\			[Text(slug)],
		\\		)
		\\			.map_err(|problem| problem)
		\\	}
		\\
		\\	hidden! : () => Try(List(Secret), [DbErr(Str), BadRow(Str)])
		\\	hidden! = || Db.all!("select 1 as one", [])
		\\}
		\\
		\\Secret : { one : I64 }
	found = Sql.scan_text("app/Store.roc", text)
	found.map(|each| each.row)
		== [
			Typed({ text: "{ id : I64, note : Db.Nullable(Str) }", qualified: Bool.False }),
			Typed({ text: "Plate.Entry", qualified: Bool.False }),
			Untyped(InExpression),
			Typed({ text: "Store.Row", qualified: Bool.True }),
			NoRows,
			Typed({ text: "{ kind : Store.Kind }", qualified: Bool.True }),
			Typed({ text: "{ one : I64 }", qualified: Bool.False }),
		]
}

# `Db.one!`'s row (D-096): a binding's annotation, the row itself (the call `?`d) or a `Try` of it;
# a function's result, `Try(T, …)`, a module's own type qualified; none for a list, which no row is.
expect {
	text =
		\\Store := [].{
		\\	Row : { id : I64 }
		\\
		\\	one! = || {
		\\		row : { id : I64, note : Db.Nullable(Str) }
		\\		row = Db.one!("select id, note from notes where id = 1", [])?
		\\		tried : Try(Plate.Entry, [NotFound, DbErr(Str), BadRow(Str)])
		\\		tried = Db.one!("select * from entries limit 1", [])
		\\		listed : List({ id : I64 })
		\\		listed = Db.one!("select id from notes", [])?
		\\		Ok(row)
		\\	}
		\\
		\\	first! : () => Try(Row, [NotFound, DbErr(Str), BadRow(Str)])
		\\	first! = || Db.one!("select id from things order by id limit 1", [])
		\\}
	found = Sql.scan_text("app/Store.roc", text)
	found.map(|each| (each.call, each.row))
		== [
			(One, Typed({ text: "{ id : I64, note : Db.Nullable(Str) }", qualified: Bool.False })),
			(One, Typed({ text: "Plate.Entry", qualified: Bool.False })),
			(One, Untyped(NotItsShape("List({ id : I64 })"))),
			(One, Typed({ text: "Store.Row", qualified: Bool.True })),
		]
}

# `Db.maybe!`'s row (D-242): `Found(T)` in a binding's annotation, the call `?`d (its tags in either
# order) or a `Try` of it; a function's result, a module's own type qualified; none for a bare row,
# which is `one!`'s, or a union with more tags than the two.
expect {
	text =
		\\Store := [].{
		\\	Row : { id : I64 }
		\\
		\\	maybe! = || {
		\\		row : [Found({ id : I64, note : Db.Nullable(Str) }), Missing]
		\\		row = Db.maybe!("select id, note from notes where id = 1", [])?
		\\		tried : Try([Missing, Found(Plate.Entry)], [DbErr(Str), BadRow(Str)])
		\\		tried = Db.maybe!("select * from entries limit 1", [])
		\\		bare : { id : I64 }
		\\		bare = Db.maybe!("select id from notes", [])?
		\\		more : [Found({ id : I64 }), Missing, Gone]
		\\		more = Db.maybe!("select id from notes", [])?
		\\		Ok(row)
		\\	}
		\\
		\\	found! : I64 => Try([Found(Row), Missing], [DbErr(Str), BadRow(Str)])
		\\	found! = |id| Db.maybe!("select id from things where id = $1", [Int(id)])
		\\}
	found = Sql.scan_text("app/Store.roc", text)
	found.map(|each| (each.call, each.row))
		== [
			(Maybe, Typed({ text: "{ id : I64, note : Db.Nullable(Str) }", qualified: Bool.False })),
			(Maybe, Typed({ text: "Plate.Entry", qualified: Bool.False })),
			(Maybe, Untyped(NotItsShape("{ id : I64 }"))),
			(Maybe, Untyped(NotItsShape("[Found({ id : I64 }), Missing, Gone]"))),
			(Maybe, Typed({ text: "Store.Row", qualified: Bool.True })),
		]
}

# A function's whole body on the lines after `name = |…|`, as a long one is written: its result is
# the type of the rows, for each of `Db.all!`, `Db.one!` (`.map_err` after it) and `Db.maybe!`; none
# for a call in something else there (a match's arm, a lambda passed to a call).
expect {
	text =
		\\Store := [].{
		\\	Row : { id : I64 }
		\\
		\\	listed! : () => Try(List(Row), [DbErr(Str), BadRow(Str)])
		\\	listed! = ||
		\\		Db.all!(
		\\			"select id from things",
		\\			[],
		\\		)
		\\
		\\	first! : () => Try(Row, [NotFound, DbErr(Str), BadRow(Str)])
		\\	first! = ||
		\\		Db.one!("select id from things limit 1", [])
		\\			.map_err(|problem| problem)
		\\
		\\	found! : I64 => Try([Found({ id : I64 }), Missing], [DbErr(Str), BadRow(Str)])
		\\	found! = |id|
		\\		Db.maybe!("select id from things where id = $1", [Int(id)])
		\\
		\\	person! : Str => Try(Row, [NotFound, DbErr(Str), BadRow(Str)])
		\\	person! = |user|
		\\		match I64.from_str(user) {
		\\			Ok(id) => Db.one!("select id from things where id = $1", [Int(id)])
		\\			Err(_) => Err(NotFound)
		\\		}
		\\
		\\	passed! : () => Try(Row, [NotFound, DbErr(Str), BadRow(Str)])
		\\	passed! = || retried(|_|
		\\		Db.one!("select id from things limit 1", []))
		\\}
	Sql.scan_text("app/Store.roc", text).map(|each| (each.call, each.row))
		== [
			(All, Typed({ text: "Store.Row", qualified: Bool.True })),
			(One, Typed({ text: "Store.Row", qualified: Bool.True })),
			(Maybe, Typed({ text: "{ id : I64 }", qualified: Bool.False })),
			(One, Untyped(InExpression)),
			(One, Untyped(InExpression)),
		]
}

# An alias the module keeps to itself (`Kept`, outside `Store`), written out for the check app, which
# can't name it: by a function's result and by a binding, for each of `Db.maybe!`, `Db.one!` and
# `Db.all!`; over lines, its comments left out; naming one of the module's own types (qualified) or
# another alias it keeps (written out too). Its own types the same either way (`Row`, `Store.Row`).
# One with a parameter, or a nominal one, can't be written out: not checked, and said so.
expect {
	text =
		\\import pf.Db
		\\
		\\Store := [].{
		\\	Row : { id : I64, body : Str }
		\\	Kind : [Small, Large]
		\\
		\\	m_result! : Str => Try([Found(Kept), Missing], [DbErr(Str), BadRow(Str)])
		\\	m_result! = |n| Db.maybe!("select id, body from notes where body = $1", [Text(n)])
		\\
		\\	m_bound! = |n| {
		\\		row : [Found(Kept), Missing]
		\\		row = Db.maybe!("select id, body from notes where body = $1", [Text(n)])?
		\\		Ok(row)
		\\	}
		\\
		\\	o_result! : () => Try(Kept, [NotFound, DbErr(Str), BadRow(Str)])
		\\	o_result! = || Db.one!("select id, body from notes limit 1", [])
		\\
		\\	o_bound! = || {
		\\		row : Store.Row
		\\		row = Db.one!("select id, body from notes limit 1", [])?
		\\		Ok(row)
		\\	}
		\\
		\\	a_result! : () => Try(List(Kinded), [DbErr(Str), BadRow(Str)])
		\\	a_result! = || Db.all!("select id, kind from notes", [])
		\\
		\\	a_bound! = || {
		\\		rows : List(Kept)
		\\		rows = Db.all!("select id, body from notes", [])?
		\\		Ok(rows)
		\\	}
		\\
		\\	paired! : () => Try(List(Pair(I64)), [DbErr(Str), BadRow(Str)])
		\\	paired! = || Db.all!("select id, body from notes", [])
		\\
		\\	sealed! : () => Try(List(Sealed), [DbErr(Str), BadRow(Str)])
		\\	sealed! = || Db.all!("select id from notes", [])
		\\}
		\\
		\\Kept : {
		\\	id : I64, # the note's
		\\	body : Str,
		\\}
		\\
		\\Kinded : { id : I64, kind : Kind, kept : List(Kept) }
		\\
		\\Pair(a) : { id : a, body : Str }
		\\
		\\Sealed := { id : I64 }
	kept = "{ id : I64, body : Str, }"
	Sql.scan_text("app/Store.roc", text).map(|each| (each.call, each.row))
		== [
			(Maybe, Typed({ text: kept, qualified: Bool.False })),
			(Maybe, Typed({ text: kept, qualified: Bool.False })),
			(One, Typed({ text: kept, qualified: Bool.False })),
			(One, Typed({ text: "Store.Row", qualified: Bool.True })),
			(All, Typed({ text: "{ id : I64, kind : Store.Kind, kept : List(${kept}) }", qualified: Bool.True })),
			(All, Typed({ text: kept, qualified: Bool.False })),
			(All, Untyped(Private("Pair", Parameters))),
			(All, Untyped(Private("Sealed", Nominal))),
		]
}

# A route file: an alias it keeps to itself written out; a type of its own the check app can't
# name it by (a route can't be imported) said so.
expect {
	text =
		\\import pf.Db
		\\
		\\Thing : { id : I64, body : Str }
		\\
		\\get! = |_| {
		\\	Local : { id : I64 }
		\\	row : [Found(Thing), Missing]
		\\	row = Db.maybe!("select id, body from things limit 1", [])?
		\\	rows : List(Local)
		\\	rows = Db.all!("select id from things", [])?
		\\	Ok({})
		\\}
	Sql.scan_text("app/routes/things/+server.roc", text).map(|each| each.row)
		== [Typed({ text: "{ id : I64, body : Str }", qualified: Bool.False }), Untyped(NotImportable)]
}

# An alias of what the rows come in, the module's own or kept to itself, written out before the row
# is taken from it: a list's (`Rows`), a `Try` of one (`Listed`), one in a `Try` (`Try(Rows, …)`), a
# maybe's (`Lookup`), a `Try` of a row for `Db.one!` (`Answer`). The row's own alias stays as it
# is (`Row`, qualified; `Kept`, written out). Another module's alias can't be looked into: said so.
expect {
	text =
		\\Store := [].{
		\\	Row : { id : I64 }
		\\	Rows : List(Row)
		\\	Answer : Try(Row, [NotFound, DbErr(Str), BadRow(Str)])
		\\
		\\	listed! : () => Try(Rows, [DbErr(Str), BadRow(Str)])
		\\	listed! = || Db.all!("select id from things", [])
		\\
		\\	all! : () => Listed
		\\	all! = || Db.all!("select id from things", [])
		\\
		\\	bound! = || {
		\\		rows : Rows
		\\		rows = Db.all!("select id from things", [])?
		\\		row : Lookup
		\\		row = Db.maybe!("select id from things limit 1", [])?
		\\		other : Types.Rows
		\\		other = Db.all!("select id from things", [])?
		\\		Ok(rows)
		\\	}
		\\
		\\	first! : () => Answer
		\\	first! = || Db.one!("select id from things limit 1", [])
		\\}
		\\
		\\Kept : { id : I64 }
		\\Listed : Try(List(Kept), [DbErr(Str), BadRow(Str)])
		\\Lookup : [Found(Kept), Missing]
	Sql.scan_text("app/Store.roc", text).map(|each| each.row)
		== [
			Typed({ text: "Store.Row", qualified: Bool.True }),
			Typed({ text: "{ id : I64 }", qualified: Bool.False }),
			Typed({ text: "Store.Row", qualified: Bool.True }),
			Typed({ text: "{ id : I64 }", qualified: Bool.False }),
			Untyped(NotItsShape("Types.Rows")),
			Typed({ text: "Store.Row", qualified: Bool.True }),
		]
}

# Why a type the module keeps to itself isn't written out: aliases more than eight deep, or one rocx
# can't read; one whose type starts on the next line is read from there. The module's own type,
# bare, is named as it is. Names are whole words: `RowId` and `Rowz` aren't `Row`.
expect {
	text =
		\\Store := [].{
		\\	Row : { id : I64 }
		\\
		\\	deep! : () => Try(List(A1), [DbErr(Str), BadRow(Str)])
		\\	deep! = || Db.all!("select id from things", [])
		\\
		\\	odd! : () => Try(List(Odd), [DbErr(Str), BadRow(Str)])
		\\	odd! = || Db.all!("select id from things", [])
		\\
		\\	next! : () => Try(List(Next), [DbErr(Str), BadRow(Str)])
		\\	next! = || Db.all!("select id from things", [])
		\\
		\\	itself! : () => Try(List(Store), [DbErr(Str), BadRow(Str)])
		\\	itself! = || Db.all!("select id from things", [])
		\\
		\\	words! : () => Try(List({ id : RowId, row : Row, other : Rowz }), [DbErr(Str), BadRow(Str)])
		\\	words! = || Db.all!("select id, row, other from things", [])
		\\}
		\\
		\\A1 : A2
		\\A2 : A3
		\\A3 : A4
		\\A4 : A5
		\\A5 : A6
		\\A6 : A7
		\\A7 : A8
		\\A8 : A9
		\\A9 : A10
		\\A10 : { id : I64 }
		\\
		\\Odd :
		\\
		\\Next :
		\\	{ id : I64 }
		\\
		\\RowId : I64
	Sql.scan_text("app/Store.roc", text).map(|each| each.row)
		== [
			Untyped(Private("A9", TooDeep)),
			Untyped(Private("Odd", Unreadable)),
			Typed({ text: "{ id : I64 }", qualified: Bool.False }),
			Typed({ text: "Store", qualified: Bool.True }),
			Typed({ text: "{ id : I64, row : Store.Row, other : Rowz }", qualified: Bool.True }),
		]
}

# Only a function's own `|…|` makes the call its result: not a lambda passed to a call, whether the
# call is on the same line, or in the lambda's block. A binding's value on the line after `name =`
# is read from its annotation.
expect {
	text =
		\\Store := [].{
		\\	Row : { id : I64 }
		\\
		\\	each! : List(I64) => Try(List(Row), [DbErr(Str), BadRow(Str)])
		\\	each! = |ids| ids.walk_try!([], |id| Db.one!("select id from things where id = $1", [Int(id)]))
		\\
		\\	block! : List(I64) => Try(List(Row), [DbErr(Str), BadRow(Str)])
		\\	block! = |ids| retried!(|_| {
		\\		Db.one!("select id from things limit 1", [])
		\\	})
		\\
		\\	bound! = || {
		\\		rows : List(Row)
		\\		rows =
		\\			Db.all!("select id from things", [])?
		\\		Ok(rows)
		\\	}
		\\}
	Sql.scan_text("app/Store.roc", text).map(|each| each.row)
		== [Untyped(InExpression), Untyped(InExpression), Typed({ text: "Store.Row", qualified: Bool.True })]
}

# An annotation over lines comes out on one: its comments left out, each run of space one space.
expect Sql.balanced("{\n\tid : I64, # an id\n\tbody :   Str,\n}\nnext : Str".to_utf8(), 0) == "{ id : I64, body : Str, }"
expect Sql.balanced(" List({ id : I64 }) # rows\nrows = x".to_utf8(), 0) == "List({ id : I64 })"

# Rows not read are counted beside those checked, and with `--verbose` said, each with why: rows
# that go on into an expression, a type the module keeps to itself with a parameter, one the check
# app couldn't name, a binding with no annotation; none for a statement the engine refused, whose
# refusal is said. "Calls not checked" are those whose SQL isn't.
expect {
	text =
		\\a = Db.all!("select id from notes", [])?.len()
		\\b : List(Pair(I64))
		\\b = Db.all!("select id from notes", [])?
		\\c = Db.maybe!("select x from nowhere", [])?
		\\d : List({ id : Odd })
		\\d = Db.all!("select id from notes", [])?
		\\e : List({ id : I64 })
		\\e = Db.all!("select id from notes", [])?
		\\f = Db.all!(sql, [])
		\\g = Db.one!("select id from notes", [])?
		\\
		\\Pair(a) : { id : a }
	found = Sql.scan_text("S.roc", text)
	took = Object([{ key: "params", value: Array([]) }, { key: "columns", value: Array([]) }])
	refused = Object([{ key: "error", value: Text("no such table: nowhere") }])
	described = Sql.described_of(Object([{ key: "engine", value: Text("sqlite") }, { key: "statements", value: Array([took, took, refused, took, took, took]) }]))
	checked_rows = { checked: 2, refused: [], skipped: [{ at: "S.roc:6:5", said: "the check couldn't name their type (unknown type)" }], failed: [] }
	summary = "rocx check --sql: 6 statements checked on SQLite (the rows of 1 against their records, 4 not read): 1 problem, 1 call not checked (--verbose lists them, and the rows not read)"
	Sql.report(found, described, checked_rows, Bool.True).lines
		== [
			"S.roc:1:5: rows not read: the call isn't a binding's whole value (`rows : List(T)`) nor a function's body, and the check doesn't follow its rows' type through the code around it (`Ok(…)` or a helper around it, `.map_ok(…)` after it, a match's arm)",
			"S.roc:3:5: rows not read: their type names Pair, which S.roc keeps to itself and which takes parameters: rocx writes out only a plain alias",
			"S.roc:6:5: rows not read: the check couldn't name their type (unknown type)",
			"S.roc:9:5: not checked: its SQL isn't a string literal at the call",
			"S.roc:10:5: rows not read: the binding the call is the value of, or the function it is the body of, has no annotation (`row : T`)",
			summary,
		]
		and Sql.report(found, described, checked_rows, Bool.False).lines == [summary]
}

# `--verbose` is pointed at once, after the last count of what wasn't checked: rows not read alone
# in the parenthesis; SQL not checked alone after it; both, after the calls, naming the rows. A
# check app that didn't compile says so in the parenthesis instead of the rows not read.
expect {
	text =
		\\a = Db.all!("select id from notes", [])?.len()
		\\b = Db.all!(sql, [])
	found = Sql.scan_text("S.roc", text)
	took = Object([{ key: "params", value: Array([]) }, { key: "columns", value: Array([]) }])
	described = |statements| Sql.described_of(Object([{ key: "engine", value: Text("sqlite") }, { key: "statements", value: Array(statements) }]))
	clean = { checked: 0, refused: [], skipped: [], failed: [] }
	Sql.report(found.keep_if(|each| each.line == 1), described([took]), clean, Bool.False).lines
		== ["rocx check --sql: 1 statement checked on SQLite (the rows of 0 against their records, 1 not read; --verbose lists them): no problems"]
		and Sql.report(found.keep_if(|each| each.line == 2), described([]), clean, Bool.False).lines == ["rocx check --sql: no statements to check, 1 call not checked (--verbose lists them)"]
		and Sql.report(found, described([took]), clean, Bool.False).lines == ["rocx check --sql: 1 statement checked on SQLite (the rows of 0 against their records, 1 not read): no problems, 1 call not checked (--verbose lists them, and the rows not read)"]
		and Sql.report(found, described([took]), { checked: 0, refused: [], skipped: [], failed: ["x"] }, Bool.False).lines
			== [
				"rocx check --sql: the check app didn't compile, so not every row was checked: x",
				"rocx check --sql: 1 statement checked on SQLite (not every row checked: the check app didn't compile): no problems, 1 call not checked (--verbose lists them)",
			]
}

# More rows said not read than the check app had (none) leave none read, not a wrapped count.
expect Sql.report([], { engine: Sqlite, statements: [] }, { checked: 1, refused: [], skipped: [{ at: "S.roc:1:5", said: "x" }, { at: "S.roc:2:5", said: "x" }], failed: [] }, Bool.False).lines == ["rocx check --sql: no statements to check"]

# A call whose type names two things the check app can't name is said once.
expect Sql.rows("── ✗ unknown type ─── main.roc:13:20\n\nNothing is named A here.\n\n── ✗ unknown type ─── main.roc:13:30\n\nNothing is named B here.\n", 1, "c", [{ line: 14, at: "S.roc:2:5" }]) == { checked: 1, refused: [], skipped: [{ at: "S.roc:2:5", said: "the check couldn't name their type (unknown type)" }], failed: [] }

# A module that names its own type qualified already needs itself imported all the same.
# What roc check said of a check app: a row refused (DbCheck's words, after the error message line),
# a row whose type it couldn't name, and an error that is no row's (the check app not compiling, in
# a module of the copy here), its place from the check app's directory and the compiler's words;
# one with no place (a package it couldn't load); a crash, an error said in no way rocx reads; and a
# clean check, warnings only.
expect {
	entries = [{ line: 10, at: "S.roc:1:5" }, { line: 14, at: "S.roc:2:5" }]
	output = Str.join_with(
		[
			"── ✗ invalid string ─────────── main.roc:10:6",
			"",
			"It returned this error message:",
			"",
			"    S.roc:1:5: `id` isn't a column the statement returns (it returns n)",
			"",
			"── ✗ unknown type ─────────── main.roc:13:20",
			"",
			"Nothing is named Person here.",
			"",
			"── ✗ type mismatch ─────────── Store.roc:7:11",
			"",
			"This number is being used where a non-number type is needed.",
			"",
			"broken = 1",
			"         ^",
			"",
			"── ● unused variable ─────────── main.roc:3:2",
			"",
			"Variable x is defined here and then never used.",
			"",
			"── 3 errors and 1 warning ─────────── main.roc",
			"",
		],
		"\n",
	)
	Sql.rows(output, 1, "app/build/sql/check", entries)
		== {
			checked: 2,
			refused: [{ at: "S.roc:1:5", said: "`id` isn't a column the statement returns (it returns n)" }],
			skipped: [{ at: "S.roc:2:5", said: "the check couldn't name their type (unknown type)" }],
			failed: ["type mismatch at app/build/sql/check/Store.roc:7:11\n  This number is being used where a non-number type is needed.\n\n  broken = 1\n           ^"],
		}
}

# A long place, wrapped by the compiler where a `-` is, dropped all the same.
expect Sql.without_place("../far/rocx-sql -check-x/S.roc:1:5: `id` isn't a column", "../far/rocx-sql-check-x/S.roc:1:5") == "`id` isn't a column"
expect Sql.without_place("S.roc:1:5: `id` isn't a column", "S.roc:1:5") == "`id` isn't a column"
expect Sql.without_place("Elsewhere: `id`", "S.roc:1:5") == "Elsewhere: `id`"

expect Sql.rows("── ✗ invalid package dependency ──────────\n\nCould not load the package at\nx/main.roc:\nFileNotFound.\n\n── 1 error and 0 warnings ───── main.roc\n", 1, "c", []).failed
	== ["invalid package dependency\n  Could not load the package at\n  x/main.roc:\n  FileNotFound."]

expect Sql.rows("thread 'main' panicked\n", 134, "c", [{ line: 10, at: "S.roc:1:5" }]).failed == ["roc check stopped (exit code 134)\n  thread 'main' panicked"]

expect Sql.rows("Something went wrong.\n", 1, "c", []).failed == ["roc check failed, and said no error rocx could read\n  Something went wrong."]

expect Sql.rows("── ● unused variable ─── main.roc:3:2\n\nVariable x is defined here and then never used.\n", 2, "c", [{ line: 10, at: "S.roc:1:5" }]) == { checked: 1, refused: [], skipped: [], failed: [] }

# A check app that didn't compile: said before the summary, which says its rows weren't all
# checked, and the check fails, though every statement is right.
expect {
	found = Sql.scan_text("S.roc", "rows : List({ id : I64 })\nrows = Db.all!(\"select 1 as id\", [])?\n")
	described = Object([{ key: "engine", value: Text("sqlite") }, { key: "statements", value: Array([Object([{ key: "params", value: Array([]) }, { key: "columns", value: Array([]) }])]) }])
	Sql.report(found, Sql.described_of(described), { checked: 1, refused: [], skipped: [], failed: ["type mismatch at c/main.roc:9:3\n  Why."] }, Bool.False)
		== {
			problems: [],
			lines: [
				"rocx check --sql: the check app didn't compile, so not every row was checked: type mismatch at c/main.roc:9:3\n  Why.",
				"rocx check --sql: 1 statement checked on SQLite (not every row checked: the check app didn't compile): no problems",
			],
			ok: Bool.False,
		}
}

expect {
	text = "Store := [].{\n\tPerson : { id : Str }\n\n\tperson! = || {\n\t\tfound : Try(List(Store.Person), [DbErr(Str)])\n\t\tfound = Db.all!(\"select id from people\", [])\n\t\tfound\n\t}\n}\n"
	Sql.scan_text("app/Store.roc", text).map(|each| each.row) == [Typed({ text: "Store.Person", qualified: Bool.True })]
}
