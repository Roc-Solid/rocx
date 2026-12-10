## packages/oauth's example: an app that is its own OAuth authorization server (D-257), for the
## agents that act for its people. Its one API for them, `GET /agent`, says whom the agent acts for;
## an agent finds out how to get a token from the 401 it gets without one (packages/mcp's
## `Bearer`: the resource's metadata, which names this app as its authorization server), and from
## the server's metadata (`/.well-known/oauth-authorization-server`). It registers
## (`/oauth/register`), or is known by its metadata document's URL; sends its person to the consent
## page (`/oauth/authorize`, signed in: packages/auth, by the dev sign-in), where they approve it for
## one of their spaces (the `tenant`) or decline; and trades the code for tokens
## (`/oauth/token`), which the app lets it have while its person has an account
## (`Accounts.may_connect!`). The home page lists the agents approved, each with a button that
## revokes it.
app [program] { auth: "../../auth/main.roc", crypto: "../../crypto/main.roc", mcp: "../../mcp/main.roc", oauth: "../main.roc", openapi: "../../openapi/main.roc", pf: platform "../../../server/platform/main.roc", tools: "../../tools/main.roc" }

import auth.Auth
import oauth.OAuth
import Generated/App

program = App.program({
	init!: |_started| Ok({}),
	plugins: [
		Auth.plugin({}),
		OAuth.plugin({ resource: "/agent", registration: Open("/oauth/register") }),
	],
	database: Sqlite("data/oauth.db"),
})
