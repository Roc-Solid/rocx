## OpenAPI: an app's endpoints as an OpenAPI document (3.2), and its route files' answers. rocx
## writes the document (`Api.openapi`) from the routes for an app whose code names it: each path,
## its params and methods, what each handler's comment says, and the JSON Schemas of what each
## endpoint is sent and answers, read from their types by a format that writes instead of reading
## (`OpenApi`). An app serves it from route files of its own (`OpenApi.document_route`,
## `OpenApi.page_route`, D-116). packages/ai and packages/mcp use the same format for the schemas
## of a tool's arguments and of an answer.
##
## It names the server platform: the document is the server's. Its browser half (`browser.roc`,
## the web platform) has the same module, for a page that shows a schema. See README.md.
package [OpenApi] { pf: platform "../../server/platform/main.roc" }
