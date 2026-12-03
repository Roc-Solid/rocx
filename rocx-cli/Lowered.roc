import Text

## Where a .rocx file's Roc is in the Roc rocx writes from it (`Build.lower!`), for `rocx lsp`.
##
## rocx keeps lines: line N of the written file is line N of the .rocx. It doesn't keep columns on a
## line with markup (`<p>{x}</p>` becomes `Html.element("p", [], [Html.hole(x)])`), so a column is
## found by the word under it: the k-th time a name is on the .rocx line is the k-th time it is on the
## written line. Roc outside markup is copied as it is, so the count holds there exactly; inside
## markup it holds as long as the markup doesn't name the word in an attribute or tag.
Lowered := [].{
	Word : { text : Str, start : U64, end : U64 }

	## Each name on a line (`count!`, `to_str`, `Html`), with where it starts and ends, in bytes.
	words : Str -> List(Word)
	words = |line| {
		bytes = line.to_utf8()
		var $found = []
		var $i = 0
		while $i < bytes.len() {
			c = bytes.get($i) ?? 0
			if Lowered.is_start(c) {
				start = $i
				var $j = $i + 1
				while $j < bytes.len() and Lowered.is_part(bytes.get($j) ?? 0) {
					$j = $j + 1
				}
				if (bytes.get($j) ?? 0) == '!' {
					$j = $j + 1
				}
				$found = $found.append({ text: Str.from_utf8_lossy(bytes.sublist({ start, len: $j - start })), start, end: $j })
				$i = $j
			} else if c >= '0' and c <= '9' {
				# A number's digits and what is stuck to them (`2u8`); `2.I64`'s `I64` is a name.
				var $j = $i + 1
				while $j < bytes.len() and Lowered.is_part(bytes.get($j) ?? 0) {
					$j = $j + 1
				}
				$i = $j
			} else {
				$i = $i + 1
			}
		}
		$found
	}

	is_start : U8 -> Bool
	is_start = |c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_'

	is_part : U8 -> Bool
	is_part = |c| Lowered.is_start(c) or (c >= '0' and c <= '9')

	## The column on the written line for a column on the .rocx line, or `None` when the word under it
	## isn't a name there: a tag's or an attribute's, text between tags (a string there), or a word the
	## two lines name a different number of times.
	column_in : Str, Str, U64 -> [Some(U64), None]
	column_in = |rocx_line, lowered_line, column| {
		here = Lowered.words(rocx_line)
		at =
			match here.find_first(|w| w.start <= column and column < w.end) {
				Ok(w) => w
				Err(_) => return None
			}
		if Lowered.markup_name(rocx_line, at) {
			return None
		}
		match Lowered.same_word(here, at, Lowered.words(lowered_line)) {
			Some(there) if !Lowered.in_string(lowered_line, there.start) => Some(there.start + (column - at.start))
			_ => None
		}
	}

	## Where a cursor between characters on the .rocx line is on the written line, for completion:
	## on a word, or just after one (`coun|`), or after a word and a dot (`count!().|`, `Html.|`);
	## else the same column when the lines are the same.
	cursor_in : Str, Str, U64 -> [Some(U64), None]
	cursor_in = |rocx_line, lowered_line, column| {
		here = Lowered.words(rocx_line)
		there = Lowered.words(lowered_line)
		ending = |at| here.find_first(|w| w.end == at)
		bytes = rocx_line.to_utf8()
		before = if (column == 0) 0 else bytes.get(column - 1) ?? 0
		match ending(column) {
			Ok(w) =>
				match Lowered.same_word(here, w, there) {
					Some(found) => return Some(found.end)
					None => {}
				}
			Err(_) => {}
		}
		if before == '.' or before == '(' {
			# What is before the dot: a word (`Html.`) or a call (`count!().`).
			var $i = column - 1
			while $i > 0 and ((bytes.get($i - 1) ?? 0) == ')' or (bytes.get($i - 1) ?? 0) == '(') {
				$i = $i - 1
			}
			match ending($i) {
				Ok(w) =>
					match Lowered.same_word(here, w, there) {
						Some(found) => return Some(found.end + (column - $i))
						None => {}
					}
				Err(_) => {}
			}
		}
		if (rocx_line == lowered_line) Some(column) else Lowered.column_in(rocx_line, lowered_line, column)
	}

	## The column on the .rocx line for the end of a name on the written line (where an inlay hint
	## goes): the same name's end, the same time on its line; or the same column on a line that is
	## the same.
	end_back : Str, Str, U64 -> [Some(U64), None]
	end_back = |lowered_line, rocx_line, column| {
		if lowered_line == rocx_line {
			return Some(column)
		}
		there = Lowered.words(lowered_line)
		match there.find_first(|w| w.end == column) {
			Ok(at) =>
				match Lowered.same_word(there, at, Lowered.words(rocx_line)) {
					Some(here) => Some(here.end)
					None => None
				}
			Err(_) => None
		}
	}

	## Where a token (`start`, `length` bytes) of the written line is on the .rocx line: the same
	## column on a line that is the same, else the same text found as `same_word` finds a name (a
	## name), or the same time on the line (anything else); `None` where the .rocx doesn't have it
	## (`Html.text`, the quotes rocx adds around text).
	token_back : Str, Str, U64, U64 -> [Some(U64), None]
	token_back = |lowered_line, rocx_line, start, length| {
		if lowered_line == rocx_line {
			return Some(start)
		}
		bytes = lowered_line.to_utf8()
		piece = bytes.sublist({ start, len: length })
		there = Lowered.words(lowered_line)
		match there.find_first(|w| w.start == start and w.end == start + length) {
			Ok(at) =>
				match Lowered.same_word(there, at, Lowered.words(rocx_line)) {
					Some(here) if !Lowered.markup_name(rocx_line, here) => Some(here.start)
					_ => None
				}
			Err(_) => {
				k = Lowered.occurrences(bytes, piece, start).len()
				found = Lowered.occurrences(rocx_line.to_utf8(), piece, rocx_line.to_utf8().len())
				if length > 0 and found.len() == Lowered.occurrences(bytes, piece, bytes.len()).len() {
					match found.get(k) {
						Ok(at) => Some(at)
						Err(_) => None
					}
				} else {
					None
				}
			}
		}
	}

	## The columns on the .rocx line for a span on the written line (`start` to `end`, on one line):
	## by the span's text, the same time on each line (a string literal in a hole, `"x"`), else by
	## the start's word; the width stays.
	span_back : Str, Str, U64, U64 -> U64
	span_back = |lowered_line, rocx_line, start, end| {
		bytes = lowered_line.to_utf8()
		piece = bytes.sublist({ start, len: end - start })
		if piece.len() > 1 {
			k = Lowered.occurrences(bytes, piece, start).len()
			found = Lowered.occurrences(rocx_line.to_utf8(), piece, rocx_line.to_utf8().len())
			if found.len() == Lowered.occurrences(bytes, piece, bytes.len()).len() {
				match found.get(k) {
					Ok(at) => return at
					Err(_) => {}
				}
			}
		}
		Lowered.column_back(lowered_line, rocx_line, start)
	}

	## Where `piece` starts in `bytes`, before `limit`.
	occurrences : List(U8), List(U8), U64 -> List(U64)
	occurrences = |bytes, piece, limit| {
		var $found = []
		var $i = 0
		while $i + piece.len() <= bytes.len() and $i < limit {
			if bytes.sublist({ start: $i, len: piece.len() }) == piece {
				$found = $found.append($i)
			}
			$i = $i + 1
		}
		$found
	}

	## The column on the .rocx line for a column on the written line: by the word under it, as
	## `column_in`; else the same column when the lines are the same, else the line's first non-blank.
	column_back : Str, Str, U64 -> U64
	column_back = |lowered_line, rocx_line, column| {
		there = Lowered.words(lowered_line)
		by_word =
			match there.find_first(|w| w.start <= column and column < w.end) {
				Ok(at) =>
					match Lowered.same_word(there, at, Lowered.words(rocx_line)) {
						Some(here) => Some(here.start + (column - at.start))
						None => None
					}
				Err(_) => None
			}
		match by_word {
			Some(found) => found
			None if lowered_line == rocx_line => column
			None => Text.indent(rocx_line).count_utf8_bytes()
		}
	}

	## The word in `other` that is `at` in `own`: the same name, the same time on its line. When the
	## written line names it more often (`{Html.text(x)}` is `Html.hole(Html.text(x))`), the same
	## time counted from the line's end, as what rocx adds comes before what it wraps; when less
	## often, `None`.
	same_word : List(Word), Word, List(Word) -> [Some(Word), None]
	same_word = |own, at, other| {
		mine = own.keep_if(|w| w.text == at.text)
		k = mine.keep_if(|w| w.start < at.start).len()
		named = other.keep_if(|w| w.text == at.text)
		index =
			if named.len() == mine.len() {
				k
			} else if named.len() > mine.len() {
				named.len() - (mine.len() - k)
			} else {
				return None
			}
		match named.get(index) {
			Ok(w) => Some(w)
			Err(_) => None
		}
	}

	## A tag's name (`<main>`, `</main>`) or an attribute's (`class=`, `on:click`, `checked?=`), which
	## has no type: rocx writes it as a string. Roc's own `=` and `:` have a space before them.
	markup_name : Str, Word -> Bool
	markup_name = |line, word| {
		bytes = line.to_utf8()
		at = |i| bytes.get(i) ?? 0
		before = if (word.start == 0) 0 else at(word.start - 1)
		before2 = if (word.start < 2) 0 else at(word.start - 2)
		after = at(word.end)
		after2 = at(word.end + 1)
		after3 = at(word.end + 2)
		tag = before == '<' or (before == '/' and before2 == '<')
		namespaced = before == ':' and Lowered.is_start(before2)
		attribute = (after == '=' and after2 != '=') or (after == '?' and after2 == '=') or (after == '?' and after2 == '?' and after3 == '=') or (after == ':' and (Lowered.is_start(after2) or after2 == '-'))
		tag or namespaced or attribute
	}

	## Whether a column is in a string literal's text, outside its `${…}`s.
	in_string : Str, U64 -> Bool
	in_string = |line, column| {
		bytes = line.to_utf8()
		at = |i| bytes.get(i) ?? 0
		# What we're in, innermost last: a string's text, the code in its `${…}`, or braces in that code.
		var $stack = []
		var $i = 0
		while $i < column {
			c = at($i)
			match $stack.last() {
				Ok(InText) =>
					if c == '\\' {
						$i = $i + 1
					} else if c == '"' {
						$stack = $stack.drop_last(1)
					} else if c == '$' and at($i + 1) == '{' {
						$stack = $stack.append(InCode)
						$i = $i + 1
					}
				_ =>
					if c == '"' {
						$stack = $stack.append(InText)
					} else if c == '#' {
						return Bool.False
					} else if c == '{' and !$stack.is_empty() {
						$stack = $stack.append(InBrace)
					} else if c == '}' and !$stack.is_empty() {
						$stack = $stack.drop_last(1)
					}
			}
			$i = $i + 1
		}
		$stack.last() == Ok(InText)
	}
}

