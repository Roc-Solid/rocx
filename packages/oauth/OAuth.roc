import pf.Db
import pf.Endpoint
import pf.Env
import pf.Http
import pf.Plugin
import pf.Random
import pf.Server
import pf.Time
import crypto.Uuid
import OAuthStore
import Rules
import Url
import "migrations/0001_oauth.sql" as table : Str

## An app as its own OAuth 2.1 authorization server (D-257), as MCP's authorization asks of a
## server: the clients that act for its people (an AI app calling its MCP server, a tool calling its
## API) send them here to approve them, and call the app with the access tokens they get.
##
## - Discovery: the server's metadata (RFC 8414, `metadata_route!`), which the protected
##   resource's metadata (RFC 9728) points to: packages/mcp's `Bearer.metadata`.
## - Clients are known by their metadata documents (a Client ID Metadata Document: the client_id
##   is the https URL of a JSON document naming the client and its redirect URIs, read as it asks),
##   or, when the app takes them (`registration: Open(path)`), by registering (RFC 7591,
##   `register_route!`). Public clients only: no secrets, PKCE (S256) for everyone.
## - A person approves a client on the app's own consent page, which `asked!` checks the request
##   for, and `approve!` or `declined` answers: for themselves, and for what of theirs the app
##   says (`tenant`: an organization, a project, or `""`).
## - The token endpoint (`token_route!`) trades a code for tokens, and a refresh token for new
##   ones (rotated: one used twice revokes its grant), asking the app each time whether the person
##   still may (`allowed!`). Access tokens last an hour, refresh tokens 30 days, both bound to the
##   resource (RFC 8707) and kept as their SHA-256 only.
## - `check!` says whose grant an access token is; `grants!`, `revoke!` and `forget!` are for a page
##   that lists them, and for a person or a tenant deleted.
##
## ```roc
## plugins: [OAuth.plugin({ resource: "/mcp", registration: Open("/oauth/register") })]
## ```
##
## Its endpoints are the app's routes (D-116), each calling its handler:
##
## ```roc
## # routes/.well-known/oauth-authorization-server/+server.roc
## respond! = |{ request, .. }| OAuth.metadata_route!(request)
## # routes/oauth/token/+server.roc
## respond! = |{ request, .. }| OAuth.token_route!(request, { allowed!: Accounts.may_connect! })
## # routes/oauth/register/+server.roc, with `registration: Open("/oauth/register")`
## respond! = |{ request, .. }| OAuth.register_route!(request)
## ```
OAuth := [].{

	## The plugin's options:
	##
	## - `resource`: the path of what the tokens are for (`/mcp`), on the issuer: the one resource
	##   tokens are issued for (RFC 8707).
	## - `authorize`: the path of the app's consent page, `/oauth/authorize` by default.
	## - `token`: the path of the token endpoint's route, `/oauth/token` by default.
	## - `registration`: `Closed` (the default): clients are known by their metadata documents
	##   alone. `Open(path)`: clients may register too (RFC 7591), at `path`, which the metadata
	##   names; for clients that can't use a metadata document yet (MCP's 2026-07-28 revision keeps
	##   registration for them, deprecated).
	## - `access_ms`: how long an access token lasts, an hour by default.
	## - `refresh_ms`: how long a refresh token lasts, 30 days by default; a grant whose refresh
	##   tokens have all expired is forgotten, and so is a registered client nobody has approved for
	##   as long, which holds no grant.
	## - `issuer!`: the server's origin, read once as the server starts: the app's public URL
	##   (`Env.public_url!`, `--public-url` or `PUBLIC_URL`) unless the app gives a function of its
	##   own. It must be https, but under `--dev` or on this machine.
	Options := {
		resource : Str,
		authorize : Str ?? "/oauth/authorize",
		token : Str ?? "/oauth/token",
		registration : [Closed, Open(Str)] ?? Closed,
		access_ms : U64 ?? 3_600_000,
		refresh_ms : U64 ?? 2_592_000_000,
		issuer! : (() => Str) ?? issuer_from_env!,
	}

	## What the plugin keeps for its handlers (`Plugin.keep!`): the issuer, the resource's URL, the
	## paths of the consent page, the token endpoint and the registration endpoint (`""`: closed),
	## and how long tokens last.
	Settings : { issuer : Str, resource : Str, authorize : Str, token : Str, register : Str, access_ms : I64, refresh_ms : I64 }

	## The plugin: its tables (`oauth/0001_oauth`, the same on SQLite and on Postgres) and its
	## settings, kept as the server starts, which stops it when the issuer or a path isn't one.
	## No routes (D-116): the app's route files call its handlers. It needs a database.
	plugin : OAuth.Options -> Plugin.Value(context)
	plugin = |options| {
		given_issuer! = options.issuer!
		paths = {
			resource: options.resource,
			authorize: options.authorize,
			token: options.token,
			register: match options.registration {
				Open(path) => path
				Closed => ""
			},
			access_ms: options.access_ms.to_i64_wrap(),
			refresh_ms: options.refresh_ms.to_i64_wrap(),
		}
		{
			name: "oauth",
			migrations: [{ name: "0001_oauth", sql: table }],
			starts: [
				|_context| {
					issuer = given_issuer!().trim().drop_suffix("/")
					match issuer_refusal(issuer, Env.dev!()) {
						Some(why) => return Err("oauth: the issuer (the public URL, or the plugin's issuer!) is \"${issuer}\": ${why}")
						None => {}
					}
					named = [("resource", paths.resource), ("authorize", paths.authorize), ("token", paths.token)].concat(if (paths.register.is_empty()) [] else [("registration", paths.register)])
					match named.find_first(|(_, path)| !is_path(path)) {
						Ok((name, path)) => return Err("oauth: the ${name} path is \"${path}\": give a path of the app's, such as /oauth/${name}.")
						Err(_) => {}
					}
					settings : OAuth.Settings
					settings = { issuer, resource: "${issuer}${paths.resource}", authorize: paths.authorize, token: paths.token, register: paths.register, access_ms: paths.access_ms, refresh_ms: paths.refresh_ms }
					Plugin.keep!(kept, Json.to_str(settings))
					Ok({})
				},
			],
			needs: [Database],
		}
	}

	## The settings the plugin kept as the server started; without the plugin, its defaults, which
	## issue nothing (the public URL as the issuer, and no resource).
	settings! : () => OAuth.Settings
	settings! = ||
		match Plugin.kept!(kept) {
			Ok(text) => {
				parsed : Try(OAuth.Settings, _)
				parsed = Json.parse(text)
				parsed ?? defaults!()
			}
			Err(NotFound) => defaults!()
		}

	# ---- The handlers (D-116) ----

	## The server's metadata (RFC 8414), `GET /.well-known/oauth-authorization-server`
	## (`routes/.well-known/oauth-authorization-server/+server.roc`): public, readable from any site,
	## kept an hour. 405 for a method but GET.
	metadata_route! : Server.Request => Server.Response
	metadata_route! = |request|
		taking!(
			request,
			[Get],
			|| {
				settings = settings!()
				register = if (settings.register.is_empty()) None else Some(settings.register)
				text = Rules.metadata({ issuer: settings.issuer, authorize: settings.authorize, token: settings.token, register })
				json(200, [{ name: "access-control-allow-origin", value: "*" }, { name: "cache-control", value: "public, max-age=3600" }], text)
			},
		)

	## A client registering (RFC 7591), `POST <registration>` (`routes/oauth/register/+server.roc`):
	## its metadata as JSON in, its client_id out (201), or why not (400, `invalid_redirect_uri` or
	## `invalid_client_metadata`). Anyone may register, so the route's folder is the place for a rate
	## limit (packages/guard). 404 when the plugin's `registration` is `Closed`; 405 for a method but
	## POST.
	register_route! : Server.Request => Server.Response
	register_route! = |request| taking!(request, [Post], || registered!(request))

	## The token endpoint (RFC 6749 3.2), `POST <token>` (`routes/oauth/token/+server.roc`): a form
	## with a code (and its PKCE verifier) or a refresh token in, new tokens out, never kept by a
	## cache; or a refusal (RFC 6749 5.2). Before it issues any, it asks the app whether the person
	## who approved the client still may use it (`allowed!`: their account, their place in the
	## tenant): `Refused(why)` is `invalid_grant`, with why; `Failed(why)` goes on the server's log,
	## and the client gets a 500. 405 for a method but POST.
	token_route! : Server.Request, { allowed! : OAuth.Approval => Try([Allowed, Refused(Str)], [Failed(Str)]) } => Server.Response
	token_route! = |request, { allowed! }| taking!(request, [Post], || tokens!(request, allowed!))

	# ---- The consent page's parts ----

	## A client, as an authorization request names it: its `client_id`, the name it goes by, its
	## redirect URIs, and how it is known: `Document(host)`, by a metadata document on `host`, which
	## vouches for the name; `Registered`, by registering, its name whatever it said. A consent page
	## shows the host of the one, and says of the other that its name is its own claim.
	Client : Rules.Client

	## An authorization request that may go ahead: the client, the redirect URI it goes back to, its
	## state and PKCE challenge, the resource and the issuer.
	Asked : Rules.Asked

	## Who approves a client, in the app's own ids: the person (`user`), and what of theirs the client
	## works in (`tenant`: an organization, a project; `""` when the app has nothing of the kind).
	Approval : { user : Str, tenant : Str }

	## Checks an authorization request, by its query (`request.query`, or the form's copy of it a
	## consent page posts back): its client (its metadata document fetched, or its registration
	## read), its redirect URI, the code flow with PKCE, the resource. `Problem(why)`: one to show
	## the person, as the client can't be trusted with it. `Back(url)`: a refusal the client is sent
	## (redirect the browser there). `Allowed(asked)`: one for the person to approve or decline.
	asked! : Str => Try([Allowed(OAuth.Asked), Problem(Str), Back(Str)], [DbErr(Str), BadRow(Str)])
	asked! = |query| {
		params = Url.parse(query)
		settings = settings!()
		client_id = Url.field(params, "client_id")
		found =
			if Rules.is_document(client_id) or settings.register.is_empty() {
				document!(client_id)
			} else {
				registered_client!(client_id)
			}
		match found {
			Ok(client) => Ok(Rules.authorization(params, { issuer: settings.issuer, resource: settings.resource }, client))
			Err(Refused(why)) => Ok(Problem(why))
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}
	}

	## Records the approval of a request: a code, good for two minutes and once, for the client to
	## trade for tokens; where to send the person, back to the client with it.
	approve! : OAuth.Asked, OAuth.Approval => Try(Str, [DbErr(Str)])
	approve! = |asked, approval| {
		code = Rules.token(Random.bytes!(32))
		now = now!()
		Db.transaction!(
			|| {
				_ = OAuthStore.sweep_codes!(now)?
				OAuthStore.add_code!({
					id: Rules.hash(code),
					client_id: asked.client.id,
					client_name: asked.client.name,
					redirect_uri: asked.redirect_uri,
					code_challenge: asked.code_challenge,
					resource: asked.resource,
					user_id: approval.user,
					tenant: approval.tenant,
					expires_at: now + code_ms,
				})?
				_ = OAuthStore.client_used!(asked.client.id, now)?
				Ok({})
			},
		)?
		Ok(Rules.approved(asked, code))
	}

	## Where to send the person when they decline: back to the client, saying so.
	declined : OAuth.Asked -> Str
	declined = |asked| Rules.declined(asked)

	# ---- Tokens in use ----

	## A client a person approved: its id, the client (its client_id and name), who approved it
	## and for what, the resource, when (milliseconds since 1970), and when its tokens were last
	## refreshed (roughly when it was last used).
	Grant : { id : Str, client_id : Str, client_name : Str, user : Str, tenant : Str, resource : Str, created_ms : I64, refreshed_ms : I64 }

	## Whose grant an access token is (the token as the request carries it: packages/mcp's
	## `Bearer.token`): `Invalid` when it is none of this server's, expired, or for another resource.
	## Whether its person still may act is the app's to say.
	check! : Str => Try(OAuth.Grant, [Invalid, DbErr(Str), BadRow(Str)])
	check! = |token| {
		settings = settings!()
		match OAuthStore.access!(Rules.hash(token), now!())? {
			Found(row) if !settings.resource.is_empty() and row.resource == settings.resource => Ok(grant_of(row))
			_ => Err(Invalid)
		}
	}

	## A person's grants, or a tenant's: those that can still get tokens, most recently used first.
	grants! : [User(Str), Tenant(Str)] => Try(List(OAuth.Grant), [DbErr(Str), BadRow(Str)])
	grants! = |whose| {
		rows = OAuthStore.grants!(whose, now!())?
		Ok(rows.map(grant_of))
	}

	## Ends a grant, if it is the person's or the tenant's (`of`): its tokens stop working at once.
	revoke! : { grant : Str, of : [User(Str), Tenant(Str)] } => Try([Revoked, Missing], [DbErr(Str)])
	revoke! = |asked| {
		whose =
			match asked.of {
				User(user) => User(user)
				Tenant(tenant) => Tenant(tenant)
			}
		if (OAuthStore.revoke!(asked.grant, whose)? == 0) Ok(Missing) else Ok(Revoked)
	}

	## Forgets every grant and code of a person or a tenant, for one the app deletes.
	forget! : [User(Str), Tenant(Str)] => Try({}, [DbErr(Str)])
	forget! = |whose| Db.transaction!(|| OAuthStore.forget!(whose))
}

