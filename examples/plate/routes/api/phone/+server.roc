import pf.Env
import pf.Endpoint
import pf.Server
import ../../../Phone

## GET /api/phone: where the Android app is (`apk`, a whole address, for the QR code; "" when this
## server has none), and whether it is the app that asks.
get! : { request : Server.Request, params : {}, context : {} } => Try({ apk : Str, in_app : Bool }, Endpoint.Refusal)
get! = |{ request, .. }| Ok({ apk: if (Phone.release!().is_ok()) "${Env.public_url!()}${Phone.path}" else "", in_app: Phone.in_app(request) })
