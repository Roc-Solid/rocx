# auth

Sign-in for Roc Solid apps, as a plugin (D-072): by a password (D-261), by a link mailed to an
address, or at a provider (Google, GitHub, any OpenID Connect one), and for those who turn it on, a code from an authenticator
app after that (two-factor sign-in, D-081). The package keeps the app's users (D-134), an id and an
address each, and what each holds, and why (`Roles`, D-127). Sessions are kept in the app's
database (Postgres, SQLite or Turso), as their token's hash, and middleware hands the signed-in
user on to the routes; what a user may do is the app's own function (D-132). It has no pages and no
routes of its own: its steps are handlers the app's route files call (D-116), and the app's
`admit!`, given once to its `Auth.Steps`, says who gets in.

The docs site's [Auth page](https://roc-solid.github.io/ecosystem/auth) is the reference: the
example app file by file, how signing in goes, passwords, users, sessions and the middleware, impersonation,
roles and what a user may do, two-factor sign-in, providers, phone apps, what a failed sign-in
says, the plugin's options, the routes, the API, the tables and safety.

## Installing it

Name the package in the app's header (it names the server platform, so only the server's half of
an app sees it), import `auth.Auth` (and `auth.Roles` for roles), and list its plugin with the
app's providers:

```roc
app [program] { auth: "../packages/auth/main.roc", email: "../packages/email/main.roc", pf: platform "../server/platform/main.roc" }

import auth.Auth
import email.Email
import Generated/App
import Accounts

program = App.program({
    init!: |_started| Ok({}),
    plugins: [
        Email.plugin({ from: "Acme <hello@example.com>" }),
        Auth.plugin({ providers: Accounts.providers, link_page: "/sign-in/link" }),
    ],
    database: Sqlite("data/app.db"),
})
```

It reads these as the server starts, once, unless the app gives a function of its own (D-177):

