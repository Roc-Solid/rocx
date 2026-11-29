## An app's header (`app [main!] { admin: "../packages/admin/main.roc", pf: platform "…" }`), as
## rocx reads it: the `{ … }` of its first `app` line, and each name and path in it. Build, Static,
## Sql and Routes (a mounted tree's package, D-167) read headers with these.
import Text

Header := [].{

	## The `{ … }` of the first `app [program] { … }` header in `code` (`program` only, or any `[…]`).
	app_header : Str, Bool -> Try(Str, [NotFound])
	app_header = |code, program_only| {
		bytes = code.to_utf8()
		var $at = 0
		while $at <= bytes.len() {
			match Header.app_header_at(bytes, $at, program_only) {
				Some(found) => return Ok(found)
				None => {}
			}
			$at =
				match Text.index_of_byte(bytes, '\n', $at) {
					Ok(newline) => newline + 1
					Err(_) => bytes.len() + 1
				}
		}
		Err(NotFound)
	}

	## `^app\s*\[\s*program\s*\]\s*\{([^}]*)\}` (or `\[[^\]]*\]`) at `at`.
	app_header_at : List(U8), U64, Bool -> [Some(Str), None]
	app_header_at = |bytes, at, program_only| {
		if !Text.starts_with_at(bytes, "app".to_utf8(), at) {
			return None
		}
		open = Text.skip_space(bytes, at + 3)
		if Text.at(bytes, open) != '[' {
			return None
		}
		close =
			if program_only {
				word = Text.skip_space(bytes, open + 1)
				if !Text.starts_with_at(bytes, "program".to_utf8(), word) {
					return None
				}
				after = Text.skip_space(bytes, word + 7)
				if (Text.at(bytes, after) == ']') after else return None
			} else {
				match Text.index_of_byte(bytes, ']', open + 1) {
					Ok(found) => found
					Err(_) => return None
				}
			}
		brace = Text.skip_space(bytes, close + 1)
		if Text.at(bytes, brace) != '{' {
			return None
		}
		match Text.index_of_byte(bytes, '}', brace + 1) {
			Ok(end) => Some(Text.cut(bytes, brace + 1, end))
			Err(_) => None
		}
	}

	## Each `name: "path"` in a header (`platform` ones only with `platform` before the string when
	## `with_platform`; without, those don't match at all), as `{ name, platform, path }`.
	named_paths : Str, Bool -> List({ name : Str, is_platform : Bool, path : Str })
	named_paths = |header, with_platform| {
		bytes = header.to_utf8()
		var $found = []
		var $i = 0
		while $i < bytes.len() {
			match Header.named_path_at(bytes, $i, with_platform) {
				Some(each) => {
					$found = $found.append(each.found)
					$i = each.end
				}
				None => {
					$i = $i + 1
				}
			}
		}
		$found
	}

	## `([a-z_][a-z0-9_]*)\s*:\s*(platform\s+)?"([^"]+)"` at `i`.
	named_path_at : List(U8), U64, Bool -> [Some({ found : { name : Str, is_platform : Bool, path : Str }, end : U64 }), None]
	named_path_at = |bytes, i, with_platform| {
		first = Text.at(bytes, i)
		if !(Text.is_lower(first) or first == '_') {
			return None
		}
		name_end = Text.run_end(bytes, i + 1, |b| Text.is_lower(b) or Text.is_digit(b) or b == '_')
		colon = Text.skip_space(bytes, name_end)
		if Text.at(bytes, colon) != ':' {
			return None
		}
		value = Text.skip_space(bytes, colon + 1)
		platform_word = Text.starts_with_at(bytes, "platform".to_utf8(), value)
		after_word = Text.skip_space(bytes, value + 8)
		is_platform = with_platform and platform_word and after_word > value + 8 and Text.at(bytes, after_word) == '"'
		quote = if (is_platform) after_word else value
		if Text.at(bytes, quote) != '"' {
			return None
		}
		match Text.index_of_byte(bytes, '"', quote + 1) {
			Ok(close) if close > quote + 1 => Some({ found: { name: Text.cut(bytes, i, name_end), is_platform, path: Text.cut(bytes, quote + 1, close) }, end: close + 1 })
			_ => None
		}
	}
}
