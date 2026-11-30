import auth.Auth

## POST /auth/sign-out: the admin's session ended, and on to `then`, else home (packages/auth's
## `Auth.sign_out_route!`).
respond! = |{ request, .. }| Auth.sign_out_route!(request)
