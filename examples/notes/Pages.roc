import Note
import Token

## What each signed-in page reads from the server, as its endpoint answers it (under `api/` at the
## page's path: `GET /api` for the notebook). A note's page and its editor read the JSON API's
## (`GET /api/notes/<id>` and `GET /api/me`) instead. The route files answer with these, and
## `Generated/Api`, the app's contract, gives each page's read the same type in both halves (D-037).
Pages := [].{

	## The notebook (`/`): your notes, or a search's, and your tags.
	Home : { email : Str, query : Str, tag : Str, archived : Bool, notes : List(Note.Summary), tags : List(Note.Tagged) }

	## A new note's page (`/new`).
	Blank : { email : Str }

	## Settings (`/settings`): your personal access tokens, and where the MCP server is.
	Settings : { email : Str, mcp : Str, tokens : List(Token.Listed) }
}
