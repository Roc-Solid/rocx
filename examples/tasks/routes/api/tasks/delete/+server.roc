import pf.Server
import pf.Endpoint
import pf.Router
import ../../../../Middlewares
import ../../../../Store
import ../../../../Tasks
import ../../../../Generated/Api
import ../../../../Generated/Paths

## POST /api/tasks/delete: a task gone; the list it was on (0 when the task was gone already). A
## row's delete button posts here, and so does the task's own page. A browser's plain form wants a
## page back: it is sent to the list (the task's page is gone with it). The runtime and scripts get
## the list's id as JSON, and the runtime reads again what a delete changes: the list (when the task
## was gone already, whichever list the page shows, which may still have it), and the lists' counts.
## Not the task's own page, which would be a 404 before it goes to the list.
post! : { request : Server.Request, params : {}, context : Middlewares.Context, body : Tasks.Remove } => Try(I64, Endpoint.Refusal)
post! = |{ request, body, .. }| {
	list = Store.remove!(body.id)?
	match Endpoint.posted_by(request) {
		PlainForm => Err(Answer(Server.redirect(if (list == 0) Paths.root else Paths.lists_id({ id: list }))))
		Runtime | Other => {
			changed = if (list == 0) "/api/lists" else Endpoint.url_of(Api.get_lists_id({ id: list }))
			Router.revalidate!([changed, Endpoint.url_of(Api.get_team({}))])
			Ok(list)
		}
	}
}
