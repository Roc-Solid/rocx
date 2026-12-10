import Host
import Log

## Where a failure on the server's side is told (`Endpoint.Refusal`'s `Failed`, `Server.failed!`):
## the server's log, an error with the request's path, method and route, and why. The client is
## sent a plain 500 and never why, so the log is where a person finds it. A mistake in the app's
## code that the platform works around (`unwritten!`) is a warning there, once. The browser's
## platform has its own (web/platform/ErrorLog.roc), which tells a failure nowhere, as the browser
## answers no request, and a mistake on the console, once too.
ErrorLog := [].{

	## Tells why a request failed: `error  rocx server: a request failed  path=/api/notes
	## method=GET status=500 route=/api/notes error="no such table: notes"`.
	failed! : { path : Str, method : Str, route : Str }, Str => {}
	failed! = |asked, why| Log.error!("rocx server: a request failed", { path: asked.path, method: asked.method, status: 500.U16, route: asked.route, error: why })

	## Tells that a checked endpoint's arg went as JSON, as its rules didn't write it as their
	## form's fields (`Endpoint.to_request!`, D-249), from the server's own call (`send!`,
	## `Test.send!`): `warn  rocx: POST /api/join's arg went as JSON, as its rules don't write it as
	## their form's fields: OneWay("code") (D-249)`, why naming the field. Once for each endpoint, as
	## the browser says it (`Host.warn!`): the same mistake, at the same place, each time it runs.
	unwritten! : { method : Str, url : Str }, Str => {}
	unwritten! = |endpoint, why| Host.warn!("d249 ${endpoint.method} ${endpoint.url}", "rocx: ${endpoint.method} ${endpoint.url}'s arg went as JSON, as its rules don't write it as their form's fields: ${why} (D-249)")
}
