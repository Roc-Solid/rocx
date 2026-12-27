import pf.Server
import pf.Endpoint
import intl.Locale
import ../../../I18n

## GET /api/locale: the request's language, of the app's two (`I18n.of_request`). The layout reads it
## as each page renders, so the browser hydrates in the language the server wrote. Outside the
## diary's group: the sign-in page has a language too.
get! : { request : Server.Request, params : {}, context : {} } => Try(Str, Endpoint.Refusal)
get! = |{ request, .. }| Ok(I18n.of_request(request).tag())

## POST /api/locale, `{ tag: "pl" }` from the goals page's picker: the language picked, kept in the
## `locale` cookie for a year. The page then reads all it shows again, the foods' names among it.
post! : { request : Server.Request, params : {}, context : {}, body : { tag : Str } } => Try(Server.Response, Endpoint.Refusal)
post! = |{ body, .. }|
	match Locale.parse(body.tag) {
		Ok(locale) => Ok(Server.set_cookie(Server.response({ status: 204, headers: [], body: Text("") }), "locale", locale.tag(), { ..Server.cookie_defaults, max_age_s: 365 * 86400 }))
		Err(InvalidTag(_)) => Err(BadRequest("not a language tag"))
	}
