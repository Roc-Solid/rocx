import pf.AesGcm
import pf.Db
import pf.Endpoint
import pf.Env
import pf.Http
import pf.Kv
import pf.Log
import pf.Middleware
import pf.Password
import pf.Plugin
import pf.Process
import pf.Random
import pf.Server
import pf.Time
import crypto.Base64
import crypto.Jwt
import crypto.Uuid
import AuthStore
import Rules
import Totp
import "migrations/0001_auth.sql" as table : Str
import "migrations/0002_impersonation.sql" as impersonation : Str
import "migrations/0003_two_factor.sql" as two_factor_tables : Str
import "migrations/0004_two_factor_misses.sql" as two_factor_misses : Str
import "migrations/0005_roles.sql" as roles_table : Str
import "migrations/0006_users.sql" as users_table : Str
import "migrations/0007_handoffs.sql" as handoffs_table : Str
import "migrations/0008_seen.sql" as seen_table : Str
import "migrations/0009_passwords.sql" as passwords_table : Str

## Sign-in for Roc Solid apps (D-072): by a link mailed to an address, or at a provider (Google,
## GitHub, any OpenID Connect one); the app's users (`user_for!`, D-134); sessions kept as their
## token's hash in the app's database; middleware that hands the signed-in user on. It has no pages:
## the app's sign-in page posts to its steps and links to them, and the app's `admit!` says who gets
## in. With `two_factor`, a user who turned it on gives a code from an authenticator app (or a
## recovery code) after that.
##
## ```roc
## plugins: [Auth.plugin({ providers: Accounts.providers })]   # its tables and settings
## ```
##
## Its steps are the app's routes (D-116): a route file under `at` (`routes/auth/` for `/auth`)
## for each, calling its handler, behind the middleware of the folder it is in (which must let a
## signed-out request through: these are how one signs in). Those that let someone in are methods of
## the app's `Steps`, made once with its providers and its `admit!`:
##
## ```roc
## # Accounts.roc, in its block
## steps = Auth.steps({ providers: Accounts.providers, admit!: Accounts.admit! })
##
## # routes/auth/[provider]/+server.roc: GET <at>/<provider>?then=…, off to a provider
## respond! = |{ request, params, .. }| Accounts.steps.provider_route!(request, params.provider)
## # routes/auth/[provider]/callback/+server.roc: GET, back from it (the redirect URI to register)
## respond! = |{ request, params, .. }| Accounts.steps.callback_route!(request, params.provider)
## # routes/auth/link/+server.roc: GET|POST <at>/link?token=…, a mailed link, used once
## respond! = |{ request, .. }| Accounts.steps.link_route!(request)
## # routes/auth/password/+server.roc: POST, an address and its password (D-261)
## respond! = |{ request, .. }| Accounts.steps.password_route!(request)
## # routes/auth/dev/+server.roc: POST, any address, under --dev only (404 otherwise)
## respond! = |{ request, .. }| Accounts.steps.dev_route!(request)
## # routes/auth/app/[step]/+server.roc: a phone app's sign-in, through a browser tab (D-144) or
## # with an ID token from the phone's own account sheet (D-150)
## respond! = |{ request, params, .. }| Accounts.steps.app_route!(request, params.step)
## # routes/auth/code/+server.roc: POST, a sign-in's second factor, from the app's `code_page`
## respond! = |{ request, .. }| Auth.code_route!(request)
## # routes/auth/sign-out/+server.roc: POST
## respond! = |{ request, .. }| Auth.sign_out_route!(request)
## ```
##
## An app lists only the steps it uses. Each answers with a redirect: where the browser was going, or
## the app's sign-in page with why not (`?error=link|password|refused|provider|state|unavailable|attempts|locked|timeout`,
## and `&reason=` for `refused` and `provider`), or the code page after a wrong code (`?error=code`);
## a method it doesn't take, 405.
Auth := [].{

	## Who is signing in, as the plugin hands them to `admit!`: the provider ("email" for a link or
	## the dev sign-in), who they are there (the address, or the provider's own id for them), their
	## address (lower-cased; "" when the provider has none it says is verified), their name (or ""),
	## the user this identity signed in as before (`Known`), if it has, and where the sign-in goes
	## after (`then`: an invite's page, say, which `admit!` may act on).
	Identity : { provider : Str, subject : Str, email : Str, name : Str, user : [New, Known(Str)], then : Str }

	## A signed-in session: the app's id for the user it acts as, the session's own id (for
	## `revoke!`), when it ends (milliseconds since 1970), and who really signed in (`real_user`: the
	## same as `user`, but while an admin impersonates someone, `impersonate!`). What the routes show
	## is `user`'s; record who did what, and guard what only an admin or the person themselves may
	## do (their sessions, their two-factor sign-in), with `real_user`.
	Session : { user : Str, id : Str, expires_ms : I64, real_user : Str }

	## Whether a request is signed in, as `optional` hands it on.
	Signed : [SignedOut, SignedIn(Auth.Session)]

	## A provider to sign in at: its name (its routes are `<at>/<name>` and
	## `<at>/<name>/callback`, the redirect URI to register with it), the label for the app's
	## button, how it says who signed in (`Oidc`: an ID token from one of these issuers; `GitHub`:
	## its API at this URL), its endpoints, the scopes asked for, more parameters for its
	## authorization endpoint (`params`), the app's client id and secret there (`client_id!` and
	## `client_secret!`, secrets, which the plugin's start calls once and keeps: `Auth.google` reads
	## `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET` from the environment, D-177), and where its
	## signing keys are (`keys_url`, a JSON Web Key Set: an OpenID Connect provider's `jwks_uri`),
	## which a phone app's ID token from it is checked with (D-150, `app_route!`'s `id-token`); ""
	## for none, and a phone signs in at it through a browser tab alone. `Auth.google`, `Auth.github` and `Auth.oidc` make one; a record update changes any
	## part (`{ ..Auth.google, client_id!: || Vault.google_id!() }`).
	Provider : {
		name : Str,
		label : Str,
		flow : [Oidc(List(Str)), GitHub(Str)],
		authorize_url : Str,
		token_url : Str,
		scopes : List(Str),
		params : List({ name : Str, value : Str }),
		client_id! : () => Str,
		client_secret! : () => Str,
		keys_url : Str,
	}

	## The plugin's options:
	## - `at`: where the app's route files for its steps are (`/auth`: `routes/auth/`), which its
	##   links and a provider's redirect URI are made with.
	## - `sign_in`: the app's sign-in page, where a signed-out request (`required`) and a sign-in
	##   that failed go (`/sign-in`).
	## - `home`: where a sign-in goes when it wasn't going anywhere (`/`).
	## - `providers`: where else one may sign in (none: links alone): the list the app's provider
	##   steps are given too (`Auth.steps`), so keep it in one place (`Accounts.providers`).
	## - `session_ms`: how long a session lasts (30 days); one used in its second half is kept for
	##   as long again.
	## - `link_ms`: how long a mailed link is good for (15 minutes).
	## - `link_page`: the app's page a mailed link opens (`/sign-in/link`), which shows whom it signs
	##   in (`link_for!`) and posts its token to `<at>/link` from a button. A mail scanner that
	##   follows every link in a message then can't use one up. "" (the default): the link goes
	##   straight to `<at>/link`, and opening it signs in.
	## - `cookie`: the session cookie's name (`session`, `__Host-session` on HTTPS; `__Secure-session`
	##   when it has a domain, below).
	## - `cookie_domain!`: the domain the session cookie is sent to, with every subdomain of it
	##   (`example.com`: `example.com`, `ada.example.com` and the rest), so a sign-in on one host
	##   holds on all of them. Called once as the server starts: `AUTH_COOKIE_DOMAIN` from the
	##   environment unless the app gives a function of its own (D-177). "" (the default): the host
	##   alone, as before. It must be the public URL's host or a domain above it, or the server
	##   doesn't start (a browser would drop the cookie). The other cookies (a provider's state and
	##   nonce, a phone app's tab) stay the host's: a sign-in starts and comes back on one host.
	## - `refusal`: the words of the 401 `required` answers a signed-out request that isn't a page's
	##   GET ("Sign in first.").
	## - `two_factor`: whether a user may turn on two-factor sign-in (`two_factor_start!`): then a
	##   sign-in of theirs, every way, waits for a code from their authenticator app, or a recovery
	##   code, at `code_page`. Off (the default), nobody is asked.
	## - `code_page`: the app's page a sign-in waiting for its code goes to (`/sign-in/code`), which
	##   posts `code` (and `then`) to `<at>/code`. It must not need a signed-in user.
	## - `issuer`: the name authenticator apps show beside the account ("" (the default): the
	##   public URL's host).
	## - `app_secret!`: the app's secret, at least 32 characters (`openssl rand -hex 32`), from which
	##   the key that seals each authenticator's secret is derived: called once as the server starts,
	##   `APP_SECRET` from the environment unless the app gives a function of its own (D-177). With
	##   `two_factor`, the server doesn't start without it, but under `--dev`, where a development
	##   secret stands in (on the log).
	## - `apps`: the phone apps that sign in through a browser tab (D-144, `app_route!` and
	##   `back_to_app`), by the URI each is sent back to (`dev.acme.app:/auth/app/back`, a custom
	##   scheme its manifest registers; or an https App Link), and those in `AUTH_APPS`, commas
	##   between: a build's own app (a development build's package), set where the server runs. A
	##   ticket goes to no other. None (the default): no app signs in that way.
	## - `seen_ms`: how often the users seen are written (`last_seen_at`, D-147), 10 seconds by
	##   default. A signed-in request marks its user at most once in that time, in the server's
	##   memory, and the plugin's loop writes those marked since the last time, in one statement.
	## - `password`: what a password's hash costs (`Password.Settings`): OWASP's by default
	##   (`Password.default`, 19 MiB and two passes). Raise them on a server that can spare it, or
	##   lower the memory with more passes on a small one; hashes made before are made anew as their
	##   users next sign in.
	Options := {
		at : Str ?? "/auth",
		sign_in : Str ?? "/sign-in",
		home : Str ?? "/",
		providers : List(Auth.Provider) ?? [],
		session_ms : U64 ?? 2_592_000_000,
		link_ms : U64 ?? 900_000,
		link_page : Str ?? "",
		cookie : Str ?? "session",
		refusal : Str ?? "Sign in first.",
		two_factor : Bool ?? Bool.False,
		code_page : Str ?? "/sign-in/code",
		issuer : Str ?? "",
		app_secret! : (() => Str) ?? app_secret_from_env!,
		cookie_domain! : (() => Str) ?? cookie_domain_from_env!,
		apps : List(Str) ?? [],
		seen_ms : U64 ?? 10_000,
		password : Password.Settings ?? Password.default,
	}

	## What the plugin keeps for the functions and middleware an app calls (`Plugin.keep!`).
	Settings : {
		at : Str,
		sign_in : Str,
		home : Str,
		session_ms : I64,
		link_ms : I64,
		link_page : Str,
		cookie : Str,
		cookie_domain : Str,
		refusal : Str,
		providers : List({ name : Str, label : Str }),
		two_factor : Bool,
		code_page : Str,
		issuer : Str,
		apps : List(Str),
		seen_ms : U64,
		password : Password.Settings,
	}

	## Whether a user's two-factor sign-in is on: `Off`; `Pending` (an authenticator started, waiting
	## for its first code: `two_factor_confirm!`); or `On`, since when (milliseconds since 1970), with
	## how many unused recovery codes they have.
	TwoFactor : [Off, Pending, On({ since_ms : I64, recovery_codes : U64 })]

	## One of the app's users, as the package keeps them (`user_for!`): their id (a version 7 UUID),
	## their address as it is now (lower-cased), when they were made, when they last signed in, and
	## when they were last seen (D-147: a signed-in request, written every `seen_ms`), each in
	## milliseconds since 1970, 0 for never.
	User : { id : Str, email : Str, created_ms : I64, last_signed_in_ms : I64, last_seen_ms : I64 }

	## The auth plugin: its tables (`auth/0001_auth` to `auth/0009_passwords`, the same on SQLite and
	## Postgres), its settings, kept at start for its handlers and middleware, and an interval that
	## writes when users were last seen (every `seen_ms`, and once more as the server stops: D-147,
	## `Process`). No
	## routes (D-116): the app's route files call its handlers (`Steps`, `code_route!`, `sign_out_route!`). It
	## needs a database; with `two_factor`, the app's secret too (it won't start without it, but
	## under `--dev`).
	plugin : Auth.Options -> Plugin.Value(context)
	plugin = |options| {
		settings = settings_of(options)
		given_secret! = options.app_secret!
		given_domain! = options.cookie_domain!
		providers = options.providers
		{
			name: "auth",
			migrations: [{ name: "0001_auth", sql: table }, { name: "0002_impersonation", sql: impersonation }, { name: "0003_two_factor", sql: two_factor_tables }, { name: "0004_two_factor_misses", sql: two_factor_misses }, { name: "0005_roles", sql: roles_table }, { name: "0006_users", sql: users_table }, { name: "0007_handoffs", sql: handoffs_table }, { name: "0008_seen", sql: seen_table }, { name: "0009_passwords", sql: passwords_table }],
			starts: [
				|_context| {
					# The phone apps (D-144): the options' and the environment's.
					listed = (Env.var!("AUTH_APPS") ?? "").split_on(",").map(|each| each.trim()).keep_if(|each| !each.is_empty())
					# The session cookie's domain, found once (D-177), and checked against where the app is.
					domain = Rules.cookie_domain(given_domain!())
					host = Rules.host_of(Env.public_url!())
					if !Rules.covers(domain, host) {
						return Err("auth: the session cookie's domain (AUTH_COOKIE_DOMAIN, or the plugin's cookie_domain!) is ${domain}, but the public URL's host is ${host}: a browser would drop the cookie. Give the host or a domain above it.")
					}
					if !domain.is_empty() and !domain.contains(".") {
						# Browsers keep a cookie for a domain of one label (`localhost`) as that host's alone.
						Log.warn!("auth: a session cookie for a domain of one label is kept by browsers for that host alone, not its subdomains: use one of two labels (app.localhost, its subdomains ada.app.localhost)", { domain: domain })
					}
					Plugin.keep!("auth:settings", Json.to_str({ ..settings, apps: settings.apps.concat(listed), cookie_domain: domain }))
					# The secrets, found once (D-177): the app's, and each provider's client id and secret.
					Plugin.keep!(secret_kept, given_secret!().trim())
					var $found = []
					for provider in providers {
						$found = $found.append({ name: provider.name, client_id: (provider.client_id!)().trim(), client_secret: (provider.client_secret!)().trim() })
					}
					credentials : List(Credentials)
					credentials = $found
					Plugin.keep!(credentials_kept, Json.to_str(credentials))
					# Who was seen, written every `seen_ms` and once more as the server stops (D-147).
					_ = Process.set_interval!(settings.seen_ms, || wrote_seen!())
					Process.on_stop!(|| wrote_seen!())
					if settings.two_factor {
						# The key, checked now rather than at someone's first code.
						_ = sealing_key!(settings)?
						if app_secret!().is_empty() {
							Log.warn!("auth: two-factor secrets are sealed under a development key, as APP_SECRET isn't set (under --dev only)", {})
						}
					}
					Ok({})
				},
			],
			needs: [Database],
			# Under --dev, the way in (D-111): the app's sign-in page.
			links: [{ label: "Sign in", path: settings.sign_in }],
		}
	}

	## The sign-in steps that let someone in (D-116, D-211): the app's, made once (`Auth.steps`) with
	## where else one may sign in (`providers`, the list the plugin is given too) and who gets in
	## (`admit!`), which its route files call by its methods:
	##
	## ```roc
	## # Accounts.roc
	## steps = Auth.steps({ providers: Accounts.providers, admit!: Accounts.admit! })
	## # routes/auth/[provider]/callback/+server.roc
	## respond! = |{ request, params, .. }| Accounts.steps.callback_route!(request, params.provider)
	## ```
	##
	## `admit!` says who gets in, by a provider (`callback_route!`, `app_route!`'s `id-token`), by a
	## link (`link_route!`), by a password (`password_route!`) and by the dev sign-in (`dev_route!`): given who is signing in, the app's
	## id for its user, or why not (shown on the sign-in page). It runs inside the transaction that
	## starts the session: what it writes (a new user's row, a request to join a waiting list, a job
	## it queues) commits with the session, or with its refusal, and a database error rolls all of it
	## back. Keep anything slow (a fetch) out of it. An app that signs people in its own way (a
	## name picked) calls `sign_in!` instead, and has no steps.
	Steps := { providers : List(Auth.Provider), admit! : Auth.Identity => Try(Str, Str) }.{

		## A provider's first step, `GET <at>/<provider>?then=…` (`routes/auth/[provider]/+server.roc`,
		## D-116): off to the provider called `name` among the steps' `providers`, which asks who is
		## signing in. 404 for a name none of them has; 405 for a method but GET.
		provider_route! : Steps, Server.Request, Str => Server.Response
		provider_route! = |own, request, name|
			taking!(
				request,
				[Get],
				||
					match own.providers.find_first(|provider| provider.name == name) {
						Ok(provider) => away!(settings!(), provider, request)
						Err(_) => Server.refused(404, "Not found")
					},
			)

		## Back from the provider called `name`, `GET <at>/<provider>/callback`
		## (`routes/auth/[provider]/callback/+server.roc`: the redirect URI to register with it): who
		## signed in there, given to the steps' `admit!`, then signed in (or asked for their second
		## factor), and on to where they were going. 404 for a name none of `providers` has; 405 for a
		## method but GET.
		callback_route! : Steps, Server.Request, Str => Server.Response
		callback_route! = |own, request, name|
			taking!(
				request,
				[Get],
				||
					match own.providers.find_first(|provider| provider.name == name) {
						Ok(provider) => back!(settings!(), own.admit!, provider, request)
						Err(_) => Server.refused(404, "Not found")
					},
			)

		## A mailed link, `GET|POST <at>/link?token=…` (`routes/auth/link/+server.roc`), used once: the
		## address it was sent to, given to `admit!`, then signed in. With `link_page`, the link opens
		## the app's page, which posts its token here. 405 for a method but GET and POST.
		link_route! : Steps, Server.Request => Server.Response
		link_route! = |own, request| taking!(request, [Get, Post], || linked!(settings!(), own.admit!, request))

		## A password, `POST <at>/password` (`routes/auth/password/+server.roc`), from the app's
		## sign-in form (`email`, `password`, `then`): the user with that address, if their password is
		## right, given to `admit!` as the identity `password` (its subject their id), then signed in
		## (or asked for their second factor), on to `then`. A right password under an older hash
		## (bcrypt brought from another system, or Argon2 with other settings) has its hash made anew
		## first. Anything else (no such address, no password kept, a wrong one) is the sign-in page,
		## `?error=password`, after as long as a right one takes, so the answer doesn't tell which
		## addresses have accounts. Limit how often it is tried (packages/guard's `rate_limit` in the
		## route's folder). 405 for a method but POST.
		password_route! : Steps, Server.Request => Server.Response
		password_route! = |own, request| taking!(request, [Post], || passworded!(settings!(), own.admit!, request))

		## The dev sign-in, `POST <at>/dev` (`routes/auth/dev/+server.roc`): under `--dev`, any address
		## posted (`email`, `then`), as if a provider had checked it, given to `admit!` and signed in, as
		## a link would; without `--dev`, 404, as if there were no such route. For trying an app and for
		## its tests, which need no mail and no provider; a server started with `--dev` lets anyone in as
		## anyone, so never start one that way where others can reach it. 405 for a method but POST.
		dev_route! : Steps, Server.Request => Server.Response
		dev_route! = |own, request| taking!(request, [Post], || dev!(settings!(), own.admit!, request))

		## A phone app's sign-in through a browser tab (D-144), or with an ID token from the phone's own
		## account sheet (D-150), `<at>/app/<step>` (`routes/auth/app/[step]/+server.roc`), for an app the
		## plugin lists in `apps`. A provider
		## refuses to sign anyone in inside an app's own views, and a phone's browser doesn't share the
		## app's cookies, so the app opens a tab (Android's Custom Tab) at `start`, the flow runs there
		## as in any browser, and the tab sends the app a ticket back (`back_to_app`), which the app
		## trades for a session of its own (RFC 8252's pattern, with PKCE binding the ticket to it):
		## - `POST <at>/app/transfer`, from the app with its session cookie: `{"ticket":"…"}`, which
		##   signs the tab in as the same user, for a flow that needs them (an account connected at
		##   another site); good once, for a minute. `{"ticket":""}` signed out; 403 while an admin acts
		##   as someone.
		## - `GET <at>/app/start?challenge=…&back=…&then=…[&ticket=…]`, the tab's first page: `back` (one
		##   of `apps`) and `challenge` (PKCE's S256 of a verifier the app keeps) kept in a cookie for ten
		##   minutes, beside the session the browser had (set aside, not ended); with a transfer ticket,
		##   the tab signed in for those ten minutes (never longer); then on to `then` (a path of this
		##   site: where the app was going, which leaves for the provider). 400 for an app not in `apps`
		##   or no challenge; 403 for a transfer ticket in a tab no app opened (its `Referer` isn't
		##   `android-app://…`: a web page's link or redirect); 410 for one used or expired.
		## - `POST <at>/app/exchange` (`ticket`, `verifier`), from the app once the tab sent it back:
		##   the ticket used (once, within a minute, with the verifier of its challenge), the app's
		##   session (if any) ended and a new one started for whoever the tab signed in as (none when no
		##   one did: a sign-in turned away), and on to the page the tab came back to. Anything else: the
		##   sign-in page, `?error=app`.
		##
		## A phone that has a provider's own account sheet (Android's Credential Manager for Google,
		## D-150) signs in there instead, with no tab, by an ID token the provider gives it for the app's
		## client id, at a provider of the steps' `providers` that has a `keys_url`:
		## - `POST <at>/app/nonce` (`provider`): `{"client_id":"…","nonce":"…"}`, what the phone's sheet
		##   asks the provider with: the client id the token must be for (the same as the web's), and a
		##   nonce the token must carry, good once, for five minutes, in a cookie of the phone's too.
		##   404 for a provider not in `providers`, without a `keys_url` or without a client id: the
		##   phone signs in through a tab.
		## - `POST <at>/app/id-token` (`provider`, `credential`, `then`), from the phone with the token,
		##   as a form a page posts: the token checked (its `RS256` signature by the provider's key its
		##   `kid` names, the keys fetched from `keys_url` and kept as long as their `cache-control`
		##   says; its issuer, its audience the client id, its expiry and when it was issued, a minute's
		##   leeway either way; its nonce the phone's cookie's, used up), who signed in given to
		##   `admit!` as `callback_route!` gives them (their address only if the provider says it is
		##   verified), then signed in (or asked for their second factor), on to `then`. A token that
		##   doesn't pass: the sign-in page, `?error=provider` with why, as a provider's refusal on the
		##   web; one `admit!` turns away, `?error=refused`.
		## 404 for another step, and for every step while `apps` is empty; 405 for another method.
		app_route! : Steps, Server.Request, Str => Server.Response
		app_route! = |own, request, step| {
			settings = settings!()
			if settings.apps.is_empty() {
				Server.refused(404, "Not found")
			} else {
				match step {
					"transfer" => taking!(request, [Post], || transfer!(request))
					"start" => taking!(request, [Get], || tab!(settings, request))
					"exchange" => taking!(request, [Post], || exchange!(settings, request))
					"nonce" => taking!(request, [Post], || nonced!(own.providers, request))
					"id-token" => taking!(request, [Post], || id_token!(settings, own.providers, own.admit!, request))
					_ => Server.refused(404, "Not found")
				}
			}
		}

	}

	## The app's sign-in steps (`Steps`), from its providers and its `admit!`.
	steps : { providers : List(Auth.Provider), admit! : Auth.Identity => Try(Str, Str) } -> Steps
	steps = |given| { providers: given.providers, admit!: given.admit! }

	## Signing out, `POST <at>/sign-out` (`routes/auth/sign-out/+server.roc`): the session ended, its
	## cookie gone, and on to `then` (a form's field), else home. 405 for a method but POST.
	sign_out_route! : Server.Request => Server.Response
	sign_out_route! = |request| taking!(request, [Post], || left!(settings!(), request))

	## A sign-in's second factor, `POST <at>/code` (`routes/auth/code/+server.roc`), from the app's
	## `code_page`: the code (or a recovery code) checked, then signed in, else back to the page. 405
	## for a method but POST.
	code_route! : Server.Request => Server.Response
	code_route! = |request| taking!(request, [Post], || coded!(settings!(), request))

	## Middleware that sends a browser tab a phone app signs in through back to the app (D-144),
	## around every request (the app's `routes/+middleware.roc`): once the tab's flow comes back to
	## one of the app's pages (a GET answered with a page: where a sign-in goes after, the sign-in
	## page saying why not, the page a connected account goes back to), the page isn't shown. A
	## ticket for whoever the tab signed in as since it opened (or no one), bound to the app's
	## challenge, is sent to the app's URI (`back?ticket=…`), with the page's path and query; the
	## tab's session is ended and the browser's own put back as it was. A tab whose sign-in waits
	## for its code (two-factor) shows the code page first. Requests without the tab's cookie pass
	## through as they are, so the pages the browser gets don't change.
	back_to_app : () -> Middleware(context, context)
	back_to_app = ||
		Middleware.make(
			|request, context, next!| {
				answer = next!(request, context)
				match answer.body {
					Page(_) if request.method == Get =>
						match Server.cookie(request, handoff_cookie(https!())) {
							Ok(value) => bounced!(settings!(), request, value, answer)
							Err(Missing) => answer
						}
					_ => answer
				}
			},
		)

	## Google (OpenID Connect): `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`, from an OAuth client
	## of the "Web application" kind whose redirect URI is `<public URL>/auth/google/callback`. It
	## asks which account (`prompt=select_account`), for someone signed in to several. A phone app
	## signs in with Google's own account sheet (D-150): the ID token it gets is for the same client
	## id, checked with Google's keys (`keys_url`).
	google : Auth.Provider
	google = {
		name: "google",
		label: "Google",
		flow: Oidc(["https://accounts.google.com", "accounts.google.com"]),
		authorize_url: "https://accounts.google.com/o/oauth2/v2/auth",
		token_url: "https://oauth2.googleapis.com/token",
		scopes: ["openid", "email", "profile"],
		params: [{ name: "prompt", value: "select_account" }],
		client_id!: || Env.var!("GOOGLE_CLIENT_ID") ?? "",
		client_secret!: || Env.var!("GOOGLE_CLIENT_SECRET") ?? "",
		keys_url: "https://www.googleapis.com/oauth2/v3/certs",
	}

	## GitHub (OAuth, then its API for the user and their verified primary address):
	## `GITHUB_CLIENT_ID` and `GITHUB_CLIENT_SECRET`, from an OAuth app whose callback URL is
	## `<public URL>/auth/github/callback`.
	github : Auth.Provider
	github = {
		name: "github",
		label: "GitHub",
		flow: GitHub("https://api.github.com"),
		authorize_url: "https://github.com/login/oauth/authorize",
		token_url: "https://github.com/login/oauth/access_token",
		scopes: ["read:user", "user:email"],
		params: [],
		client_id!: || Env.var!("GITHUB_CLIENT_ID") ?? "",
		client_secret!: || Env.var!("GITHUB_CLIENT_SECRET") ?? "",
		keys_url: "",
	}

	## Any OpenID Connect provider, by its issuer and endpoints (its
	## `/.well-known/openid-configuration` lists them), asking for `openid email profile`, with the
	## app's client id and secret there (functions, as `Provider`'s, called once as the server
	## starts: `client_id!: || Env.var!("ACME_ID") ?? ""`). With no
	## `keys_url` (`{ ..Auth.oidc({ … }), keys_url: "<its jwks_uri>" }` adds it), a phone app signs
	## in at it through a browser tab.
	oidc : { name : Str, label : Str, issuer : Str, authorize_url : Str, token_url : Str, client_id! : () => Str, client_secret! : () => Str } -> Auth.Provider
	oidc = |given| {
		name: given.name,
		label: given.label,
		flow: Oidc([given.issuer]),
		authorize_url: given.authorize_url,
		token_url: given.token_url,
		scopes: ["openid", "email", "profile"],
		params: [],
		client_id!: given.client_id!,
		client_secret!: given.client_secret!,
		keys_url: "",
	}

	## A sign-in link for `email` that goes on to `then` (a path of this site, else `home`): the URL
	## to mail them (to `link_page`, or to `<at>/link`), good once, for `link_ms`: `Link(url)`, or
	## `NotAnAddress` when `email` isn't one. The app sends it, as it likes (packages/email, from a
	## job). The error is the database's alone, which an endpoint answers with a 500 (D-208).
	link! : Str, Str => Try([Link(Str), NotAnAddress], [DbErr(Str), ..others])
	link! = |given, then|
		match made_link!(given, then) {
			Ok(url) => Ok(Link(url))
			Err(NotAnAddress) => Ok(NotAnAddress)
			Err(DbErr(why)) => Err(DbErr(why))
		}

	## Whom a mailed link signs in, and where it goes after, while it is good, without using it: what
	## the app's `link_page` shows before its button posts the token. `Gone` once it has been used or
	## has expired.
	link_for! : Str => Try({ email : Str, then : Str }, [Gone])
	link_for! = |token|
		if Rules.is_token(token) {
			match AuthStore.peek_link!(Rules.hash(token), Time.now_millis!()) {
				Ok(Found(link)) => Ok({ email: link.email, then: link.return_to })
				Ok(Missing) => Err(Gone)
				Err(DbErr(why)) => {
					Log.error!("auth: a link couldn't be read", { error: why })
					Err(Gone)
				}
				Err(BadRow(why)) => {
					Log.error!("auth: a link couldn't be read", { error: why })
					Err(Gone)
				}
			}
		} else {
			Err(Gone)
		}

	## The session a request's cookie holds, if it holds one that hasn't ended. While an admin
	## impersonates someone (`impersonate!`, until its time is up), its `user` is theirs and its
	## `real_user` the admin's.
	session! : Server.Request => Try(Auth.Session, [SignedOut])
	session! = |request| {
		settings = settings!()
		now = Time.now_millis!()
		match Server.cookie(request, session_name(settings, https!())) {
			Ok(token) if Rules.is_token(token) =>
				match AuthStore.find!(Rules.hash(token), now) {
					Ok(Found(row)) => Ok({ user: acting(row, now), id: row.id, expires_ms: row.expires_at, real_user: row.user_id })
					Ok(Missing) => Err(SignedOut)
					Err(DbErr(why)) => unread!(why)
					Err(BadRow(why)) => unread!(why)
				}
			_ => Err(SignedOut)
		}
	}

	## Middleware that hands on whether the request is signed in (`add` puts it in the context), and
	## keeps a session used in its second half for as long again.
	optional : (ctx, Auth.Signed -> out) -> Middleware(ctx, out)
	optional = |add|
		Middleware.make(
			|request, given, next!|
				match Auth.session!(request) {
					Ok(session) => kept!(request, session, next!(request, add(given, SignedIn(session))))
					Err(SignedOut) => next!(request, add(given, SignedOut))
				},
		)

	## Middleware that lets a signed-in request through, handing on its session (`add` puts it in
	## the context); a signed-out one is answered as `signed_out!` says.
	required : (ctx, Auth.Session -> out) -> Middleware(ctx, out)
	required = |add|
		Middleware.make(
			|request, given, next!|
				match Auth.session!(request) {
					Ok(session) => kept!(request, session, next!(request, add(given, session)))
					Err(SignedOut) => Auth.signed_out!(request)
				},
		)

	## `required`, with a step that may read the database: `load!` turns the session into what the
	## routes are handed (the app's user's row, say). `SignedOut` from it (the user is gone) ends the
	## session and answers as a signed-out request; `Answer(response)` answers with that and keeps
	## the session (the database couldn't be read just then).
	required_with : (ctx, Auth.Session => Try(out, [SignedOut, Answer(Server.Response)])) -> Middleware(ctx, out)
	required_with = |load!|
		Middleware.make(
			|request, given, next!|
				match Auth.session!(request) {
					Ok(session) =>
						match load!(given, session) {
							Ok(handed) => kept!(request, session, next!(request, handed))
							Err(SignedOut) => Auth.sign_out!(request, Auth.signed_out!(request))
							Err(Answer(answer)) => answer
						}
					Err(SignedOut) => Auth.signed_out!(request)
				},
		)

	## What `required` answers a signed-out request: a page's GET goes to the sign-in page (or to
	## the code page, when this browser's sign-in waits for its code), with `?then=` to come back;
	## anything else is a 401 with the plugin's `refusal`. For an app's own middleware that finds the
	## request signed out after all.
	signed_out! : Server.Request => Server.Response
	signed_out! = |request| {
		settings = settings!()
		if Server.wants_html(request) and request.method == Get {
			waits = if (settings.two_factor) Auth.waiting!(request).is_ok() else Bool.False
			Server.redirect(Rules.url(if (waits) settings.code_page else settings.sign_in, [{ name: "then", value: here(request) }]))
		} else {
			Server.refused(401, settings.refusal)
		}
	}

	## `answer`, with `session` (the request's) kept for as long again when it is in its second half,
	## as `required` and `optional` keep it: for an app's own middleware that reads `session!`.
	renew! : Server.Request, Auth.Session, Server.Response => Server.Response
	renew! = |request, session, answer| kept!(request, session, answer)

	## Where a sign-in may go after: `then` if it is a path of this site, else the plugin's `home`.
	## For an app's own way in (`sign_in!` after a password it checked).
	path! : Str => Str
	path! = |then| Rules.path(then, settings!().home)

	## `answer`, with a new session for `user` (the app's id for them) in its cookie: for an app's
	## own way in (a sign-up form that signs in at once, a test). When `user` has two-factor sign-in
	## on, the cookie holds a sign-in waiting for their code instead: the next page that needs them
	## signed in goes to the code page.
	sign_in! : Server.Response, Str => Try(Server.Response, [DbErr(Str), ..others])
	sign_in! = |answer, user| {
		settings = settings!()
		token = Rules.token(Random.bytes!(32))
		now = Time.now_millis!()
		https = https!()
		asks = if (settings.two_factor) AuthStore.two_factor_on!(user)? else Bool.False
		if asks {
			AuthStore.wait!({ id: Rules.hash(token), user: user, then: settings.home, now: now, expires: now + Rules.code_ms })?
			Ok(Server.set_cookie(answer, session_name(settings, https), token, session_opts(settings, https, Rules.code_ms)))
		} else {
			AuthStore.start!({ id: Rules.hash(token), user: user, now: now, expires: now + settings.session_ms, kind: SignIn })?
			Ok(with_session(answer, settings, https, token))
		}
	}

	## `answer`, with the request's session (if any) ended and a new one for `user` in its cookie: a
	## person picked anew, in one step (one `Set-Cookie`).
	switch! : Server.Request, Server.Response, Str => Try(Server.Response, [DbErr(Str), ..others])
	switch! = |request, answer, user| {
		settings = settings!()
		match Server.cookie(request, session_name(settings, https!())) {
			Ok(token) if Rules.is_token(token) => {
				_ = AuthStore.end!(Rules.hash(token))?
				{}
			}
			_ => {}
		}
		Auth.sign_in!(answer, user)
	}

	## The request's session acts as `user` for `ms` (impersonation: an admin seeing the app as
	## someone sees it, to help them). Who may do it is the app's to check first. The session stays
	## the admin's (`real_user`): signing out, or `stop_impersonating!`, or the time running out ends
	## it. On the log, with both users.
	impersonate! : Server.Request, Str, U64 => Try({}, [SignedOut, DbErr(Str), ..others])
	impersonate! = |request, user, ms| {
		session = Auth.session!(request)?
		until = Time.now_millis!() + ms.to_i64_wrap()
		_ = AuthStore.act!(session.id, Text(user), Int(until))?
		Log.info!("auth: impersonating", { real_user: session.real_user, acting_as: user, until_ms: until })
		Ok({})
	}

	## The request's session acts as its own user again.
	stop_impersonating! : Server.Request => Try({}, [SignedOut, DbErr(Str), ..others])
	stop_impersonating! = |request| {
		session = Auth.session!(request)?
		_ = AuthStore.act!(session.id, Null, Null)?
		if Auth.impersonating(session) {
			Log.info!("auth: impersonating ended", { real_user: session.real_user, acting_as: session.user })
		}
		Ok({})
	}

	## Whether a session is an admin's acting as someone else.
	impersonating : Auth.Session -> Bool
	impersonating = |session| session.user != session.real_user

	## `answer`, with the request's session ended and its cookie gone.
	sign_out! : Server.Request, Server.Response => Server.Response
	sign_out! = |request, answer| {
		settings = settings!()
		https = https!()
		name = session_name(settings, https)
		match Server.cookie(request, name) {
			Ok(token) if Rules.is_token(token) =>
				match (AuthStore.end!(Rules.hash(token)), AuthStore.end_waiting!(Rules.hash(token))) {
					(Ok(_), Ok(_)) => {}
					(Err(DbErr(why)), _) | (_, Err(DbErr(why))) => Log.error!("auth: a session couldn't be ended", { error: why })
				}
			_ => {}
		}
		Server.clear_cookie(answer, name, session_opts(settings, https, 0))
	}

	## Ends every session of `user` (signing out everywhere, or after their password or address
	## changed), and every sign-in of theirs waiting for a code: how many sessions ended. The
	## request's own cookie stays on the browser, holding a session that is gone: answer with
	## `sign_out!` too, to clear it.
	sign_out_everywhere! : Str => Try(U64, [DbErr(Str), ..others])
	sign_out_everywhere! = |user| AuthStore.end_all!(user)

	## `user`'s sessions that haven't ended, the newest first: each one's id (for `revoke!`), when
	## it began and when it ends, and whom it acts as while impersonating (`""` otherwise).
	sessions! : Str => Try(List({ id : Str, created_ms : I64, expires_ms : I64, acting_as : Str }), [DbErr(Str), BadRow(Str), ..others])
	sessions! = |user| {
		now = Time.now_millis!()
		rows = AuthStore.of_user!(user, now)?
		Ok(rows.map(|row| { id: row.id, created_ms: row.created_at, expires_ms: row.expires_at, acting_as: if (acting(row, now) == row.user_id) "" else acting(row, now) }))
	}

	## Ends `user`'s session `id` (one of `sessions!`), and no one else's: how many ended (0 or 1).
	revoke! : Str, Str => Try(U64, [DbErr(Str), ..others])
	revoke! = |user, id| AuthStore.revoke!(user, id)

	## The identities `user` has signed in with: each provider, their id there, the address it gave.
	identities! : Str => Try(List({ provider : Str, subject : Str, email : Str }), [DbErr(Str), BadRow(Str), ..others])
	identities! = |user| AuthStore.identities!(user)

	## For `admit!`: the id of the user `identity` is, made if it is no one yet. An identity that
	## signed in before (`Known`) is its user, whose address becomes the one the provider gives now if
	## it changed and no other user has it (their mailed links to the old one end: an address given
	## up may be someone else's later). A new identity is the user with its address (signed in
	## before another way: a mailed link, another provider), else a new user, a version 7 UUID
	## (crypto's `Uuid`). An identity whose user has no row (an app's own id, from before the
	## package kept users) gets one now, with that id.
	##
	## A sign-in it can keep no user for is refused (D-243), for the app's `admit!` to turn into the
	## words its sign-in page shows, and said on the log with why: `NoAddress` when the provider gave
	## no verified address and the user has no row to find (a new identity, or an app's own id),
	## `AddressTaken` when an app's own id's address is another user's already. Inside `admit!`, it
	## is part of the sign-in's transaction: the user it made stays, whether `admit!` then lets them
	## in or refuses them; a database error undoes it.
	user_for! : Auth.Identity => Try(Str, [NoAddress, AddressTaken, DbErr(Str), BadRow(Str), ..others])
	user_for! = |identity| {
		now = Time.now_millis!()
		match identity.user {
			Known(user) =>
				match AuthStore.user!(user)? {
					Found(row) => {
						if !identity.email.is_empty() and row.email != identity.email {
							_ = AuthStore.readdress!(user, identity.email)?
							{}
						}
						Ok(user)
					}
					Missing => adopted!(identity, user, now)
				}
			New =>
				if identity.email.is_empty() {
					refused!(identity, NoAddress)
				} else {
					addressed!(identity.email, now)
				}
		}
	}

	## The id of the user with address `email` (any case, spaces around it trimmed), made if there is
	## none: for an app that names someone before they sign in (an invitation to them, an admin
	## letting them in ahead, a test account the app's own link signs in as). Their first sign-in
	## with that verified address finds them (`user_for!`). `NotAnAddress` for text that isn't one.
	user_with_address! : Str => Try(Str, [NotAnAddress, DbErr(Str), BadRow(Str), ..others])
	user_with_address! = |email| {
		address = Rules.address(email)?
		addressed!(address, Time.now_millis!())
	}

	## The user with id `id`; `NotFound` if there is none (never made, or forgotten).
	user! : Str => Try(Auth.User, [NotFound, DbErr(Str), BadRow(Str), ..others])
	user! = |id|
		match AuthStore.user!(id)? {
			Found(row) => Ok(user_of(row))
			Missing => Err(NotFound)
		}

	## The user with address `email` (any case, spaces around it trimmed); `NotFound` if there is
	## none, or it isn't an address.
	user_by_email! : Str => Try(Auth.User, [NotFound, DbErr(Str), BadRow(Str), ..others])
	user_by_email! = |email|
		match Rules.address(email) {
			Ok(address) =>
				match AuthStore.user_by_email!(address)? {
					Found(row) => Ok(user_of(row))
					Missing => Err(NotFound)
				}
			Err(NotAnAddress) => Err(NotFound)
		}

	## Forgets user `id`, all at once (a transaction), for the app deleting them: their row, their
	## sessions (an admin acting as them goes back to being themselves), the mailed links on their
	## way to them, their identities, authenticator, recovery codes and sign-ins waiting for a code,
	## and their grants of roles (`Roles.forget!`). What names them in others' rows (who granted a
	## role) stays, naming no one now; the app's own tables are the app's to clear. Signing in again
	## later makes a new user.
	forget! : Str => Try({}, [DbErr(Str), ..others])
	forget! = |id| {
		Db.transaction!(|| AuthStore.forget_user!(id))?
		Log.info!("auth: user forgotten", { user: id })
		Ok({})
	}

	## Sets or changes user `user`'s password (D-261): kept as `Password.hash!` makes it (Argon2id,
	## with the plugin's `password` settings),
	## and every session of theirs ended, with every sign-in waiting for their code, as after
	## `sign_out_everywhere!` (a changed password locks out whoever knew the old one): `Changed`. To
	## keep the browser that changed it signed in, answer with `switch!`. `TooShort` under eight
	## characters (`ż` is one; no rules about which), and nothing changed. `NotFound` for no such
	## user. On the log, without it.
	password! : Str, Str => Try([Changed, TooShort], [NotFound, DbErr(Str), BadRow(Str), ..others])
	password! = |user, given|
		if !Rules.long_enough(given) {
			Ok(TooShort)
		} else {
			match AuthStore.user!(user)? {
				Missing => Err(NotFound)
				Found(_) => {
					hash = Password.hash!(given, settings!().password)
					ended = Db.transaction!(
						|| {
							_ = AuthStore.keep_password!({ user: user, hash: hash, now: Time.now_millis!() })?
							AuthStore.end_all!(user)
						},
					)?
					Log.info!("auth: password changed", { user: user, sessions_ended: ended })
					Ok(Changed)
				}
			}
		}

	## Whether `given` is user `user`'s password: for asking for it again before something that
	## needs them (changing it, their address, deleting their account). `Bool.False` when they have
	## none. A right one under an older hash has its hash made anew. As slow for a user with no
	## password as for one with.
	password_right! : Str, Str => Try(Bool, [DbErr(Str), BadRow(Str), ..others])
	password_right! = |user, given| {
		cost = settings!().password
		stored =
			match AuthStore.password_of!(user)? {
				Found(row) => row.hash
				Missing => ""
			}
		match Password.check!(given, stored, cost) {
			Right => Ok(Bool.True)
			Rehash => {
				_ = AuthStore.keep_password!({ user: user, hash: Password.hash!(given, cost), now: Time.now_millis!() })?
				Ok(Bool.True)
			}
			Wrong => Ok(Bool.False)
		}
	}

	## Whether user `user` has a password kept: a settings page asks for the current one only then.
	has_password! : Str => Try(Bool, [DbErr(Str), BadRow(Str), ..others])
	has_password! = |user|
		match AuthStore.password_of!(user)? {
			Found(_) => Ok(Bool.True)
			Missing => Ok(Bool.False)
		}

	## Keeps `hash` as user `user`'s password as it is, for users brought from another system with
	## their hashes: bcrypt (`$2a$`, `$2b$`, `$2y$`) or Argon2 in a PHC string. Their first right
	## sign-in makes it Argon2id (`password_route!`, `password_right!`). Nothing checks `hash` here: one
	## that can't be read signs no one in. `NotFound` for no such user.
	password_hash! : Str, Str => Try({}, [NotFound, DbErr(Str), BadRow(Str), ..others])
	password_hash! = |user, hash|
		match AuthStore.user!(user)? {
			Missing => Err(NotFound)
			Found(_) => {
				_ = AuthStore.keep_password!({ user: user, hash: hash, now: Time.now_millis!() })?
				Ok({})
			}
		}

	## The providers the app's sign-in page can offer, for its buttons: those whose client id is
	## set, each with its label and where its button goes (add `?then=` to come back somewhere).
	providers! : () => List({ name : Str, label : Str, path : Str })
	providers! = || {
		settings = settings!()
		var $offered = []
		credentials = credentials!()
		for provider in settings.providers {
			if credentials.any(|each| each.name == provider.name and !each.client_id.is_empty()) {
				$offered = $offered.append({ name: provider.name, label: provider.label, path: "${settings.at}/${provider.name}" })
			}
		}
		$offered
	}

	## Whether the dev sign-in (`POST <at>/dev`, any address) is open: under `--dev` only.
	dev_sign_in! : () => Bool
	dev_sign_in! = || Env.dev!()

	## Whether `user`'s two-factor sign-in is on (`Auth.TwoFactor`): for the app's account page,
	## and for a route only some users may use with it on (an admin's), which the app decides.
	two_factor! : Str => Try(Auth.TwoFactor, [DbErr(Str), BadRow(Str), ..others])
	two_factor! = |user|
		match AuthStore.authenticator!(user)? {
			Missing => Ok(Off)
			Found(row) =>
				match row.enabled_at {
					Some(since) => Ok(On({ since_ms: since, recovery_codes: AuthStore.recovery_left!(user)? }))
					Null => Ok(Pending)
				}
		}

	## Starts turning on `user`'s two-factor sign-in: a new authenticator secret (20 random bytes),
	## kept sealed, waiting for its first code (`two_factor_confirm!`), in place of one that was
	## waiting. What the app shows them: the secret in Base32, in groups of four, for an app that
	## can't scan, and the `otpauth://` URI, as a QR code, which names the plugin's `issuer` and
	## `account` (their address, say): `Started({ secret, uri })`; or `AlreadyOn` when it is, and
	## `NotOffered` when the plugin's `two_factor` is off.
	two_factor_start! : Str, Str => Try([Started({ secret : Str, uri : Str }), AlreadyOn, NotOffered], [DbErr(Str), BadRow(Str), ..others])
	two_factor_start! = |user, said|
		match start_two_factor!(user, said) {
			Ok(key) => Ok(Started(key))
			Err(AlreadyOn) => Ok(AlreadyOn)
			Err(NotOffered) => Ok(NotOffered)
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}

	## The authenticator `two_factor_start!` made for `user`, while it waits for its first code: its
	## secret and URI again (`account` as there), for their page shown again (reloaded, or after a
	## wrong code): `Pending({ secret, uri })`. Once it is on, or when none was started, `NotPending`.
	two_factor_pending! : Str, Str => Try([Pending({ secret : Str, uri : Str }), NotPending], [DbErr(Str), BadRow(Str), ..others])
	two_factor_pending! = |user, said|
		match pending_two_factor!(user, said) {
			Ok(key) => Ok(Pending(key))
			Err(NotPending) => Ok(NotPending)
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}

	## Turns on `user`'s two-factor sign-in, given the first code their app shows for the secret
	## `two_factor_start!` made: `Confirmed(codes)`, their ten recovery codes, each good once in place
	## of a code (show them once: only their hashes are kept). `WrongCode` when it isn't the code now
	## (or a step either side); `NotStarted` when nothing was started; `AlreadyOn` when it is.
	two_factor_confirm! : Str, Str => Try([Confirmed(List(Str)), WrongCode, NotStarted, AlreadyOn], [DbErr(Str), BadRow(Str), ..others])
	two_factor_confirm! = |user, said|
		match confirm_two_factor!(user, said) {
			Ok(codes) => Ok(Confirmed(codes))
			Err(WrongCode) => Ok(WrongCode)
			Err(NotStarted) => Ok(NotStarted)
			Err(AlreadyOn) => Ok(AlreadyOn)
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}

	## Turns `user`'s two-factor sign-in off, given a code their app shows now, or one of their
	## recovery codes: their secret and recovery codes gone, `Disabled`. `WrongCode` when it is neither;
	## `NotOn` when it isn't on; `TooManyTries` when they have given ten wrong codes in a row, here,
	## at a sign-in or for new recovery codes, the last less than a quarter of an hour ago (the code
	## isn't looked at).
	two_factor_disable! : Str, Str => Try([Disabled, WrongCode, NotOn, TooManyTries], [DbErr(Str), BadRow(Str), ..others])
	two_factor_disable! = |user, said|
		match disable_two_factor!(user, said) {
			Ok({}) => Ok(Disabled)
			Err(WrongCode) => Ok(WrongCode)
			Err(NotOn) => Ok(NotOn)
			Err(TooManyTries) => Ok(TooManyTries)
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}

	## New recovery codes for `user`, in place of those they had, given a code their app shows now
	## (or a recovery code): `Regenerated(codes)`, ten more, each good once (show them once). `WrongCode`, `NotOn` and
	## `TooManyTries` as for `two_factor_disable!`.
	two_factor_regenerate! : Str, Str => Try([Regenerated(List(Str)), WrongCode, NotOn, TooManyTries], [DbErr(Str), BadRow(Str), ..others])
	two_factor_regenerate! = |user, said|
		match regenerate_two_factor!(user, said) {
			Ok(codes) => Ok(Regenerated(codes))
			Err(WrongCode) => Ok(WrongCode)
			Err(NotOn) => Ok(NotOn)
			Err(TooManyTries) => Ok(TooManyTries)
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}

	## The sign-in this browser has waiting for its code, if it has one that hasn't expired: whose
	## it is, where it goes after, and how many more wrong codes it may have. For the app's
	## `code_page` (which may show whom it signs in).
	waiting! : Server.Request => Try({ user : Str, then : Str, tries_left : U64 }, [SignedOut])
	waiting! = |request| {
		settings = settings!()
		match Server.cookie(request, session_name(settings, https!())) {
			Ok(token) if Rules.is_token(token) =>
				match AuthStore.waiting!(Rules.hash(token), Time.now_millis!()) {
					Ok(Found(row)) => Ok({ user: row.user_id, then: row.return_to, tries_left: (Rules.code_tries - row.attempts).to_u64_wrap() })
					Ok(Missing) => Err(SignedOut)
					Err(DbErr(why)) | Err(BadRow(why)) => {
						Log.error!("auth: a sign-in waiting for its code couldn't be read", { error: why })
						Err(SignedOut)
					}
				}
			_ => Err(SignedOut)
		}
	}
}

