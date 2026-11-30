import pf.Server
import pf.Endpoint
import admin.Tables
import admin.TablesView
import ../../../../Generated/Mount

## GET: the row the query names (`k.id=7`), its form.
get! : { request : Server.Request, params : { table : Str }, context : _ } => Try(TablesView.Row, Endpoint.Refusal)
get! = |{ request, params, context }| Tables.row!(Mount.config, context, Mount.path, params.table, request.query)

## POST: the row's form (`k.…` its key, `v.…` its fields): what changed written, then back to its page.
post! : { request : Server.Request, params : { table : Str }, context : _, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, params, context, .. }| Tables.update!(Mount.config, context, Mount.path, params.table, Server.text_of(request))
