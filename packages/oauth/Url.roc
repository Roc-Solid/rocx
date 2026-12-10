import crypto.Hex

## Absolute http(s) URLs in parts (`new URL`), and query strings (`URLSearchParams`): what an
## authorization server checks of a client's addresses and writes into a redirect. Plain Roc.
Url := [].{

	## An absolute http or https URL in parts, as `new URL` gives them: scheme and host in lower
	## case, a default port left out, an empty path `/`. `query` and `fragment` keep their `?` and
	## `#` (empty when there is none).
	Address := { scheme : Str, username : Str, password : Str, host : Str, port : Str, path : Str, query : Str, fragment : Str }.{
		is_eq : _
	}

	## Reads an absolute http or https URL. Stricter than `new URL`: a host is ASCII letters,
	## digits, `-`, `.` and `_`, or an IPv6 address in brackets; a backslash anywhere, or a control
	## character or space, is refused rather than repaired.
	address : Str -> Try(Address, [NotAUrl])
	address = |text| {
		if text.to_utf8().any(|byte| byte <= ' ' or byte == '\\' or byte == 127) {
			return Err(NotAUrl)
		}
		{ before: scheme_text, after: rest } = text.split_first("://").map_err(|_| NotAUrl)?
		scheme = scheme_text.with_ascii_lowercased()
		if scheme != "http" and scheme != "https" {
			return Err(NotAUrl)
		}
		(authority, after_authority) = cut(rest, ['/', '?', '#'])
		(userinfo, host_port) = match authority.split_last("@") {
			Ok({ before, after }) => (before, after)
			Err(_) => ("", authority)
		}
		(username, password) = match userinfo.split_first(":") {
			Ok({ before, after }) => (before, after)
			Err(_) => (userinfo, "")
		}
		(host_text, port_text) =
			if host_port.starts_with("[") {
				match host_port.split_first("]") {
					Ok({ before, after }) if after.is_empty() or after.starts_with(":") => ("${before}]", after.drop_prefix(":"))
					_ => return Err(NotAUrl)
				}
			} else {
				match host_port.split_last(":") {
					Ok({ before, after }) => (before, after)
					Err(_) => (host_port, "")
				}
			}
		host = host_text.with_ascii_lowercased()
		if !valid_host(host) {
			return Err(NotAUrl)
		}
		port = if (port_text.is_empty()) "" else {
			number = U16.from_str(port_text).map_err(|_| NotAUrl)?
			if (port_text.count_utf8_bytes() > 5 or (scheme == "https" and number == 443) or (scheme == "http" and number == 80)) "" else number.to_str()
		}
		(path_text, after_path) = cut(after_authority, ['?', '#'])
		(query_text, fragment) = cut(after_path, ['#'])
		Ok({ scheme, username, password, host, port, path: if (path_text.is_empty()) "/" else path_text, query: query_text, fragment })
	}

	## The address written out, as `URL.href`.
	href : Address -> Str
	href = |parts| {
		username = parts.username
		password = parts.password
		port = parts.port
		credentials =
			if (username.is_empty() and password.is_empty()) "" else if (password.is_empty()) "${username}@" else "${username}:${password}@"
		at_port = if (port.is_empty()) "" else ":${port}"
		"${parts.scheme}://${credentials}${parts.host}${at_port}${parts.path}${parts.query}${parts.fragment}"
	}

	## The host of an http(s) URL (`app.example.com`), or the text itself when it isn't one.
	host_of : Str -> Str
	host_of = |text|
		match address(text) {
			Ok(parts) => parts.host
			Err(NotAUrl) => text
		}

	## Whether `text` is an http(s) URL written as `new URL(text).href` would write it: nothing
	## that URL would change, such as case in the host, a default port, a `.` or `..` segment
	## or a character it would percent-encode.
	canonical : Str -> Bool
	canonical = |text|
		match address(text) {
			Ok(parts) =>
				href(parts) == text
					and !parts.path.split_on("/").any(dot_segment)
					and !"${parts.path}${parts.query}${parts.fragment}".to_utf8().any(|byte| byte >= 128 or "\"<>`{}".to_utf8().contains(byte))
					and !parts.query.to_utf8().contains('\'')
			Err(NotAUrl) => Bool.False
		}

	## `url` with each named parameter set, as `URLSearchParams.set` does (the first one of that
	## name takes the value, the others go; a new one goes last), the query then written out as
	## `URLSearchParams` writes it. A parameter that is `None` is left as it is.
	with_params : Str, List((Str, [None, Some(Str)])) -> Str
	with_params = |url, params|
		match address(url) {
			Err(NotAUrl) => url
			Ok(parts) => {
				pairs = params.fold(
					parse(parts.query.drop_prefix("?")),
					|so_far, (name, value)|
						match value {
							None => so_far
							Some(text) => set(so_far, name, text)
						},
				)
				href({ ..parts, query: if (pairs.is_empty()) "" else "?${query(pairs)}" })
			}
		}

	## A query string or form body, as `URLSearchParams.toString()`: letters, digits and `*-._`
	## stay, a space is `+`.
	query : List((Str, Str)) -> Str
	query = |pairs| Str.join_with(pairs.map(|(name, value)| "${form_encode(name)}=${form_encode(value)}"), "&")

	## The fields of a form body or a query string (a `?` in front or not), decoded, in order.
	parse : Str -> List((Str, Str))
	parse = |body|
		body.drop_prefix("?")
			.split_on("&")
			.keep_if(|pair| !pair.is_empty())
			.map(
				|pair| {
					parts = pair.split_first("=").ok_or({ before: pair, after: "" })
					(decode(parts.before), decode(parts.after))
				},
			)

	## The first field called `name`, or `""`.
	field : List((Str, Str)), Str -> Str
	field = |fields, name|
		match fields.find_first(|(key, _)| key == name) {
			Ok((_, value)) => value
			Err(NotFound) => ""
		}

	## The first field called `name`, when there is one at all (`URLSearchParams.get`).
	param : List((Str, Str)), Str -> [None, Some(Str)]
	param = |fields, name|
		match fields.find_first(|(key, _)| key == name) {
			Ok((_, value)) => Some(value)
			Err(NotFound) => None
		}

	## Undoes form encoding: `+` is a space, `%XX` a byte.
	decode : Str -> Str
	decode = |encoded| {
		bytes = encoded.to_utf8()
		var $out = List.with_capacity(bytes.len())
		var $i = 0
		while $i < bytes.len() {
			byte = bytes.get($i).ok_or(0)
			hex = Str.from_utf8_lossy(bytes.sublist({ start: $i + 1, len: 2 }))
			match (byte, Hex.decode(hex)) {
				('%', Ok([value])) if hex.count_utf8_bytes() == 2 => {
					$out = $out.append(value)
					$i = $i + 3
				}
				_ => {
					$out = $out.append(if (byte == '+') ' ' else byte)
					$i = $i + 1
				}
			}
		}
		Str.from_utf8_lossy($out)
	}
}

