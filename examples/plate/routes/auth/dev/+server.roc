import ../../../Accounts

## POST /auth/dev: any address signed in at once, under `--dev` only (404 otherwise).
respond! = |{ request, .. }| Accounts.steps.dev_route!(request)
