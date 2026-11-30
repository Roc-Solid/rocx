import pf.Server
import pf.Endpoint
import admin.Tables
import admin.TablesView
import ../../../../Generated/Mount

## GET: a new row's form.
get! : { request : Server.Request, params : { table : Str }, context : _ } => Try(TablesView.Row, Endpoint.Refusal)
get! = |{ params, context, .. }| Tables.blank!(Mount.config, context, Mount.path, params.table)

## POST: a new row's form (`v.…` its fields): the row added, then on to its page.
post! : { request : Server.Request, params : { table : Str }, context : _, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, params, context, .. }| Tables.create!(Mount.config, context, Mount.path, params.table, Server.text_of(request))
