import pf.Server
import pf.Endpoint
import pf.Search
import ../../../../Middlewares
import ../../../../Note
import ../../../../Notebook

## GET /api/notes: your notes, pinned first, then the latest changed: `?archived=true` for the
## archived ones, `?tag=work` for a tag's (once for each tag a note must have). Each with the start
## of its words.
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try(List(Note.Summary), Endpoint.Refusal)
get! = |{ request, context, .. }| {
	asked = Search.pairs(request.query)
	archived = asked.any(|pair| pair.name == "archived" and pair.value == "true")
	tags = asked.keep_if(|pair| pair.name == "tag").map(|pair| pair.value)
	Notebook.list!(context, { archived, tags })
}

## POST /api/notes: a new note, its title (1 to 200 characters), its body in Markdown, and its tags
## (letters, digits and dashes; 12 at most). The note, with its id. Refused to a read-only token.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { title : Str, body : Str, tags : List(Str) } } => Try(Note.Full, Endpoint.Refusal)
post! = |{ context, body, .. }| Notebook.create!(context, body)
