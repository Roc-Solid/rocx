# oauth

An app as its own OAuth 2.1 authorization server (D-257), for the clients that act for its people:
an AI app calling the app's MCP server (packages/mcp), or a tool calling its API. It is what MCP's
authorization asks of a server: a client that gets a 401 finds the server's metadata, makes itself
known, sends its person to the app's consent page, and trades the code it comes back with for
tokens. The plugin keeps clients, codes, grants and tokens in the app's database, Postgres or
SQLite, codes and tokens as their SHA-256 only.

The docs site's [OAuth page](https://roc-solid.github.io/ecosystem/oauth) is the reference: the
example app file by file, how a client connects, the consent page, tokens in use, registration, the
modules, safety, and what is tested.

## Installing it

Name the package in the app's header and list its plugin, with the path of what its tokens are for.
It needs a database: an app that names none has SQLite's `data/app.db`.

```roc
app [program] { crypto: "…/packages/crypto/main.roc", oauth: "…/packages/oauth/main.roc", pf: platform "…/server/platform/main.roc", tools: "…/packages/tools/main.roc" }

import oauth.OAuth
import Generated/App

program = App.program({
	# …
	plugins: [OAuth.plugin({ resource: "/mcp", registration: Open("/oauth/register") })],
})
```

| Option | Default | What it is |
|---|---|---|
| `resource` | (required) | the path of what the tokens are for (`/mcp`), on the issuer: tokens are bound to it (RFC 8707) |
| `authorize` | `/oauth/authorize` | the path of the app's consent page |
| `token` | `/oauth/token` | the path of the token endpoint's route |
| `registration` | `Closed` | `Open(path)`: clients may register (RFC 7591) at `path`, besides being known by their metadata documents |
| `access_ms`, `refresh_ms` | an hour, 30 days | how long access and refresh tokens last |
| `issuer!` | the public URL (`Env.public_url!`) | the server's origin, read once as it starts: https, but under `--dev` or on this machine |

The endpoints are the app's own route files (D-116), each calling its handler:

```roc
# routes/.well-known/oauth-authorization-server/+server.roc: the server's metadata (RFC 8414)
respond! = |{ request, .. }| OAuth.metadata_route!(request)

# routes/oauth/token/+server.roc: codes and refresh tokens traded for tokens
respond! = |{ request, .. }| OAuth.token_route!(request, { allowed!: Accounts.may_connect! })

# routes/oauth/register/+server.roc: with registration: Open("/oauth/register")
respond! = |{ request, .. }| OAuth.register_route!(request)
```

`allowed!` is the app's: whether the person who approved a client may still let it act
(`OAuth.Approval => Try([Allowed, Refused(Str)], [Failed(Str)])`), asked before any token is
issued. A token request comes from the client's own process, not a page, so it carries no
`Origin` and the platform's cross-site check lets it through. Anyone may register, so a public app
puts a rate limit around `routes/oauth/register/` (packages/guard).

The consent page is the app's (packages give parts, not screens), behind its sign-in and never
framed (`x-frame-options: DENY`). Its endpoint checks the request with `OAuth.asked!(query)`:
`Allowed(asked)` to show, `Problem(why)` for the person, `Back(url)` to send the browser back to
the client with its error. The person's answer is `OAuth.approve!(asked, { user, tenant })`, where
to redirect them with the code, or `OAuth.declined(asked)`. `tenant` is what of theirs the client
works in, in the app's own ids (an organization, a project), or `""`. `asked.client.kind` says how
the client is known: `Document(host)`, by a metadata document on that host, which vouches for its
name; or `Registered`, whose name is its own word, which the page should say.

The protected resource (the MCP route, an API) checks a request's token with `OAuth.check!(token)`
in its folder's middleware, and answers a missing or bad one with packages/mcp's
`Bearer.challenge`; its metadata (RFC 9728) is `Bearer.metadata`, which names this app as its
authorization server.

| `OAuth.` | What it is |
|---|---|
| `plugin(options)` | the tables and the settings |
| `settings!()` | the issuer, the resource's URL and the paths, as the plugin kept them |
| `metadata_route!(request)`, `register_route!(request)`, `token_route!(request, { allowed! })` | the handlers |
| `asked!(query)` | an authorization request checked: `Allowed(asked)`, `Problem(why)`, `Back(url)` |
| `approve!(asked, { user, tenant })`, `declined(asked)` | where the person goes next |
| `check!(token)` | whose grant an access token is, or `Invalid` |
| `grants!(User(id))`, `grants!(Tenant(id))` | the clients approved that can still get tokens |
| `revoke!({ grant, of })` | a grant ended, if it is the user's or the tenant's: `Revoked` or `Missing` |
| `forget!(User(id))`, `forget!(Tenant(id))` | every grant and code of a person or a tenant deleted |

`Rules` is the plain Roc under it (the metadata, client documents, registrations, redirect URIs,
authorization requests, PKCE, the token endpoint's answers), with its `expect`s; `Url` reads and
writes URLs and query strings; `OAuthStore` is its statements.

`example/` is an app whose agents call `GET /agent` with their tokens: its tests connect agents
that register and ones known by a document, on SQLite and on Postgres
(`node --test 'packages/oauth/example/test/*.test.mjs'`).

## On a phone

The authorization server is the app's server, which a phone app's pages talk to as a browser's
do: nothing changes for them. A phone app that is itself a client signs in as a native app does
(RFC 8252): a loopback redirect URI, or an https one it holds.
