import auth.Auth
Route_AuthCodeServer := [].{
## A sign-in's second factor (`POST /auth/code`, packages/auth), posted from /sign-in/code.
respond! = |{ request, .. }| Auth.code_route!(request)
}

# rocx: generated from ../routes/auth/code/+server.roc: edit that file, not this one. Line N here is line N there.
