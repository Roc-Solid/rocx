import pf.Endpoint
import pf.Server
import ../../../Phone

## GET /phone/android: the newest Android app, for anyone: on to the APK this release was built with
## (`Phone.file`). The redirect isn't kept, so the next release's is the next one answered. A server
## with no APK beside it is a 404.
get! : { request : Server.Request, params : {}, context : {} } => Try(Server.Response, Endpoint.Refusal)
get! = |_|
	match Phone.release!() {
		Ok(release) => Ok(Server.response({ status: 302, headers: [{ name: "location", value: Phone.file(release) }, { name: "cache-control", value: "no-store" }], body: Text("") }))
		Err(None) => Err(NotFound)
	}
