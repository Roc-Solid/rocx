import pf.Server
import pf.Endpoint
import jobs.Job
import ../../../../../../../Jobs
import ../../../../../../../Store

## POST /api/admin/monitors/<id>/check: queues a check of the monitor at once ("Check now"), the job
## the sweep would queue (keyed by the monitor, so one already waiting isn't queued twice). 404 for a
## monitor that isn't there.
post! : { request : Server.Request, params : { id : I64 }, context : {}, body : {} } => Try(Str, Endpoint.Refusal)
post! = |{ params, .. }| {
	_ = Store.monitor!(params.id)?
	match Job.enqueue_keyed!(Jobs.check, { monitor: params.id }, { key: "check:${params.id.to_str()}" }) {
		Ok(_) => Ok("A check is on its way.")
		Err(JobErr(why)) => Err(Failed(why))
	}
}
