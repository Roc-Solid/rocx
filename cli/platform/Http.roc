import Host

## Requests of a server on this machine, over plain HTTP: what `rocx build --static` asks the app's
## server for (D-073), and `rocx test` (D-218). No TLS, no redirects followed, no compression asked
## for.
Http := [].{

	## What a GET answered: its status, its `Content-Type` ("" without one), and its body.
	Answer : { status : U16, content_type : Str, body : List(U8) }

	## A GET of `url` (`http://127.0.0.1:4000/blog`), with these headers (`name: value`) besides
	## `Host`; `CantGet` says why it couldn't ask, or read the answer (nothing listens there yet, say).
	get! : Str, List(Str) => Try(Answer, [CantGet(Str)])
	get! = |url, headers|
		match Host.http_request!("GET", url, headers, []) {
			Ok(answer) => Ok(answer)
			Err(why) => Err(CantGet("GET ${url}: ${why}"))
		}

	## A POST of `body` to `url`, with these headers besides `Host` (its `content-type` among them,
	## if it has one); `CantPost` says why it couldn't ask, or read the answer.
	post! : Str, List(Str), List(U8) => Try(Answer, [CantPost(Str)])
	post! = |url, headers, body|
		match Host.http_request!("POST", url, headers, body) {
			Ok(answer) => Ok(answer)
			Err(why) => Err(CantPost("POST ${url}: ${why}"))
		}

	## A TCP port on 127.0.0.1 nothing listens on now, as the system picks one: for a server this
	## program starts.
	free_port! : () => Try(U16, [NoPort(Str)])
	free_port! = ||
		match Host.free_port!({}) {
			Ok(port) => Ok(port)
			Err(why) => Err(NoPort(why))
		}

	## Whether a server on this machine already has TCP `port`: something answers a connection to
	## it on 127.0.0.1 or [::1] (where a browser's `localhost` goes), or it can't be bound where a
	## server would listen: 127.0.0.1 (`Loopback`), or every interface too (`Everywhere`, 0.0.0.0).
	## What `rocx dev` asks before it serves there.
	port_taken! : U16, [Loopback, Everywhere] => Bool
	port_taken! = |port, on| Host.port_taken!(port, on == Everywhere)
}
