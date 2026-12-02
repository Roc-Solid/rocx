import pf.Random
import pf.Tcp
import pf.Time
import crypto.Base64
import Frame
import Handshake

## A WebSocket client (RFC 6455) on the server platform's `Tcp`: a connection to another server
## that stays open, for messages both ways (Slack's Socket Mode, Discord's Gateway, a market's
## feed). `connect!` opens it (`ws://`, or `wss://` over TLS), `send!` sends a text message,
## `receive!` waits for the next one, answering pings on the way, and `close!` closes it.
##
## Roc values don't change, so `receive!` gives back the socket with what it read past the message
## (and the parts of one not yet whole): read on with that one. Like any `Tcp` connection, a socket
## belongs to the call that opened it, and closes when that call ends.
WebSocket := { tcp : Tcp, pending : List(U8), kind : [Between, Text, Binary], gathered : List(U8), open : Bool }.{

	## What `receive!` got: a message (`Text`, `Binary`); `Quiet`, when no whole message came in the
	## time given; or `Closed`, with the code and reason of the server's close frame (1005 and no
	## reason when it gave none; 1006 when the connection ended without one).
	Got : [Text(Str), Binary(List(U8)), Quiet, Closed({ code : U16, reason : Str })]

	## The longest message `receive!` takes: 16 MiB. A frame whose header says it is longer, or a
	## message whose parts add up past it, is refused (close code 1009) before the rest is read.
	max_message : U64
	max_message = 16 * 1024 * 1024

	## Opens `url` (ws:// or wss://), with these headers in the upgrade request (an
	## `Authorization`, say). A server that doesn't answer `101 Switching Protocols` within 10 s,
	## with the `Sec-WebSocket-Accept` that matches the key sent, is an error that says what it
	## answered.
	connect! : Str, List({ name : Str, value : Str }) => Try(WebSocket, [WsErr(Str)])
	connect! = |url, headers| {
		to = Handshake.target(url).map_err(|why| WsErr(why))?
		key = Base64.encode(Random.bytes!(16))
		request = Handshake.request(to, key, headers).map_err(|why| WsErr(why))?
		made = if (to.secure) Tcp.connect_tls!(to.host, to.port) else Tcp.connect!(to.host, to.port)
		tcp =
			match made {
				Ok(opened) => opened
				Err(TcpErr(why)) => return Err(WsErr(why))
			}
		match upgrade!(tcp, request, key) {
			Ok(rest) => Ok({ tcp, pending: rest, kind: Between, gathered: [], open: Bool.True })
			Err(why) => {
				tcp.close!()
				Err(WsErr("${url}: ${why}"))
			}
		}
	}

	## Sends a text message.
	send! : WebSocket, Str => Try({}, [WsErr(Str)])
	send! = |socket, text| sent!(socket, Text, text.to_utf8())

	## Sends a binary message.
	send_binary! : WebSocket, List(U8) => Try({}, [WsErr(Str)])
	send_binary! = |socket, bytes| sent!(socket, Binary, bytes)

	## Sends a ping (125 bytes at most): the server answers with a pong, which `receive!` passes
	## over. A way to keep a quiet connection open through proxies that close idle ones.
	ping! : WebSocket, List(U8) => Try({}, [WsErr(Str)])
	ping! = |socket, payload|
		if payload.len() > 125 {
			Err(WsErr("a ping carries 125 bytes at most"))
		} else {
			sent!(socket, Ping, payload)
		}

	## The next message, waiting `ms` at most (`Quiet` when nothing came): pings answered on the
	## way. A message in parts is joined; a part of one that has come stays in the socket given
	## back, for the next call. A server that breaks the protocol (a masked frame, a text message
	## that isn't UTF-8, a part with no message to continue, a message past `max_message`) is sent a
	## close frame saying why, and is an error.
	receive! : WebSocket, U64 => Try({ socket : WebSocket, got : Got }, [WsErr(Str)])
	receive! = |socket, ms| {
		if !socket.open {
			return Err(WsErr("the socket is closed"))
		}
		tcp = socket.tcp
		until = Time.now_millis!({}) + ms.to_i64_wrap()
		# What has been read and not yet decoded, and the message being gathered, kept apart from the
		# socket while the loop runs, so each grows in place.
		var $pending = socket.pending
		var $kind = socket.kind
		var $gathered = socket.gathered
		var $read = Bool.False
		while Bool.True {
			match Frame.decode($pending, WebSocket.max_message - $gathered.len()) {
				Whole(frame) => {
					$pending = $pending.drop_first(frame.size)
					if frame.masked {
						return failed!(tcp, 1002, "the server masked a frame")
					}
					match (frame.op, $kind) {
						(Ping, _) =>
							match write!(tcp, Pong, frame.payload) {
								Ok({}) => {}
								Err(why) => {
									tcp.close!()
									return Err(why)
								}
							}
						(Pong, _) => {}
						(Close, _) =>
							match Frame.close_of(frame.payload) {
								Ok(said) => {
									# Answered with the same code (none, if it gave none), then closed:
									# the server has said it is done.
									_ = write!(tcp, Close, Frame.close_payload(said.code, ""))
									tcp.close!()
									return Ok({ socket: { tcp, pending: [], kind: Between, gathered: [], open: Bool.False }, got: Closed(said) })
								}
								Err(why) => return failed!(tcp, 1002, why)
							}
						(Text, Between) | (Binary, Between) =>
							if frame.fin {
								return delivered!({ tcp, pending: $pending, kind: Between, gathered: [], open: Bool.True }, frame.op, frame.payload)
							} else {
								$kind = if (frame.op == Text) Text else Binary
								$gathered = frame.payload
							}
						(Text, _) | (Binary, _) => return failed!(tcp, 1002, "a message began before the last one ended")
						(Continuation, Between) => return failed!(tcp, 1002, "a continuation frame with no message to continue")
						(Continuation, _) => {
							$gathered = $gathered.concat(frame.payload)
							if frame.fin {
								return delivered!({ tcp, pending: $pending, kind: Between, gathered: [], open: Bool.True }, if ($kind == Text) Text else Binary, $gathered)
							}
						}
					}
				}
				Partial => {
					now = Time.now_millis!({})
					if $read and now >= until {
						return Ok({ socket: { tcp, pending: $pending, kind: $kind, gathered: $gathered, open: Bool.True }, got: Quiet })
					}
					$read = Bool.True
					match tcp.read_within!(65536, if (until > now) (until - now).to_u64_wrap() else 0) {
						Ok([]) => {
							tcp.close!()
							return Ok({ socket: { tcp, pending: [], kind: Between, gathered: [], open: Bool.False }, got: Closed({ code: 1006, reason: "the connection ended without a close frame" }) })
						}
						Ok(bytes) => {
							$pending = $pending.concat(bytes)
						}
						Err(TimedOut) => return Ok({ socket: { tcp, pending: $pending, kind: $kind, gathered: $gathered, open: Bool.True }, got: Quiet })
						Err(TcpErr(why)) => {
							tcp.close!()
							return Err(WsErr(why))
						}
					}
				}
				TooLarge(size) => return failed!(tcp, 1009, "a message of ${($gathered.len() + size).to_str()} bytes, past the limit of ${WebSocket.max_message.to_str()}")
				Broken(why) => return failed!(tcp, 1002, why)
			}
		}
	}

	## Sends a close frame (code, reason) and closes the connection, after the server's own close
	## frame comes back (a second at most). 1000 is a normal close; 1001, going away.
	close! : WebSocket, U16, Str => {}
	close! = |socket, code, reason|
		if socket.open {
			_ = write!(socket.tcp, Close, Frame.close_payload(code, reason))
			# RFC 6455 asks a client to wait for the server's close frame, and for it to close first.
			until = Time.now_millis!({}) + 1000
			var $pending = socket.pending
			var $waiting = Bool.True
			while $waiting {
				match Frame.decode($pending, WebSocket.max_message) {
					Whole(frame) =>
						if frame.op == Close {
							$waiting = Bool.False
						} else {
							$pending = $pending.drop_first(frame.size)
						}
					Partial => {
						now = Time.now_millis!({})
						match socket.tcp.read_within!(65536, if (until > now) (until - now).to_u64_wrap() else 0) {
							Ok([]) => {
								$waiting = Bool.False
							}
							Ok(bytes) => {
								$pending = $pending.concat(bytes)
							}
							Err(_) => {
								$waiting = Bool.False
							}
						}
					}
					_ => {
						$waiting = Bool.False
					}
				}
			}
			socket.tcp.close!()
		} else {
			{}
		}
}

