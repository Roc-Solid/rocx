import pf.Server
import pf.Endpoint
import ../../../Accounts
import ../../../Plate
import ../../../Store

## GET /api: today's page of the diary (today in the profile's time zone), as `Store.day!` reads any
## day.
get! : { request : Server.Request, params : {}, context : Accounts.Person } => Try(Plate.Day, Endpoint.Refusal)
get! = |{ context, .. }| {
	today = Store.today!(context.id)?
	Ok(Store.day!(context.id, today)?)
}
