import auth.Auth

## POST /auth/sign-out: the session ended, and on to `then`, else home (packages/auth's
## `Auth.sign_out_route!`). A route that answers by hand: a form posting here is the browser's, and
## its answer loads as a whole page.
respond! = |{ request, .. }| Auth.sign_out_route!(request)
