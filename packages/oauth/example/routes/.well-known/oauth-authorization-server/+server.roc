import oauth.OAuth

## GET /.well-known/oauth-authorization-server: the authorization server's metadata (RFC 8414),
## where an agent finds the endpoints below.
respond! = |{ request, .. }| OAuth.metadata_route!(request)
