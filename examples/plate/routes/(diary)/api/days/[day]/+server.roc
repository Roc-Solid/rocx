import pf.Server
import pf.Endpoint
import ../../../../../Accounts
import ../../../../../Plate
import ../../../../../Store

## GET /api/days/:day: that day of the diary (`2026-11-21`); 404 when it isn't a day.
get! : { request : Server.Request, params : { day : Str }, context : Accounts.Person } => Try(Plate.Day, Endpoint.Refusal)
get! = |{ params, context, .. }| Ok(Store.day!(context.id, params.day)?)
