import Host

## Where a failure on the server's side is told (`Endpoint.Refusal`'s `Failed`, `Server.failed!`),
## and a mistake in the app's code that the platform works around (`unwritten!`). Each platform has
## its own: on the server, its log (server/platform/ErrorLog.roc); in the browser, the console, for
## a mistake: nothing it runs fails a request, as the browser answers none.
ErrorLog := [].{

	## Tells why a request failed: the server's to do, where requests are answered.
	failed! : { path : Str, method : Str, route : Str }, Str => {}
	failed! = |_, _| {}

	## Tells that a checked endpoint's arg went as JSON, as its rules didn't write it as their
	## form's fields (`Endpoint.to_request!`, D-249): why names the field. Once for each endpoint on
	## the console (a phone's log), where the engine says its warnings.
	unwritten! : { method : Str, url : Str }, Str => {}
	unwritten! = |endpoint, why| Host.warn!("d249 ${endpoint.method} ${endpoint.url}", "rocx: ${endpoint.method} ${endpoint.url}'s arg went as JSON, as its rules don't write it as their form's fields: ${why} (D-249)")
}
