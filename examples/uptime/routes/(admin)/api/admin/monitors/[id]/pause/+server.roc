import pf.Server
import pf.Endpoint
import ../../../../../../../News
import ../../../../../../../Store

## POST /api/admin/monitors/<id>/pause: pauses the monitor (`paused`), or runs it again (checked at the
## next sweep). The form says which, so one sent twice, or from a page that was behind, never does
## the opposite of its button. 404 for a monitor that isn't there. Open pages hear of it on the live
## channel.
post! : { request : Server.Request, params : { id : I64 }, context : {}, body : { paused : Bool } } => Try(Str, Endpoint.Refusal)
post! = |{ params, body, .. }| {
	id = params.id
	paused = body.paused
	name = Store.set_paused!(id, paused)?
	News.tell!({ monitor: id, name, what: if (paused) Paused else Resumed })
	Ok(if (paused) "Paused." else "Running again.")
}
