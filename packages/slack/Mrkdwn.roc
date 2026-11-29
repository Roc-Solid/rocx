## Markdown as Slack writes it (mrkdwn): `**bold**` as `*bold*`, `*italic*` as `_italic_`,
## `~~struck~~` as `~struck~`, `[text](url)` as `<url|text>`, a heading as a bold line, a bullet as
## `•`; code spans and fenced blocks kept as they are; `&`, `<` and `>` escaped everywhere, as Slack
## asks (a quote's `>` at a line's start stays one). What Slack has no form for (a table, an image)
## stays as written.
Mrkdwn := [].{

	## The Markdown `text`, in mrkdwn.
	of_markdown : Str -> Str
	of_markdown = |text| {
		var $lines = []
		var $fenced = Bool.False
		for line in text.split_on("\n") {
			trimmed = line.trim()
			if trimmed.starts_with("```") {
				$fenced = !$fenced
				$lines = $lines.append(escaped(line))
			} else if $fenced {
				$lines = $lines.append(escaped(line))
			} else {
				$lines = $lines.append(block(line))
			}
		}
		Str.join_with($lines, "\n")
	}

	## `&`, `<` and `>` escaped, as Slack's text has them.
	escaped : Str -> Str
	escaped = |text| text.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;")
}

## A line outside a code block: its heading, bullet or quote, then its inline marks.
block : Str -> Str
block = |line| {
	indent_len = line.to_utf8().len() - line.trim_start().to_utf8().len()
	indent = Str.from_utf8_lossy(line.to_utf8().take_first(indent_len))
	rest = line.trim_start()
	if heading(rest) {
		title = rest.drop_prefix("######").drop_prefix("#####").drop_prefix("####").drop_prefix("###").drop_prefix("##").drop_prefix("#").trim()
		if (title.is_empty()) "" else "*${inline(title.replace_each("**", ""))}*"
	} else if rest.starts_with("- ") or rest.starts_with("* ") or rest.starts_with("+ ") {
		"${indent}• ${inline(Str.from_utf8_lossy(rest.to_utf8().drop_first(2)))}"
	} else if rest.starts_with("> ") or rest == ">" {
		"${indent}> ${inline(rest.drop_prefix(">").trim_start())}"
	} else {
		"${indent}${inline(rest)}"
	}
}

## Whether a line is a heading: one to six `#`, then a space.
heading : Str -> Bool
heading = |line| ["# ", "## ", "### ", "#### ", "##### ", "###### "].any(|marks| line.starts_with(marks))

## A line's inline marks, as mrkdwn's.
inline : Str -> Str
inline = |line| {
	bytes = line.to_utf8()
	count = bytes.len()
	var $out = []
	var $at = 0
	while $at < count {
		byte = bytes.get($at) ?? 0
		next = bytes.get($at + 1) ?? 0
		if byte == '`' {
			# A code span, as it is (escaped), to its closing backtick.
			match index_of(bytes, ['`'], $at + 1) {
				Ok(close) => {
					$out = $out.concat(escaped_bytes(bytes.sublist({ start: $at, len: close + 1 - $at })))
					$at = close + 1
				}
				Err(NotFound) => {
					$out = $out.append('`')
					$at = $at + 1
				}
			}
		} else if (byte == '*' and next == '*') or (byte == '_' and next == '_') {
			match index_of(bytes, [byte, byte], $at + 2) {
				Ok(close) if close > $at + 2 => {
					$out = $out.append('*').concat(inline(slice(bytes, $at + 2, close)).to_utf8()).append('*')
					$at = close + 2
				}
				_ => {
					$out = $out.concat([byte, byte])
					$at = $at + 2
				}
			}
		} else if byte == '~' and next == '~' {
			match index_of(bytes, ['~', '~'], $at + 2) {
				Ok(close) if close > $at + 2 => {
					$out = $out.append('~').concat(inline(slice(bytes, $at + 2, close)).to_utf8()).append('~')
					$at = close + 2
				}
				_ => {
					$out = $out.concat(['~', '~'])
					$at = $at + 2
				}
			}
		} else if byte == '[' {
			# A link: [text](url) as <url|text>.
			match link_at(bytes, $at) {
				Ok({ label, url, end }) => {
					$out = $out.concat("<${url}|${Mrkdwn.escaped(label).replace_each("|", "∣")}>".to_utf8())
					$at = end
				}
				Err(NotLink) => {
					$out = $out.append('[')
					$at = $at + 1
				}
			}
		} else if (byte == '*' or byte == '_') and next != ' ' and next != 0 and next != byte {
			# Emphasis, when it closes on the line after something that isn't a space.
			match emphasis_end(bytes, byte, $at + 1) {
				Ok(close) => {
					$out = $out.append('_').concat(inline(slice(bytes, $at + 1, close)).to_utf8()).append('_')
					$at = close + 1
				}
				Err(NotFound) => {
					$out = $out.append(byte)
					$at = $at + 1
				}
			}
		} else {
			$out = $out.concat(escaped_bytes([byte]))
			$at = $at + 1
		}
	}
	Str.from_utf8_lossy($out)
}