expect Lowered.words("\tx = count!().to_str() + 2.I64") == [{ text: "x", start: 1, end: 2 }, { text: "count!", start: 5, end: 11 }, { text: "to_str", start: 14, end: 20 }, { text: "I64", start: 27, end: 30 }]

expect {
	rocx = "\t\t\tClicked {count!().to_str()} times, {count!()}"
	lowered = "\t\t\tHtml.text(\"Clicked \"), Html.hole_of(|| Html.hole(count!().to_str())), Html.text(\" times, \"), Html.hole(count!())"
	second = Lowered.words(rocx).keep_if(|w| w.text == "count!").last() ?? { text: "", start: 0, end: 0 }
	there = Lowered.words(lowered).keep_if(|w| w.text == "count!").last() ?? { text: "", start: 0, end: 0 }
	Lowered.column_in(rocx, lowered, second.start + 2) == Some(there.start + 2)
}

expect {
	rocx = "\t\t\tClicked {count!()}"
	lowered = "\t\t\tHtml.text(\"Clicked \"), Html.hole(count!())"
	Lowered.column_in(rocx, lowered, 4) == None
}

expect {
	rocx = "\t\t<button class:on={on} on:click={|| go!(on)}>"
	lowered = "\t\tHtml.element(\"button\", [Html.class_if(\"on\", on), Html.on(\"click\", || go!(on))], ["
	# `button` and `click`: names markup gives, no type.
	Lowered.column_in(rocx, lowered, 3) == None and Lowered.column_in(rocx, lowered, 27) == None
}

