import pf.Db

## What the check's tests read through a type alias: each row right, or wrong in the one way its
## comment says, or not read, and listed so.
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
			Aliases.looked!(1).is_ok(),
			Aliases.everything!().is_ok(),
		]
		Str.join_with(said.map(|ok| if (ok) "ok" else "failed"), " ")
	}

	## A row of the module's own type, which the check app names `Aliases.Row`.
	Row : { id : I64, body : Str }

	## The rows of a statement: an alias of what they come in, written out before the row is taken.
	Rows : List(Row)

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

	## Not read: the rows go on into `.map`, which the check doesn't follow.
	ids! : () => Try(List(I64), [DbErr(Str), BadRow(Str)])
	ids! = || Ok(Db.all!("select id from notes", [])?.map(Aliases.id_of))

	## A row's id.
	id_of : { id : I64 } -> I64
	id_of = |row| row.id

	## Not read: a row the module keeps to itself, with a parameter, which rocx doesn't write out.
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

	## Wrong: a field the statement doesn't return, in a row that may not be there, whose binding's
	## type is an alias of `[Found(Kept), Missing]` the module keeps to itself (`Lookup`, below).
	looked! : I64 => Try(I64, [DbErr(Str), BadRow(Str)])
	looked! = |id| {
		row : Lookup
		row = Db.maybe!("select id as idd, body from notes where id = $1", [Int(id)])?
		match row {
			Found(found) => Ok(found.id)
			Missing => Ok(0)
		}
	}

	## Right: rows through an alias of their list (`Rows`), read by the function's result.
	everything! : () => Try(Rows, [DbErr(Str), BadRow(Str)])
	everything! = || Db.all!("select id, body from notes order by id", [])
}

## A row this module keeps to itself, which the check app can't name: rocx writes out what it
## stands for, on one line, without its comments.
Kept : {
	id : I64, # the note's
	body : Str,
}

## A row kept to the module, with a parameter.
Pair(a) : { id : a, body : Str }

## A row that may not be there, kept to the module.
Lookup : [Found(Kept), Missing]
