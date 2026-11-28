-- When each user last signed in and when they were last seen (D-147), in milliseconds since 1970;
-- null for never. A sign-in sets both: every way in (a provider, a link, the dev sign-in, a code
-- after a password, the app's own `sign_in!`, a phone app's exchange) but a browser tab a phone app
-- signs in for a flow (D-144). A signed-in request marks whoever uses it (an admin impersonating
-- someone, not them), at most once every `seen_ms`, and the plugin's loop writes those marked, so
-- a request doesn't write. To start with, a user's newest session says both. The same on SQLite
-- and on Postgres.
alter table auth_users add column last_signed_in_at bigint;
alter table auth_users add column last_seen_at bigint;
update auth_users set last_signed_in_at = (select max(s.created_at) from auth_sessions s where s.user_id = auth_users.id);
update auth_users set last_seen_at = last_signed_in_at;
