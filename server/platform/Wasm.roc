import Host
import Server

## Other apps' server halves, answering in this server: each a wasm module (an app built for
## wasm32 with a host of its own inside it), each on a data directory of its own, where its
## database is. A module can do only what this server lets it: read and write its own database, log,
## read the clock, and fetch the URLs it is allowed. Its memory, its time and its computing are
## limited per request; a crash ends the request it happened in. The server keeps each module
## compiled, and an instance of it started, for the next request (server/README.md, "Other apps'
## server halves").
##
## ```roc
## # A directory's middleware: requests for <name>.localhost go to that project's app.
## middleware = Middleware.make(|request, context, next!|
##     match project_of(request) {
##         Ok(name) =>
##             match Wasm.respond!({ wasm: "apps/notes.wasm", data: "data/projects/${name}", http: [] }, request) {
##                 Ok(answer) => answer
##                 Err(WasmErr(why)) => Server.failed!(request, why)
##             }
##         Err(_) => next!(request, context)
##     })
## ```
Wasm := [].{

	## Which app answers: its module (`wasm`, a path), its data directory (made if missing), and
	## the URLs it may fetch, each a prefix (`https://api.example.com/v1/`). A private address (this machine,
	## the local network) is refused unless a prefix names it by address.
	App : { wasm : Str, data : Str, http : List(Str) }

	## The answer the app gives `request`. `Err` when it gave none: there is no such module, its start
	## failed (a migration, say), it ran out of time, fuel or memory, or this server's host was built
	## without wasm. A crash in the app's own code is its answer (a 500), not an `Err`.
	respond! : App, Server.Request => Try(Server.Response, [WasmErr(Str)])
	respond! = |answering, request| {
		target = if (request.query.is_empty()) request.path else "${request.path}?${request.query}"
		headers = Str.join_with(request.headers.map(|header| "${header.name}: ${header.value}"), "\n")
		match Host.wasm_respond!(answering.wasm, answering.data, Str.join_with(answering.http, "\n"), request.method, target, headers, request.body) {
			Ok(answer) => Ok({ status: answer.status, headers: Server.from_http("GET", "/", answer.headers, []).headers, body: Bytes(answer.body) })
			Err(why) => Err(WasmErr(why))
		}
	}
}
