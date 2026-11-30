import pf.Server
import pf.Endpoint
import intl.Intl
import intl.Locale
import ../I18n
import ../Generated/Paths

## GET /: to the journal in the reader's language, the one their browser asks for first
## (`Accept-Language`) of the two it is written in, or English.
get! : { request : Server.Request, params : {}, context : c } => Try(Server.Response, Endpoint.Refusal)
get! = |{ request, .. }| Ok(Server.redirect(Paths.lang({ lang: Intl.choose(I18n.supported, Locale.wanted(request, "locale")).tag() })))
