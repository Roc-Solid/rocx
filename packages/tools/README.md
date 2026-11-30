# tools

What a tool is, for a model to use, on no platform: its name, what it does, the JSON Schema of its
arguments and what it does with them (`Tool`); what it answers (`Content`); and any JSON, read a
field at a time (`JsonValue`). A tool made once serves wherever a model asks for it: packages/ai
gives it to Claude from the app's server (`Ai.run!`, an agent's `tools`), and packages/mcp serves it
to AI clients over MCP. Both import this package, and neither owns the definition (D-085).

```roc
app [program] { pf: platform "…/server/platform/main.roc", tools: "…/packages/tools/main.roc" }

import tools.Tool

convert = Tool.typed("convert", "Celsius to Fahrenheit", celsius_schema, convert!).read_only()
```

`Tool.typed` takes the JSON Schema of its arguments as text; packages/ai's `Ai.tool` and
packages/mcp's `McpHttp.tool` and `McpHttp.endpoint` write it from the arguments' Roc type, as
packages/openapi writes `/openapi.json`'s. It depends on packages/crypto (Base64, for an image's bytes),
which it names itself. `roc test packages/tools/main.roc` runs its expects.

A `Tool(ctx)` is given its caller's context when it runs: `Ai.run!` passes the one it is handed, and
an MCP server behind `McpHttp.respond!` a `McpHttp.Caller(c)` (the request, who is asking,
`progress!`). A function that reads no context (`add! : { text : Str }, ctx => …`) can be made a
tool for both.

| Module | What it has |
|---|---|
| `Tool` | `Tool.typed(name, description, schema, run!)`: arguments read into a Roc type, the answer written as JSON. `Tool.typed_with_params(name, description, params_schema, body_schema, run!)`: arguments read into two types from one object (an endpoint's path params and its body), their schemas merged. `Tool.new(name, description, schema, run!)`: any JSON in, an `Outcome` out. Hints: `read_only`, `additive`, `idempotent`, `closed_world`. Also `titled`, `answers(schema)`, `reporting`; `with_context(tool, from)`, the tool for a caller whose context is another (an MCP server's `McpHttp.Caller(c)`, for a tool made for the app's own model: `from` makes the tool's context from the caller's). Outcomes: `Tool.text`, `Tool.structured`, `Tool.answer`. |
| `Content` | What a tool answers with: `Text`, `Image` and `Audio` (bytes, sent as Base64), `Link` (to a resource), `Embedded` (a resource's contents). Helpers: `Content.text`, `Content.image`, `Content.link`. |
| `JsonValue` | Any JSON, read a field at a time (`parse`, `get`, `to_text`, `is_object`, `to_str`). `decode` into a Roc type and `encode` from one, through `Json`. Written by hand: `int`, `uint`, `object_of` (an object of the fields given), `text_unless_empty`. A number keeps the text it came as, so an id or an `I64` goes back exactly. |

What a page can show while a model works is a `Tool.Update` (D-089): `Progress({ agent, says })`, a
note the model wrote between its tool calls, or `Using({ agent, tool, says })`, a tool as it starts
to run, with what it says it is doing. A tool says that with `.doing("Looking for your info…")`
(`doing_of` reads it). A tool that works as a model does (an agent) can also be run with a
listener (`with_listener`, `listener_of`): given whether its caller wants its updates and where to
tell them (`Tool.Listener`), it answers its outcome with what it cost in US dollars (`Tool.Ran`), so
a model that calls it passes its updates on and counts its cost in its own: packages/ai's agents are
such tools (D-149). An MCP server runs a tool without a listener, as it was.

A tool's hints (`read_only`, `additive`, `idempotent`, `closed_world`), its answer's schema
(`answers`) and `reporting` are what MCP tells a client; packages/ai sends a model a tool's name,
description and arguments' schema. `Content.to_json` writes MCP's content block; packages/ai writes
the Messages API's from the same `Content`. A resource's contents held whole (`Embedded`) are
`Content.Contents`, which packages/mcp's `Resource.Contents` is.
