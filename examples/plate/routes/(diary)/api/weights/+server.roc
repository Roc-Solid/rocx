import pf.Server
import pf.Endpoint
import time.Date
import ../../../../Accounts
import ../../../../PlateForm
import ../../../../Store

## What POST /api/weights is sent: a day and a weight, read and checked by `PlateForm.weight`
## (D-093).
post_body = PlateForm.weight

## POST /api/weights: a weight for a day, from the trends page's form, in place of one it had; the
## profile's weight too when it's the latest, so the targets follow.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : PlateForm.Weight } => Try({}, Endpoint.Refusal)
post! = |{ body, context, .. }| Ok(Store.weigh!(context.id, Date.to_iso_str(body.day), body.kg)?)