| Variable | Or | What it is |
| --- | --- | --- |
| `APP_SECRET` | the plugin's `app_secret! : () => Str` | The app's secret, at least 32 characters, for two-factor sign-in |
| `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | `Auth.google`'s `client_id!`, `client_secret!` | Its OAuth client |
| `GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET` | `Auth.github`'s `client_id!`, `client_secret!` | Its OAuth app |
| `AUTH_APPS` | the plugin's `apps` (both count) | More phone apps that sign in through a browser tab, commas between |
| `AUTH_COOKIE_DOMAIN` | the plugin's `cookie_domain! : () => Str` | The domain the session cookie is sent to, its subdomains too (`example.com`); unset, the host alone ([Subdomains](https://roc-solid.github.io/ecosystem/auth#subdomains)) |

Each step of signing in is a route file of the app's, one line each, under `routes/auth/`, in no
folder whose middleware turns a signed-out request away. `Accounts` is the app's module with its
`providers` and `admit!` (an identity in, the id of its user out, or why not), and the steps made
once from both:

```roc
# Accounts.roc, in its block
steps : Auth.Steps
steps = Auth.steps({ providers: Accounts.providers, admit!: Accounts.admit! })
```

Write the files for the steps the app uses:

- `routes/auth/[provider]/+server.roc`: `respond! = |{ request, params, .. }| Accounts.steps.provider_route!(request, params.provider)`
- `routes/auth/[provider]/callback/+server.roc`: `respond! = |{ request, params, .. }| Accounts.steps.callback_route!(request, params.provider)`
- `routes/auth/link/+server.roc`: `respond! = |{ request, .. }| Accounts.steps.link_route!(request)`
- `routes/auth/password/+server.roc`: `respond! = |{ request, .. }| Accounts.steps.password_route!(request)`
- `routes/auth/dev/+server.roc`: `respond! = |{ request, .. }| Accounts.steps.dev_route!(request)`
- `routes/auth/app/[step]/+server.roc`: `respond! = |{ request, params, .. }| Accounts.steps.app_route!(request, params.step)`
- `routes/auth/code/+server.roc`: `respond! = |{ request, .. }| Auth.code_route!(request)`
- `routes/auth/sign-out/+server.roc`: `respond! = |{ request, .. }| Auth.sign_out_route!(request)`

An app that signs people in its own way (a person picked, or examples/plate's one password for the
whole diary) has no `Steps`: it calls `sign_in!`, and only `Auth.sign_out_route!` for signing out.

Passwords are kept as Argon2id by the server's host (the platform's `Password`, D-260), with the
plugin's `password` settings (`Password.default`, OWASP's, unless the app gives its own).
`Auth.password!(user, password)` sets or changes one (`Changed`, or `TooShort` under eight
characters) and ends the user's sessions; `password_route!` signs in by one, through `admit!`, as
slowly for an unknown address as for a known one. Users brought from another system keep their
bcrypt hashes (`password_hash!`), each made Argon2id at its first sign-in. Put a rate limit on
`routes/auth/password/` (packages/guard).

The routes that need a signed-in user are in a folder (a group, `(members)/`, adds nothing to their
paths) whose `+middleware.roc` is `middleware = Middlewares.signed_in`, with
`signed_in = Auth.required(|{}, session| { user: session.user })` in the app's `Middlewares.roc`.
For phone apps, `routes/+middleware.roc` is `middleware = Auth.back_to_app()`.

## API

| Function | Does |
| --- | --- |
| `plugin : Options -> Plugin.Value(context)` | the plugin: its tables, its settings, and the interval that writes who was seen (`Process`; no routes, D-116) |
| `steps : { providers, admit! } -> Steps` | the app's sign-in steps, whose methods `provider_route!`, `callback_route!`, `link_route!`, `password_route!`, `dev_route!` and `app_route!` its route files call ([The routes](https://roc-solid.github.io/ecosystem/auth#routes)) |
| `code_route!`, `sign_out_route!` | the steps that need nothing of the app's, for its route files |
| `back_to_app : () -> Middleware(context, context)` | a phone app's browser tab sent back to it, for the root folder's middleware ([Phone apps](https://roc-solid.github.io/ecosystem/auth#phone)) |
| `link! : Str, Str => Try([Link(Str), NotAnAddress], [DbErr(Str), ..])` | a sign-in link for an address, going on to `then`: `Link(url)`, the URL to mail |
| `link_for! : Str => Try({ email, then }, [Gone])` | whom a link signs in, without using it |
| `session! : Server.Request => Try(Session, [SignedOut])` | the request's session |
| `required`, `required_with`, `optional` | the middleware |
| `signed_out! : Server.Request => Server.Response` | what `required` answers a signed-out request |
| `renew! : Server.Request, Session, Server.Response => Server.Response` | a session in its second half kept for as long again |
| `sign_in! : Server.Response, Str => Try(Server.Response, [DbErr(Str), ..])` | a new session for a user on an answer (the app's own way in) |
| `switch! : Server.Request, Server.Response, Str => Try(Server.Response, [DbErr(Str), ..])` | the request's session ended and one for a user started, in one step |
| `path! : Str => Str` | where a sign-in may go after: the path, or `home` |
| `impersonate!`, `stop_impersonating!`, `impersonating` | an admin acting as someone ([Impersonation](https://roc-solid.github.io/ecosystem/auth#impersonation)) |
| `sign_out! : Server.Request, Server.Response => Server.Response` | the request's session ended, its cookie gone |
| `sign_out_everywhere! : Str => Try(U64, [DbErr(Str), ..])` | every session of a user ended |
| `sessions! : Str => Try(List({ id, created_ms, expires_ms, acting_as }), …)` | a user's sessions, the newest first |
| `revoke! : Str, Str => Try(U64, [DbErr(Str), ..])` | one of a user's sessions ended |
| `identities! : Str => Try(List({ provider, subject, email }), …)` | the identities a user signs in with |
| `user_for! : Identity => Try(Str, [NoAddress, AddressTaken, DbErr(Str), BadRow(Str), ..])` | for `admit!`: the id of the identity's user, made if there is none; `NoAddress` or `AddressTaken` when it can keep no user for the sign-in, which `admit!` refuses (the log says why) ([Users](https://roc-solid.github.io/ecosystem/auth#users)) |
| `user! : Str => Try(User, [NotFound, ..])`, `user_by_email! : Str => Try(User, [NotFound, ..])` | a user, by id or by address |
| `user_with_address! : Str => Try(Str, [NotAnAddress, DbErr(Str), BadRow(Str), ..])` | the user with an address, made if there is none: someone named before they sign in |
| `password! : Str, Str => Try([Changed, TooShort], [NotFound, DbErr(Str), BadRow(Str), ..])` | a user's password set or changed (Argon2id), every session of theirs ended |
| `password_right! : Str, Str => Try(Bool, …)`, `has_password! : Str => Try(Bool, …)` | whether a password is a user's (asked again before a change), whether they have one |
| `password_hash! : Str, Str => Try({}, [NotFound, DbErr(Str), BadRow(Str), ..])` | a hash from another system kept as it is (bcrypt, Argon2), made Argon2id at its first sign-in |
| `forget! : Str => Try({}, [DbErr(Str), ..])` | everything the package keeps for a user, deleted |
| `providers! : () => List({ name, label, path })` | the providers set up, for the sign-in page's buttons |
| `dev_sign_in! : () => Bool` | whether `POST /auth/dev` is open (`--dev`) |
| `two_factor!`, `two_factor_start!`, `two_factor_pending!`, `two_factor_confirm!`, `two_factor_disable!`, `two_factor_regenerate!`, `waiting!` | two-factor sign-in ([Two-factor sign-in](https://roc-solid.github.io/ecosystem/auth#two-factor)): what a person's code decides is the answer (`Confirmed(codes)`, `WrongCode`, `TooManyTries`), to match |
| `google`, `github`, `oidc` | providers |

The other modules: `Roles` (`grant!`, `revoke!`, `has!`, `current!`, `of!`, `forget!`: what a user
holds, and why), `SignInError` (a failed sign-in's sentence, on no platform, so in the browser too),
`Totp` (authenticator apps' codes) and `Rules` (the plain Roc, with its `expect`s).

Errors: a function's `Err` is what failed, the database's own `DbErr` and `BadRow` (and
`NotFound` for a lookup), which a handler `?`s (an endpoint answers them, D-208) and a transaction
rolls back on. What a person's input decides, a wrong code or an address that isn't one, is the
function's answer, a tag in `Ok` to match:

```roc
post! = |{ context, body, .. }|
    match Auth.two_factor_confirm!(context.user.id, body.code)? {
        Confirmed(codes) => Ok({ recovery_codes: codes })
        WrongCode => Err(BadRequest("That isn't the code your app shows."))
        NotStarted => Err(Conflict("Set it up again."))
        AlreadyOn => Err(Conflict("It is on already."))
    }
```

## On a phone

A phone app (rocx's native host, D-063) signs in through a browser tab (D-144): one route file,
`routes/auth/app/[step]/+server.roc` (above), `Auth.back_to_app()` in `routes/+middleware.roc`,
and the URI the app goes back to (`<its package>:/auth/app/back`) in the plugin's `apps` or in
`AUTH_APPS`. With no app listed, the route answers 404 and the phone opens a provider in the
system's browser. On Android 14 and later, an app built with Google's account sheet signs in with
Google with no tab (D-150): `Auth.google` has its `keys_url`, and Google Cloud needs an Android
OAuth client beside the web one. The host does its half by itself (native/README.md); the page's
[Phone apps](https://roc-solid.github.io/ecosystem/auth#phone) has the steps and their safety.

On iOS (the simulator) the shell has no browser tab and no account sheet yet: a provider opens in
Safari, which doesn't come back to the app.

A sign-in that stays on the app's own pages (a password, the dev sign-in, a code) works as in a
browser, and lasts when the app starts again. A mailed link doesn't sign the app in: the app can ask for one, but
the link opens in the phone's browser, and signs that browser in. Give a phone app's people a
password or a provider too.

`PROPOSALS.md` says what it waits on.
