import ../../../Middlewares

## Signing in: ten tries at the password at once, then one every six seconds, for all clients
## together.
middleware = Middlewares.sign_in_limit
