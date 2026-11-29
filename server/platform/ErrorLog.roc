import Log

## Where a failure on the server's side is told (`Endpoint.Refusal`'s `Failed`, `Server.failed!`):
## the server's log, an error with the request's path, method and route, and why. The client is
## sent a plain 500 and never why, so the log is where a person finds it. The browser's platform has
## its own (web/platform/ErrorLog.roc), which tells nothing: the browser answers no request.
ErrorLog := [].{

	## Tells why a request failed: `error  rocx server: a request failed  path=/api/notes
	## method=GET status=500 route=/api/notes error="no such table: notes"`.
	failed! : { path : Str, method : Str, route : Str }, Str => {}
	failed! = |asked, why| Log.error!("rocx server: a request failed", { path: asked.path, method: asked.method, status: 500.U16, route: asked.route, error: why })
}
