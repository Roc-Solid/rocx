import pf.Db
import pf.Endpoint
import time.Date
import Tasks

## The app's data in SQLite, a file beside the server (the tables are
## `migrations/0001_tables.sql`). Only the endpoints (`routes/**/+server.roc`) use it: it imports
## `pf.Db`, which only the server has, so no page or component may import it (`rocx generate --client`
## warns if one does).
Store := [].{

	## What a task's row reads into. `due` and `assignee` may be null in the database, so they are
	## `Db.Nullable`: `Null`, or `Some(value)`.
	Row : { id : I64, title : Str, notes : Str, due : Db.Nullable(Str), assignee : Db.Nullable(Str), done : Bool }

	## Why the store couldn't do something.
	Problem : [NotFound, DbErr(Str), BadRow(Str)]

	## A task as the endpoints send it: a null is `""` there, as a form posts it.
	task_of : Row -> Tasks.Task
	task_of = |row| {
		id: row.id,
		title: row.title,
		notes: row.notes,
		due: or_empty(row.due),
		assignee: or_empty(row.assignee),
		done: row.done,
	}

	## An endpoint's refusal for a problem: a 404, or a failure (`Failed`), whose why the platform
	## logs with the request, never sending it to the client (a plain 500): the database's text can
	## name the app's tables, columns and values.
	refusal : Problem -> Endpoint.Refusal
	refusal = |problem|
		match problem {
			NotFound => NotFound
			DbErr(why) | BadRow(why) => Failed(why)
		}

	## Today, as SQLite has it (`2026-11-24`, in UTC): what a task's due day is counted from.
	today! : {} => Try(Str, Problem)
	today! = |{}| {
		row : { today : Str }
		row = Db.one!("select date('now') as today", [])?
		Ok(row.today)
	}

	## Everyone on the team, by name.
	people! : {} => Try(List(Tasks.Person), Problem)
	people! = |{}| Ok(Db.all!("select id, name from people order by name", [])?)

	## Every list, oldest first, with its counts.
	lists! : {} => Try(List(Tasks.Summary), Problem)
	lists! = |{}| {
		rows : List({ id : I64, name : Str, open : I64, done : I64 })
		rows = Db.all!(
			"select l.id, l.name, count(t.id) filter (where not t.done) as open, count(t.id) filter (where t.done) as done from lists l left join tasks t on t.list_id = l.id group by l.id order by l.id",
			[],
		)?
		Ok(rows.map(|row| { id: row.id, name: row.name, open: row.open.to_u64_wrap(), done: row.done.to_u64_wrap() }))
	}

	## A new list, named `name`: its id.
	add_list! : Str => Try(I64, Problem)
	add_list! = |name| {
		row : { id : I64 }
		row = Db.one!("insert into lists (name) values ($1) returning id", [Text(name)])?
		Ok(row.id)
	}

	## The list `id` (as its URL has it, a number: D-092): its name.
	list! : I64 => Try({ id : I64, name : Str }, Problem)
	list! = |id| {
		row : { name : Str }
		row = Db.one!("select name from lists where id = $1", [Int(id)])?
		Ok({ id, name: row.name })
	}

	## The list's tasks, in their order.
	tasks! : I64 => Try(List(Tasks.Task), Problem)
	tasks! = |list| {
		rows : List(Row)
		rows = Db.all!("select id, title, notes, due, assignee, done from tasks where list_id = $1 order by position, id", [Int(list)])?
		Ok(rows.map(Store.task_of))
	}

	## The task `id`, and the list it is on.
	task! : I64 => Try({ task : Tasks.Task, list : { id : I64, name : Str } }, Problem)
	task! = |id| {
		row : { id : I64, title : Str, notes : Str, due : Db.Nullable(Str), assignee : Db.Nullable(Str), done : Bool, list_id : I64, list_name : Str }
		row = Db.one!(
			"select t.id, t.title, t.notes, t.due, t.assignee, t.done, l.id as list_id, l.name as list_name from tasks t join lists l on l.id = t.list_id where t.id = $1",
			[Int(id)],
		)?
		Ok({ task: Store.task_of({ id: row.id, title: row.title, notes: row.notes, due: row.due, assignee: row.assignee, done: row.done }), list: { id: row.list_id, name: row.list_name } })
	}

	## A new task, last on its list: its id.
	add! : I64, { title : Str, due : Try(Date, [Missing]), assignee : Try(Str, [Missing]) } => Try(I64, Problem)
	add! = |list, { title, due, assignee }| {
		row : { id : I64 }
		row = Db.one!(
			"insert into tasks (list_id, title, due, assignee, position) values ($1, $2, $3, $4, (select coalesce(max(position) + 1, 0) from tasks where list_id = $1)) returning id",
			[Int(list), Text(title), nullable(due.map_ok(Date.to_iso_str)), nullable(assignee)],
		)?
		Ok(row.id)
	}

	## The task `id`, changed as its page's form says.
	save! : I64, { title : Str, notes : Str, due : Try(Date, [Missing]), assignee : Try(Str, [Missing]), done : Bool } => Try({}, Problem)
	save! = |id, { title, notes, due, assignee, done }| {
		changed = Db.run!(
			"update tasks set title = $2, notes = $3, due = $4, assignee = $5, done = $6 where id = $1",
			[Int(id), Text(title), Text(notes), nullable(due.map_ok(Date.to_iso_str)), nullable(assignee), Bool(done)],
		)?
		if (changed == 0) Err(NotFound) else Ok({})
	}

	## The task `id` done, or open again.
	toggle! : I64, Bool => Try({}, Problem)
	toggle! = |id, done| {
		changed = Db.run!("update tasks set done = $2 where id = $1", [Int(id), Bool(done)])?
		if (changed == 0) Err(NotFound) else Ok({})
	}

	## The task `id` gone, and the list it was on (to go back to; 0 when it was gone already). Gone
	## already is no problem: a delete sent twice deletes once.
	remove! : I64 => Try(I64, Problem)
	remove! = |id| {
		rows : List({ list_id : I64 })
		rows = Db.all!("delete from tasks where id = $1 returning list_id", [Int(id)])?
		Ok(rows.first().map_ok(|row| row.list_id) ?? 0)
	}

	## The task `id` moved to place `to` on its list, the others closing up around it: the same
	## `Tasks.moved` the page applied while the move was on its way, then each task's position
	## written as its place in that order. In a transaction, so two moves at once take turns (on
	## SQLite it holds the write lock from its start).
	move! : Tasks.Move => Try({}, Problem)
	move! = |move|
		Db.transaction!(
			|{}| {
				list : { list_id : I64 }
				list = Db.one!("select list_id from tasks where id = $1", [Int(move.id)])?
				order = Tasks.moved(Store.tasks!(list.list_id)?, move)
				# Each task's position is where its id is in `order`, a JSON list (json_each's key
				# is its place, from 0).
				_ = Db.run!(
					"update tasks set position = (select key from json_each($2) where value = tasks.id) where list_id = $1",
					[Int(list.list_id), Text(Json.to_str(order.map(|task| task.id)))],
				)?
				Ok({})
			},
		)

	## Whether `id` is someone on the team.
	is_person! : Str => Try(Bool, Problem)
	is_person! = |id| {
		rows : List({ id : Str })
		rows = Db.all!("select id from people where id = $1", [Text(id)])?
		Ok(!rows.is_empty())
	}
}

## `Null` for a value left out, as the database stores it.
nullable : Try(Str, [Missing]) -> Db.Value
nullable = |value|
	match value {
		Ok(text) => Text(text)
		Err(Missing) => Null
	}

or_empty : Db.Nullable(Str) -> Str
or_empty = |value|
	match value {
		Null => ""
		Some(text) => text
	}
