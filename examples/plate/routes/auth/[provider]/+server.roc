import ../../../Accounts

## GET /auth/google?then=…: off to Google, which asks who is signing in.
respond! = |{ request, params, .. }| Accounts.steps.provider_route!(request, params.provider)
