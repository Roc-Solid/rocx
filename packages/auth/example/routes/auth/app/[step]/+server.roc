import auth.Auth

## A phone app's sign-in through a browser tab (`/auth/app/transfer`, `/auth/app/start`,
## `/auth/app/exchange`, packages/auth's D-144), for the apps the plugin lists (`apps`).
respond! = |{ request, params, .. }| Auth.app_route!(request, params.step)
