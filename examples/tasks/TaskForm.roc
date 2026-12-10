import crypto.Uuid
import forms.Form
import forms.Value
import time.Date

## The app's forms, each written once with packages/forms. The endpoint a form posts to names the
## one its body is read with (`post_body = TaskForm.adding`, D-093): what was posted, a form or
## JSON alike, is read with it into a typed record, or refused (422) with each field's issues; the
## add and new-list forms check what is typed with the very same rules as it is typed (`LiveForm`).
TaskForm := [].{

	## A new task, as `adding` reads it: a title, and maybe a day it is due and someone to do it.
	## `key` is the name the browser gives a task it shows before the server has it (`Tasks.added`):
	## a random UUID, as the browser's keys are, so they don't collide; a plain form posts none, and
	## the server makes one.
	Adding : { title : Str, due : Try(Date, [Missing]), assignee : Try(Str, [Missing]), key : Try(Str, [Missing]) }

	## A task as `editing` reads it.
	Editing : { title : Str, notes : Str, due : Try(Date, [Missing]), assignee : Try(Str, [Missing]), done : Bool }

	## A task's title: something to read, not a novel.
	title : Form(Str)
	title = Form.text("title", [Trim, CollapseSpaces, Required, MaxLength(120)])

	## A new task, from the form under a list: a title, and maybe a day it is due and someone to do it.
	## Its page sends it as an action, its fields written by this same form (`Form.write`, D-249):
	## each record field's name is the form field it is.
	adding : Form(TaskForm.Adding)
	adding = {
		title: TaskForm.title,
		due: Form.optional("due", Value.date([])),
		assignee: Form.optional("assignee", Value.text([Trim])),
		key: Form.optional("key", Value.text([Trim]).check(Uuid.is_uuid, Custom("uuid", "Name a new task by a UUID"))),
	}.Form

	## A task as its page edits it: everything about it.
	editing : Form(TaskForm.Editing)
	editing = {
		title: TaskForm.title,
		notes: Form.text("notes", [Trim, MaxLength(2000)]),
		due: Form.optional("due", Value.date([])),
		assignee: Form.optional("assignee", Value.text([Trim])),
		done: Form.checkbox("done", []),
	}.Form

	## A new list, from the front page: its name.
	new_list : Form(Str)
	new_list = Form.text("name", [Trim, CollapseSpaces, Required, MaxLength(60)])
}

expect TaskForm.adding.parse_body("title=++Book+the+van++&due=&assignee=") == Ok({ title: "Book the van", due: Err(Missing), assignee: Err(Missing), key: Err(Missing) })
expect TaskForm.adding.parse_body("title=Book+the+van&due=2026-12-01&assignee=jun").map_ok(|task| task.due.map_ok(Date.to_iso_str)) == Ok(Ok("2026-12-01"))
expect TaskForm.adding.parse_body("title=+&due=2026-02-30&assignee=").map_err(|issues| issues.map(|issue| issue.field)) == Err(["title", "due"])
# A task the page adds is written as the fields a form posts, and read back as it was (D-249).
expect {
	van = { title: "Book the van", due: Date.from_iso_str("2026-12-01").map_err(|_| Missing), assignee: Err(Missing), key: Ok("9f1c2b7e-1d2a-4c3b-8e4f-5a6b7c8d9e0f") }
	TaskForm.adding.write(van) == Ok([{ name: "title", value: "Book the van" }, { name: "due", value: "2026-12-01" }, { name: "key", value: "9f1c2b7e-1d2a-4c3b-8e4f-5a6b7c8d9e0f" }])
}
expect {
	van = { title: "Book the van", due: Err(Missing), assignee: Ok("jun"), key: Ok("0b7c1e7a-3f4d-4a52-9d1e-6f0a2b3c4d5e") }
	TaskForm.adding.write(van).map_ok(|fields| TaskForm.adding.parse(fields)) == Ok(Ok(van))
}
# A key that isn't a UUID (an old task's `task-7`) is refused: it could be another task's.
expect TaskForm.adding.parse_body("title=Book+the+van&key=task-7").map_err(|issues| issues.map(|issue| issue.field)) == Err(["key"])
expect TaskForm.editing.parse_body("title=Pick+a+date&notes=&due=&assignee=mila&done=on").map_ok(|task| task.done) == Ok(Bool.True)
expect TaskForm.editing.parse_body("title=Pick+a+date&notes=&due=&assignee=mila").map_ok(|task| task.done) == Ok(Bool.False)
expect TaskForm.new_list.parse_body("name=Team++offsite") == Ok("Team offsite")
