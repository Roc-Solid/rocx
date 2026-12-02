import pf.Env
import pf.Time
import websocket.WebSocket

## Following Acme's feed (FEED_URL, with FEED_TOKEN): its messages as they come, and a heartbeat
## sent on time, as Discord's Gateway asks of a client (it drops one that misses them). The loop
## waits for the next message only until the next heartbeat is due: then `receive!` answers
## `Quiet`, and the loop sends it.
Feed := [].{

	## The feed's address, FEED_URL (`ws://…` or `wss://…`). main.roc's `init!` asks for it as the
	## server starts, and its `Err` stops the server: without it there is nothing to follow.
	url! : {} => Try(Str, [NoFeed(Str)])
	url! = |{}|
		match Env.var!("FEED_URL") {
			Ok(url) => Ok(url)
			Err(NotFound) => Err(NoFeed("FEED_URL isn't set: the feed's address, ws://… or wss://…"))
		}

	## A connection to `path` on the feed, the token in its `Authorization` header.
	connect! : Str => Try(WebSocket, [WsErr(Str), NoFeed(Str)])
	connect! = |path| {
		url = Feed.url!({})?
		token = Env.var!("FEED_TOKEN") ?? ""
		Ok(WebSocket.connect!("${url}${path}", [{ name: "Authorization", value: "Bearer ${token}" }])?)
	}

	## What the feed sent in `ms` milliseconds, with a heartbeat (`{"op":1,"d":<count>}`) every
	## `beat_ms`; then a close. If the feed closes first, its last line says how.
	listen! : WebSocket, U64, U64 => Try({ heard : List(Str), beats : U64 }, [WsErr(Str)])
	listen! = |socket, ms, beat_ms| {
		start = Time.now_millis!({})
		end = start + ms.to_i64_wrap()
		var $socket = socket
		var $heard = []
		var $beats = 0
		var $next_beat = start + beat_ms.to_i64_wrap()
		var $now = start
		while $now < end {
			wait = I64.min($next_beat, end) - $now
			received = $socket.receive!(if (wait > 0) wait.to_u64_wrap() else 0)?
			$socket = received.socket
			match received.got {
				Text(text) => {
					$heard = $heard.append(text)
				}
				Binary(bytes) => {
					$heard = $heard.append("${bytes.len().to_str()} bytes")
				}
				Closed({ code, reason }) => return Ok({ heard: $heard.append("closed ${code.to_str()} ${reason}"), beats: $beats })
				Quiet => {}
			}
			$now = Time.now_millis!({})
			if $now >= $next_beat and $now < end {
				$beats = $beats + 1
				$socket.send!("{\"op\":1,\"d\":${$beats.to_str()}}")?
				$next_beat = $next_beat + beat_ms.to_i64_wrap()
			}
		}
		$socket.close!(1000, "done")
		Ok({ heard: $heard, beats: $beats })
	}
}
