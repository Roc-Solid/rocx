import pf.Server
import pf.Endpoint
import pf.Router
import intl.Intl
import intl.Locale
import ../../I18n

## GET /locale: the request's locale: its `locale` cookie (the reader's own choice), else what its
## Accept-Language asks for, else English. The layout reads it as each page renders, so the browser
## hydrates in the locale the server rendered.
get! : { request : Server.Request, params : {}, context : c } => Try(Str, Endpoint.Refusal)
get! = |{ request, .. }| Ok(Intl.choose(I18n.supported, Locale.wanted(request, "locale")).tag())

## POST /locale, `tag=pl` (a form) or `{"tag":"pl"}` (the picker): keeps the reader's choice in the
## `locale` cookie for a year. Every success is an answer of its own, with the cookie: a form's post
## goes back to the page it came from; the picker's (`use_action!`, in the layout) is answered with
## nothing, and the page reads nothing again, as it has switched already.
post! : { request : Server.Request, params : {}, context : c, body : { tag : Str } } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, body, .. }|
	match Locale.parse(body.tag) {
		Ok(locale) => {
			kept = |answer| Server.set_cookie(answer, "locale", locale.tag(), { ..Server.cookie_defaults, max_age_s: 365 * 86400 })
			if Server.wants_html(request) {
				Ok(kept(Server.redirect(Server.header(request, "referer") ?? "/")))
			} else {
				Router.revalidate!([])
				Ok(kept(Server.response({ status: 204 })))
			}
		}
		Err(_) => Err(BadRequest("not a language tag: ${body.tag}"))
	}
