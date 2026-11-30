import pf.Server
import pf.Endpoint
import forms.Issues
import ../../../../Middlewares
import ../../../../Store
import ../../../../Tasks
import ../../../../TaskForm

## GET /api/lists/:id: the list, its tasks in their order, the team, who you are, and today. The
## list's page reads it as it renders, and again after every change it sends. The id is a number
## (`params : { id : I64 }`, D-092): a path whose part isn't one is a 404 before this runs.
get! : { request : Server.Request, params : { id : I64 }, context : Middlewares.Context } => Try(Tasks.Sheet, Endpoint.Refusal)
get! = |{ params, context, .. }| {
	list = Store.list!(params.id).map_err(Store.refusal)?
	tasks = Store.tasks!(params.id).map_err(Store.refusal)?
	people = Store.people!({}).map_err(Store.refusal)?
	today = Store.today!({}).map_err(Store.refusal)?
	Ok({ id: list.id, name: list.name, tasks, people, me: context.me, today })
}

## What POST /api/lists/:id is sent: a new task, read and checked by `TaskForm.adding` (D-093), from
## the form or as JSON. The page reads what the form sent with it too, to show the task in the
## list while it is on its way (`use_submissions!`).
post_body = TaskForm.adding

## POST /api/lists/:id: a new task, last on the list, from the form under it
## (`components/AddTask.rocx`); its id. `body` is the form's record, checked: a title, and maybe a
## day and a person. A form that doesn't pass is refused with each field's issues (422) before this
## runs.
post! : { request : Server.Request, params : { id : I64 }, context : Middlewares.Context, body : TaskForm.Adding } => Try(I64, Endpoint.Refusal)
post! = |{ params, body, .. }| {
	# Who it is for is checked here, against the team in the database: a form can't know.
	known =
		match body.assignee {
			Ok(person) => Store.is_person!(person).map_err(Store.refusal)?
			Err(Missing) => Bool.True
		}
	if known {
		Store.add!(params.id, body).map_err(Store.refusal)
	} else {
		Err(Issues.refusal([{ field: "assignee", code: Custom("unknown", "Choose someone on the team"), message: "Choose someone on the team" }]))
	}
}
