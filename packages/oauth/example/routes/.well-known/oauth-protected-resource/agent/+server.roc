import pf.Endpoint
import pf.Server
import mcp.Bearer
import oauth.OAuth

## GET /.well-known/oauth-protected-resource/agent: the agents' API's metadata (RFC 9728), which the
## 401 an agent gets points to: what the resource is, and that this app issues its tokens. Public,
## readable from any site.
get! : { request : Server.Request, params : {}, context : {} } => Try(Server.Response, Endpoint.Refusal)
get! = |_| {
	settings = OAuth.settings!()
	text = Bearer.metadata({ resource: settings.resource, authorization_servers: [settings.issuer], scopes: [] })
	Ok(Server.response({ headers: [{ name: "content-type", value: "application/json" }, { name: "access-control-allow-origin", value: "*" }], body: Text(text) }))
}
