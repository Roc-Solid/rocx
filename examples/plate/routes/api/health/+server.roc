import pf.Db
import pf.Endpoint
import pf.Server

## GET /api/health: whether the server reaches its database, for what watches it where it is deployed.
## One it can't read is a 500, the reason on the server's log.
get! : { request : Server.Request, params : {}, context : {} } => Try({ database : Bool }, Endpoint.Refusal)
get! = |_| {
	row : { ok : I64 }
	row = Db.one!("select 1 as ok", [])?
	Ok({ database: row.ok == 1 })
}
