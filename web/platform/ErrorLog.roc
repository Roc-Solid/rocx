## Where a failure on the server's side is told (`Endpoint.Refusal`'s `Failed`, `Server.failed!`).
## Each platform has its own: on the server, its log (server/platform/ErrorLog.roc); in the browser,
## nowhere, as the browser answers no request: nothing it runs fails one.
ErrorLog := [].{

	## Tells why a request failed: the server's to do, where requests are answered.
	failed! : { path : Str, method : Str, route : Str }, Str => {}
	failed! = |_, _| {}
}