## Sends the upgrade request and reads the answer's head (10 s, 64 KiB at most), checked: the bytes
## that came after it, the start of the first frames.
upgrade! : Tcp, Str, Str => Try(List(U8), Str)
upgrade! = |tcp, request, key| {
	match tcp.write_utf8!(request) {
		Ok({}) => {}
		Err(TcpErr(why)) => return Err(why)
	}
	until = Time.now_millis!({}) + 10000
	var $got = []
	while Bool.True {
		match Handshake.head_end($got) {
			Ok(end) => {
				given = Handshake.answer(Str.from_utf8_lossy($got.take_first(end)))?
				Handshake.check(given, key)?
				return Ok($got.drop_first(end))
			}
			Err(NotYet) => {}
		}
		if $got.len() > 65536 {
			return Err("the server's answer to the upgrade is longer than 64 KiB before its blank line")
		}
		now = Time.now_millis!({})
		if now >= until {
			return Err("the server didn't answer the upgrade within 10 s")
		}
		match tcp.read_within!(65536, (until - now).to_u64_wrap()) {
			Ok([]) => return Err("the server closed the connection before answering the upgrade")
			Ok(bytes) => {
				$got = $got.concat(bytes)
			}
			Err(TimedOut) => return Err("the server didn't answer the upgrade within 10 s")
			Err(TcpErr(why)) => return Err(why)
		}
	}
}

