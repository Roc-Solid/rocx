## Auth: sign-in for Roc Solid apps, as a plugin (D-072). `Auth` is the plugin, the handlers the
## app's route files call, its middleware, the app's users (D-134) and the functions an app calls;
## `Roles` what a user holds, and why (D-127: the app's
## own tags, granted, revoked, kept as a history); `AuthStore` its statements, the same on SQLite and on
## Postgres (`migrations/`); `Rules` what is plain Roc, with its `expect`s (where a sign-in may go
## after, tokens and their hashes, the cookies, the OAuth state, PKCE, an ID token's claims,
## GitHub's answers, recovery codes); `Totp` authenticator apps' codes (RFC 6238, D-081). It names
## the server platform, so only the server's half of an app sees it.
## The docs site's Auth page (https://roc-solid.github.io/ecosystem/auth) is the reference;
## PROPOSALS.md says what comes next.
package [Auth, AuthStore, Roles, Rules, SignInError, Totp] { crypto: "../crypto/main.roc", pf: platform "../../server/platform/main.roc" }
