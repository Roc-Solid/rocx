import auth.Auth

## Signing out (`POST /auth/sign-out`, packages/auth), from the bar's button: the session ended, its
## cookie gone, and on to `then` (the sign-in page). The form is the browser's, not the runtime's
## (a `respond!` route isn't one of the app's endpoints), so the page is loaded whole and nothing of
## the signed-in pages stays.
respond! = |{ request, .. }| Auth.sign_out_route!(request)