## Splits `text` before the first of `bytes` (all of it and `""` when there is none).
cut : Str, List(U8) -> (Str, Str)
cut = |text, bytes| {
	utf8 = text.to_utf8()
	match utf8.find_first_index(|byte| bytes.contains(byte)) {
		Ok(index) => (Str.from_utf8_lossy(utf8.sublist({ start: 0, len: index })), Str.from_utf8_lossy(utf8.drop_first(index)))
		Err(_) => (text, "")
	}
}

valid_host : Str -> Bool
valid_host = |host|
	if host.starts_with("[") {
		host.count_utf8_bytes() > 2 and host.ends_with("]") and host.drop_prefix("[").drop_suffix("]").to_utf8().all(|byte| (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'f') or byte == ':' or byte == '.')
	} else {
		!host.is_empty() and host.to_utf8().all(|byte| alphanumeric(byte) or byte == '-' or byte == '.' or byte == '_')
	}

## A `.` or `..` path segment, which `new URL` resolves away (`%2e` is a dot there too).
dot_segment : Str -> Bool
dot_segment = |segment| [".", "..", "%2e", "%2e%2e", ".%2e", "%2e."].contains(segment.with_ascii_lowercased())

## `URLSearchParams.set`.
set : List((Str, Str)), Str, Str -> List((Str, Str))
set = |pairs, name, value|
	if pairs.any(|(key, _)| key == name) {
		pairs.fold(
			{ out: [], done: Bool.False },
			|state, (key, old)|
				if key != name {
					{ ..state, out: state.out.append((key, old)) }
				} else if state.done {
					state
				} else {
					{ out: state.out.append((key, value)), done: Bool.True }
				},
		).out
	} else {
		pairs.append((name, value))
	}

