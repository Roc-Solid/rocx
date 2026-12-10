import pf.Db
import Rules

## packages/oauth's statements (D-257), the same on SQLite and on Postgres (`migrations/`): every
## time is milliseconds since 1970, given by `OAuth`, and codes and tokens are found by their
## hashes (`Rules.hash`). `OAuth` runs them, some in one transaction.
OAuthStore := [].{

	# ---- Clients that registered (RFC 7591) ----

	## A registered client's row: its redirect URIs one a line (`Rules.from_lines`).
	ClientRow : { id : Str, name : Str, redirect_uris : Str }

	## Keeps a client that registered at `now`.
	add_client! : { id : Str, name : Str, redirect_uris : List(Str), now : I64 } => Try({}, [DbErr(Str), ..others])
	add_client! = |client| {
		_ = Db.run!("insert into oauth_clients (id, name, redirect_uris, created_at, used_at) values ($1, $2, $3, $4, $4)", [Text(client.id), Text(client.name), Text(Rules.lines(client.redirect_uris)), Int(client.now)])?
		Ok({})
	}

	## The registered client `id`.
	client! : Str => Try([Found(OAuthStore.ClientRow), Missing], [DbErr(Str), BadRow(Str), ..others])
	client! = |id| Db.maybe!("select id, name, redirect_uris from oauth_clients where id = $1", [Text(id)])

	## Forgets the registered clients no one has approved since `before` and that hold no grant: how
	## many.
	sweep_clients! : I64 => Try(U64, [DbErr(Str), ..others])
	sweep_clients! = |before| Db.run!("delete from oauth_clients where used_at <= $1 and not exists (select 1 from oauth_grants g where g.client_id = oauth_clients.id)", [Int(before)])

	# ---- Codes ----

	## A code as it is kept: by its hash (`id`), the client and redirect URI it was issued to, its
	## PKCE challenge, the resource, who approved it and for what (`tenant`), until when.
	Code : { id : Str, client_id : Str, client_name : Str, redirect_uri : Str, code_challenge : Str, resource : Str, user_id : Str, tenant : Str, expires_at : I64 }

	## A code's row, when it is taken.
	CodeRow : { client_id : Str, client_name : Str, redirect_uri : Str, code_challenge : Str, resource : Str, user_id : Str, tenant : Str, expires_at : I64 }

	## Forgets the codes expired by `now`.
	sweep_codes! : I64 => Try(U64, [DbErr(Str), ..others])
	sweep_codes! = |now| Db.run!("delete from oauth_codes where expires_at <= $1", [Int(now)])

	## Keeps a code.
	add_code! : OAuthStore.Code => Try({}, [DbErr(Str), ..others])
	add_code! = |code| {
		_ = Db.run!(
			"insert into oauth_codes (id, client_id, client_name, redirect_uri, code_challenge, resource, user_id, tenant, expires_at) values ($1, $2, $3, $4, $5, $6, $7, $8, $9)",
			[Text(code.id), Text(code.client_id), Text(code.client_name), Text(code.redirect_uri), Text(code.code_challenge), Text(code.resource), Text(code.user_id), Text(code.tenant), Int(code.expires_at)],
		)?
		Ok({})
	}

	## Marks the registered client `id` approved at `now` (none, for a client known by its document).
	client_used! : Str, I64 => Try(U64, [DbErr(Str), ..others])
	client_used! = |id, now| Db.run!("update oauth_clients set used_at = $1 where id = $2", [Int(now), Text(id)])

	## Takes the code kept by `id` (expired or not), in one statement, so it is redeemed once
	## however many ask at once.
	take_code! : Str => Try([Found(OAuthStore.CodeRow), Missing], [DbErr(Str), BadRow(Str), ..others])
	take_code! = |id| Db.maybe!("delete from oauth_codes where id = $1 returning client_id, client_name, redirect_uri, code_challenge, resource, user_id, tenant, expires_at", [Text(id)])

	# ---- Grants and their tokens ----

	## A grant's row.
	GrantRow : { id : Str, client_id : Str, client_name : Str, user_id : Str, tenant : Str, resource : Str, created_at : I64, refreshed_at : I64 }

	## Forgets the grants no one can use anymore, their refresh tokens all expired by `now`.
	sweep_grants! : I64 => Try(U64, [DbErr(Str), ..others])
	sweep_grants! = |now| Db.run!("delete from oauth_grants where not exists (select 1 from oauth_tokens t where t.grant_id = oauth_grants.id and t.kind = 'refresh' and t.expires_at > $1)", [Int(now)])

	## Keeps a grant made at `now`.
	add_grant! : { id : Str, client_id : Str, client_name : Str, user_id : Str, tenant : Str, resource : Str, now : I64 } => Try({}, [DbErr(Str), ..others])
	add_grant! = |grant| {
		_ = Db.run!(
			"insert into oauth_grants (id, client_id, client_name, user_id, tenant, resource, created_at, refreshed_at) values ($1, $2, $3, $4, $5, $6, $7, $7)",
			[Text(grant.id), Text(grant.client_id), Text(grant.client_name), Text(grant.user_id), Text(grant.tenant), Text(grant.resource), Int(grant.now)],
		)?
		Ok({})
	}

	## Keeps a token of a grant, by its hash (`id`).
	add_token! : { id : Str, grant_id : Str, kind : [Access, Refresh], expires_at : I64 } => Try({}, [DbErr(Str), ..others])
	add_token! = |token| {
		kind =
			match token.kind {
				Access => "access"
				Refresh => "refresh"
			}
		_ = Db.run!("insert into oauth_tokens (id, grant_id, kind, expires_at) values ($1, $2, $3, $4)", [Text(token.id), Text(token.grant_id), Text(kind), Int(token.expires_at)])?
		Ok({})
	}

	## A refresh token's row, with its grant's.
	RefreshRow : { grant_id : Str, expires_at : I64, used_at : Db.Nullable(I64), client_id : Str, user_id : Str, tenant : Str, resource : Str }

	## The refresh token kept by `id` (expired or used, too), with its grant.
	refresh_row! : Str => Try([Found(OAuthStore.RefreshRow), Missing], [DbErr(Str), BadRow(Str), ..others])
	refresh_row! = |id|
		Db.maybe!(
			"select t.grant_id, t.expires_at, t.used_at, g.client_id, g.user_id, g.tenant, g.resource from oauth_tokens t join oauth_grants g on g.id = t.grant_id where t.id = $1 and t.kind = 'refresh'",
			[Text(id)],
		)

	## Marks the refresh token `id` used at `now`, unless it was: how many (0 or 1).
	use_refresh! : Str, I64 => Try(U64, [DbErr(Str), ..others])
	use_refresh! = |id, now| Db.run!("update oauth_tokens set used_at = $1 where id = $2 and used_at is null", [Int(now), Text(id)])

	## Forgets a grant's tokens expired by `now`, and its refresh tokens used before `used_before`.
	sweep_tokens! : Str, I64, I64 => Try(U64, [DbErr(Str), ..others])
	sweep_tokens! = |grant_id, now, used_before| Db.run!("delete from oauth_tokens where grant_id = $1 and (expires_at <= $2 or used_at <= $3)", [Text(grant_id), Int(now), Int(used_before)])

	## Marks the grant `id` refreshed at `now`.
	refreshed! : Str, I64 => Try(U64, [DbErr(Str), ..others])
	refreshed! = |id, now| Db.run!("update oauth_grants set refreshed_at = $1 where id = $2", [Int(now), Text(id)])

	## The grant of the access token kept by `id`, while it is live at `now`.
	access! : Str, I64 => Try([Found(OAuthStore.GrantRow), Missing], [DbErr(Str), BadRow(Str), ..others])
	access! = |id, now|
		Db.maybe!(
			"select g.id, g.client_id, g.client_name, g.user_id, g.tenant, g.resource, g.created_at, g.refreshed_at from oauth_tokens t join oauth_grants g on g.id = t.grant_id where t.id = $1 and t.kind = 'access' and t.expires_at > $2",
			[Text(id), Int(now)],
		)

	## The grants of a user or a tenant that can still get tokens at `now`, most recently
	## refreshed first.
	grants! : [User(Str), Tenant(Str)], I64 => Try(List(OAuthStore.GrantRow), [DbErr(Str), BadRow(Str), ..others])
	grants! = |whose, now|
		match whose {
			User(user) =>
				Db.all!(
					"select g.id, g.client_id, g.client_name, g.user_id, g.tenant, g.resource, g.created_at, g.refreshed_at from oauth_grants g where g.user_id = $1 and exists (select 1 from oauth_tokens t where t.grant_id = g.id and t.kind = 'refresh' and t.used_at is null and t.expires_at > $2) order by g.refreshed_at desc",
					[Text(user), Int(now)],
				)
			Tenant(tenant) =>
				Db.all!(
					"select g.id, g.client_id, g.client_name, g.user_id, g.tenant, g.resource, g.created_at, g.refreshed_at from oauth_grants g where g.tenant = $1 and exists (select 1 from oauth_tokens t where t.grant_id = g.id and t.kind = 'refresh' and t.used_at is null and t.expires_at > $2) order by g.refreshed_at desc",
					[Text(tenant), Int(now)],
				)
		}

	## Forgets the grant `id` (its tokens go with it), if it is the user's or the tenant's: how many
	## (0 or 1).
	revoke! : Str, [User(Str), Tenant(Str), Any] => Try(U64, [DbErr(Str), ..others])
	revoke! = |id, whose|
		match whose {
			User(user) => Db.run!("delete from oauth_grants where id = $1 and user_id = $2", [Text(id), Text(user)])
			Tenant(tenant) => Db.run!("delete from oauth_grants where id = $1 and tenant = $2", [Text(id), Text(tenant)])
			Any => Db.run!("delete from oauth_grants where id = $1", [Text(id)])
		}

	## Forgets every grant and code of a user or a tenant.
	forget! : [User(Str), Tenant(Str)] => Try({}, [DbErr(Str), ..others])
	forget! = |whose| {
		_ =
			match whose {
				User(user) => Db.run!("delete from oauth_codes where user_id = $1", [Text(user)])?
				Tenant(tenant) => Db.run!("delete from oauth_codes where tenant = $1", [Text(tenant)])?
			}
		_ =
			match whose {
				User(user) => Db.run!("delete from oauth_grants where user_id = $1", [Text(user)])?
				Tenant(tenant) => Db.run!("delete from oauth_grants where tenant = $1", [Text(tenant)])?
			}
		Ok({})
	}
}
