import pf.Server
import pf.Endpoint
import admin.Tables
import admin.TablesView
import ../../../../Generated/Mount

## GET: the question before deleting the row the query names.
get! : { request : Server.Request, params : { table : Str }, context : _ } => Try(TablesView.Deleting, Endpoint.Refusal)
get! = |{ request, params, context }| Tables.deleting!(Mount.config, context, Mount.path, params.table, request.query)

## POST: the answer (`k.…` the row's key): the row deleted, then on to the list.
post! : { request : Server.Request, params : { table : Str }, context : _, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, params, context, .. }| Tables.delete!(Mount.config, context, Mount.path, params.table, Server.text_of(request))
