import ../Middlewares
Route_RootMiddleware := [].{
## Around every request: the security headers (packages/guard). A post from another site's page
## the platform refuses before it.
middleware = Middlewares.default
}

# rocx: generated from ../routes/+middleware.roc: edit that file, not this one. Line N here is line N there.
