## Written by rocx build from the app's routes/: a path for every page, so a link to a page that
## isn't there doesn't compile. Edit the routes, not this file.
Paths := [].{
	## /, from routes/+page.rocx
	root : Str
	root = "/"

	## /account, from routes/(signed-in)/account/+page.rocx
	account : Str
	account = "/account"

	## /sign-in, from routes/sign-in/+page.rocx
	sign_in : Str
	sign_in = "/sign-in"

	## /sign-in/code, from routes/sign-in/code/+page.rocx
	sign_in_code : Str
	sign_in_code = "/sign-in/code"

	## /sign-in/link, from routes/sign-in/link/+page.rocx
	sign_in_link : Str
	sign_in_link = "/sign-in/link"

	## Every page with no params: what a static build writes.
	all : List(Str)
	all = ["/sign-in/code", "/sign-in/link", "/account", "/sign-in", "/"]
}

# rocx: generated from the routes: rocx build writes it.
