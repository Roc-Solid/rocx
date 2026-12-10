import pf.Db

## What the check's tests read through a type alias: each row wrong in the one way its comment
## says, or not checked, and listed so.
Aliases := [].{

	## Every statement run, and what each said: something for the server to answer.
	all! : () => Str
	all! = || {
		said = [
			Aliases.latest!("a").is_ok(),
			Aliases.named!(1).is_ok(),
			Aliases.ids!().is_ok(),
			Aliases.paired!().is_ok(),
			Aliases.kept_list!().is_ok(),
		]
		Str.join_with(said.map(|ok| if (ok) "ok" else "failed"), " ")
	}

	## A row of the module's own type, which the check app names `Aliases.Row`.
	Row : { id : I64, body : Str }

	## Wrong: a field the statement doesn't return, in a row the module keeps to itself (`Kept`,
	## below), read by the function's result.
	latest! : Str => Try([Found(Kept), Missing], [DbErr(Str), BadRow(Str)])
	latest! = |body| Db.maybe!("select id as idd, body from notes where body = $1", [Text(body)])

	## Wrong: a field the statement doesn't return, in a row of the module's own type, read by a
	## binding.
	named! : I64 => Try(Str, [NotFound, DbErr(Str), BadRow(Str)])
	named! = |id| {
		row : Aliases.Row
		row = Db.one!("select id, body as text from notes where id = $1", [Int(id)])?
		Ok(row.body)
	}

	## Not checked: the rows go on into `.map`, and no annotation gives their type.
	ids! : () => Try(List(I64), [DbErr(Str), BadRow(Str)])
	ids! = || Ok(Db.all!("select id from notes", [])?.map(Aliases.id_of))

	## A row's id.
	id_of : { id : I64 } -> I64
	id_of = |row| row.id

	## Not checked: a row the module keeps to itself, with a parameter, which rocx doesn't write out.
	paired! : () => Try(List(Pair(I64)), [DbErr(Str), BadRow(Str)])
	paired! = || Db.all!("select id, body from notes", [])

	## Wrong: a field the statement doesn't return, in a row the module keeps to itself, read by the
	## function's result: its whole body, on the lines after `kept_list! = ||`.
	kept_list! : () => Try(List(Kept), [DbErr(Str), BadRow(Str)])
	kept_list! = ||
		Db.all!(
			"select id, body as text from notes order by id",
			[],
		)
}

## A row this module keeps to itself, which the check app can't name: rocx writes out what it
## stands for, on one line, without its comments.
Kept : {
	id : I64, # the note's
	body : Str,
}

## A row kept to the module, with a parameter.
Pair(a) : { id : a, body : Str }
