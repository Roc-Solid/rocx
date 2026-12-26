import pf.Server
import pf.Endpoint
import pf.Router
import ai.Ai
import ../../../../Notes

## POST /api/notes/summary: the notes, summed up in a sentence or two (`Ai.ask!`), and what that
## cost, in US dollars.
post! : { request : Server.Request, params : {}, context : c, body : {} } => Try({ text : Str, cost_usd : Dec }, Endpoint.Refusal)
post! = |_input| {
	# The page reads nothing again: this answer is all that changed, and reading `GET /api` again
	# would start a new chat.
	Router.revalidate!([])
	notes = Notes.all!()
	if notes.is_empty() {
		Ok({ text: "There are no notes yet.", cost_usd: 0.0 })
	} else {
		listed = Str.join_with(notes.map(|note| "- ${note.text}"), "\n")
		match Ai.ask!({ system: "Sum up these notes for the person who wrote them, in one plain sentence that speaks to them as you.", prompt: listed, effort: Low }) {
			Ok(reply) => Ok({ text: reply.text, cost_usd: reply.cost_usd })
			Err(problem) => Err(Status(502, Ai.explain(problem)))
		}
	}
}
