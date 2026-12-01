import pf.Server
import pf.Endpoint
import ../../../I18n
import ../../../Listing
import ../../../Posts
import ../../../Search

## GET /api/posts: the journal's posts, newest first. `?lang=en` (or `pl`) for one language's,
## `&tag=bread` for a tag's, `&author=iris-vale` for a writer's, `&q=night` for a search of titles
## and tags. Each post as lists show it, with its URL and its translations'. The search island reads
## one language's, as its page renders.
get! : { request : Server.Request, params : {}, context : c } => Try(List(Listing.Summary), Endpoint.Refusal)
get! = |{ request, .. }| {
	fields = Server.form_fields(request.query)
	asked = |name| fields.find_first(|field| field.name == name).map_ok(|field| field.value) ?? ""
	# `?lang=` left out is every language's.
	wanted = match asked("lang") {
		"" => Ok(All)
		tag => I18n.from_tag(tag).map_ok(|lang| One(lang))
	}
	match wanted {
		Err(Unknown) => Err(BadRequest("lang: the journal is written in ${Str.join_with(I18n.langs.map(I18n.tag), " and ")}, not ${asked("lang")}"))
		Ok(which) => {
			tag = asked("tag")
			author = asked("author")
			chosen =
				Posts.all
					.keep_if(
						|entry|
							match which {
								All => Bool.True
								One(lang) => entry.lang == lang
							},
					)
					.keep_if(|entry| tag.is_empty() or entry.post.tags.contains(tag))
					.keep_if(|entry| author.is_empty() or entry.post.author == author)
					.map(Posts.summary)
			Ok(Search.results(asked("q"), chosen))
		}
	}
}
