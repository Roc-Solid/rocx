import ../../../Accounts

## A mailed link (`GET|POST /auth/link?token=…`, packages/auth), used once: its address, let in as
## `Accounts.admit!` says.
respond! = |{ request, .. }| Accounts.steps.link_route!(request)
