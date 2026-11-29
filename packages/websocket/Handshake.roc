import crypto.Base64
import crypto.Sha1

## RFC 6455's opening handshake (section 4), from the client's side: the URL read (`target`), the
## HTTP/1.1 request that asks to upgrade (`request`), and the server's answer read and checked
## (`head_end`, `answer`, `check`), its `Sec-WebSocket-Accept` against the key sent (`accept_key`).
## Pure, so its `expect`s check it.
Handshake := [].{

	## Where a `ws://` or `wss://` URL points: over TLS or not, the host to connect to (an IPv6
	## address without its brackets), the port (80 or 443 when it says none), the resource asked for
	## (the path, `/` when it has none, and the query), and the `Host` header's value.
	Target : { secure : Bool, host : Str, port : U16, resource : Str, authority : Str }

	## The server's answer, up to the blank line: its status, the reason after it, and its headers,
	## each name in lower case.
	Answer : { status : U16, reason : Str, headers : List({ name : Str, value : Str }) }

	## `url` read: `ws://host[:port][/path][?query]`, or `wss://…` for TLS. A URL with a
	## `#fragment` (RFC 6455 forbids one), a user (`user@`: send credentials in a header), another
	## scheme or a port that isn't a number is an error.
	target : Str -> Try(Target, Str)
	target = |url| {
		(secure, rest) =
			match url.split_first("://") {
				Ok({ before, after }) =>
					match before.with_ascii_lowercased() {
						"ws" => (Bool.False, after)
						"wss" => (Bool.True, after)
						other => return Err("${url}: a WebSocket URL is ws:// or wss://, not ${other}://")
					}
				Err(_) => return Err("${url}: a WebSocket URL is ws://… or wss://…")
			}
		if rest.contains("#") {
			return Err("${url}: a WebSocket URL has no #fragment")
		}
		bytes = rest.to_utf8()
		end = bytes.find_first_index(|byte| byte == '/' or byte == '?') ?? bytes.len()
		authority = Str.from_utf8_lossy(bytes.take_first(end))
		after = Str.from_utf8_lossy(bytes.drop_first(end))
		resource = if (after.starts_with("/")) after else "/${after}"
		if authority.contains("@") {
			return Err("${url}: a WebSocket URL here has no user: send credentials in a header")
		}
		(host, port_text) =
			if authority.starts_with("[") {
				match authority.drop_prefix("[").split_first("]") {
					Ok({ before, after: port_part }) =>
						if port_part.is_empty() {
							(before, "")
						} else if port_part.starts_with(":") {
							(before, port_part.drop_prefix(":"))
						} else {
							return Err("${url}: what follows an IPv6 address is :port")
						}
					Err(_) => return Err("${url}: an IPv6 address without its ]")
				}
			} else {
				match authority.split_first(":") {
					Ok({ before, after: port_part }) => (before, port_part)
					Err(_) => (authority, "")
				}
			}
		if host.is_empty() {
			return Err("${url}: no host")
		}
		default_port = if (secure) 443 else 80
		port =
			if port_text.is_empty() {
				default_port
			} else {
				match U16.from_str(port_text) {
					Ok(number) if number > 0 => number
					_ => return Err("${url}: the port ${port_text} isn't one")
				}
			}
		named = if (authority.starts_with("[")) "[${host}]" else host
		Ok({
			secure,
			host,
			port,
			resource,
			authority: if (port == default_port) named else "${named}:${port.to_str()}",
		})
	}

	## The upgrade request for `target`, with the key (`Sec-WebSocket-Key`: 16 random bytes in
	## Base64) and the caller's headers after the handshake's own. A header whose name or value has
	## a line break (it would start a header of its own), or one the handshake writes itself (`Host`,
	## `Upgrade`, `Connection`, `Sec-WebSocket-Key`, `Sec-WebSocket-Version`, and
	## `Sec-WebSocket-Extensions`, as no extension is spoken), is an error.
	request : Target, Str, List({ name : Str, value : Str }) -> Try(Str, Str)
	request = |to, key, headers| {
		own = ["host", "upgrade", "connection", "sec-websocket-key", "sec-websocket-version", "sec-websocket-extensions"]
		var $extra = ""
		for header in headers {
			name = header.name.trim()
			if name.is_empty() or name.contains("\r") or name.contains("\n") or name.contains(":") or header.value.contains("\r") or header.value.contains("\n") {
				return Err("the header ${name} can't be sent: a line break, a colon in its name, or no name")
			}
			if own.contains(name.with_ascii_lowercased()) {
				return Err("the header ${name} is the handshake's own")
			}
			$extra = Str.concat($extra, "${name}: ${header.value.trim()}\r\n")
		}
		Ok("GET ${to.resource} HTTP/1.1\r\nHost: ${to.authority}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\n${$extra}\r\n")
	}

	## What the server's `Sec-WebSocket-Accept` must be for `key`: the SHA-1 of the key and RFC
	## 6455's GUID, in Base64.
	accept_key : Str -> Str
	accept_key = |key| Base64.encode(Sha1.hash(Str.concat(key, "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").to_utf8()))

	## Where the answer's head ends in `bytes`: the index just past its blank line (`\r\n\r\n`).
	head_end : List(U8) -> Try(U64, [NotYet])
	head_end = |bytes| {
		var $at = 0
		while $at + 3 < bytes.len() {
			if bytes.get($at) == Ok('\r') and bytes.get($at + 1) == Ok('\n') and bytes.get($at + 2) == Ok('\r') and bytes.get($at + 3) == Ok('\n') {
				return Ok($at + 4)
			}
			$at = $at + 1
		}
		Err(NotYet)
	}

	## The answer's head (`HTTP/1.1 101 Switching Protocols`, then a header a line), read.
	answer : Str -> Try(Answer, Str)
	answer = |head| {
		lines = head.split_on("\r\n").drop_if(|line| line.is_empty())
		status_line = lines.first() ?? ""
		parts = status_line.split_on(" ")
		if !(status_line.starts_with("HTTP/1.1 ") or status_line.starts_with("HTTP/1.0 ")) {
			return Err("the server didn't answer in HTTP/1.1: ${status_line}")
		}
		status =
			match U16.from_str(parts.get(1) ?? "") {
				Ok(number) => number
				Err(_) => return Err("the server's answer has no status: ${status_line}")
			}
		reason = Str.join_with(parts.drop_first(2), " ")
		var $headers = []
		for line in lines.drop_first(1) {
			match line.split_first(":") {
				Ok({ before, after }) => {
					$headers = $headers.append({ name: before.trim().with_ascii_lowercased(), value: after.trim() })
				}
				Err(_) => return Err("the server's answer has a line that isn't a header: ${line}")
			}
		}
		Ok({ status, reason, headers: $headers })
	}

	## Whether `answer` accepts the upgrade asked for with `key`: status 101, `Upgrade: websocket`,
	## `Connection: Upgrade`, the right `Sec-WebSocket-Accept`, and no extension (none was asked
	## for). Any other status is an error that names it.
	check : Answer, Str -> Try({}, Str)
	check = |given, key| {
		header = |name| given.headers.find_first(|each| each.name == name).map_ok(|each| each.value) ?? ""
		if given.status != 101 {
			Err("the server answered ${given.status.to_str()} ${given.reason}, not 101 Switching Protocols")
		} else if header("upgrade").with_ascii_lowercased() != "websocket" {
			Err("the server's answer doesn't say Upgrade: websocket")
		} else if !header("connection").split_on(",").any(|token| token.trim().with_ascii_lowercased() == "upgrade") {
			Err("the server's answer doesn't say Connection: Upgrade")
		} else if header("sec-websocket-accept") != Handshake.accept_key(key) {
			Err("the server's Sec-WebSocket-Accept isn't the one for the key sent")
		} else if !header("sec-websocket-extensions").is_empty() {
			Err("the server agreed to an extension (${header("sec-websocket-extensions")}), and none was asked for")
		} else {
			Ok({})
		}
	}
}

