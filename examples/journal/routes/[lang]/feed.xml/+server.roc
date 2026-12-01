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
	match I18n.from_tag(params.lang) {
		Err(Unknown) => Err(NotFound)
		Ok(lang) => {
			origin = Site.origin!(request)
			items = Posts.in_lang(lang).map(
				|entry| {
					post = entry.post
					{ title: post.title, url: "${origin}${Posts.url(entry)}", date: post.date, author: Authors.name_of(post.author), tags: post.tags, summary: post.summary, html: Posts.html(entry) }
				},
			)
			tag = I18n.tag(lang)
			feed = Xml.atom({ lang: tag, title: "Journal", subtitle: I18n.t(lang, "site.tagline"), self: "${origin}/${tag}/feed.xml", home: "${origin}/${tag}", items })
			Ok(Server.response(200, [{ name: "content-type", value: "application/atom+xml; charset=utf-8" }], feed))
		}
	}
}
