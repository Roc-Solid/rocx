-- packages/oauth's tables (D-257), the same on SQLite and on Postgres: every time is milliseconds
-- since 1970, given by the package, so its statements are the same on both. Codes and tokens are
-- kept as their SHA-256 (base64url) only, so the tables alone let no client in.

-- Clients that registered themselves (RFC 7591), when the app takes registrations: the client_id
-- handed out, the name they gave, their redirect URIs (one a line). A client identified by its
-- metadata document's URL has no row: its document is read each time it asks. Swept when nothing
-- of theirs has been used for as long as a refresh token lasts and they hold no grant.
create table oauth_clients (
    id text primary key,
    name text not null,
    redirect_uris text not null,
    created_at bigint not null,
    -- When a person last approved it (at first, when it registered).
    used_at bigint not null
);
create index oauth_clients_used on oauth_clients (used_at);

-- An approval waiting to be redeemed: single use, for two minutes.
create table oauth_codes (
    id text primary key,
    client_id text not null,
    client_name text not null,
    redirect_uri text not null,
    -- PKCE: the S256 challenge the token request's verifier must match.
    code_challenge text not null,
    -- What the tokens are for (RFC 8707).
    resource text not null,
    -- Who approved it, and for what of theirs (an organization, a project; "" for nothing more),
    -- in the app's own ids.
    user_id text not null,
    tenant text not null,
    expires_at bigint not null
);
create index oauth_codes_expires on oauth_codes (expires_at);

-- A client a person approved, which gets tokens until it is revoked or its refresh token expires.
create table oauth_grants (
    id text primary key,
    client_id text not null,
    client_name text not null,
    user_id text not null,
    tenant text not null,
    resource text not null,
    created_at bigint not null,
    -- When its tokens were last refreshed: roughly when the client was last used.
    refreshed_at bigint not null
);
create index oauth_grants_user on oauth_grants (user_id);
create index oauth_grants_tenant on oauth_grants (tenant);
create index oauth_grants_client on oauth_grants (client_id);

-- Access tokens and refresh tokens (rotated on each use). A refresh token used twice means it
-- leaked: the whole grant is revoked.
create table oauth_tokens (
    id text primary key,
    grant_id text not null references oauth_grants (id) on delete cascade,
    kind text not null check (kind in ('access', 'refresh')),
    expires_at bigint not null,
    -- A refresh token's: when it was traded for new tokens.
    used_at bigint
);
create index oauth_tokens_grant on oauth_tokens (grant_id);
