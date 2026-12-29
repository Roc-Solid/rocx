import ../../../../Accounts

## GET /auth/google/callback, the redirect URI to register with Google: let in as `Accounts.admit!`
## says, then on to where they were going, or back to the sign-in page with why not.
respond! = |{ request, params, .. }| Accounts.steps.callback_route!(request, params.provider)
