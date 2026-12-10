import pf.Server
import pf.Endpoint
import auth.Auth
Route_ApiSignInServer := [].{
## GET /api/sign-in: what the page offers besides an address: the providers set up (their environment
## variables set), and whether the dev sign-in is open (under `--dev`).
get! : { request : Server.Request, params : {}, context : {} } => Try({ providers : List({ name : Str, label : Str, path : Str }), dev : Bool }, Endpoint.Refusal)
get! = |_| Ok({ providers: Auth.providers!(), dev: Auth.dev_sign_in!() })
}

# rocx: generated from ../routes/api/sign-in/+server.roc: edit that file, not this one. Line N here is line N there.
