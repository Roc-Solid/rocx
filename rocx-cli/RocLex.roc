import Text

## Roc source, read as Roc reads it as far as rocx needs: what is code and what is a string's text, a
## character or a comment, which bracket closes which, and the tokens of a stretch of code. The one
## place that knows how a literal ends (its escapes, a string's `${…}`, the `\\…` and `"""…` that
## run to their line's end), for every module that looks for something in Roc code: Flow and Getters
## (a hole's `if`, a component's props), Retired, Routes, Sql, Notes and Commands. Plain bytes in,
## byte offsets out. The transpiler's own reader (`Transpile.read_code`) writes the code as it reads
## it, with markup in it, and Lowered's `in_string` answers for one place on a line: both keep theirs.
RocLex := [].{

	## A significant token of some code, outside its markup, strings and comments: a word, a
	## bracket, `=>`, `,` or a line's end, and how many brackets were open before it.
	Token : { kind : [Word(Str), Open(U8), Close(U8), Arrow, Comma, Newline], at : U64, depth : U64 }

	## Where the string, character or comment that starts at `at` ends (past its closing quote; a
	## comment, a `\\` line and a `"""` line at the line's end), no further than `to`; `at` itself when
	## none starts there.
	literal_end : List(U8), U64, U64 -> U64
	literal_end = |src, at, to| {
		c = Text.at(src, at)
		next = Text.at(src, at + 1)
		end =
			if c == '#' or (c == '\\' and next == '\\') or (c == '"' and next == '"' and Text.at(src, at + 2) == '"') {
				Text.line_end(src, at)
			} else if c == '"' {
				RocLex.string_end(src, at, to)
			} else if c == '\'' {
				RocLex.char_end(src, at, to)
			} else {
				at
			}
		if (end < to) end else if (at < to) to else at
	}

	## Where a string that starts at `at` (`"`) ends: past its closing quote; `${…}` read through. One
	## left open ends with its line (the compiler says so).
	string_end : List(U8), U64, U64 -> U64
	string_end = |src, at, to| {
		var $i = at + 1
		while $i < to {
			c = Text.at(src, $i)
			if c == '\\' {
				$i = $i + 2
			} else if c == '"' {
				return $i + 1
			} else if c == '\n' {
				return $i
			} else if c == '$' and Text.at(src, $i + 1) == '{' {
				$i = RocLex.interpolation_end(src, $i + 2, to)
			} else {
				$i = $i + 1
			}
		}
		to
	}

	## Where an interpolation's code (`${` read, its code from `at`) ends: past its `}`.
	interpolation_end : List(U8), U64, U64 -> U64
	interpolation_end = |src, at, to| {
		var $i = at
		var $depth = 1
		while $i < to {
			c = Text.at(src, $i)
			literal = RocLex.literal_end(src, $i, to)
			if literal > $i {
				$i = literal
			} else if c == '{' {
				$depth = $depth + 1
				$i = $i + 1
			} else if c == '}' {
				$depth = $depth - 1
				$i = $i + 1
				if $depth == 0 {
					return $i
				}
			} else {
				$i = $i + 1
			}
		}
		to
	}

	## Where a character that starts at `at` (`'`) ends: past its closing quote, or with its line.
	char_end : List(U8), U64, U64 -> U64
	char_end = |src, at, to| {
		var $i = at + 1
		while $i < to {
			c = Text.at(src, $i)
			if c == '\\' {
				$i = $i + 2
			} else if c == '\'' {
				return $i + 1
			} else if c == '\n' {
				return $i
			} else {
				$i = $i + 1
			}
		}
		to
	}

	## The closer that matches the opener (`{`, `(`, `[`) at `open`, literals and comments passed over;
	## `to` when there is none before it.
	matching : List(U8), U64, U64 -> U64
	matching = |src, open, to| {
		var $depth = 0.U64
		var $i = open
		while $i < to {
			c = Text.at(src, $i)
			literal = RocLex.literal_end(src, $i, to)
			if literal > $i {
				$i = literal
			} else {
				if c == '{' or c == '(' or c == '[' {
					$depth = $depth + 1
				} else if (c == '}' or c == ')' or c == ']') and $depth > 0 {
					$depth = $depth - 1
					if $depth == 0 {
						return $i
					}
				}
				$i = $i + 1
			}
		}
		to
	}

	## The tokens from `from` up to `to`; markup (`spans`) passed over.
	tokens : List(U8), U64, U64, List({ from : U64, to : U64 }) -> List(RocLex.Token)
	tokens = |src, from, to, spans| {
		var $out = []
		var $i = from
		var $depth = 0
		while $i < to {
			c = Text.at(src, $i)
			at = $i
			match spans.find_first(|span| span.from == at) {
				Ok(span) => {
					$i = span.to
				}
				Err(_) => {
					literal = RocLex.literal_end(src, $i, to)
					if literal > $i {
						$i = literal
					} else if c == '(' or c == '[' or c == '{' {
						$out = $out.append({ kind: Open(c), at, depth: $depth })
						$depth = $depth + 1
						$i = $i + 1
					} else if c == ')' or c == ']' or c == '}' {
						$depth = if ($depth > 0) $depth - 1 else 0
						$out = $out.append({ kind: Close(c), at, depth: $depth })
						$i = $i + 1
					} else if c == '=' and Text.at(src, $i + 1) == '>' {
						$out = $out.append({ kind: Arrow, at, depth: $depth })
						$i = $i + 2
					} else if c == ',' {
						$out = $out.append({ kind: Comma, at, depth: $depth })
						$i = $i + 1
					} else if c == '\n' {
						$out = $out.append({ kind: Newline, at, depth: $depth })
						$i = $i + 1
					} else if Text.is_letter(c) or c == '_' {
						end = Text.run_end(src, $i, RocLex.is_word_part)
						$out = $out.append({ kind: Word(Text.cut(src, $i, end)), at, depth: $depth })
						$i = end
					} else if Text.is_digit(c) {
						$i = Text.run_end(src, $i, RocLex.is_word_part)
					} else {
						$i = $i + 1
					}
				}
			}
		}
		$out
	}

	## A word's letters, digits, `_` and `!`.
	is_word_part : U8 -> Bool
	is_word_part = |c| Text.is_alnum(c) or c == '_' or c == '!'

	## Roc source's code alone: each byte that a string or a character holds, of a comment, and of
	## `markup` (spans of a .rocx file's markup, `Transpile.code_spans`'s, whose `code` spans inside are
	## code) a space, with quotes and newlines kept, so a byte's offset, column and line are as in
	## `bytes`. A string's `${…}` is code.
	blank : List(U8), List({ kind : [Markup, Style, Story, Variant, Code], from : U64, to : U64 }) -> List(U8)
	blank = |bytes, markup| {
		n = bytes.len()
		# Outer before inner.
		spans = markup.sort_with(|a, b| if (a.from < b.from) Before else if (a.from > b.from) After else if (a.to > b.to) Before else if (a.to < b.to) After else Same)
		var $out = List.with_capacity(n)
		# What the bytes are in, innermost last: code (with the braces open in it, for a string's `${…}`),
		# a string (`Quoted`, or `Line` to the line's end: `"""…` and `\\…`), or a comment.
		var $in = [Code(0)]
		# The spans open at `$i`, innermost last, and the next to open.
		var $within = []
		var $next = 0
		var $i = 0
		while $i < n {
			here = $i
			byte = Text.at(bytes, here)
			var $opening = Bool.True
			while $opening {
				match spans.get($next) {
					Ok(span) if span.from <= here => {
						$within = $within.append(span)
						$next = $next + 1
					}
					_ => {
						$opening = Bool.False
					}
				}
			}
			$within = $within.drop_if(|span| span.to <= here)
			in_markup =
				match $within.last() {
					Ok(span) => span.kind != Code
					Err(_) => Bool.False
				}
			state = $in.last() ?? Code(0)
			if byte == '\n' {
				# A line's end ends a comment and a string (a `"…"` left open is the compiler's to say).
				$out = $out.append('\n')
				$in =
					match state {
						Code(_) => $in
						_ => $in.drop_last(1)
					}
				$i = here + 1
			} else if in_markup {
				$out = $out.append(' ')
				$i = here + 1
			} else {
				match state {
					Comment => {
						$out = $out.append(' ')
						$i = here + 1
					}
					Code(depth) => {
						next = Text.at(bytes, here + 1)
						if byte == '#' {
							$in = $in.append(Comment)
							$out = $out.append(' ')
							$i = here + 1
						} else if byte == '"' and next == '"' and Text.at(bytes, here + 2) == '"' {
							$in = $in.append(Line)
							$out = $out.concat(['"', '"', '"'])
							$i = here + 3
						} else if byte == '"' {
							$in = $in.append(Quoted)
							$out = $out.append('"')
							$i = here + 1
						} else if byte == '\\' and next == '\\' {
							$in = $in.append(Line)
							$out = $out.concat(['\\', '\\'])
							$i = here + 2
						} else if byte == '\'' {
							# A character: to its closing quote, on its line.
							var $j = here + 1
							var $scanning = Bool.True
							while $scanning {
								c = Text.at(bytes, $j)
								if $j >= n or c == '\n' or c == '\'' {
									$scanning = Bool.False
								} else if c == '\\' and $j + 1 < n and Text.at(bytes, $j + 1) != '\n' {
									$j = $j + 2
								} else {
									$j = $j + 1
								}
							}
							stop = if ($j > n) n else $j
							$out = $out.append('\'').concat(List.repeat(' ', stop - here - 1))
							if stop < n and Text.at(bytes, stop) == '\'' {
								$out = $out.append('\'')
								$i = stop + 1
							} else {
								$i = stop
							}
						} else if byte == '{' {
							$in = $in.drop_last(1).append(Code(depth + 1))
							$out = $out.append(byte)
							$i = here + 1
						} else if byte == '}' and depth == 0 and $in.len() > 1 {
							# The end of a string's `${…}`: the string goes on.
							$in = $in.drop_last(1)
							$out = $out.append(byte)
							$i = here + 1
						} else if byte == '}' and depth > 0 {
							$in = $in.drop_last(1).append(Code(depth - 1))
							$out = $out.append(byte)
							$i = here + 1
						} else {
							$out = $out.append(byte)
							$i = here + 1
						}
					}
					_ => {
						# In a string: its `${…}` is code, an escape is two bytes, and `"` ends a `"…"`.
						if byte == '\\' {
							$out = $out.append(' ')
							if here + 1 < n and Text.at(bytes, here + 1) != '\n' {
								$out = $out.append(' ')
								$i = here + 2
							} else {
								$i = here + 1
							}
						} else if byte == '$' and Text.at(bytes, here + 1) == '{' {
							$in = $in.append(Code(0))
							$out = $out.concat(['$', '{'])
							$i = here + 2
						} else if byte == '"' and state == Quoted {
							$in = $in.drop_last(1)
							$out = $out.append('"')
							$i = here + 1
						} else {
							$out = $out.append(' ')
							$i = here + 1
						}
					}
				}
			}
		}
		$out
	}
}

# A string in a string's `${…}`, an escaped quote, a character that is a quote or a bracket, a comment
# and the two kinds of line string: none of what they hold is code.
expect {
	src = "f(\"a \${g(\"}\")} \\\"\", ')', '\\'') # )\n)".to_utf8()
	RocLex.matching(src, 1, src.len()) == 29 and Text.at(src, 29) == ')'
}
expect {
	src = "[\n\\\\ ]\n\"\"\" ]\n]".to_utf8()
	RocLex.matching(src, 0, src.len()) == src.len() - 1
}
expect {
	src = "(1".to_utf8()
	RocLex.matching(src, 0, src.len()) == src.len()
}
expect {
	src = "x = \"open\ny".to_utf8()
	RocLex.string_end(src, 4, src.len()) == 9
}
expect {
	src = "a \"b \${c}\" 'd' # e".to_utf8()
	Str.from_utf8_lossy(RocLex.blank(src, [])) == "a \"  \${c}\" ' '    "
}
