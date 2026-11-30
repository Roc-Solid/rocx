# openapi

An app's endpoints as an OpenAPI 3.2 document, and the route files that serve it. rocx writes the
document from the routes as `Api.openapi`, for an app whose code names it: each path and its
params, each method with what its handler's `##` comment says, and the JSON Schemas of what each
endpoint is sent and answers, from the handlers' types as the compiler has them (written down or
inferred). The writing is this package's `OpenApi`: a format that reads nothing and writes the
schema of each shape a type's parser asks it to read. It was the platform's until D-170; it needs
nothing of the host, so it is a package (D-025).

The docs site's [OpenAPI page](https://roc-solid.github.io/ecosystem/openapi) is the reference:
what the document says, the page that shows it, each function and its tests.

## Installing it

Name the package in the app's header, and serve the document, and the page if you want one, from two
route files side by side:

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

An app that serves neither needs no `openapi` in its header: rocx writes `Api.openapi` only for an
app whose code names it.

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

## On a phone

Nothing runs on the phone: the document is the server's, and an app on a phone talks to the same
server. The package's browser half (`browser.roc`, the same module on the web platform) is for a
page that shows a schema, as the docs' forms page does; it costs a page that doesn't nothing.

`PROPOSALS.md` says what it waits on.
