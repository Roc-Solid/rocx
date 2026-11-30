import pf.Server
import pf.Endpoint
import admin.Tables
import admin.TablesView
import ../../Generated/Mount

## GET: every page's frame: the admin's title, its link back, what the visitor may do, and the
## tables (`TablesView.Frame`).
get! : { request : Server.Request, params : {}, context : _ } => Try(TablesView.Frame, Endpoint.Refusal)
get! = |{ context, .. }| Tables.frame!(Mount.config, context, Mount.path)
