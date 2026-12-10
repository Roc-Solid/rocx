import ../../Middlewares

## Signed-in requests only: the home page, the consent page and their endpoints. A page's GET goes
## to the sign-in page and comes back after.
middleware = Middlewares.signed_in