## A frame sent whole, masked with a new key, as every client frame is.
write! : Tcp, Frame.Op, List(U8) => Try({}, [WsErr(Str)])
write! = |tcp, op, payload|
	match tcp.write_bytes!(Frame.encode({ fin: Bool.True, op, payload, mask: Random.bytes!(4) })) {
		Ok({}) => Ok({})
		Err(TcpErr(why)) => Err(WsErr(why))
	}

sent! : WebSocket, Frame.Op, List(U8) => Try({}, [WsErr(Str)])
sent! = |socket, op, payload|
	if socket.open {
		write!(socket.tcp, op, payload)
	} else {
		Err(WsErr("the socket is closed"))
	}

## A whole message, given back with the socket; text that isn't UTF-8 breaks the protocol.
delivered! : WebSocket, Frame.Op, List(U8) => Try({ socket : WebSocket, got : WebSocket.Got }, [WsErr(Str)])
delivered! = |socket, op, payload|
	if op == Text {
		match Str.from_utf8(payload) {
			Ok(text) => Ok({ socket, got: Text(text) })
			Err(_) => failed!(socket.tcp, 1007, "a text message that isn't UTF-8")
		}
	} else {
		Ok({ socket, got: Binary(payload) })
	}

## The server broke the protocol: it is told why (a close frame with `code`), the connection is
## closed, and `why` is the error.
failed! : Tcp, U16, Str => Try(a, [WsErr(Str)])
failed! = |tcp, code, why| {
	_ = write!(tcp, Close, Frame.close_payload(code, why))
	tcp.close!()
	Err(WsErr(why))
}
