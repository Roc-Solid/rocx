# openapi

An app's endpoints as an OpenAPI 3.2 document, and the route files that serve it. rocx writes the
document from the routes as `Api.openapi`, for an app whose code names it: each path and its
params, each method with what its handler's `##` comment says, and the JSON Schemas of what each
endpoint is sent and answers, from the handlers' types as the compiler has them (written down or
inferred). The writing is this package's `OpenApi`: a format that reads nothing and writes the
schema of each shape a type's parser asks it to read. It was the platform's until D-170; it needs
nothing of the host, so it is a package (D-025).

```roc
app [program] { openapi: "…/packages/openapi/main.roc", pf: platform "…/server/platform/main.roc" }
```

```roc
# routes/openapi.json/+server.roc: GET /openapi.json
import openapi.OpenApi
import ../../Generated/Api

respond! = |{ request, .. }| OpenApi.document_route(request, Api.openapi)
```

```roc
# routes/openapi.html/+server.roc: GET /openapi.html, which reads openapi.json beside it
import openapi.OpenApi

respond! = |{ request, .. }| OpenApi.page_route(request, Scalar)   # or Swagger
```

Both are routes like any other: the middleware of their folder is around them, and `rocx routes`
lists them. Under `--dev` the server lists the page (else the document) among the places to open.
An app that serves neither writes neither: rocx leaves `Api.openapi` out of `Generated/Api` (and
reads no tag names for it), and the app's header needs no `openapi`. An app whose code names
`Api.openapi` with no package in its header that has `OpenApi` is refused at `rocx build`, saying
what to add.

## The document

- **Paths.** Each route file with endpoints is a path, its params as OpenAPI writes them
  (`/api/notes/{id}`), each a string, or of the type its handlers give them (`params : { id : I64 }`,
  D-092: `typed_path`).
- **Operations.** Each method, with its handler's comment: its first sentence (without the method
  and path it may start with) is the summary Swagger UI and Scalar list it by, the whole comment
  its description. A route's `get!` and `events!` are one GET.
- **Bodies.** What a POST, PUT or PATCH is sent, as JSON; and when its type is one a form has (a
  record of strings, numbers, yes-or-no, choices and lists of them), as a form too, URL-encoded and
  multipart, the same schema but a yes-or-no and a list not required. A checked endpoint's (D-093)
  is its rules' schema, the same three ways.
- **Answers.** The result's schema (JSON); an answer of the handler's own (D-106) as any type with
  no schema; an endpoint's events as a stream of events, each one's data JSON with its schema, then
  `end`. Any refusal is the `default` answer: text, or a form's issues as JSON.
- **Tags.** A tag union's parser doesn't say what its tags are, so the format tries each capitalised
  name rocx found in the app's code (`tags`) and keeps the ones the union has. A type that holds
  itself (a tree) is written five levels deep.

The page is the document in Swagger UI or Scalar, loaded from jsDelivr, pinned to one version and
checked against its hash, and told not to call home: no validator for Swagger UI; no telemetry,
fonts, developer tools, agent or MCP panel for Scalar.

## API

| `OpenApi.` | What it is |
|---|---|
| `document_route(request, json)` | The answer at the document's route: `json` (`Api.openapi`) for a GET or HEAD, 405 for any other method. |
| `page_route(request, Swagger \| Scalar)` | The answer at the page's route: the viewer's page, reading `openapi.json` beside it. |
| `document(title, paths)` | The document: its title and its paths (what `Api.openapi` is). |
| `path(at, params, operations)`, `typed_path(at, api, tags, operations)` | A path's entry, its params as strings, or of their types. |
| `operation(verb, summary, doc, sent, contents)` | A method at a path. |
| `sent(endpoint, tags)`, `body(endpoint, tags)` | What an endpoint is sent, as a request body's contents (JSON, and a form's), or its schema alone. |
| `answer(endpoint, tags)`, `as_is(endpoint, tags)`, `events(endpoint, tags)` | What it answers: JSON, an answer of its own, or events. |
| `Schema` | The format: a type's `parser_for(Schema.Default)` writes its schema. |

Everything but the two routes is what `Generated/Api` calls. packages/ai (`Ai.schema`: a structured
answer's and a tool's schemas) and packages/mcp (`McpHttp.openapi({})`: a tool's) use `body` and
`answer` too, and name this package themselves. `roc test packages/openapi/main.roc` runs its
expects: the schemas of records, lists, tuples, dictionaries, tag unions, a type that holds itself,
a form's body and a checked one.

## On a phone

Nothing runs on the phone: the document is the server's, and an app on a phone talks to the same
server. The package's browser half (`browser.roc`, the same module on the web platform) is for a
page that shows a schema, as the docs' forms page does; it costs a page that doesn't nothing.

## What isn't here

See PROPOSALS.md: the page is HTML written here, not a component in a page of the app's (TODO.md).
