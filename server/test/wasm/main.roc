## An app that hands every request to another app's server half (`Wasm.respond!`), for
## `server/test/wasm.test.mjs`: the module, its data directory and the URLs it may fetch come from
## `--context-file`, a line each (the module, the directory, then the prefixes). `POST /__migrate`
## migrates the directory (`Wasm.migrate!`: 204, or a 502 saying why); until then the module's
## answers are a 503 naming the migrations it waits for, and a request that waited too long for the
## module's instance is a 503 saying `busy`. An answer the module couldn't give (its
## start failed, it ran out of time or fuel) is a 502 saying why.
app [program] { pf: platform "../../platform/main.roc" }

import pf.Server
import pf.Wasm

program = {
	init!: |started| Ok(started),
	respond!,
	database: Sqlite("data/wasm-test.db"),
	migrations: [],
	actors: [],
	plugins: [],
	routes: [],
}

respond! : Server.Request, Str => Server.Response
respond! = |request, context| {
	lines = context.split_on("\n").keep_if(|line| !line.is_empty())
	wasm = lines.first() ?? ""
	data = lines.get(1) ?? ""
	given = { wasm, data, http: lines.drop_first(2) }
	if request.method == Post and request.path == "/__migrate" {
		match Wasm.migrate!(given) {
			Ok({}) => Server.response({ status: 204 })
			Err(WasmErr(why)) => Server.response({ status: 502, body: Text(why) })
		}
	} else {
		match Wasm.respond!(given, request) {
			Ok(answer) => answer
			Err(NotMigrated(names)) => Server.response({ status: 503, body: Text("not migrated: ${names}") })
			Err(Busy) => Server.response({ status: 503, body: Text("busy") })
			Err(WasmErr(why)) => Server.response({ status: 502, body: Text(why) })
		}
	}
}