## Where the plugin keeps its settings.
kept : Str
kept = "oauth:settings"

## How long a code is good for.
code_ms : I64
code_ms = 120_000

## How long a used refresh token is kept, to notice it used again (and revoke its grant).
reuse_window : I64
reuse_window = 86_400_000

## How large a client's metadata document, or its registration, may be.
document_max : U64
document_max = 5 * 1024

## How long fetching a client's metadata document may take.
fetch_timeout : U64
fetch_timeout = 5_000

now! : () => I64
now! = || Time.now_millis!()

## The public URL, the issuer unless the app gives its own (`issuer!`).
issuer_from_env! : () => Str
issuer_from_env! = || Env.public_url!()

defaults! : () => OAuth.Settings
defaults! = || { issuer: Env.public_url!().drop_suffix("/"), resource: "", authorize: "/oauth/authorize", token: "/oauth/token", register: "", access_ms: 3_600_000, refresh_ms: 2_592_000_000 }

## Why `issuer` can't be the server's issuer: an http(s) origin, without a path, a query or
## credentials; https, but under `--dev` (`dev`) or on this machine.
issuer_refusal : Str, Bool -> [None, Some(Str)]
issuer_refusal = |issuer, dev|
	match Url.address(issuer) {
		Err(NotAUrl) => Some("it isn't an http or https URL.")
		Ok(parts) =>
			if Url.href(parts) != "${issuer}/" or parts.path != "/" {
				Some("give the origin alone (https://app.example.com), without a path, a query or credentials.")
			} else if parts.scheme != "https" and !dev and !["localhost", "127.0.0.1", "[::1]"].contains(parts.host) {
				Some("it must be https (RFC 8414), but under --dev or on this machine.")
			} else {
				None
			}
	}

