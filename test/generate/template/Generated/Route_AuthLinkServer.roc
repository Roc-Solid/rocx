import ../Accounts
Route_AuthLinkServer := [].{
## A mailed link (`GET|POST /auth/link?token=…`, packages/auth), used once: its address, let in as
## `Accounts.admit!` says.
respond! = |{ request, .. }| Accounts.steps.link_route!(request)
}

# rocx: generated from ../routes/auth/link/+server.roc: edit that file, not this one. Line N here is line N there.
