## Written by rocx build from the app's routes/: a path for every page, so a link to a page that
## isn't there doesn't compile. Edit the routes, not this file.
import pf.Server

Paths := [].{
	## /, from routes/+page.rocx
	root : Str
	root = "/"

	## /broken, from routes/broken/+page.rocx
	broken : Str
	broken = "/broken"

	## /links, from routes/links/+page.rocx
	links : Str
	links = "/links"

	## /local, from routes/local/+page.rocx
	local : Str
	local = "/local"

	## /members, from routes/(members)/members/+page.rocx
	members : Str
	members = "/members"

	## /posts/[slug], from routes/posts/[slug]/+page.rocx
	posts_slug : { slug : Str } -> Str
	posts_slug = |params| "/posts/${Server.encode_segment(params.slug)}"

	## /things/[id], from routes/things/[id]/+page.rocx
	things_id : { id : Str } -> Str
	things_id = |params| "/things/${Server.encode_segment(params.id)}"

	## Every page with no params: what a static build writes.
	all : List(Str)
	all = ["/broken", "/links", "/local", "/members", "/"]
}

# rocx: generated from the routes: rocx build writes it.