expect {
	line = "\tlabel = |n| \"\${double(n).to_str()} cards\""
	Lowered.column_in(line, line, 16) == Some(16) and Lowered.column_in(line, line, 39) == None
}

expect Lowered.column_back("\tHtml.hole(count!())", "\t{count!()}", 12) == 3

expect Lowered.column_back("\tHtml.text(\"x\")", "\tx", 3) == 1

expect Lowered.span_back("\t\tHtml.hole(count!() + \"x\")", "\t\t{count!() + \"x\"} times", 23, 26) == 14

expect Lowered.cursor_in("\t\t{count!().}", "\t\tHtml.hole(count!().)", 12) == Some(21)

expect Lowered.cursor_in("\t\t{Html.}", "\t\tHtml.hole(Html.)", 8) == Some(17)

expect Lowered.cursor_in("\t\t{cou}", "\t\tHtml.hole(cou)", 6) == Some(15)

expect Lowered.end_back("\t\tHtml.hole(count!())", "\t\t{count!()}", 18) == Some(9)

expect Lowered.token_back("\t\tHtml.text(\"Hi\"), Html.hole(count!())", "\t\tHi {count!()}", 29, 6) == Some(6)

expect Lowered.token_back("\t\tHtml.text(\"Hi\"), Html.hole(count!())", "\t\tHi {count!()}", 2, 4) == None

expect Lowered.token_back("\t\tHtml.text(\"Hi\"), Html.hole(count!())", "\t\tHi {count!()}", 12, 4) == None
