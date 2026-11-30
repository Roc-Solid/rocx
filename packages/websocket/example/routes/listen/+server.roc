import pf.Server
import pf.Endpoint
import ../../Feed

## POST /listen: follows the feed's `/listen` for `ms` milliseconds, a heartbeat every `beat_ms`:
## what it heard, and how many heartbeats it sent. The feed refusing, or out of reach, is a 502.
post! : { request : Server.Request, params : {}, context : c, body : { ms : U64, beat_ms : U64 } } => Try({ heard : List(Str), beats : U64 }, Endpoint.Refusal)
post! = |{ body, .. }|
	match Feed.connect!("/listen") {
		Ok(socket) =>
			match Feed.listen!(socket, body.ms, body.beat_ms) {
				Ok(done) => Ok(done)
				Err(WsErr(why)) => Err(Status(502, why))
			}
		Err(WsErr(why)) => Err(Status(502, why))
		Err(NoFeed(why)) => Err(Failed(why))
	}
