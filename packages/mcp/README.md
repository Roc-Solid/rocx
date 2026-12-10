# mcp

Make a Roc Solid app an MCP server. AI agents, and the apps they run in (Claude, an editor, the
MCP Inspector), call its **tools**, read its **resources** and use its **prompts** over the
[Model Context Protocol](https://modelcontextprotocol.io/specification). An endpoint the app already
has becomes a tool in one line, and the JSON Schema of the tool's arguments is the one
packages/openapi writes for `/openapi.json`, from the same Roc types. `examples/notes` is a complete
app whose notes agents search, read and write over MCP.

The docs site's [MCP page](https://roc-solid.github.io/ecosystem/mcp) is the reference: a first
server with real requests and its answers, serving it over HTTP, tools, resources, templates and
prompts, who may ask, testing, what it speaks, each module's functions, and its limits.

## Installing it

Name it in the app's header as `mcp`, beside `tools` (what a tool is, `Tool`, is packages/tools',
which packages/ai uses too). It is not a plugin and has no components: its readers are agents.
The protocol (`Mcp`, `Resource`, `Template`, `Prompt`, `Rpc`, `Bearer`) is plain Roc on no
platform, which the browser's half of an app may import too; `McpHttp` is on the server platform.

```roc
app [program] { mcp: "…/packages/mcp/main.roc", pf: platform "…/server/platform/main.roc", tools: "…/packages/tools/main.roc" }

import mcp.Mcp
import mcp.McpHttp
import tools.Tool
```

Serve the server (an `Mcp.Server` record of the app's) from a route, and decide who may ask in its
folder's middleware:

```roc
# routes/mcp/+server.roc
import mcp.McpHttp
import ../../Agents

respond! = |{ request, context, .. }| McpHttp.respond!(Agents.server, request, context)
```

```roc
# routes/mcp/+middleware.roc
import ../../Middlewares

middleware = Middlewares.signed_in
```

## API

| `McpHttp.` | What it is |
|---|---|
| `respond!(server, request, context)` | The answer to one request to the MCP route, for a route file's `respond!`. |
| `endpoint(Api.x, about, McpHttp.openapi())` | An endpoint as a tool. `Api.x` is the function from the endpoint's path params to the endpoint, from `Generated/Api` (its contract). The tool's arguments are one object, read both as the path's params and as the body: `{ "id": "7", "tags": ["work"] }` for `Api.put_notes_id_tags`. An endpoint with no params takes its body alone. It is sent as a handler sends it (`.send!(arg)`): answered in-process by its route, behind its middleware, with the MCP request's headers. Its answer is the tool's, and a refusal (`NotFound`, `BadRequest`, its middleware's 401) goes back to the model as a tool error. A body field with the same name as a path param is a problem `Mcp.problems` reports. |
| `function(Module.name!, about, McpHttp.openapi())` | A function of the app's own, `arg => result`, as a tool, run inside the MCP request, behind the MCP route's middleware. An argument that isn't a record is the arguments' `input` field. |
| `tool(about, handler!, McpHttp.openapi())` | A handler written for the tool, `arg, Caller(c) => Try(result, Str)`, its schemas written from its types. |
| `Caller(c)` | What a tool is given: `{ request, context, progress! }`. `context` is what the middleware passed on, such as who is asking. |
| `About` | `{ name, description }`, and optionally `title` and `tags` (the names of the tags in its types' unions, for their schemas). |
| `response(answer)` | One of the protocol's answers (`Bearer.challenge(…)`) as a `Server.Response`. |
| `openapi()` | packages/openapi's schema writers (`OpenApi`'s), as a record. |

Under it, `Mcp.receive(server, incoming)` is the protocol, pure, on no platform. An
`Mcp.Incoming`'s `method` is an `Mcp.Method`, with `Server.Method`'s tags (`Post`, `Get`, …), so
`respond!` gives it the request's method as it is; anything but `Post` is a 405. A request's JSON-RPC
method (`tools/call`, `resources/read`, …) is read once, as it arrives, into the case it answers.

## On a phone

The server is the app's server's: an agent asks it over HTTP, wherever the app's pages run. A phone
app's pages talk to the same server, so nothing changes for them, and nothing here reaches past Roc
on the client: the protocol's modules the browser's half may import are pure Roc, and run the same
on Android and iOS.

`PROPOSALS.md` says what it waits on.
