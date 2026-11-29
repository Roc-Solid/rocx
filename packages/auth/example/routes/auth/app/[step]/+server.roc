import auth.Auth
import ../../../../Accounts

## A phone app's sign-in (packages/auth's), for the apps the plugin lists (`apps`): through a browser
## tab (D-144: `/auth/app/transfer`, `/auth/app/start`, `/auth/app/exchange`), or with an ID token
## from the phone's own account sheet (D-150: `/auth/app/nonce`, `/auth/app/id-token`), let in as
## `Accounts.admit!` says.
respond! = |{ request, params, .. }| Auth.app_route!(request, Accounts.providers, params.step, Accounts.admit!)
