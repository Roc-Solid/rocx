import pf.Server
import pf.Endpoint
import time.Date
import ../../../../I18n
import ../../../../Links
import ../../../../Plate
import ../../../../PlateForm
import ../../../../Store

## What POST /api/estimate is sent: a day, a meal, and the estimate's things as JSON, read and
## checked by `PlateForm.estimate` (D-093).
post_body = PlateForm.estimate

## POST /api/estimate: a photo's estimate, as it was left on the page, logged to a meal on a day, an
## entry for each thing, then on to that day of the diary. The numbers come from the page, so each is
## checked again (`Plate.plausible`).
post! : { request : Server.Request, params : {}, context : {}, body : PlateForm.Estimate } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, body, .. }| {
	day = Date.to_iso_str(body.day)
	Store.log_estimate!(I18n.of_request(request), { day, meal: body.meal, items: PlateForm.guesses(body.items) })?
	Ok(Server.redirect(Links.diary(day, Store.today!()?)))
}
