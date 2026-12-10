## Written by rocx build from the app's routes/: a path for every page, so a link to a page that
## isn't there doesn't compile. Edit the routes, not this file.
Paths := [].{
	## /admin/jobs, from routes/+page.rocx
	root : Str
	root = "/admin/jobs"

	## Every page with no params: what a static build writes.
	all : List(Str)
	all = ["/admin/jobs"]
}

# rocx: generated from the routes: rocx build writes it.
