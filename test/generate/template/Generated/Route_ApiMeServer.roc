import pf.Server
import pf.Endpoint
import ../Accounts
import ../Middlewares
Route_ApiMeServer := [].{
## GET /api/me: who is signed in, for the layout's bar: their address, or "" for nobody. Anyone may
## ask. A user who can't be read fails (500, its why logged), and the bar shows no one.
get! : { request : Server.Request, params : {}, context : Middlewares.Visitor } => Try({ email : Str }, Endpoint.Refusal)
get! = |{ context, .. }|
	match context.signed {
		SignedIn(session) =>
			match Accounts.user!(session.user)? {
				Found(user) => Ok({ email: user.email })
				Missing => Ok({ email: "" })
			}
		SignedOut => Ok({ email: "" })
	}
}

# rocx: generated from ../routes/api/me/+server.roc: edit that file, not this one. Line N here is line N there.