# RFC 6455, section 1.3's example key and its accept value.
expect Handshake.accept_key("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="

expect Handshake.target("ws://example.com/chat") == Ok({ secure: Bool.False, host: "example.com", port: 80, resource: "/chat", authority: "example.com" })
expect Handshake.target("wss://wss-primary.slack.com/link/?ticket=abc&app_id=A1") == Ok({ secure: Bool.True, host: "wss-primary.slack.com", port: 443, resource: "/link/?ticket=abc&app_id=A1", authority: "wss-primary.slack.com" })
expect Handshake.target("WSS://gateway.example.com?v=10&encoding=json") == Ok({ secure: Bool.True, host: "gateway.example.com", port: 443, resource: "/?v=10&encoding=json", authority: "gateway.example.com" })
expect Handshake.target("ws://127.0.0.1:9001") == Ok({ secure: Bool.False, host: "127.0.0.1", port: 9001, resource: "/", authority: "127.0.0.1:9001" })
expect Handshake.target("wss://example.com:443/x") == Ok({ secure: Bool.True, host: "example.com", port: 443, resource: "/x", authority: "example.com" })
expect Handshake.target("ws://[::1]:8081/feed") == Ok({ secure: Bool.False, host: "::1", port: 8081, resource: "/feed", authority: "[::1]:8081" })
expect Handshake.target("ws://[::1]/") == Ok({ secure: Bool.False, host: "::1", port: 80, resource: "/", authority: "[::1]" })
expect Handshake.target("http://example.com/").is_err()
expect Handshake.target("example.com").is_err()
expect Handshake.target("ws://example.com/#top").is_err()
expect Handshake.target("ws://user:secret@example.com/").is_err()
expect Handshake.target("ws://example.com:http/").is_err()
expect Handshake.target("ws://example.com:0/").is_err()
expect Handshake.target("ws:///chat").is_err()

expect {
	to = { secure: Bool.False, host: "example.com", port: 80, resource: "/chat?room=1", authority: "example.com" }
	Handshake.request(to, "dGhlIHNhbXBsZSBub25jZQ==", [{ name: "Authorization", value: "Bearer xoxb-1" }])
		== Ok("GET /chat?room=1 HTTP/1.1\r\nHost: example.com\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nAuthorization: Bearer xoxb-1\r\n\r\n")
}

# A header that would start another, and one the handshake writes itself, are refused.
expect {
	to = { secure: Bool.False, host: "example.com", port: 80, resource: "/", authority: "example.com" }
	Handshake.request(to, "k", [{ name: "X-Note", value: "a\r\nHost: evil.example.com" }]).is_err()
		and Handshake.request(to, "k", [{ name: "Sec-WebSocket-Key", value: "mine" }]).is_err()
		and Handshake.request(to, "k", [{ name: "Bad:Name", value: "x" }]).is_err()
}

expect Handshake.head_end("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n".to_utf8().append(0x81)) == Ok(56)
expect Handshake.head_end("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n".to_utf8()) == Err(NotYet)

# RFC 6455, section 1.3's answer, accepted for its key; refused for another key, another status.
expect {
	head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n"
	match Handshake.answer(head) {
		Ok(given) => Handshake.check(given, "dGhlIHNhbXBsZSBub25jZQ==") == Ok({}) and Handshake.check(given, "AAAAAAAAAAAAAAAAAAAAAA==").is_err()
		Err(_) => Bool.False
	}
}
expect {
	match Handshake.answer("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n") {
		Ok(given) => given.status == 403 and Handshake.check(given, "k") == Err("the server answered 403 Forbidden, not 101 Switching Protocols")
		Err(_) => Bool.False
	}
}
# Header names in any case, Connection as a list of tokens; an extension nobody asked for refused.
expect {
	key = "dGhlIHNhbXBsZSBub25jZQ=="
	ok = "HTTP/1.1 101 Switching Protocols\r\nupgrade: WebSocket\r\nCONNECTION: keep-alive, Upgrade\r\nsec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n"
	extended = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\nSec-WebSocket-Extensions: permessage-deflate\r\n\r\n"
	(Handshake.answer(ok).map_ok(|given| Handshake.check(given, key)) == Ok(Ok({})))
		and (Handshake.answer(extended).map_ok(|given| Handshake.check(given, key).is_err()) == Ok(Bool.True))
}
expect Handshake.answer("SSH-2.0-OpenSSH\r\n\r\n").is_err()
