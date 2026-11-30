import pf.Server
import pf.Endpoint
import admin.Tables
import admin.TablesView
import ../../../Generated/Mount

## GET: a table's rows, a page of them, as the query asks (`q`, `f.…`, `sort`, `page`).
get! : { request : Server.Request, params : { table : Str }, context : _ } => Try(TablesView.Listed, Endpoint.Refusal)
get! = |{ request, params, context }| Tables.listed!(Mount.config, context, Mount.path, params.table, request.query)
