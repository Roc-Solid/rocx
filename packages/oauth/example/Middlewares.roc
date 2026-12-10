import pf.Middleware
import pf.Server
import auth.Auth
import mcp.Bearer
import mcp.McpHttp
import oauth.OAuth
import Accounts

## What requests go through, named by directory (D-103): `signed_in` around the `(signed-in)` group
## (the home page, the consent page and their endpoints), `agent` around `routes/agent/`, the API
## agents call with their tokens.
Middlewares := [].{

	## Who is signed in: their user's id and address.
	Me : { user : Str, email : Str }

	## Signed-in requests only: a page's GET goes to the sign-in page (and comes back after),
	## anything else is a 401.
	signed_in : Middleware({}, Middlewares.Me)
	signed_in = Auth.required_with(
		|{}, session|
			match Auth.user!(session.user) {
				Ok(user) => Ok({ user: user.id, email: user.email })
				_ => Err(SignedOut)
			},
	)

	## An agent: whose grant its access token is (`OAuth.check!`), while its person may still let
	## it act (`Accounts.may_connect!`).
	Agent : { grant : OAuth.Grant }

	## Requests with an access token of this server's only (`Authorization: Bearer …`, packages/mcp's
	## `Bearer`); any other is a 401 that says where the resource's metadata is, and from there how to
	## get one.
	agent : Middleware({}, Middlewares.Agent)
	agent = Middleware.make(
		|request, _context, next!| {
			settings = OAuth.settings!()
			refused = McpHttp.response(Bearer.challenge({ resource_metadata: "${settings.issuer}/.well-known/oauth-protected-resource/agent", scope: "" }))
			match Bearer.token(request.headers) {
				Err(NoToken) => refused
				Ok(token) =>
					match OAuth.check!(token) {
						Ok(grant) =>
							match Accounts.may_connect!({ user: grant.user, tenant: grant.tenant }) {
								Ok(Allowed) => next!(request, { grant: grant })
								Ok(Refused(_)) => refused
								Err(Failed(why)) => Server.failed!(request, why)
							}
						Err(Invalid) => refused
						Err(DbErr(why)) | Err(BadRow(why)) => Server.failed!(request, why)
					}
			}
		},
	)

	## The consent page: never framed by another site, which could trick the click; and the request
	## checked before the page is shown (`OAuth.asked!`), so that one whose redirect URI is the
	## client's but is wrong otherwise goes back to the client at once. The page's endpoint checks it
	## again, to say what it asks or why it can't go ahead.
	consent : Middleware(Middlewares.Me, Middlewares.Me)
	consent = Middleware.headers([{ name: "x-frame-options", value: "DENY" }, { name: "content-security-policy", value: "frame-ancestors 'none'" }]).then(
		Middleware.make(
			|request, me, next!|
				if request.method == Get {
					match OAuth.asked!(request.query) {
						Ok(Back(location)) => Server.redirect(location)
						Ok(_) => next!(request, me)
						Err(DbErr(why)) | Err(BadRow(why)) => Server.failed!(request, why)
					}
				} else {
					next!(request, me)
				},
		),
	)
}
