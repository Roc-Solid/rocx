import auth.Auth

## Around every request: a browser tab a phone app signs in through sent back to the app once its
## flow comes back to one of the pages (packages/auth's D-144); every other request as it is.
middleware = Auth.back_to_app({})
