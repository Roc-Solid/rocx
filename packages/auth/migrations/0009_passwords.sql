-- Users' passwords (D-261), each kept as a hash `Password.hash!` made (Argon2id, a PHC string), or
-- one brought from another system as it was (bcrypt's `$2b$…`, `Auth.password_hash!`), which a
-- right sign-in replaces. One row a user at most; none for a user who signs in another way. The
-- same on SQLite and on Postgres; `changed_at` is milliseconds since 1970.
create table auth_passwords (
    user_id text primary key,
    hash text not null,
    changed_at bigint not null
);
