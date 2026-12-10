import ../Middlewares
Route_ApiMeMiddleware := [].{
## Anyone, signed in or not: the endpoint says which.
middleware = Middlewares.anyone
}

# rocx: generated from ../routes/api/me/+middleware.roc: edit that file, not this one. Line N here is line N there.
