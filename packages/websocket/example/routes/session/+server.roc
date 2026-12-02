import pf.Server
import pf.Endpoint
import pf.Time
import websocket.WebSocket
import ../../Feed

## POST /session: a session with the feed, step by step, as the package's tests drive it. It opens
## `path` on the feed (FEED_URL), with `Authorization: Bearer <token>` unless the token is empty,
## then runs each step: `send <text>`, `binary <count>` (that many bytes, 0 to 255 over and over),
## `ping <text>`, `receive <ms>`, `close <code> <reason>`. It answers a line for each thing that
## happened, and stops at an error.
post! : { request : Server.Request, params : {}, context : c, body : { path : Str, token : Str, steps : List(Str) } } => Try(List(Str), Endpoint.Refusal)
post! = |{ body, .. }| {
	url =
		match Feed.url!({}) {
			Ok(feed) => feed
			Err(NoFeed(why)) => return Err(Failed(why))
		}
	headers = if (body.token.is_empty()) [] else [{ name: "Authorization", value: "Bearer ${body.token}" }]
	match WebSocket.connect!("${url}${body.path}", headers) {
		Ok(socket) => Ok(run!(socket, body.steps))
		Err(WsErr(why)) => Ok(["error ${why}"])
	}
}

run! : WebSocket, List(Str) => List(Str)
run! = |socket, steps| {
	var $socket = socket
	var $lines = ["open"]
	for step in steps {
		(verb, rest) =
			match step.split_first(" ") {
				Ok({ before, after }) => (before, after)
				Err(_) => (step, "")
			}
		match verb {
			"send" =>
				match $socket.send!(rest) {
					Ok({}) => {}
					Err(WsErr(why)) => return $lines.append("error ${why}")
				}
			"binary" =>
				match $socket.send_binary!(counted(U64.from_str(rest) ?? 0)) {
					Ok({}) => {}
					Err(WsErr(why)) => return $lines.append("error ${why}")
				}
			"ping" =>
				match $socket.ping!(rest.to_utf8()) {
					Ok({}) => {}
					Err(WsErr(why)) => return $lines.append("error ${why}")
				}
			"receive" => {
				started = Time.now_millis!({})
				match $socket.receive!(U64.from_str(rest) ?? 1000) {
					Ok(received) => {
						$socket = received.socket
						$lines = $lines.append(described(received.got, Time.now_millis!({}) - started))
					}
					Err(WsErr(why)) => return $lines.append("error ${why}")
				}
			}
			"close" => {
				(code, reason) =
					match rest.split_first(" ") {
						Ok({ before, after }) => (U16.from_str(before) ?? 1000, after)
						Err(_) => (U16.from_str(rest) ?? 1000, "")
					}
				$socket.close!(code, reason)
				$lines = $lines.append("closed it")
			}
			_ => return $lines.append("error no step ${verb}")
		}
	}
	$lines
}

## A line for what `receive!` got, `ms` after it was asked: a long message by its length and the sum
## of its bytes.
described : WebSocket.Got, I64 -> Str
described = |got, ms|
	match got {
		Text(text) =>
			if text.count_utf8_bytes() <= 200 {
				"text ${text}"
			} else {
				"text ${text.count_utf8_bytes().to_str()} bytes, sum ${sum(text.to_utf8()).to_str()}"
			}
		Binary(bytes) => "binary ${bytes.len().to_str()} bytes, sum ${sum(bytes).to_str()}"
		Quiet => "quiet after ${ms.to_str()} ms"
		Closed({ code, reason }) => "closed ${code.to_str()} ${reason}"
	}

sum : List(U8) -> U64
sum = |bytes| bytes.fold(0, |total, byte| total + byte.to_u64())

## `count` bytes: 0, 1, … 255, 0, 1, …
counted : U64 -> List(U8)
counted = |count| {
	var $bytes = List.with_capacity(count)
	var $at = 0
	while $at < count {
		$bytes = $bytes.append(($at % 256).to_u8_wrap())
		$at = $at + 1
	}
	$bytes
}
