import pf.Server
import pf.Endpoint
import auth.Auth

## GET /api/sign-in: the ways to sign in, each its label and where it starts, and whether the dev
## sign-in is open (`--dev`).
get! : { request : Server.Request, params : {}, context : {} } => Try({ providers : List({ label : Str, path : Str }), dev : Bool }, Endpoint.Refusal)
get! = |_| Ok({ providers: Auth.providers!().map(|each| { label: each.label, path: each.path }), dev: Auth.dev_sign_in!() })
