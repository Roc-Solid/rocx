import ../Accounts
Route_AuthProviderCallbackServer := [].{
## Back from a provider (`GET /auth/<provider>/callback`, the redirect URI registered with it,
## packages/auth): who signed in there, let in as `Accounts.admit!` says.
respond! = |{ request, params, .. }| Accounts.steps.callback_route!(request, params.provider)
}

# rocx: generated from ../routes/auth/[provider]/callback/+server.roc: edit that file, not this one. Line N here is line N there.
