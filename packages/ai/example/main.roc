## packages/ai's example: a notes assistant. Its page has a chat with an assistant agent that hands
## work to two others, each a tool to it (`Team`: a notes keeper with three tools, `Notes.tools`, and
## a nutritionist), its answers streamed as they are written; a summary of the notes (`Ai.ask!`); and a
## meal described in words read into a typed record (`Ai.extract!`). The notes are in the server's
## memory (`Kv`), and so is each chat (`Chats`). The spans packages/ai records (D-199) are kept for
## the tests (`GET /api/spans`).
##
## ANTHROPIC_API_KEY from the environment, or from the `.env` where `rocx dev` runs; the model is
## Opus, Haiku under `rocx dev` (the plugin names none: `Ai.Model`). The tests run it against a
## stand-in for the API (test/stand-in.mjs).
app [program] { ai: "../main.roc", crypto: "../../crypto/main.roc", pf: platform "../../../server/platform/main.roc", tools: "../../tools/main.roc" }

import ai.Ai
import pf.Plugin
import pf.Trace
import Generated/App

program = App.program({
	init!: |_started| Ok({}),
	plugins: [Ai.plugin({}), spans],
})

## Every span that finishes, kept for the tests (`GET /api/spans`).
spans : Plugin.Value({})
spans = {
	name: "spans",
	starts: [
		|_context| {
			Trace.subscribe!("example")
			Ok({})
		},
	],
}
