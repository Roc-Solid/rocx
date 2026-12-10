import pf.Endpoint
import pf.Server
import ../../Middlewares

## GET /agent: whom the agent acts for, in which space, and the name it was approved by.
get! : { request : Server.Request, params : {}, context : Middlewares.Agent } => Try({ user : Str, space : Str, agent : Str }, Endpoint.Refusal)
get! = |{ context, .. }| Ok({ user: context.grant.user, space: context.grant.tenant, agent: context.grant.client_name })
