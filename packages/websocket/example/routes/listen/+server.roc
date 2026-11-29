import pf.Server
import pf.Endpoint
import ../../Feed

## POST /listen: follows the feed's `/listen` for `ms` milliseconds, a heartbeat every `beat_ms`:
## what it heard, and how many heartbeats it sent.
post! : { request : Server.Request, params : {}, context : c, body : { ms : U64, beat_ms : U64 } } => Try({ heard : List(Str), beats : U64 }, Endpoint.Refusal)
post! = |{ body, .. }| {
	listened =
		match Feed.connect!("/listen") {
			Ok(socket) => Feed.listen!(socket, body.ms, body.beat_ms)
			Err(why) => Err(why)
		}
	match listened {
		Ok(done) => Ok(done)
		Err(WsErr(why)) => Err(Status(502, why))
	}
}
