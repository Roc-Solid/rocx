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
| `Tool` | `Tool.typed(name, description, schema, run!)`: arguments read into a Roc type, the answer written as JSON. `Tool.typed_with_params(name, description, params_schema, body_schema, run!)`: arguments read into two types from one object (an endpoint's path params and its body), their schemas merged. `Tool.new(name, description, schema, run!)`: any JSON in, an `Outcome` out. Hints: `read_only`, `additive`, `idempotent`, `closed_world`. Also `titled`, `answers(schema)`, `reporting`; `with_context(tool, from)`, the tool for a caller whose context is another (an MCP server's `McpHttp.Caller(c)`, for a tool made for the app's own model: `from` makes the tool's context from the caller's). `doing(tool, said)`, what a person is shown while it runs (`doing_of` reads it); `with_listener` and `listener_of`, for a tool that tells its caller what it does and what it cost (an agent: `Listener`, `Ran`); `Update`, what a page can show meanwhile. An `Outcome` (`Answered`, `Refused`, `Failed`): `Tool.text`, `Tool.structured`, `Tool.answer`. `to_json` and `outcome_json` write MCP's `tools/list` entry and `tools/call` answer. |
| `Content` | What a tool answers with: `Text`, `Image` and `Audio` (bytes, sent as Base64), `Link` (to a resource), `Embedded` (a resource's contents, `Content.Contents`). Helpers: `Content.text`, `Content.image`, `Content.link`. `to_json` and `contents_json` write MCP's shapes. |
| `JsonValue` | Any JSON, read a field at a time (`parse`, `get`, `to_text`, `is_object`, `to_str`). `decode` into a Roc type and `encode` from one, through `Json`. An object's fields are `{ name, value }`s: `Object([{ name: "city", value: String("Oslo") }])`. Written by hand: `int`, `uint`, `object_of` (an object of the fields given), `text_unless_empty`. A number keeps the text it came as, so an id or an `I64` goes back exactly. |

## On a phone

Pure Roc, on no platform: a tool is run by the server (packages/ai's model, packages/mcp's
server), so a phone app's pages reach its tools through their server, as a browser's do. Nothing
here reaches past Roc, so there is nothing for Android or iOS to answer.

`PROPOSALS.md` says what it could do next.
