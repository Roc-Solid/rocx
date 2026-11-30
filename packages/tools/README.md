# tools

What a tool is, for a model to use, on no platform: its name, what it does, the JSON Schema of its
arguments and what it does with them (`Tool`); what it answers (`Content`); and any JSON, read a
field at a time (`JsonValue`). A tool made once serves wherever a model asks for it: packages/ai
gives it to Claude from the app's server (`Ai.run!`, an agent's `tools`), and packages/mcp serves it
to AI clients over MCP. Both import this package, and neither owns the definition (D-085).

The docs site's [Tools page](https://roc-solid.github.io/ecosystem/tools) is the reference: one tool
given to Claude and to an MCP server, each module's functions, what a page shows while a tool runs,
and what isn't here.

## Installing it

Name it in the app's header (it names packages/crypto itself, for an image's bytes), and import
`tools.Tool` where you make tools (`tools.JsonValue` where you read JSON no record describes):

```roc
app [program] { pf: platform "…/server/platform/main.roc", tools: "…/packages/tools/main.roc" }

import tools.Tool
```

## API

| Module | What it has |
|---|---|
| `Tool` | `Tool.typed(name, description, schema, run!)`: arguments read into a Roc type, the answer written as JSON. `Tool.typed_with_params(name, description, params_schema, body_schema, run!)`: arguments read into two types from one object (an endpoint's path params and its body), their schemas merged. `Tool.new(name, description, schema, run!)`: any JSON in, an `Outcome` out. Hints: `read_only`, `additive`, `idempotent`, `closed_world`. Also `titled`, `answers(schema)`, `reporting`; `with_context(tool, from)`, the tool for a caller whose context is another (an MCP server's `McpHttp.Caller(c)`, for a tool made for the app's own model: `from` makes the tool's context from the caller's). Outcomes: `Tool.text`, `Tool.structured`, `Tool.answer`. |
| `Content` | What a tool answers with: `Text`, `Image` and `Audio` (bytes, sent as Base64), `Link` (to a resource), `Embedded` (a resource's contents). Helpers: `Content.text`, `Content.image`, `Content.link`. |
| `JsonValue` | Any JSON, read a field at a time (`parse`, `get`, `to_text`, `is_object`, `to_str`). `decode` into a Roc type and `encode` from one, through `Json`. Written by hand: `int`, `uint`, `object_of` (an object of the fields given), `text_unless_empty`. A number keeps the text it came as, so an id or an `I64` goes back exactly. |
