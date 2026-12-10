import Log

## Where a failure on the server's side is told (`Endpoint.Refusal`'s `Failed`, `Server.failed!`):
## the server's log, an error with the request's path, method and route, and why. The client is
## sent a plain 500 and never why, so the log is where a person finds it. A mistake in the app's
## code that the platform works around (`unwritten!`) is an error there too. The browser's platform
## has its own (web/platform/ErrorLog.roc), which tells a failure nowhere, as the browser answers
## no request, and a mistake on the console.
ErrorLog := [].{

	## Tells why a request failed: `error  rocx server: a request failed  path=/api/notes
	## method=GET status=500 route=/api/notes error="no such table: notes"`.
	failed! : { path : Str, method : Str, route : Str }, Str => {}
	failed! = |asked, why| Log.error!("rocx server: a request failed", { path: asked.path, method: asked.method, status: 500.U16, route: asked.route, error: why })

	## Tells that a checked endpoint's arg went as JSON, as its rules didn't write it as their
	## form's fields (`Endpoint.to_request!`, D-249), from the server's own call (`send!`,
	## `Test.send!`): `error  rocx: a checked endpoint's arg went as JSON …  method=POST
	## url=/api/join why=OneWay("code")`, why naming the field.
	unwritten! : { method : Str, url : Str }, Str => {}
	unwritten! = |endpoint, why| Log.error!("rocx: a checked endpoint's arg went as JSON, as its rules don't write it as their form's fields (D-249)", { method: endpoint.method, url: endpoint.url, why: why })
}
