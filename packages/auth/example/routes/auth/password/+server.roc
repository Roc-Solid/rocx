import ../../../Accounts

## An address and its password (`POST /auth/password`, packages/auth), from the sign-in page's
## form: its user, let in as `Accounts.admit!` says. A real app limits how often it is tried
## (packages/guard's `rate_limit`, in this folder's `+middleware.roc`).
respond! = |{ request, .. }| Accounts.steps.password_route!(request)
