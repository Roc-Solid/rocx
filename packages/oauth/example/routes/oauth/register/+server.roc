import oauth.OAuth

## POST /oauth/register: an agent registering (RFC 7591), for one that has no metadata document of
## its own. A public app would put a rate limit around it (packages/guard).
respond! = |{ request, .. }| OAuth.register_route!(request)