## Whoever is using the session marked as seen (D-147): its `real_user`, so an admin impersonating
## someone is seen and they aren't. At most once every `seen_ms`, in the server's memory (`Kv`), for
## the plugin's interval to write (`wrote_seen!`).
marked! : Auth.Session, Auth.Settings => {}
marked! = |session, settings|
	match Kv.add!("auth:seen:${session.real_user}", "", { ttl_ms: settings.seen_ms }) {
		Ok({}) => Kv.push!(seen_key, session.real_user, { keep: 100_000 })
		Err(Exists) => {}
	}

## Where the users seen wait to be written.
seen_key : Str
seen_key = "auth:seen"

## The users marked since the last time, written as seen now (the plugin's interval, every
## `seen_ms`, and its stop hook); put back for the next time when the
## database can't be written.
wrote_seen! : () => {}
wrote_seen! = || {
	taken : Try(List(Str), [NotFound, BadValue(Str)])
	taken = Kv.take!(seen_key)
	match taken {
		Ok(users) if !users.is_empty() =>
			match AuthStore.seen!(users, Time.now_millis!()) {
				Ok(_) => {}
				Err(DbErr(why)) => {
					Log.warn!("auth: when users were last seen couldn't be written; again next time", { error: why, users: users.len() })
					for user in users {
						Kv.push!(seen_key, user, { keep: 100_000 })
					}
				}
			}
		Ok(_) => {}
		Err(NotFound) => {}
		Err(BadValue(why)) => Log.warn!("auth: the users seen can't be read, and go", { error: why })
	}
}

