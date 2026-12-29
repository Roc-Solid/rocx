import pf.Server
import pf.Endpoint
import time.Date
import ../../../../Accounts
import ../../../../I18n
import ../../../../Plate
import ../../../../PlateForm
import ../../../../Store

## GET /api/goals: the profile the targets are worked out from, this year (for its age), and the
## address you signed in with.
get! : { request : Server.Request, params : {}, context : Accounts.Person } => Try(Plate.Goals, Endpoint.Refusal)
get! = |{ context, .. }| {
	profile = Store.profile!(context.id)?
	today = Store.today!(context.id)?
	year = Date.from_iso_str(today).map_ok(|date| date.year) ?? 2026
	Ok({ profile, year, email: context.email })
}

## What POST /api/goals is sent: the profile, read and checked by `PlateForm.profile` (D-093).
post_body = PlateForm.profile

## POST /api/goals: the profile changed, from its form, and with it every day's targets (a past
## day's too: they're worked out as a day is read). A time zone the platform doesn't know
## (`Time.offset!` has no offset for it) is refused under its field.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : Plate.Profile } => Try({}, Endpoint.Refusal)
post! = |{ body, context, .. }|
	match Store.save_profile!(context.id, body) {
		Ok({}) => Ok({})
		Err(BadZone) => Err(I18n.refused("timezone", "zone"))
		Err(NotFound) => Err(NotFound)
		Err(DbErr(why)) | Err(BadRow(why)) => Err(DbErr(why))
	}