form_encode : Str -> Str
form_encode = |text|
	Str.from_utf8_lossy(
		text.to_utf8().fold(
			[],
			|out, byte|
				if alphanumeric(byte) or "*-._".to_utf8().contains(byte) {
					out.append(byte)
				} else if byte == ' ' {
					out.append('+')
				} else {
					out.concat("%${Hex.encode([byte]).with_ascii_uppercased()}".to_utf8())
				},
		),
	)

alphanumeric : U8 -> Bool
alphanumeric = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9')

expect Url.query([("scope", "openid email"), ("redirect_uri", "http://x/cb")]) == "scope=openid+email&redirect_uri=http%3A%2F%2Fx%2Fcb"
expect Url.parse("a=1&b=x+y%2Fz&c=&d") == [("a", "1"), ("b", "x y/z"), ("c", ""), ("d", "")]
expect Url.parse("?a=1") == [("a", "1")]
expect Url.decode("100%") == "100%"
expect Url.field(Url.parse("x=1&y=2"), "y") == "2"
expect Url.param(Url.parse("x=1&y="), "y") == Some("")
expect Url.param(Url.parse("x=1"), "y") == None

expect Url.address("HTTPS://Example.COM:443/a/b?x=1#f").map_ok(Url.href) == Ok("https://example.com/a/b?x=1#f")
expect Url.address("http://localhost:8080").map_ok(Url.href) == Ok("http://localhost:8080/")
expect Url.address("http://[::1]:33418/cb").map_ok(|parts| (parts.host, parts.port, parts.path)) == Ok(("[::1]", "33418", "/cb"))
expect Url.address("https://user:pw@example.com/").map_ok(|parts| (parts.username, parts.password)) == Ok(("user", "pw"))
expect Url.address("javascript:alert(1)") == Err(NotAUrl)
expect Url.address("https://exa mple.com/") == Err(NotAUrl)
expect Url.address("https://example.com\\@evil.com/") == Err(NotAUrl)
expect Url.address("https://example.com:99999/") == Err(NotAUrl)
expect Url.host_of("https://App.example.com:8443/cb") == "app.example.com"
expect Url.host_of("not a url") == "not a url"
expect Url.canonical("https://app.example.com/oauth/client.json")
expect !Url.canonical("https://App.example.com/client")
expect !Url.canonical("https://app.example.com:443/client")
expect !Url.canonical("https://app.example.com/a/../client")
expect !Url.canonical("https://app.example.com/a b")
expect !Url.canonical("https://app.example.com")
expect Url.with_params("https://app.example.com/cb?state=old&x=a+b", [("code", Some("c/1")), ("state", Some("s")), ("iss", None)]) == "https://app.example.com/cb?state=s&x=a+b&code=c%2F1"
expect Url.with_params("http://127.0.0.1:5000/cb#frag", [("error", Some("access_denied"))]) == "http://127.0.0.1:5000/cb?error=access_denied#frag"
