import pf.Server
import pf.Endpoint
import ../../../Plate
import ../../../Store

## GET /api: today's page of the diary (today in the profile's time zone), as `Store.day!` reads any
## day.
get! : { request : Server.Request, params : {}, context : {} } => Try(Plate.Day, Endpoint.Refusal)
get! = |_| {
	today = Store.today!({})?
	Ok(Store.day!(today)?)
}
