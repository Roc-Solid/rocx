import pf.Server
import pf.Endpoint

## POST /api/drafts/kept: a draft, as the tests' server answers it (web/test/navigation.test.mjs).
post! : { request : Server.Request, params : {}, context : c, body : { note : Str } } => Try(Str, Endpoint.Refusal)
post! = |{ body, .. }| Ok(body.note)