## The settings an app's options make.
settings_of : Auth.Options -> Auth.Settings
settings_of = |options| {
	at: if (options.at.ends_with("/")) options.at.drop_suffix("/") else options.at,
	sign_in: options.sign_in,
	home: options.home,
	session_ms: options.session_ms.to_i64_wrap(),
	link_ms: options.link_ms.to_i64_wrap(),
	link_page: options.link_page,
	cookie: options.cookie,
	cookie_domain: "",
	refusal: options.refusal,
	providers: options.providers.map(|provider| { name: provider.name, label: provider.label }),
	two_factor: options.two_factor,
	code_page: options.code_page,
	issuer: options.issuer,
	apps: options.apps,
	seen_ms: options.seen_ms,
	password: options.password,
}

## What `link!` does: the link, or why not.
made_link! : Str, Str => Try(Str, [NotAnAddress, DbErr(Str)])
made_link! = |given, then| {
	settings = settings!()
	email = Rules.address(given)?
	token = Rules.token(Random.bytes!(32))
	AuthStore.link!({ id: Rules.hash(token), email: email, then: Rules.path(then, settings.home), expires: Time.now_millis!() + settings.link_ms })?
	page = if (settings.link_page.is_empty()) "${settings.at}/link" else settings.link_page
	Ok(Rules.url("${Env.public_url!()}${page}", [{ name: "token", value: token }]))
}

