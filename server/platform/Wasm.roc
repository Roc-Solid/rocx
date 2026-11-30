import Host
import Server

## Other apps' server halves, answering in this server: each a wasm module (an app built for
## wasm32 with a host of its own inside it), each on a data directory of its own, where its
## database is. A module can do only what this server lets it: read and write its own database, log,
## read the clock, and fetch the URLs it is allowed. Its memory, its time and its computing are
## limited per call; a crash ends the request it happened in. The server keeps each module loaded,
## and an instance of it started, for the next request (server/README.md, "Other apps' server
## halves").
##
## A module's directory is migrated once for each build (`migrate!`), as a deploy does it, never by
## a request: until it is, `respond!` answers `NotMigrated`.
##
## ```roc
## # A directory's middleware: requests for <name>.localhost go to that project's app.
## middleware = Middleware.make(|request, context, next!|
##     match project_of(request) {
##         Ok(name) =>
##             match Wasm.respond!({ wasm: "apps/notes.cwasm", data: "data/projects/${name}", http: [] }, request) {
##                 Ok(answer) => answer
##                 Err(NotMigrated(_)) => Server.refused(503, "This app is being updated.")
##                 Err(WasmErr(why)) => Server.failed!(request, why)
##             }
##         Err(_) => next!(request, context)
##     })
## ```
Wasm := [].{

	## Which app answers: its module (`wasm`, a path: a `.cwasm` that this server's `--precompile`
	## made, or a `.wasm`, compiled as it is first loaded), its data directory (made if missing),
	## and the URLs it may fetch, each a prefix (`https://api.example.com/v1/`). A private address
	## (this machine, the local network) is refused unless a prefix names it by address.
	App : { wasm : Str, data : Str, http : List(Str) }

	## Migrates the app's data directory for its module: the module's platform starts (its checks, its
	## migrations), once, in an instance of its own. A deploy calls it for each directory before
	## requests reach the new build; calling it again does nothing more. `Err` says why it couldn't
	## (a migration failed, the module is missing, this host was built without wasm).
	migrate! : App => Try({}, [WasmErr(Str)])
	migrate! = |given| {
		match Host.wasm_migrate!(given.wasm, given.data, Str.join_with(given.http, "\n")) {
			Ok({}) => Ok({})
			Err(why) => Err(WasmErr(why))
		}
	}

	## The answer the app gives `request`. `NotMigrated` when its directory hasn't had this build's
	## migrations (their names, a line each: `migrate!` first). `WasmErr` when it gave none for
	## another reason: there is no such module, its start failed, it ran out of time, fuel or
	## memory, or this server's host was built without wasm. A crash in the app's own code is its
	## answer (a 500), not an `Err`.
	respond! : App, Server.Request => Try(Server.Response, [NotMigrated(Str), WasmErr(Str)])
	respond! = |given, request| {
		target = if (request.query.is_empty()) request.path else "${request.path}?${request.query}"
		headers = Str.join_with(request.headers.map(|header| "${header.name}: ${header.value}"), "\n")
		match Host.wasm_respond!(given.wasm, given.data, Str.join_with(given.http, "\n"), request.method, target, headers, request.body) {
			Ok(answer) => Ok({ status: answer.status, headers: Server.from_http("GET", "/", answer.headers, []).headers, body: Bytes(answer.body) })
			Err(refused) => if (refused.migrated) Err(WasmErr(refused.why)) else Err(NotMigrated(refused.why))
		}
	}
}
