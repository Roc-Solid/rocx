import pf.Server
import pf.Endpoint
import pf.Events
import admin.Jobs
import admin.JobsView
import Mount
Route_ApiServer := [].{
## GET: what the console shows for the query (`?state=failed`, `?kind=email`, `?before=120`), as
## JSON (`JobsView.View`).
get! : { request : Server.Request, params : {}, context : c } => Try(JobsView.View, Endpoint.Refusal)
get! = |{ request, .. }| Jobs.view!(Mount.config, request.query)

## POST: retries, cancels or runs a job now (`action=retry|cancel|run_now`, `id=`), or runs a
## schedule now (`action=run_schedule`, `name=`); what was done. A plain form goes back to its page.
post! : { request : Server.Request, params : {}, context : c, body : JobsView.Action } => Try(Str, Endpoint.Refusal)
post! = |{ body, .. }| Jobs.act!(body)

## The console's changes, as they happen: `changed` when a job does, `quiet` now and then.
events! : { request : Server.Request, params : {}, context : c } => Try(Events(Str), Endpoint.Refusal)
events! = |_| Jobs.changes!()
}

# rocx: generated from ../../../../../packages/admin/Jobs/routes/api/+server.roc: edit that file, not this one. Line N here is line N there.
