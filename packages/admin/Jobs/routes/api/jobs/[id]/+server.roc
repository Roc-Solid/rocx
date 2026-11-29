import pf.Server
import pf.Endpoint
import admin.Jobs
import admin.JobsView

## GET: one job, for its drawer (`JobsView.Detail`; `found` is false when it is gone).
get! : { request : Server.Request, params : { id : I64 }, context : c } => Try(JobsView.Detail, Endpoint.Refusal)
get! = |{ params, .. }| Jobs.detail!(params.id)
