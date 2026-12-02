import pf.Server
import pf.Endpoint
import ../../../../../../../News
import ../../../../../../../Store

## POST /api/admin/monitors/<id>/pause: pauses a monitor that runs, or runs one that is paused (checked
## at the next sweep). Open pages hear of it on the live channel.
post! : { request : Server.Request, params : { id : I64 }, context : {}, body : {} } => Try(Str, Endpoint.Refusal)
post! = |{ params, .. }| {
	id = params.id
	paused = Store.toggle_pause!(id)?
	monitor = Store.monitor!(id)?
	News.tell!({ monitor: id, name: monitor.name, what: if (paused) Paused else Resumed })
	Ok(if (paused) "Paused." else "Running again.")
}
