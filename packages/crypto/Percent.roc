## Percent-decoding (RFC 3986, section 2.1): `%XX` as the byte it stands for, as URLs carry bytes
## that aren't letters or digits (`caf%C3%A9`). `decode` reads a URL's part (a path's segment, a
## user or a password in a URL, a template's value); `form_decode` a form's or a query's name or
## value, where a `+` is a space (`application/x-www-form-urlencoded`). Both are lenient, as
## browsers are: a `%` that two hex digits don't follow (`100%`, `%zz`, `%+f`) stays as it is
## written, and bytes that aren't UTF-8 become U+FFFD. On the server platform, `Server.decode_segment`
## and `Server.form_fields` do the same; this is for the modules on no platform.
Percent := [].{

	## `%XX` as its byte; anything else, `+` too, as it is: `a%20b+c` is `a b+c`.
	decode : Str -> Str
	decode = |text| decoded(text, Bool.False)

	## `+` as a space and `%XX` as its byte, as a form posts a field: `a%20b+c` is `a b c`, and
	## `%2B` is `+`.
	form_decode : Str -> Str
	form_decode = |text| decoded(text, Bool.True)
}

decoded : Str, Bool -> Str
decoded = |text, plus_is_space| {
	bytes = text.to_utf8()
	var $out = List.with_capacity(bytes.len())
	var $at = 0
	while $at < bytes.len() {
		byte = bytes.get($at) ?? 0
		escaped =
			if byte == '%' {
				match (value(bytes.get($at + 1) ?? 0), value(bytes.get($at + 2) ?? 0)) {
					(Ok(high), Ok(low)) => Ok(high * 16 + low)
					_ => Err(NotEscaped)
				}
			} else {
				Err(NotEscaped)
			}
		match escaped {
			Ok(decoded_byte) => {
				$out = $out.append(decoded_byte)
				$at = $at + 3
			}
			Err(NotEscaped) => {
				$out = $out.append(if (plus_is_space and byte == '+') ' ' else byte)
				$at = $at + 1
			}
		}
	}
	Str.from_utf8_lossy($out)
}

## A hex digit's value, either case.
value : U8 -> Try(U8, [NotHex])
value = |char|
	if char >= '0' and char <= '9' {
		Ok(char - '0')
	} else if char >= 'a' and char <= 'f' {
		Ok(char - 'a' + 10)
	} else if char >= 'A' and char <= 'F' {
		Ok(char - 'A' + 10)
	} else {
		Err(NotHex)
	}

expect Percent.decode("a%20b+c") == "a b+c"
expect Percent.form_decode("a%20b+c") == "a b c"
expect Percent.decode("caf%C3%A9") == "café" and Percent.form_decode("caf%c3%a9") == "café"
expect Percent.form_decode("%2B%26%3D") == "+&=" and Percent.decode("%2B") == "+"
expect Percent.decode("a%2Fb%zz%") == "a/b%zz%"
expect Percent.decode("100%") == "100%" and Percent.decode("%4") == "%4" and Percent.decode("%") == "%"
# A sign isn't a hex digit: `%+f` and `%-1` stay as they are (and the `+` is a form's space).
expect Percent.decode("%+f") == "%+f" and Percent.decode("%-1") == "%-1"
expect Percent.form_decode("%+f") == "% f"
expect Percent.decode("%%41") == "%A"
expect Percent.decode("") == "" and Percent.form_decode("+") == " "
# Bytes that aren't UTF-8: U+FFFD.
expect Percent.decode("%FF") == "\u(FFFD)"