## What `two_factor_start!` does, its refusals errors (`?` stops at them).
start_two_factor! : Str, Str => Try({ secret : Str, uri : Str }, [AlreadyOn, NotOffered, DbErr(Str), BadRow(Str)])
start_two_factor! = |user, account| {
	settings = settings!()
	key = sealing_key!(settings).map_err(|_| NotOffered)?
	secret = Random.bytes!(20)
	sealed = AesGcm.seal!(key, Rules.sealed_plain(secret, user)).map_err(|_| NotOffered)?
	kept = Db.transaction!(|| AuthStore.pending!({ user: user, secret: Base64.url_encode(sealed), now: Time.now_millis!() }))?
	if kept == 0 {
		Err(AlreadyOn)
	} else {
		Ok({ secret: Totp.grouped(secret), uri: Totp.uri({ issuer: issuer!(settings), account: account, secret: secret }) })
	}
}

## What `two_factor_pending!` does.
pending_two_factor! : Str, Str => Try({ secret : Str, uri : Str }, [NotPending, DbErr(Str), BadRow(Str)])
pending_two_factor! = |user, account| {
	settings = settings!()
	match AuthStore.authenticator!(user)? {
		Found(row) if row.enabled_at == Null =>
			match opened!(settings, row.secret, user) {
				Ok(secret) => Ok({ secret: Totp.grouped(secret), uri: Totp.uri({ issuer: issuer!(settings), account: account, secret: secret }) })
				Err(Unopened) => Err(NotPending)
			}
		_ => Err(NotPending)
	}
}

