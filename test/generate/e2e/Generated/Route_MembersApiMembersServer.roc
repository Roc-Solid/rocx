import pf.Server
import pf.Endpoint
Route_MembersApiMembersServer := [].{
## GET /api/members, for JSON: who is asking, behind the same middleware as the members' page (its
## group's, routes/(members)/+middleware.roc), which reads it.
get! : { request : Server.Request, params : {}, context : { started : Str, member : Str } } => Try(Str, Endpoint.Refusal)
get! = |{ context, .. }| Ok("Welcome, ${context.member}")
}

# rocx: generated from ../routes/(members)/api/members/+server.roc: edit that file, not this one. Line N here is line N there.
