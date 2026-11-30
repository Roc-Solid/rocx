import pf.Server
import pf.Endpoint
import ../../../I18n
import ../../../Posts
import ../../../Site
import ../../../Xml
import ../../../Authors

## GET /<lang>/feed.xml: the language's Atom feed, every post with its whole text (`/en/feed.xml`,
## `/pl/feed.xml`: a route's directory may name a file). A language the journal isn't written in has
## none: 404.
get! : { request : Server.Request, params : { lang : Str }, context : c } => Try(Server.Response, Endpoint.Refusal)
get! = |{ request, params, .. }| {
	lang = params.lang
	if !I18n.known(lang) {
		Err(NotFound)
	} else {
		origin = Site.origin!(request)
		items = Posts.in_lang(lang).map(
			|entry| {
				post = entry.post
				{ title: post.title, url: "${origin}${Posts.url(entry)}", date: post.date, author: Authors.name_of(post.author), tags: post.tags, summary: post.summary, html: Posts.html(entry) }
			},
		)
		feed = Xml.atom({ lang, title: "Journal", subtitle: I18n.t(lang, "site.tagline"), self: "${origin}/${lang}/feed.xml", home: "${origin}/${lang}", items })
		Ok(Server.response(200, [{ name: "content-type", value: "application/atom+xml; charset=utf-8" }], feed))
	}
}