## A path of the app's: `/` and more, nothing a URL would read as more than a path.
is_path : Str -> Bool
is_path = |path| path.starts_with("/") and !path.starts_with("//") and !path.to_utf8().any(|byte| byte <= ' ' or byte == '?' or byte == '#' or byte == '\\')

## `answer!` for a request whose method is one of `methods` (GET takes HEAD too), else 405.
taking! : Server.Request, List(Server.Method), (() => Server.Response) => Server.Response
taking! = |request, methods, answer!| {
	asked = if (request.method == Head) Get else request.method
	if (methods.contains(asked)) answer!() else Endpoint.not_allowed(request, methods)
}

## JSON, with headers.
json : U16, List({ name : Str, value : Str }), Str -> Server.Response
json = |status, headers, text| Server.response({ status, headers: headers.append({ name: "content-type", value: "application/json" }), body: Text(text) })

## JSON no cache keeps (RFC 6749 5.1): tokens, a client_id.
unkept : U16, Str -> Server.Response
unkept = |status, text| json(status, [{ name: "cache-control", value: "no-store" }, { name: "pragma", value: "no-cache" }], text)

## Whether a request's body is JSON.
is_json : Server.Request -> Bool
is_json = |request| (Server.header(request, "content-type") ?? "").with_ascii_lowercased().starts_with("application/json")

