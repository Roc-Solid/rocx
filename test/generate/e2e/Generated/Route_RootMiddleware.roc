import ../Middlewares
Route_RootMiddleware := [].{
## Around every request: its answer says so (`x-app: e2e`).
middleware = Middlewares.default
}

# rocx: generated from ../routes/+middleware.roc: edit that file, not this one. Line N here is line N there.