## What `two_factor_confirm!` does.
confirm_two_factor! : Str, Str => Try(List(Str), [WrongCode, NotStarted, AlreadyOn, DbErr(Str), BadRow(Str)])
confirm_two_factor! = |user, code| {
	settings = settings!()
	now = Time.now_millis!()
	match AuthStore.authenticator!(user)? {
		Missing => Err(NotStarted)
		Found(row) =>
			match row.enabled_at {
				Some(_) => Err(AlreadyOn)
				Null => {
					secret = opened!(settings, row.secret, user).map_err(|_| NotStarted)?
					step = Totp.matching(secret, Rules.typed(code), Totp.step(now), 0).map_err(|_| WrongCode)?
					codes = recovery_codes!()
					enabled = Db.transaction!(
						|| {
							changed = AuthStore.enable!(user, now, step)?
							if changed == 1 {
								AuthStore.recovery_codes!(user, codes.map(|each| Rules.hash(Rules.typed(each))), now)?
							}
							Ok(changed)
						},
					)?
					if enabled == 1 {
						Log.info!("auth: two-factor sign-in turned on", { user: user })
						Ok(codes)
					} else {
						Err(AlreadyOn)
					}
				}
			}
	}
}

## What `two_factor_disable!` does.
disable_two_factor! : Str, Str => Try({}, [WrongCode, NotOn, TooManyTries, DbErr(Str), BadRow(Str)])
disable_two_factor! = |user, code| {
	_ = checked!(settings!(), user, code)?
	AuthStore.disable!(user)?
	Log.info!("auth: two-factor sign-in turned off", { user: user })
	Ok({})
}

## What `two_factor_regenerate!` does.
regenerate_two_factor! : Str, Str => Try(List(Str), [WrongCode, NotOn, TooManyTries, DbErr(Str), BadRow(Str)])
regenerate_two_factor! = |user, code| {
	_ = checked!(settings!(), user, code)?
	codes = recovery_codes!()
	AuthStore.recovery_codes!(user, codes.map(|each| Rules.hash(Rules.typed(each))), Time.now_millis!())?
	Log.info!("auth: recovery codes made anew", { user: user })
	Ok(codes)
}

## `answer!` for a request whose method is one of `methods` (GET takes HEAD too), else 405.
taking! : Server.Request, List(Server.Method), (() => Server.Response) => Server.Response
taking! = |request, methods, answer!| {
	asked = if (request.method == Head) Get else request.method
	if (methods.contains(asked)) answer!() else Endpoint.not_allowed(request, methods)
}

## The settings when the plugin isn't listed (or hasn't started): its options' defaults.
defaults : Auth.Settings
defaults = { at: "/auth", sign_in: "/sign-in", home: "/", session_ms: 30 * 86_400_000, link_ms: 15 * 60_000, link_page: "", cookie: "session", cookie_domain: "", refusal: "Sign in first.", providers: [], two_factor: Bool.False, code_page: "/sign-in/code", issuer: "", apps: [], seen_ms: 10_000, password: Password.default }

## Whom a session's row acts as at `now`: the user it impersonates, while that lasts; else its own.
acting : AuthStore.Row, I64 -> Str
acting = |row, now|
	match (row.acting_as, row.acting_until) {
		(Some(user), Some(until)) if until > now => user
		_ => row.user_id
	}

## `APP_SECRET`, from the environment; "" when it isn't set.
app_secret_from_env! : () => Str
app_secret_from_env! = || Env.var!("APP_SECRET") ?? ""

## The session cookie's domain unless the app gives its own (D-177): `AUTH_COOKIE_DOMAIN`, else ""
## (the host alone).
cookie_domain_from_env! : () => Str
cookie_domain_from_env! = || Env.var!("AUTH_COOKIE_DOMAIN") ?? ""

## Where the plugin's start keeps the app's secret, and each provider's client id and secret.
secret_kept : Str
secret_kept = "auth:secret"

credentials_kept : Str
credentials_kept = "auth:credentials"

## A provider's client id and secret, as the plugin's start found them.
Credentials : { name : Str, client_id : Str, client_secret : Str }

## The app's secret as the plugin's start found it; the environment's, without the plugin.
app_secret! : () => Str
app_secret! = ||
	match Plugin.kept!(secret_kept) {
		Ok(text) => text
		Err(NotFound) => app_secret_from_env!().trim()
	}

## Each provider's client id and secret, as the plugin's start found them.
credentials! : () => List(Credentials)
credentials! = ||
	match Plugin.kept!(credentials_kept) {
		Ok(text) => {
			parsed : Try(List(Credentials), _)
			parsed = Json.parse(text)
			parsed ?? []
		}
		Err(NotFound) => []
	}

## `provider`'s client id and secret: as the plugin's start found them, or (a provider it wasn't
## given, or without the plugin) as its functions answer now.
credentials_of! : Auth.Provider => Credentials
credentials_of! = |provider|
	match credentials!().find_first(|each| each.name == provider.name) {
		Ok(found) => found
		Err(_) => { name: provider.name, client_id: (provider.client_id!)().trim(), client_secret: (provider.client_secret!)().trim() }
	}

## The settings the plugin kept at start.
settings! : () => Auth.Settings
settings! = ||
	match Plugin.kept!("auth:settings") {
		Ok(text) => {
			parsed : Try(Auth.Settings, _)
			parsed = Json.parse(text)
			parsed ?? defaults
		}
		Err(NotFound) => defaults
	}

## `user`'s row made, with the identity's address, for an identity that signed in before the
## package kept users (the app's own id): `user` then; refused, as `user_for!` says, when there is
## no address to keep them by or it is another user's.
adopted! : Auth.Identity, Str, I64 => Try(Str, [NoAddress, AddressTaken, DbErr(Str), BadRow(Str), ..others])
adopted! = |identity, user, now|
	if identity.email.is_empty() {
		refused!(identity, NoAddress)
	} else if AuthStore.make_user!({ id: user, email: identity.email, now })? > 0 {
		Ok(user)
	} else {
		# Not made: another sign-in of theirs made the row just now, or the address is another user's.
		match AuthStore.user!(user)? {
			Found(_) => Ok(user)
			Missing => refused!(identity, AddressTaken)
		}
	}

## A sign-in `user_for!` keeps no user for, refused: why, on the log, as a warning (a provider that
## never gives an address refuses everyone), and its tag for the app's `admit!`.
refused! : Auth.Identity, [NoAddress, AddressTaken] => Try(Str, [NoAddress, AddressTaken, ..others])
refused! = |identity, refusal| {
	user =
		match identity.user {
			Known(id) => id
			New => ""
		}
	fields = { provider: identity.provider, subject: identity.subject, email: identity.email, user }
	match refusal {
		NoAddress => {
			Log.warn!("auth: a sign-in refused: the provider gave no verified address, and no user has a row for it", fields)
			Err(NoAddress)
		}
		AddressTaken => {
			Log.warn!("auth: a sign-in refused: its user has no row, and its address is another user's", fields)
			Err(AddressTaken)
		}
	}
}

## The id of the user with `address` (as kept), made at `now` if there is none: one statement makes
## it (two at once make one), then it is read back.
addressed! : Str, I64 => Try(Str, [DbErr(Str), BadRow(Str), ..others])
addressed! = |address, now| {
	_ = AuthStore.make_user!({ id: Uuid.v7(now, Random.bytes!(10)), email: address, now })?
	match AuthStore.user_by_email!(address)? {
		Found(row) => Ok(row.id)
		Missing => Err(DbErr("auth: the user made for an address isn't there"))
	}
}

user_of : AuthStore.UserRow -> Auth.User
user_of = |row| { id: row.id, email: row.email, created_ms: row.created_at, last_signed_in_ms: row.last_signed_in_at, last_seen_ms: row.last_seen_at }

## Whether the app is on HTTPS (its public URL), so its cookies are `Secure` and `__Host-`.
https! : () => Bool
https! = || Env.public_url!().starts_with("https://")