## Whether a request's body is a form.
is_form : Server.Request -> Bool
is_form = |request| (Server.header(request, "content-type") ?? "").with_ascii_lowercased().starts_with("application/x-www-form-urlencoded")

registered! : Server.Request => Server.Response
registered! = |request| {
	settings = OAuth.settings!()
	if settings.register.is_empty() {
		return Server.refused(404, "Not Found")
	}
	refused = |description| unkept(400, Rules.registration_error_json({ error: InvalidClientMetadata, description }))
	if !is_json(request) {
		return refused("Send the client's metadata as JSON (application/json).")
	}
	if request.body.len() > document_max {
		return refused("The client's metadata is too large.")
	}
	match Rules.registering(Server.text_of(request)) {
		Err(problem) => unkept(400, Rules.registration_error_json(problem))
		Ok(client) => {
			now = now!()
			id = Rules.token(Random.bytes!(32))
			kept_client =
				Db.transaction!(
					|| {
						_ = OAuthStore.sweep_clients!(now - settings.refresh_ms)?
						OAuthStore.add_client!({ id, name: client.name, redirect_uris: client.redirect_uris, now })
					},
				)
			match kept_client {
				Ok({}) => unkept(201, Rules.registered_json({ id, name: client.name, redirect_uris: client.redirect_uris, issued_s: now // 1000 }))
				Err(DbErr(why)) => Server.failed!(request, why)
			}
		}
	}
}

## A client known by its metadata document: fetched (no redirects, 5 seconds, 5 KiB), and read.
## Under `--dev`, one on this machine too.
document! : Str => Try(Rules.Client, [Refused(Str), DbErr(Str), BadRow(Str)])
document! = |client_id| {
	reach = if (Env.dev!()) Local else Public
	match Rules.document_refusal(client_id, reach) {
		Some(why) => return Err(Refused(why))
		None => {}
	}
	fetched =
		match Http.fetch!(client_id, { headers: [{ name: "accept", value: "application/json" }], timeout_ms: fetch_timeout, max_bytes: document_max, redirect: Manual }) {
			Ok(response) => Answered({ status: response.status, body: Str.from_utf8_lossy(response.body) })
			Err(TooLarge) => TooLarge
			Err(_) => Unreachable
		}
	match Rules.client_from_fetch(client_id, fetched) {
		Ok(client) => Ok(client)
		Err(Refused(why)) => Err(Refused(why))
	}
}

## A client that registered.
registered_client! : Str => Try(Rules.Client, [Refused(Str), DbErr(Str), BadRow(Str)])
registered_client! = |client_id|
	match OAuthStore.client!(client_id)? {
		Found(row) => Ok({ id: row.id, name: row.name, redirect_uris: Rules.from_lines(row.redirect_uris), kind: Registered })
		Missing => Err(Refused("The client_id is unknown: the app may register again."))
	}

grant_of : OAuthStore.GrantRow -> OAuth.Grant
grant_of = |row| { id: row.id, client_id: row.client_id, client_name: row.client_name, user: row.user_id, tenant: row.tenant, resource: row.resource, created_ms: row.created_at, refreshed_ms: row.refreshed_at }

## The token endpoint's answer to a form.
tokens! : Server.Request, (OAuth.Approval => Try([Allowed, Refused(Str)], [Failed(Str)])) => Server.Response
tokens! = |request, allowed!| {
	if !is_form(request) {
		return unkept(400, Rules.token_error_json({ error: InvalidRequest, description: "Send a form-encoded body." }))
	}
	form = Url.parse(Server.text_of(request))
	settings = OAuth.settings!()
	answer =
		match Url.field(form, "grant_type") {
			"authorization_code" => redeem!(form, settings, allowed!)
			"refresh_token" => refresh!(form, settings, allowed!)
			_ => refusal(UnsupportedGrantType, "Use authorization_code or refresh_token.")
		}
	match answer {
		Ok(tokens) => unkept(200, Rules.token_set_json(tokens))
		Err(TokenErr(problem)) => unkept(Rules.error_status(problem.error), Rules.token_error_json(problem))
		Err(DbErr(why)) | Err(BadRow(why)) | Err(Failed(why)) => Server.failed!(request, why)
	}
}

refusal : Rules.ErrorCode, Str -> Try(a, [TokenErr(Rules.TokenError), ..others])
refusal = |error, description| Err(TokenErr({ error, description }))

## Whether the app still lets the person act through a client.
still! : (OAuth.Approval => Try([Allowed, Refused(Str)], [Failed(Str)])), OAuth.Approval => Try({}, [TokenErr(Rules.TokenError), Failed(Str), ..others])
still! = |allowed!, approval|
	match allowed!(approval) {
		Ok(Allowed) => Ok({})
		Ok(Refused(why)) => refusal(InvalidGrant, why)
		Err(Failed(why)) => Err(Failed(why))
	}

## A code (and its verifier) traded for a grant and its first tokens.
redeem! : List((Str, Str)), OAuth.Settings, (OAuth.Approval => Try([Allowed, Refused(Str)], [Failed(Str)])) => Try(Rules.TokenSet, [TokenErr(Rules.TokenError), DbErr(Str), BadRow(Str), Failed(Str)])
redeem! = |form, settings, allowed!| {
	code = Url.field(form, "code")
	if code.is_empty() or Url.field(form, "code_verifier").is_empty() or Url.field(form, "client_id").is_empty() {
		return refusal(InvalidRequest, "code, code_verifier and client_id are required.")
	}
	now = now!()
	# Single use: whoever takes it redeems it.
	row =
		match OAuthStore.take_code!(Rules.hash(code))? {
			Found(found) if found.expires_at > now => found
			_ => return refusal(InvalidGrant, "The code is unknown, used or expired.")
		}
	match Rules.code_refusal({ client_id: row.client_id, redirect_uri: row.redirect_uri, code_challenge: row.code_challenge }, form, settings.resource) {
		Some(problem) => return Err(TokenErr(problem))
		None => {}
	}
	if row.resource != settings.resource {
		return refusal(InvalidGrant, "The code was issued for another resource.")
	}
	still!(allowed!, { user: row.user_id, tenant: row.tenant })?
	grant_id = Uuid.v7(now, Random.bytes!(10))
	Db.transaction!(
		|| {
			_ = OAuthStore.sweep_grants!(now)?
			OAuthStore.add_grant!({ id: grant_id, client_id: row.client_id, client_name: row.client_name, user_id: row.user_id, tenant: row.tenant, resource: row.resource, now })?
			minted!(grant_id, now, settings)
		},
	)
}

## A refresh token traded for new tokens; it is then used. One used before means it leaked:
## its grant is revoked.
refresh! : List((Str, Str)), OAuth.Settings, (OAuth.Approval => Try([Allowed, Refused(Str)], [Failed(Str)])) => Try(Rules.TokenSet, [TokenErr(Rules.TokenError), DbErr(Str), BadRow(Str), Failed(Str)])
refresh! = |form, settings, allowed!| {
	token = Url.field(form, "refresh_token")
	client_id = Url.field(form, "client_id")
	if token.is_empty() or client_id.is_empty() {
		return refusal(InvalidRequest, "refresh_token and client_id are required.")
	}
	now = now!()
	id = Rules.hash(token)
	row =
		match OAuthStore.refresh_row!(id)? {
			Found(found) if found.client_id == client_id and found.expires_at > now => found
			_ => return refusal(InvalidGrant, "The refresh token is unknown or expired.")
		}
	if row.used_at != Null {
		# It leaked: everything from this approval stops (its tokens cascade).
		_ = OAuthStore.revoke!(row.grant_id, Any)?
		return refusal(InvalidGrant, "The refresh token was already used, so the grant is revoked. Connect again.")
	}
	match Url.param(form, "resource") {
		Some(asked) if !Rules.is_resource(asked, settings.resource) => return refusal(InvalidTarget, "Tokens are issued for ${settings.resource} only.")
		_ => {}
	}
	if row.resource != settings.resource {
		return refusal(InvalidGrant, "The grant is for another resource.")
	}
	still!(allowed!, { user: row.user_id, tenant: row.tenant })?
	# Marking it used and the new tokens commit together, or neither does.
	Db.transaction!(
		|| {
			if OAuthStore.use_refresh!(id, now)? != 1 {
				return refusal(InvalidGrant, "The refresh token was just used.")
			}
			_ = OAuthStore.sweep_tokens!(row.grant_id, now, now - reuse_window)?
			_ = OAuthStore.refreshed!(row.grant_id, now)?
			minted!(row.grant_id, now, settings)
		},
	)
}

## A new access token and refresh token for a grant, kept (their hashes), in the caller's
## transaction.
minted! : Str, I64, OAuth.Settings => Try(Rules.TokenSet, [DbErr(Str), ..others])
minted! = |grant_id, now, settings| {
	access = Rules.token(Random.bytes!(32))
	refresh = Rules.token(Random.bytes!(32))
	OAuthStore.add_token!({ id: Rules.hash(access), grant_id, kind: Access, expires_at: now + settings.access_ms })?
	OAuthStore.add_token!({ id: Rules.hash(refresh), grant_id, kind: Refresh, expires_at: now + settings.refresh_ms })?
	Ok({ access_token: access, token_type: "Bearer", expires_in: settings.access_ms // 1000, refresh_token: refresh })
}

expect issuer_refusal("https://app.example.com", Bool.False) == None
expect issuer_refusal("http://127.0.0.1:8080", Bool.False) == None
expect issuer_refusal("http://app.example.com", Bool.True) == None
expect issuer_refusal("http://app.example.com", Bool.False) != None
expect issuer_refusal("https://app.example.com/base", Bool.False) != None
expect issuer_refusal("https://app.example.com?x", Bool.False) != None
expect issuer_refusal("app.example.com", Bool.False) != None
expect is_path("/oauth/token") and !is_path("oauth/token") and !is_path("//elsewhere.example/x") and !is_path("/a?b")
