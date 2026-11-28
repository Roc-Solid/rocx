-- A phone app's sign-ins through a browser tab (D-144): one-time tickets, by their token's SHA-256
-- (base64url), each used and deleted in one statement, good for a minute. A `transfer` ticket is a
-- signed-in app's: it signs the tab in as the same user (`user_id`), for a flow that needs them (an
-- account connected at another site). A `return` ticket is the tab's, on its way back to the app:
-- it signs the app in as whoever the tab signed in as (`user_id`; null when no one did, a refusal),
-- goes to the page the tab came back to (`return_to`), and is used only with the verifier whose
-- PKCE challenge (S256) the app opened the tab with (`challenge`). Swept once expired, as sessions
-- start. The same on SQLite and on Postgres.
create table auth_handoffs (
    id text primary key,
    kind text not null,
    user_id text,
    challenge text not null,
    return_to text not null,
    expires_at bigint not null
);
create index auth_handoffs_expires on auth_handoffs (expires_at);
