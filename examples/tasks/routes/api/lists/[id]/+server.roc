import pf.Server
import pf.Endpoint
import pf.Random
import crypto.Uuid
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
	list = Store.list!(params.id)?
	tasks = Store.tasks!(params.id)?
	people = Store.people!()?
	today = Store.today!()?
	Ok({ id: list.id, name: list.name, tasks, people, me: context.me, today })
}

## What POST /api/lists/:id is sent: a new task, read and checked by `TaskForm.adding` (D-093), from
## the form or as JSON. The page's action sends it as the form's fields too, written by the same
## form (D-249), with the key the page guessed the task by.
post_body = TaskForm.adding

## POST /api/lists/:id: a new task, last on the list, from the form under it
## (`components/AddTask.rocx`); its id. `body` is the form's record, checked: a title, and maybe a
## day, a person and a key. A form that doesn't pass is refused with each field's issues (422) before
## this runs. The key is the page's, which showed the task before it was in (`Tasks.added`): a
## UUID, as the form checks (the older tasks' `task-<id>` is refused); the browser's are random, so
## they don't collide. A plain form posts none, so one is made here, as the page makes its own.
post! : { request : Server.Request, params : { id : I64 }, context : Middlewares.Context, body : TaskForm.Adding } => Try(I64, Endpoint.Refusal)
post! = |{ params, body, .. }| {
	# Who it is for is checked here, against the team in the database: a form can't know.
	known =
		match body.assignee {
			Ok(person) => Store.is_person!(person)?
			Err(Missing) => Bool.True
		}
	if known {
		key = body.key ?? Uuid.v4(Random.bytes!(16))
		Ok(Store.add!(params.id, { key: key, title: body.title, due: body.due, assignee: body.assignee })?)
	} else {
		Err(Issues.refusal([{ field: "assignee", code: Custom("unknown", "Choose someone on the team"), message: "Choose someone on the team" }]))
	}
}
