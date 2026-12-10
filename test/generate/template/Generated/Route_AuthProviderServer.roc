import ../Accounts
Route_AuthProviderServer := [].{
## Off to a provider (`GET /auth/<provider>?then=…`, packages/auth): one of `Accounts.providers`, which
## asks who is signing in.
respond! = |{ request, params, .. }| Accounts.steps.provider_route!(request, params.provider)
}

# rocx: generated from ../routes/auth/[provider]/+server.roc: edit that file, not this one. Line N here is line N there.
