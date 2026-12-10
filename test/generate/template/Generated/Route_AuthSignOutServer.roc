import auth.Auth
Route_AuthSignOutServer := [].{
## Signing out (`POST /auth/sign-out`, packages/auth): the session ended, and on to `then`, else home.
respond! = |{ request, .. }| Auth.sign_out_route!(request)
}

# rocx: generated from ../routes/auth/sign-out/+server.roc: edit that file, not this one. Line N here is line N there.
