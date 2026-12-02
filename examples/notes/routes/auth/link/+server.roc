import ../../../Account

## A mailed link (`GET|POST /auth/link?token=…`, packages/auth), used once: its address, let in as
## `Account.admit!` says.
respond! = |{ request, .. }| Account.steps.link_route!(request)