## A cookie's options: `Secure` on HTTPS, for `max_age_ms` (0: gone), HttpOnly, Lax, the whole site.
cookie_opts : Bool, I64 -> Server.CookieOpts
cookie_opts = |https, max_age_ms| { ..Server.cookie_defaults, secure: https, max_age_s: (max_age_ms // 1000).to_u64_wrap() }

## The session cookie's name (`Rules.session_cookie`): `__Host-` on HTTPS, `__Secure-` when it has
## a domain.
session_name : Auth.Settings, Bool -> Str
session_name = |settings, https| Rules.session_cookie(settings.cookie, settings.cookie_domain, https)

## The session cookie's options: a cookie's (`cookie_opts`), sent to `cookie_domain` and its
## subdomains when there is one.
session_opts : Auth.Settings, Bool, I64 -> Server.CookieOpts
session_opts = |settings, https, max_age_ms| { ..cookie_opts(https, max_age_ms), domain: settings.cookie_domain }

## `answer` with the session cookie holding `token`.
with_session : Server.Response, Auth.Settings, Bool, Str -> Server.Response
with_session = |answer, settings, https, token| Server.set_cookie(answer, session_name(settings, https), token, session_opts(settings, https, settings.session_ms))

## The request's path and query: where to come back to.
here : Server.Request -> Str
here = |request| if (request.query.is_empty()) request.path else "${request.path}?${request.query}"

## A session that couldn't be read is a signed-out request, and an error on the log.
unread! : Str => Try(Auth.Session, [SignedOut])
unread! = |why| {
	Log.error!("auth: a session couldn't be read", { error: why })
	Err(SignedOut)
}

## `answer`, and when the request's session is in its second half, the session kept for as long
## again: its row, and its cookie (unless the answer sets that cookie itself, as signing out does).
kept! : Server.Request, Auth.Session, Server.Response => Server.Response
kept! = |request, session, answer| {
	settings = settings!()
	marked!(session, settings)
	now = Time.now_millis!()
	https = https!()
	name = session_name(settings, https)
	sets = answer.headers.any(|header| header.name.with_ascii_lowercased() == "set-cookie" and header.value.starts_with("${name}="))
	if sets or !Rules.renew(session.expires_ms, now, settings.session_ms) {
		answer
	} else {
		# A session made short (a phone app's browser tab's, D-144) ends when it was to.
		match (Server.cookie(request, name), AuthStore.renew!(session.id, now + settings.session_ms, Rules.tab_ms)) {
			(Ok(token), Ok(renewed)) if renewed > 0 => with_session(answer, settings, https, token)
			(_, Err(DbErr(why))) => {
				Log.error!("auth: a session couldn't be kept longer", { error: why })
				answer
			}
			_ => answer
		}
	}
}

## Signing in as `who` (at `provider`), going on to `then`: `admit!` asked, in a transaction with
## the identity's row and the session's, and the session's cookie on the answer; or, for a user
## with two-factor sign-in on, a sign-in waiting for their code and the code page; or the sign-in
## page, with why not. A refusal commits too: what `admit!` wrote as it turned them away (a waiting
## list's row) stays.
signed_in! : Auth.Settings, (Auth.Identity => Try(Str, Str)), { provider : Str, subject : Str, email : Str, name : Str }, Str => Server.Response
signed_in! = |settings, admit!, who, then| {
	token = Rules.token(Random.bytes!(32))
	now = Time.now_millis!()
	started = Db.transaction!(
		|| {
			known = AuthStore.known!(who.provider, who.subject)?
			match admit!({ provider: who.provider, subject: who.subject, email: who.email, name: who.name, user: known, then: Rules.path(then, settings.home) }) {
				Ok(user) => {
					AuthStore.linked!({ provider: who.provider, subject: who.subject, user: user, email: who.email, now: now })?
					asks = if (settings.two_factor) AuthStore.two_factor_on!(user)? else Bool.False
					if asks {
						AuthStore.wait!({ id: Rules.hash(token), user: user, then: Rules.path(then, settings.home), now: now, expires: now + Rules.code_ms })?
						Ok(Waiting)
					} else {
						AuthStore.start!({ id: Rules.hash(token), user: user, now: now, expires: now + settings.session_ms, kind: SignIn })?
						Ok(Admitted)
					}
				}
				Err(why) => Ok(TurnedAway(why))
			}
		},
	)
	match started {
		Ok(Admitted) => with_session(Server.redirect(Rules.path(then, settings.home)), settings, https!(), token)
		Ok(Waiting) => {
			https = https!()
			Server.set_cookie(Server.redirect(Rules.onward(settings.code_page, Rules.path(then, settings.home))), session_name(settings, https), token, session_opts(settings, https, Rules.code_ms))
		}
		Ok(TurnedAway(why)) => Server.redirect(Rules.failed(settings.sign_in, { code: "refused", reason: why, email: who.email, then: then }))
		Err(DbErr(why)) => unavailable!(settings, why)
		Err(BadRow(why)) => unavailable!(settings, why)
	}
}

## A sign-in the database couldn't take: on the log, and the sign-in page says so.
unavailable! : Auth.Settings, Str => Server.Response
unavailable! = |settings, why| {
	Log.error!("auth: a sign-in failed", { error: why })
	Server.redirect(Rules.failed(settings.sign_in, { code: "unavailable", reason: "", email: "", then: "" }))
}

## `<at>/link`: a mailed link used (its token in the query, or a form's field, as a page that asks
## first posts it), signing in its address.
linked! : Auth.Settings, (Auth.Identity => Try(Str, Str)), Server.Request => Server.Response
linked! = |settings, admit!, request| {
	token = if (request.method == Post) Rules.query(Server.text_of(request), "token") else Rules.query(request.query, "token")
	if Rules.is_token(token) {
		match AuthStore.use_link!(Rules.hash(token), Time.now_millis!()) {
			Ok(Found(link)) => signed_in!(settings, admit!, { provider: "email", subject: link.email, email: link.email, name: "" }, link.return_to)
			Ok(Missing) => {
				# An expired link still has its row until the next sweep: where it was going.
				then =
					match AuthStore.return_to!(Rules.hash(token)) {
						Ok(Found(path)) => path
						_ => ""
					}
				Server.redirect(Rules.failed(settings.sign_in, { code: "link", reason: "", email: "", then: then }))
			}
			Err(DbErr(why)) => unavailable!(settings, why)
			Err(BadRow(why)) => unavailable!(settings, why)
		}
	} else {
		Server.redirect(Rules.failed(settings.sign_in, { code: "link", reason: "", email: "", then: "" }))
	}
}

## `<at>/password`: an address and its password from the app's sign-in form (`email`, `password`,
## `then`), signing in its user. A wrong one, an address with no password and an unknown address are
## one answer, after one check each (`Password.check!` against `""` takes as long as a real one).
passworded! : Auth.Settings, (Auth.Identity => Try(Str, Str)), Server.Request => Server.Response
passworded! = |settings, admit!, request| {
	body = Server.text_of(request)
	then = Rules.query(body, "then")
	given = Rules.query(body, "password")
	typed = Rules.query(body, "email")
	found =
		match Rules.address(typed) {
			Ok(email) => AuthStore.password_by_email!(email).map_ok(|row| (email, row))
			Err(NotAnAddress) => Ok((typed, Missing))
		}
	wrong = || Server.redirect(Rules.failed(settings.sign_in, { code: "password", reason: "", email: typed, then: then }))
	match found {
		Ok((email, Found(row))) =>
			match Password.check!(given, row.hash, settings.password) {
				Right => signed_in!(settings, admit!, { provider: "password", subject: row.user_id, email: email, name: "" }, then)
				Rehash => {
					match AuthStore.keep_password!({ user: row.user_id, hash: Password.hash!(given, settings.password), now: Time.now_millis!() }) {
						Ok(_) => {}
						Err(DbErr(why)) => Log.error!("auth: a password's new hash couldn't be kept", { user: row.user_id, error: why })
					}
					signed_in!(settings, admit!, { provider: "password", subject: row.user_id, email: email, name: "" }, then)
				}
				Wrong => wrong()
			}
		Ok((_, Missing)) => {
			_ = Password.check!(given, "", settings.password)
			wrong()
		}
		Err(DbErr(why)) => unavailable!(settings, why)
		Err(BadRow(why)) => unavailable!(settings, why)
	}
}

## `<at>/dev`: under `--dev`, any address posted (`email`, `then`) signs in, as a link would; else
## there is no such endpoint.
dev! : Auth.Settings, (Auth.Identity => Try(Str, Str)), Server.Request => Server.Response
dev! = |settings, admit!, request|
	if Env.dev!() {
		body = Server.text_of(request)
		then = Rules.query(body, "then")
		match Rules.address(Rules.query(body, "email")) {
			Ok(email) => signed_in!(settings, admit!, { provider: "email", subject: email, email: email, name: "" }, then)
			Err(NotAnAddress) => Server.redirect(Rules.failed(settings.sign_in, { code: "refused", reason: "That isn't an email address.", email: "", then: then }))
		}
	} else {
		Server.refused(404, "Not found")
	}

## `<at>/sign-out`: the session ended, its cookie gone, and on to `then` (a form's field), else home.
left! : Auth.Settings, Server.Request => Server.Response
left! = |settings, request| Auth.sign_out!(request, Server.redirect(Rules.path(Rules.query(Server.text_of(request), "then"), settings.home)))

## Where a provider sends the browser back to.
callback! : Auth.Settings, Auth.Provider => Str
callback! = |settings, provider| "${Env.public_url!()}${settings.at}/${provider.name}/callback"

## The state cookie's name.
state_cookie : Bool -> Str
state_cookie = |https| Rules.cookie("auth-state", https)

## The cookie a browser tab a phone app signs in through keeps its handoff in (D-144).
handoff_cookie : Bool -> Str
handoff_cookie = |https| Rules.cookie("auth-app", https)

## `<at>/app/transfer` (D-144): a ticket that signs a browser tab in as the request's user, for a
## minute, once; "" signed out; refused while an admin acts as someone (the tab would be signed in
## as them, with no end to it but its own).
transfer! : Server.Request => Server.Response
transfer! = |request|
	match Auth.session!(request) {
		Ok(session) if Auth.impersonating(session) => Server.refused(403, "An admin acting as someone signs no browser in as them.")
		Ok(session) => {
			token = Rules.token(Random.bytes!(32))
			match AuthStore.handoff!({ id: Rules.hash(token), kind: "transfer", user: Text(session.user), challenge: "", then: "", expires: Time.now_millis!() + Rules.ticket_ms }) {
				Ok({}) => ticketed(token)
				Err(DbErr(why)) => {
					Log.error!("auth: a phone app's ticket couldn't be kept", { error: why })
					Server.refused(503, "Try again in a minute.")
				}
			}
		}
		Err(SignedOut) => ticketed("")
	}

## A transfer ticket's answer: JSON, never kept by a cache.
ticketed : Str -> Server.Response
ticketed = |ticket| Server.response({ type: "application/json", headers: [{ name: "cache-control", value: "no-store" }], body: Text(Json.to_str({ ticket: ticket })) })

## `<at>/app/start` (D-144): the tab's first page. The app's `back` and `challenge` kept in the
## handoff's cookie, beside the session the browser had before (set aside: it is the browser's,
## never the app's); a transfer ticket's user signed in for `Rules.tab_ms`; on to `then`.
tab! : Auth.Settings, Server.Request => Server.Response
tab! = |settings, request| {
	challenge = Rules.query(request.query, "challenge")
	back = Rules.query(request.query, "back")
	ticket = Rules.query(request.query, "ticket")
	then = Rules.path(Rules.query(request.query, "then"), settings.home)
	if !settings.apps.contains(back) {
		Server.refused(400, "This site sends no sign-in back to that app.")
	} else if !Rules.is_challenge(challenge) {
		Server.refused(400, "That isn't a sign-in from an app.")
	} else if !ticket.is_empty() and !(Server.header(request, "referer") ?? "").starts_with("android-app://") {
		# A transfer ticket signs this browser in: only in a tab an app opened (the browser says which,
		# `android-app://<package>`, which no web page can send), never by a page's link or redirect,
		# which could sign someone's browser in as whoever made the ticket (and connect their account
		# to them).
		Server.refused(403, "Open this from the app.")
	} else {
		https = https!()
		name = session_name(settings, https)
		kept =
			match Server.cookie(request, name) {
				Ok(token) if Rules.is_token(token) => token
				_ => ""
			}
		away = Server.set_cookie(Server.redirect(then), handoff_cookie(https), Rules.handoff_value({ challenge: challenge, back: back, kept: kept }), cookie_opts(https, Rules.tab_ms))
		if ticket.is_empty() {
			away
		} else {
			now = Time.now_millis!()
			taken = if (Rules.is_token(ticket)) AuthStore.take_handoff!(Rules.hash(ticket), "transfer", now) else Ok(Missing)
			match taken {
				Ok(Found(row)) =>
					match row.user_id {
						Some(user) => {
							fresh = Rules.token(Random.bytes!(32))
							match AuthStore.start!({ id: Rules.hash(fresh), user: user, now: now, expires: now + Rules.tab_ms, kind: Tab }) {
								Ok({}) => Server.set_cookie(away, name, fresh, session_opts(settings, https, Rules.tab_ms))
								Err(DbErr(why)) => unavailable!(settings, why)
							}
						}
						Null => Server.refused(410, "This sign-in from the app has expired. Go back to the app and try again.")
					}
				Ok(Missing) => Server.refused(410, "This sign-in from the app has expired. Go back to the app and try again.")
				Err(DbErr(why)) | Err(BadRow(why)) => unavailable!(settings, why)
			}
		}
	}
}

## A page asked for in a tab holding a handoff (D-144, `back_to_app`): back to the app with a
## ticket, unless the tab's sign-in waits for its code (the code page is shown), or the cookie isn't
## a handoff to one of `apps` (dropped, the page shown).
bounced! : Auth.Settings, Server.Request, Str, Server.Response => Server.Response
bounced! = |settings, request, value, answer| {
	https = https!()
	dropped = |response| Server.clear_cookie(response, handoff_cookie(https), cookie_opts(https, 0))
	match Rules.handoff_of(value) {
		Ok(handoff) if settings.apps.contains(handoff.back) =>
			if settings.two_factor and Auth.waiting!(request).is_ok() {
				answer
			} else {
				name = session_name(settings, https)
				now = Time.now_millis!()
				current =
					match Server.cookie(request, name) {
						Ok(token) if Rules.is_token(token) => token
						_ => ""
					}
				# Whoever the tab signed in as since it opened (at a provider, by a transfer ticket):
				# never the session the browser had before, which stays the browser's.
				changed = !current.is_empty() and current != handoff.kept
				user : Db.Value
				user =
					if changed {
						match AuthStore.find!(Rules.hash(current), now) {
							Ok(Found(row)) => Text(row.user_id)
							_ => Null
						}
					} else {
						Null
					}
				ticket = Rules.token(Random.bytes!(32))
				match AuthStore.handoff!({ id: Rules.hash(ticket), kind: "return", user: user, challenge: handoff.challenge, then: here(request), expires: now + Rules.ticket_ms }) {
					Ok({}) => {
						if changed {
							match AuthStore.end!(Rules.hash(current)) {
								Ok(_) => {}
								Err(DbErr(why)) => Log.error!("auth: a browser tab's session couldn't be ended", { error: why })
							}
						}
						to_app = dropped(Server.redirect(Rules.url(handoff.back, [{ name: "ticket", value: ticket }])))
						if changed {
							restored!(to_app, settings, https, handoff.kept, now)
						} else {
							to_app
						}
					}
					Err(DbErr(why)) => {
						Log.error!("auth: a phone app's ticket couldn't be kept", { error: why })
						dropped(answer)
					}
				}
			}
		_ => dropped(answer)
	}
}

## `answer` with the session cookie the browser had before its tab opened (`kept`), while that
## session lasts; else without one.
restored! : Server.Response, Auth.Settings, Bool, Str, I64 => Server.Response
restored! = |answer, settings, https, kept, now| {
	name = session_name(settings, https)
	gone = Server.clear_cookie(answer, name, session_opts(settings, https, 0))
	if kept.is_empty() {
		gone
	} else {
		match AuthStore.find!(Rules.hash(kept), now) {
			Ok(Found(row)) => Server.set_cookie(answer, name, kept, session_opts(settings, https, row.expires_at - now))
			_ => gone
		}
	}
}

## `<at>/app/exchange` (D-144): the app's ticket used (once, within a minute, with the verifier of
## the challenge it is bound to), and the app signed in as whoever its tab signed in as, on to the
## page the tab came back to; else the sign-in page, `?error=app`.
exchange! : Auth.Settings, Server.Request => Server.Response
exchange! = |settings, request| {
	body = Server.text_of(request)
	ticket = Rules.query(body, "ticket")
	failed = Server.redirect(Rules.failed(settings.sign_in, { code: "app", reason: "", email: "", then: "" }))
	taken = if (Rules.is_token(ticket)) AuthStore.take_handoff!(Rules.hash(ticket), "return", Time.now_millis!()) else Ok(Missing)
	match taken {
		Ok(Found(row)) if Rules.verified(row.challenge, Rules.query(body, "verifier")) => {
			then = Rules.path(row.return_to, settings.home)
			match row.user_id {
				Some(user) => handed!(settings, request, user, then)
				Null => Server.redirect(then)
			}
		}
		Ok(Found(_)) => {
			# Used up all the same: a ticket that went astray is no good to whoever has it.
			Log.warn!("auth: a phone app's ticket came without its verifier", { path: request.path })
			failed
		}
		Ok(Missing) => failed
		Err(DbErr(why)) | Err(BadRow(why)) => unavailable!(settings, why)
	}
}

## The app signed in as `user`, whom its tab signed in as (D-144): its own session (if any) ended
## and a new one started, in one transaction, on to `then`. Two-factor sign-in was the tab's.
handed! : Auth.Settings, Server.Request, Str, Str => Server.Response
handed! = |settings, request, user, then| {
	https = https!()
	name = session_name(settings, https)
	token = Rules.token(Random.bytes!(32))
	now = Time.now_millis!()
	started = Db.transaction!(
		|| {
			match Server.cookie(request, name) {
				Ok(old) if Rules.is_token(old) => {
					_ = AuthStore.end!(Rules.hash(old))?
					{}
				}
				_ => {}
			}
			AuthStore.start!({ id: Rules.hash(token), user: user, now: now, expires: now + settings.session_ms, kind: SignIn })
		},
	)
	match started {
		Ok({}) => {
			Log.info!("auth: a phone app signed in through a browser tab", { user: user })
			with_session(Server.redirect(then), settings, https, token)
		}
		Err(DbErr(why)) => unavailable!(settings, why)
	}
}

## The cookie a phone keeps the nonce of its ID token's sign-in in (D-150).
nonce_cookie : Bool -> Str
nonce_cookie = |https| Rules.cookie("auth-nonce", https)

## Where the server keeps a nonce it gave a phone (its hash), until it is used or five minutes
## pass.
nonce_key : Str -> Str
nonce_key = |nonce| "auth:nonce:${Rules.hash(nonce)}"

## How long a nonce is good for: five minutes, for a phone's account sheet and the person at it.
nonce_ms : I64
nonce_ms = 300_000

## A provider a phone may sign in at with an ID token (D-150): one of `providers` called `name`,
## an OpenID Connect one with a `keys_url`, its issuers and the app's client id there (set).
native! : List(Auth.Provider), Str => Try({ provider : Auth.Provider, issuers : List(Str), client_id : Str }, [NotFound])
native! = |providers, name|
	match providers.find_first(|provider| provider.name == name) {
		Ok(provider) =>
			match provider.flow {
				Oidc(issuers) if !provider.keys_url.is_empty() => {
					client_id = credentials_of!(provider).client_id
					if (client_id.is_empty()) Err(NotFound) else Ok({ provider: provider, issuers: issuers, client_id: client_id })
				}
				_ => Err(NotFound)
			}
		Err(_) => Err(NotFound)
	}

## `<at>/app/nonce` (D-150): the client id a phone's account sheet asks the provider for a token
## for, and a nonce the token must carry: kept (its hash) for five minutes, and in the phone's
## cookie, so a token is taken once, and only from the phone that asked.
nonced! : List(Auth.Provider), Server.Request => Server.Response
nonced! = |providers, request|
	match native!(providers, Rules.query(Server.text_of(request), "provider")) {
		Ok(found) => {
			nonce = Rules.token(Random.bytes!(32))
			Kv.set!(nonce_key(nonce), found.provider.name, { ttl_ms: nonce_ms.to_u64_wrap() })
			https = https!()
			answer = Server.response({ type: "application/json", headers: [{ name: "cache-control", value: "no-store" }], body: Text(Json.to_str({ client_id: found.client_id, nonce: nonce })) })
			Server.set_cookie(answer, nonce_cookie(https), nonce, cookie_opts(https, nonce_ms))
		}
		Err(NotFound) => Server.refused(404, "Not found")
	}

## `<at>/app/id-token` (D-150): a phone's ID token from a provider's account sheet, checked (the
## provider's signature, the claims, the phone's nonce, used up), then signed in as a provider's
## callback signs in; else the sign-in page saying why. The nonce's cookie goes, whatever happens.
id_token! : Auth.Settings, List(Auth.Provider), (Auth.Identity => Try(Str, Str)), Server.Request => Server.Response
id_token! = |settings, providers, admit!, request| {
	body = Server.text_of(request)
	then = Rules.query(body, "then")
	https = https!()
	name = nonce_cookie(https)
	answer =
		match native!(providers, Rules.query(body, "provider")) {
			Ok(found) => {
				nonce = Server.cookie(request, name) ?? ""
				match token_of!(found, Rules.query(body, "credential"), nonce) {
					Ok(who) => signed_in!(settings, admit!, { provider: found.provider.name, subject: who.subject, email: who.email, name: who.name }, then)
					Err(why) => {
						Log.warn!("auth: a phone's ID token was refused", { provider: found.provider.name, error: why })
						Server.redirect(Rules.failed(settings.sign_in, { code: "provider", reason: why, email: "", then: then }))
					}
				}
			}
			Err(NotFound) => Server.refused(404, "Not found")
		}
	Server.clear_cookie(answer, name, cookie_opts(https, 0))
}

## Who an ID token says signed in at `found`'s provider: signed by its key (`keys_url`), its claims
## right for this app and `nonce` (the phone's cookie's), and that nonce used up, once.
token_of! : { provider : Auth.Provider, issuers : List(Str), client_id : Str }, Str, Str => Try(Rules.Who, Str)
token_of! = |found, credential, nonce| {
	if nonce.is_empty() {
		return Err("the sign-in took too long, or wasn't started on this phone")
	}
	keys = signing_keys!(found.provider.keys_url, Bool.False)?
	claims =
		match Jwt.verify_rs256(credential, keys) {
			Err(UnknownKey) => Jwt.verify_rs256(credential, signing_keys!(found.provider.keys_url, Bool.True)?)
			checked => checked
		}
	match claims {
		Ok(_) => {}
		Err(BadJwt) => return Err("that isn't an ID token")
		Err(NotRs256) => return Err("the ID token isn't signed as ${found.provider.label} signs")
		Err(UnknownKey) => return Err("the ID token is signed by a key ${found.provider.label} doesn't have")
		Err(BadSignature) => return Err("the ID token's signature isn't ${found.provider.label}'s")
	}
	who = Rules.claims(credential, { issuers: found.issuers, client_id: found.client_id, nonce: nonce, now_s: Time.now_millis!() // 1000 })?
	taken : Try(Str, _)
	taken = Kv.take!(nonce_key(nonce))
	match taken {
		Ok(provider) if provider == found.provider.name => Ok(who)
		_ => Err("the ID token's nonce has been used, or has expired")
	}
}

## The keys at `url` (a JSON Web Key Set, D-150): kept in the server's Kv for as long as their
## answer's `cache-control` says (`Rules.max_age`), so a sign-in doesn't fetch them. `again`, for a
## token signed by a key the set didn't have (the provider changed keys), fetches them anew, at
## most once a minute (a token naming a key nobody has can't make the server fetch at every
## request).
signing_keys! : Str, Bool => Try(List(Jwt.Key), Str)
signing_keys! = |url, again| {
	key = "auth:keys:${url}"
	kept : Try({ text : Str }, _)
	kept = Kv.get!(key)
	anew = if (again) Kv.add!("auth:keys-again:${url}", Bool.True, { ttl_ms: 60_000 }).is_ok() else Bool.False
	match kept {
		Ok(set) if !anew => Jwt.keys(set.text).map_err(|_| "the provider's keys can't be read")
		_ => {
			answer = Http.fetch!(url, { headers: [{ name: "accept", value: "application/json" }], timeout_ms: 15_000 }).map_err(unreached)?
			if !answer.ok {
				return Err("the provider's keys couldn't be fetched: ${answer.status.to_str()}")
			}
			text = answer.text()
			keys = Jwt.keys(text).map_err(|_| "the provider's keys can't be read")?
			Kv.set!(key, { text: text }, { ttl_ms: Rules.max_age(answer.header("cache-control") ?? "") })
			Ok(keys)
		}
	}
}

## `<at>/<provider>`: off to the provider, with a state, PKCE's verifier and a nonce kept in a
## cookie for ten minutes, and where to come back to (`then`).
away! : Auth.Settings, Auth.Provider, Server.Request => Server.Response
away! = |settings, provider, request| {
	then = Rules.path(Rules.query(request.query, "then"), settings.home)
	client_id = credentials_of!(provider).client_id
	if client_id.is_empty() {
		Server.redirect(Rules.failed(settings.sign_in, { code: "provider", reason: "Signing in with ${provider.label} isn't set up: it has no client id.", email: "", then: then }))
	} else {
		https = https!()
		state = Rules.token(Random.bytes!(32))
		verifier = Rules.token(Random.bytes!(32))
		nonce = Rules.token(Random.bytes!(32))
		kept = Rules.state_value({ provider: provider.name, state: state, verifier: verifier, nonce: nonce, then: then })
		url = Rules.authorize({ authorize_url: provider.authorize_url, client_id: client_id, redirect_uri: callback!(settings, provider), scopes: provider.scopes, state: state, verifier: verifier, nonce: nonce, params: provider.params })
		Server.set_cookie(Server.redirect(url), state_cookie(https), kept, cookie_opts(https, 600_000))
	}
}

## `<at>/<provider>/callback`: back from the provider. The state it brings must be the one the
## browser kept (else `?error=state`); its code is traded for who signed in, who is then signed in.
## The state cookie goes, whatever happens.
back! : Auth.Settings, (Auth.Identity => Try(Str, Str)), Auth.Provider, Server.Request => Server.Response
back! = |settings, admit!, provider, request| {
	https = https!()
	name = state_cookie(https)
	kept =
		match Server.cookie(request, name) {
			Ok(value) => Rules.state_of(value)
			Err(Missing) => Err(BadState)
		}
	answer =
		match kept {
			Ok(state) if state.provider == provider.name and Rules.same_state(state.state, Rules.query(request.query, "state")) => {
				refused = Rules.query(request.query, "error")
				if !refused.is_empty() {
					described = Rules.query(request.query, "error_description")
					Server.redirect(Rules.failed(settings.sign_in, { code: "provider", reason: if (described.is_empty()) refused else described, email: "", then: state.then }))
				} else {
					match who!(settings, provider, Rules.query(request.query, "code"), state) {
						Ok(who) => signed_in!(settings, admit!, { provider: provider.name, subject: who.subject, email: who.email, name: who.name }, state.then)
						Err(why) => {
							Log.warn!("auth: a sign-in at a provider failed", { provider: provider.name, error: why })
							Server.redirect(Rules.failed(settings.sign_in, { code: "provider", reason: why, email: "", then: state.then }))
						}
					}
				}
			}
			_ => Server.redirect(Rules.failed(settings.sign_in, { code: "state", reason: "", email: "", then: "" }))
		}
	Server.clear_cookie(answer, name, cookie_opts(https, 0))
}

## Who signed in at `provider`: its code traded (with PKCE's verifier) at its token endpoint, then
## the ID token read, or GitHub's API asked.
who! : Auth.Settings, Auth.Provider, Str, Rules.State => Try(Rules.Who, Str)
who! = |settings, provider, code, state| {
	found = credentials_of!(provider)
	client_id = found.client_id
	secret = found.client_secret
	traded = Http.fetch!(
		provider.token_url,
		{
			method: Post,
			headers: [{ name: "accept", value: "application/json" }],
			body: Http.form([{ name: "grant_type", value: "authorization_code" }, { name: "code", value: code }, { name: "redirect_uri", value: callback!(settings, provider) }, { name: "client_id", value: client_id }, { name: "client_secret", value: secret }, { name: "code_verifier", value: state.verifier }]),
			timeout_ms: 15_000,
		},
	)
	answer = traded.map_err(unreached)?
	tokens = Rules.tokens(answer.text())?
	match provider.flow {
		Oidc(issuers) => Rules.claims(tokens.id, { issuers: issuers, client_id: client_id, nonce: state.nonce, now_s: Time.now_millis!() // 1000 })
		GitHub(api) => {
			headers = [{ name: "authorization", value: "Bearer ${tokens.access}" }, { name: "accept", value: "application/vnd.github+json" }, { name: "user-agent", value: "roc-solid-auth" }]
			user = Http.fetch!("${api}/user", { headers: headers, timeout_ms: 15_000 }).map_err(unreached)?
			emails = Http.fetch!("${api}/user/emails", { headers: headers, timeout_ms: 15_000 }).map_err(unreached)?
			if user.ok {
				Rules.github(user.text(), if (emails.ok) emails.text() else "[]")
			} else {
				Err("${provider.label} wouldn't say who signed in: ${user.status.to_str()}")
			}
		}
	}
}

## Why a provider couldn't be asked.
unreached : [HttpErr(Str), TimedOut, TooLarge] -> Str
unreached = |problem|
	match problem {
		HttpErr(why) => "the provider couldn't be reached: ${why}"
		TimedOut => "the provider didn't answer in time"
		TooLarge => "the provider's answer was too large"
	}

## `<at>/code`: a sign-in's second factor, posted from the app's code page (`code`, and `then`):
## the code from the user's authenticator app, or one of their recovery codes. Right: the sign-in
## becomes a session, on to `then` (else where it was going). Wrong: back to the code page saying
## so, but the fifth wrong code ends the sign-in (`attempts`). Once the user has given ten wrong
## codes in a row, across sign-ins, their codes are refused unread for a quarter of an hour after
## the last (`Rules.locked`): a code sent then ends the sign-in, the sign-in page saying to wait
## (`locked`). No sign-in waiting (it took over ten minutes, or the browser has none): the sign-in
## page says so.
coded! : Auth.Settings, Server.Request => Server.Response
coded! = |settings, request| {
	body = Server.text_of(request)
	asked = Rules.query(body, "then")
	timed_out = Server.redirect(Rules.failed(settings.sign_in, { code: "timeout", reason: "", email: "", then: asked }))
	match Server.cookie(request, session_name(settings, https!())) {
		Ok(token) if Rules.is_token(token) =>
			match AuthStore.waiting!(Rules.hash(token), Time.now_millis!()) {
				Ok(Found(row)) => {
					then = Rules.path(if (asked.is_empty()) row.return_to else asked, settings.home)
					match checked!(settings, row.user_id, Rules.query(body, "code")) {
						Ok(how) => finished!(settings, token, row.user_id, how, then)
						Err(WrongCode) | Err(NotOn) => wrong!(settings, token, row.user_id, then)
						Err(TooManyTries) => ended!(settings, token, row.user_id, "locked", then)
						Err(DbErr(why)) | Err(BadRow(why)) => unavailable!(settings, why)
					}
				}
				Ok(Missing) => timed_out
				Err(DbErr(why)) | Err(BadRow(why)) => unavailable!(settings, why)
			}
		_ => timed_out
	}
}

## A right code: the sign-in waiting by `token` taken and a session started in its place, under a
## new token, so the one the browser held while it waited signs no one in; on to `then`.
finished! : Auth.Settings, Str, Str, [Code, Recovery], Str => Server.Response
finished! = |settings, token, user, how, then| {
	fresh = Rules.token(Random.bytes!(32))
	now = Time.now_millis!()
	started = Db.transaction!(
		|| {
			match AuthStore.done_waiting!(Rules.hash(token))? {
				Found(row) => {
					AuthStore.start!({ id: Rules.hash(fresh), user: row.user_id, now: now, expires: now + settings.session_ms, kind: SignIn })?
					Ok(Started)
				}
				Missing => Ok(Gone)
			}
		},
	)
	match started {
		Ok(Started) => {
			if how == Recovery {
				Log.info!("auth: signed in with a recovery code", { user: user })
			}
			with_session(Server.redirect(then), settings, https!(), fresh)
		}
		Ok(Gone) => Server.redirect(Rules.failed(settings.sign_in, { code: "timeout", reason: "", email: "", then: then }))
		Err(DbErr(why)) | Err(BadRow(why)) => unavailable!(settings, why)
	}
}

## A wrong code for the sign-in waiting by `token`: back to the code page, saying so; the fifth,
## the sign-in ended (its cookie too), and the sign-in page saying why.
wrong! : Auth.Settings, Str, Str, Str => Server.Response
wrong! = |settings, token, user, then|
	match AuthStore.missed!(Rules.hash(token)) {
		Ok(attempts) if attempts < Rules.code_tries => Server.redirect(Rules.failed(settings.code_page, { code: "code", reason: "", email: "", then: then }))
		Ok(_) => ended!(settings, token, user, "attempts", then)
		Err(DbErr(why)) | Err(BadRow(why)) => unavailable!(settings, why)
	}

## The sign-in waiting by `token` ended (its cookie cleared), and the sign-in page saying why
## (`code`: `attempts`, too many wrong codes for it; `locked`, too many in a row for the user).
ended! : Auth.Settings, Str, Str, Str, Str => Server.Response
ended! = |settings, token, user, code, then| {
	match AuthStore.end_waiting!(Rules.hash(token)) {
		Ok(_) => {}
		Err(DbErr(why)) => Log.error!("auth: a sign-in waiting for its code couldn't be ended", { error: why })
	}
	Log.warn!("auth: a sign-in ended after too many wrong codes", { user: user, why: code })
	https = https!()
	Server.clear_cookie(Server.redirect(Rules.failed(settings.sign_in, { code: code, reason: "", email: "", then: then })), session_name(settings, https), session_opts(settings, https, 0))
}

## Whether `given` is `user`'s code now (taken, so it works once) or one of their unused recovery
## codes (used up): which it was. `NotOn` when their two-factor sign-in isn't on; `TooManyTries`,
## without looking at it, when they have given `Rules.lock_tries` wrong codes in a row, the last
## less than `Rules.code_lock_ms` ago (`Rules.locked`). Each code is counted as wrong before it is
## looked at, and the count set back to 0 when it is right, so codes sent at once can't get past
## the count: one of two read at once is `WrongCode`.
checked! : Auth.Settings, Str, Str => Try([Code, Recovery], [WrongCode, NotOn, TooManyTries, DbErr(Str), BadRow(Str), ..others])
checked! = |settings, user, given| {
	now = Time.now_millis!()
	match AuthStore.authenticator!(user)? {
		Missing => Err(NotOn)
		Found(row) =>
			match row.enabled_at {
				Null => Err(NotOn)
				Some(_) =>
					if Rules.locked(row.misses, row.missed_at, now) {
						Err(TooManyTries)
					} else if AuthStore.tried_code!(user, row.misses, now)? == 0 {
						Err(WrongCode)
					} else {
						how = matched!(settings, user, row, Rules.typed(given), now)?
						_ = AuthStore.right_code!(user)?
						Ok(how)
					}
			}
	}
}

## Whether `typed` is the code `user`'s authenticator (`row`, on) shows at `now`, taken so it works
## once, or one of their unused recovery codes, used up.
matched! : Auth.Settings, Str, AuthStore.Authenticator, Str, I64 => Try([Code, Recovery], [WrongCode, DbErr(Str), ..others])
matched! = |settings, user, row, typed, now|
	if Totp.is_code(typed) {
		match opened!(settings, row.secret, user) {
			Ok(secret) =>
				match Totp.matching(secret, typed, Totp.step(now), row.last_step) {
					Ok(step) => if (AuthStore.used_step!(user, step)? == 1) Ok(Code) else Err(WrongCode)
					Err(NoMatch) => Err(WrongCode)
				}
			Err(Unopened) => Err(WrongCode)
		}
	} else if Rules.is_recovery(typed) {
		if (AuthStore.use_recovery!(user, Rules.hash(typed))? == 1) Ok(Recovery) else Err(WrongCode)
	} else {
		Err(WrongCode)
	}

## The secret `user`'s authenticator row keeps sealed. `Unopened` (on the log) when the app's
## secret has changed since it was sealed, or the row isn't theirs.
opened! : Auth.Settings, Str, Str => Try(List(U8), [Unopened])
opened! = |settings, sealed, user|
	match (sealing_key!(settings), Base64.url_decode(sealed)) {
		(Ok(key), Ok(bytes)) =>
			match AesGcm.open!(key, bytes).map_ok(|plain| Rules.secret_of(plain, user)) {
				Ok(Ok(secret)) => Ok(secret)
				_ => {
					Log.error!("auth: an authenticator's secret couldn't be opened: was the app's secret changed?", { user: user })
					Err(Unopened)
				}
			}
		_ => Err(Unopened)
	}

## The key that seals authenticators' secrets, derived from the app's secret (`app_secret!`), or under
## `--dev` without one, from a development secret; or why there is none.
sealing_key! : Auth.Settings => Try(List(U8), Str)
sealing_key! = |settings|
	if !settings.two_factor {
		Err("auth: two-factor sign-in isn't on (the plugin's `two_factor` option)")
	} else {
		given = app_secret!()
		if given.to_utf8().len() >= 32 {
			Ok(Rules.sealing_key(given))
		} else if !given.is_empty() {
			Err("auth: APP_SECRET is too short for two-factor sign-in: give it 32 characters or more (openssl rand -hex 32)")
		} else if Env.dev!() {
			Ok(Rules.sealing_key(Rules.dev_secret))
		} else {
			Err("auth: two-factor sign-in needs APP_SECRET (or the plugin's app_secret!), a secret of 32 characters or more (openssl rand -hex 32), which seals each authenticator's secret")
		}
	}

## The name authenticator apps show: the plugin's `issuer`, else the public URL's host.
issuer! : Auth.Settings => Str
issuer! = |settings|
	if settings.issuer.is_empty() {
		url = Env.public_url!()
		match url.split_first("://") {
			Ok({ after, .. }) => after
			Err(_) => url
		}
	} else {
		settings.issuer
	}

## Ten new recovery codes.
recovery_codes! : () => List(Str)
recovery_codes! = || {
	var $codes = []
	while $codes.len() < 10 {
		$codes = $codes.append(Rules.recovery_code(Random.bytes!(10)))
	}
	$codes
}
