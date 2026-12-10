import ../Accounts
Route_AuthDevServer := [].{
## The dev sign-in (`POST /auth/dev`, packages/auth): under `rocx dev`, any address, let in as
## `Accounts.admit!` says; without `--dev`, 404.
respond! = |{ request, .. }| Accounts.steps.dev_route!(request)
}

# rocx: generated from ../routes/auth/dev/+server.roc: edit that file, not this one. Line N here is line N there.
