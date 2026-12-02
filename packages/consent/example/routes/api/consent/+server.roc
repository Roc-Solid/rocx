import pf.Server
import pf.Endpoint
import consent.Consent
import consent.ConsentServer
import ../../../Middlewares
import ../../../Privacy

## GET /api/consent: what the reader said that still holds, and what the app asks about. The layout
## reads it as each page renders.
get! : { request : Server.Request, params : {}, context : Middlewares.Context } => Try(Consent.State, Endpoint.Refusal)
get! = |{ request, context, .. }| Ok(ConsentServer.state!(Privacy.consent, request, context.user))

## POST /api/consent, `answer=All` (a form) or `{"answer":"Picked","granted":["Analytics"]}` (the
## banner): keeps the answer in the `consent` cookie, and on the account of whoever is signed in.
post! : { request : Server.Request, params : {}, context : Middlewares.Context, body : Consent.Answer } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, context, body, .. }| Ok(ConsentServer.choose_route!(Privacy.consent, request, context.user, body))
