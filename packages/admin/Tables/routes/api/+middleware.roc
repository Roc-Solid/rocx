import pf.Middleware

## The forms change rows only when a page of the app's own sends them: one from another site's page
## is refused (403), even in an app that lets other sites post to it (`cross_site: Allowed`).
middleware = Middleware.same_origin({})
