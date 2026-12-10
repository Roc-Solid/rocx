## OAuth: an app as its own OAuth 2.1 authorization server (D-257), for the clients that act for
## its people (an AI app calling its MCP server, a tool calling its API). `OAuth` is the plugin,
## the handlers the app's route files call (its metadata, registration, the token endpoint), the
## parts its consent page is made of, and the check of an access token; `OAuthStore` its
## statements, the same on SQLite and on Postgres (`migrations/`); `Rules` what is plain Roc, with
## its `expect`s (the metadata, clients and their documents, registration, authorization requests,
## PKCE, the token endpoint's answers); `Url` absolute URLs in parts and query strings. It names the
## server platform, so only the server's half of an app sees it. The docs site's OAuth page
## (https://roc-solid.github.io/ecosystem/oauth) is the reference; README.md says it in short.
package [OAuth, OAuthStore, Rules, Url] { crypto: "../crypto/main.roc", pf: platform "../../server/platform/main.roc", tools: "../tools/main.roc" }
