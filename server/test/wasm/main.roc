## An app that hands every request to another app's server half (`Wasm.respond!`), for
## `server/test/wasm.test.mjs`: the module, its data directory and the URLs it may fetch come from
## `--context-file`, a line each (the module, the directory, then the prefixes). An answer the module
## couldn't give (its start failed, it ran out of time or fuel) is a 502 saying why.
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
	match Wasm.respond!({ wasm, data, http: lines.drop_first(2) }, request) {
		Ok(answer) => answer
		Err(WasmErr(why)) => Server.response(502, [], why)
	}
}
