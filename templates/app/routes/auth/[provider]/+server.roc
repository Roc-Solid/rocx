import ../../../Accounts

## Off to a provider (`GET /auth/<provider>?then=…`, packages/auth): one of `Accounts.providers`, which
## asks who is signing in.
respond! = |{ request, params, .. }| Accounts.steps.provider_route!(request, params.provider)
