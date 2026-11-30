import pf.Server
import pf.Endpoint
import ../../../../Middlewares

## GET /api/me: who a token (or the session) is, its person's address, and whether it may only read.
## A quick way to try a token: `curl -H "Authorization: Bearer acme_pat_…" http://127.0.0.1:8080/api/me`.
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try({ email : Str, read_only : Bool }, Endpoint.Refusal)
get! = |{ context, .. }| Ok({ email: context.person.email, read_only: context.read_only })