## The text of `bytes` from `start` to `end`.
slice : List(U8), U64, U64 -> Str
slice = |bytes, start, end| Str.from_utf8_lossy(bytes.sublist({ start: start, len: end - start }))

## Bytes escaped as Slack's text has them.
escaped_bytes : List(U8) -> List(U8)
escaped_bytes = |bytes| Mrkdwn.escaped(Str.from_utf8_lossy(bytes)).to_utf8()

## Where `wanted` first starts in `bytes`, from `from` on.
index_of : List(U8), List(U8), U64 -> Try(U64, [NotFound])
index_of = |bytes, wanted, from| {
	size = wanted.len()
	var $at = from
	while $at + size <= bytes.len() {
		if bytes.sublist({ start: $at, len: size }) == wanted {
			return Ok($at)
		}
		$at = $at + 1
	}
	Err(NotFound)
}

## Where emphasis opened by `mark` closes: the next `mark` after something that isn't a space,
## and not followed by a letter or digit (so `snake_case` isn't emphasis).
emphasis_end : List(U8), U8, U64 -> Try(U64, [NotFound])
emphasis_end = |bytes, mark, from| {
	var $at = from
	while $at < bytes.len() {
		before = bytes.get($at - 1) ?? ' '
		after = bytes.get($at + 1) ?? ' '
		word = (after >= 'a' and after <= 'z') or (after >= 'A' and after <= 'Z') or (after >= '0' and after <= '9')
		if (bytes.get($at) ?? 0) == mark and before != ' ' and !word and $at > from {
			return Ok($at)
		}
		$at = $at + 1
	}
	Err(NotFound)
}

## A link at `at`: `[label](url)`, its label, its URL and where it ends.
link_at : List(U8), U64 -> Try({ label : Str, url : Str, end : U64 }, [NotLink])
link_at = |bytes, at| {
	match index_of(bytes, [']', '('], at + 1) {
		Err(NotFound) => Err(NotLink)
		Ok(close) =>
			match index_of(bytes, [')'], close + 2) {
				Err(NotFound) => Err(NotLink)
				Ok(end) => {
					url = slice(bytes, close + 2, end)
					if url.is_empty() or url.contains(" ") {
						Err(NotLink)
					} else {
						Ok({ label: slice(bytes, at + 1, close), url: url, end: end + 1 })
					}
				}
			}
	}
}

expect Mrkdwn.of_markdown("**Bold**, *italic*, ~~gone~~ and `a<b`") == "*Bold*, _italic_, ~gone~ and `a&lt;b`"

expect Mrkdwn.of_markdown("See [the docs](https://example.com/a?b=1&c=2).") == "See <https://example.com/a?b=1&c=2|the docs>."

expect Mrkdwn.of_markdown("# Posts this week\n- one\n- two **done**") == "*Posts this week*\n• one\n• two *done*"

expect Mrkdwn.of_markdown("```\nif a < b && c\n```\nafter") == "```\nif a &lt; b &amp;&amp; c\n```\nafter"

expect Mrkdwn.of_markdown("> quoted <b>") == "> quoted &lt;b&gt;"

# Not emphasis: a lone star, snake_case, a product.
expect Mrkdwn.of_markdown("2 * 3 = 6, my_var_name, a*b") == "2 * 3 = 6, my_var_name, a*b"

expect Mrkdwn.of_markdown("__under__ and _single_") == "*under* and _single_"
