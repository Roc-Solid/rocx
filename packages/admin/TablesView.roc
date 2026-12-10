import Admin
import Catalog
import Form
import Listing
import Paging
import Widget

## The tables admin's pages as data (packages/admin's tables tree, `Tables/routes/`, D-167): what
## its endpoints send and its pages draw, made from what the catalog says of the tables, the app's
## options and the rows read. Every link is a whole path: the admin's (`mount`), then the table's
## page (`/books`, `/books/row?k.id=7`, `/books/new`, `/books/delete?k.id=7`). On no platform, so the
## browser's half has it, and the docs site draws the pages from made-up tables with it.
TablesView := [].{

	## A link: what it says, and where it goes.
	Link : { label : Str, href : Str }

	## A table in the sidebar and on the front page: its name and label, about how many rows it has
	## (`estimate`, -1 unknown), what it is (`comment`), its list, and its new row's page ("" when
	## rows aren't added here).
	Item : { name : Str, label : Str, estimate : I64, comment : Str, href : Str, add : Str }

	## What every page has: the admin's title, what the sidebar says of it (`note`), its front page
	## (`home`), the app's link back (`back`, "" `href` for none), whether the visitor may change
	## anything (`edit`), the tables, and what the app's options name that the schema doesn't have
	## (`problems`: while there are any, no table is shown).
	Frame : { title : Str, note : Str, home : Str, back : Link, edit : Bool, items : List(Item), problems : List(Str) }

	## A value as a page shows it: its text (cut, on one line, a boolean as yes or no), whether it is
	## null, a moment in UTC (`utc`), JSON (`code`), and the row it refers to (`href`, "" for none).
	Cell : { text : Str, null : Bool, utc : Bool, code : Bool, href : Str }

	## An input of a list's filter: its field, its type (`text`, `number`, `date`…), its step, its
	## value, whether the list ignored it (`invalid`), what it says to a screen reader (`label`),
	## and its placeholder.
	Input : { field : Str, type : Str, step : Str, value : Str, invalid : Bool, label : Str, placeholder : Str }

	## A select of a list's filter ("" `field` for none): its options (value and text), the one
	## chosen, whether the list ignored it, its label and its class.
	Select : { field : Str, options : List((Str, Str)), selected : Str, invalid : Bool, label : Str, class : Str }

	## A column's filter, under its heading: an input of a text it contains or is (`Text`: `text`), a
	## range's two (`Range`: `from`, `to`), or a select of its values (`Select`: `select`); and a
	## select of empty or not (`nulls`), and notes of values it ignored.
	Filter : { kind : [Text, Range, Select], text : Input, from : Input, to : Input, select : Select, nulls : Select, notes : List(Str) }

	## A column's heading in a list: its label, the link that sorts by it, the arrow of the sort it
	## is (`▲`, `▼`, ""), and its filter.
	Head : { label : Str, href : Str, arrow : Str, filter : Filter }

	## A table's rows, a page of them: the table, its label and comment, the new row's page ("" for
	## none); its search (`search`: shown or not, its value, what it looks in, the list's other
	## fields it keeps, and the link that clears it); its filters' form (`filters`: the fields it
	## keeps, and the link that clears them, "" for none); each column's heading; the rows, each its
	## page ("" when the table has no key) and its cells; what an empty list says; its pages; and
	## what a form just did (`notice`, `TablesView.notice`).
	Listed : {
		table : Str,
		label : Str,
		comment : Str,
		add : Str,
		list : Str,
		search : { shown : Bool, value : Str, placeholder : Str, kept : List({ name : Str, value : Str }), clear : Str },
		filters : { kept : List({ name : Str, value : Str }), clear : Str },
		heads : List(Head),
		rows : List({ href : Str, cells : List(Cell) }),
		empty : Str,
		pages : { total : U64, first : U64, last : U64, links : List({ label : Str, href : Str, on : Bool, gap : Bool }) },
		notice : Str,
	}

	## A field of a row's form: its form name (`v.<column>`) and element id, its label, what the
	## column is (`about`: its comment) and its type (`type`), whether it is written here (else only
	## shown, as `cell`), how it is edited (`kind`: an input of text, a text `Area`, one of `Code`, a
	## UUID's, a number's (`Integer`, `Decimal`), a `Checkbox`, a `Select`, a date's (`Day`), a
	## moment's (`Moment`, `MomentUtc`), a time's), its value and whether it is null, whether it must
	## be filled, its longest (0 for any), a select's options and what its empty option says ("" for
	## none), a text area's rows, and the row a foreign key refers to now (`open`, "" for none).
	Field : { name : Str, id : Str, label : Str, about : Str, type : Str, writable : Bool, kind : [Text, Area, Code, Uuid, Integer, Decimal, Checkbox, Select, Day, Moment, MomentUtc, Time], value : Str, null : Bool, required : Bool, longest : U64, options : List((Str, Str)), empty : Str, rows : U64, open : Str, cell : Cell }

	## What a form just did, which the page it went on to says: a row added, saved, sent with
	## nothing changed, or deleted; `Nothing` on a page no form went to. A link says it as `done=`
	## (`TablesView.done_text`), which the page reads back (`TablesView.done_of`).
	Done : [Created, Saved, Unchanged, Deleted, Nothing]

	## A row's page: its table and label, what it is called (`heading`), whether it is a new row,
	## the list's page, its key (the form's `k.` fields; [] for a new row), whether its form writes
	## anything, the question before deleting it ("" for none), its fields, and what a form just did.
	Row : { table : Str, label : Str, heading : Str, creating : Bool, list : Str, key : List({ name : Str, value : Str }), writes : Bool, delete : Str, fields : List(Field), notice : Str }

	## The question before deleting a row: its table and label, what it is called, the list's page,
	## its key, its key said (`id 7`), and its page (`keep`).
	Deleting : { table : Str, label : Str, title : Str, list : Str, key : List({ name : Str, value : Str }), described : Str, keep : Str }

	## The frame, from the admin's path, title, link back, what the visitor may do, the tables it
	## shows, and what its options name that the schema doesn't have.
	frame : { mount : Str, title : Str, dialect : [Postgres, Sqlite], back : Link, access : Admin.Access, tables : List(Admin.Shown), problems : List(Str) } -> Frame
	frame = |given| {
		items = given.tables.map(
			|shown| {
				name = shown.table.name
				{ name, label: Admin.label(shown), estimate: shown.table.estimate, comment: shown.table.comment, href: TablesView.list_link(given.mount, name, []), add: if (may_create(given.access, shown)) TablesView.new_link(given.mount, name) else "" }
			},
		)
		note = if (given.dialect == Sqlite) "Tables, in SQLite" else "Tables, in Postgres"
		{ title: given.title, note, home: given.mount, back: given.back, edit: given.access == Edit, items, problems: given.problems }
	}

	## A table's list: its rows, a page of them, as the query (`state`) asks.
	listed : { mount : Str, tables : List(Admin.Shown), access : Admin.Access, shown : Admin.Shown, state : Listing.State, page : Paging.Page, rows : List(Catalog.Row), done : Done } -> Listed
	listed = |given| {
		mount = given.mount
		shown = given.shown
		state = given.state
		name = shown.table.name
		columns = Admin.listed(shown)
		key = Admin.key(shown)
		at = |changed| TablesView.list_link(mount, name, list_params(name, changed))
		heads = columns.map(
			|column| {
				now = state.sort.first() ?? { column: "", descending: Bool.False }
				arrow = if (now.column != column.name) "" else if (now.descending) "▼" else "▲"
				{ label: Admin.column_label(shown, column.name), href: at(Listing.sorted_by(state, column.name)), arrow, filter: filter_of(shown, state, column) }
			},
		)
		rows = given.rows.map(
			|found| {
				key_values = key.map(|each| { name: each.name, value: Catalog.cell(found, columns.len() + (key.find_first_index(|other| other.name == each.name) ?? 0)) })
				href = if (key.is_empty()) "" else TablesView.row_link(mount, name, key_values)
				cells = columns.map_with_index(|column, i| cell_of(mount, given.tables, shown, column, Catalog.cell(found, i), Catalog.null_at(found, i), 80))
				{ href, cells }
			},
		)
		filtering = !state.filters.is_empty() or !state.invalid.is_empty()
		kept = |changed| list_params(name, changed).keep_if(|each| !each.value.is_empty())
		searched = Admin.searchable(shown)
		range = Paging.shows(given.page)
		links =
			if given.page.pages <= 1 {
				[]
			} else {
				Paging.links(given.page).map(
					|each|
						match each {
							Number(n) => { label: n.to_str(), href: at({ ..state, page: n }), on: n == given.page.number, gap: Bool.False }
							Gap => { label: "…", href: "", on: Bool.False, gap: Bool.True }
						},
				)
			}
		{
			table: name,
			label: Admin.label(shown),
			comment: shown.table.comment,
			add: if (may_create(given.access, shown)) TablesView.new_link(mount, name) else "",
			list: TablesView.list_link(mount, name, []),
			search: {
				shown: !searched.is_empty(),
				value: state.search,
				placeholder: Str.join_with(searched.map(|column| Admin.column_label(shown, column.name)), ", "),
				kept: kept({ ..state, search: "", page: 1 }),
				clear: if (state.search.is_empty()) "" else at({ ..state, search: "", page: 1 }),
			},
			filters: {
				kept: kept({ ..state, filters: [], page: 1 }),
				clear: if (filtering) at({ ..state, filters: [], invalid: [], page: 1 }) else "",
			},
			heads,
			rows,
			empty: if (state.search.is_empty() and !filtering) "No rows." else "No rows like that.",
			pages: { total: given.page.total, first: range.first, last: range.last, links },
			notice: TablesView.notice(given.done),
		}
	}

	## A row's page: its form (`key` [] for a new row), its `values` (each column's text and whether
	## it is null), a reference's `options`, and what a form just did. Someone who may only look sees
	## the values.
	row : { mount : Str, tables : List(Admin.Shown), access : Admin.Access, shown : Admin.Shown, key : List({ name : Str, value : Str }), values : List({ name : Str, value : Str, null : Bool }), options : List({ column : Str, options : List((Str, Str)) }), done : Done } -> Row
	row = |given| {
		mount = given.mount
		shown = given.shown
		name = shown.table.name
		creating = given.key.is_empty()
		doing = if (creating) Creating else Editing
		value_of = |column| given.values.find_first(|each| each.name == column.name) ?? { name: column.name, value: "", null: Bool.True }
		columns = Admin.visible(shown).keep_if(|column| !creating or Admin.writable(shown, given.access, column, Creating))
		fields = columns.map_with_index(
			|column, i| {
				current = value_of(column)
				kind = Admin.widget(shown, column)
				options = (given.options.find_first(|each| each.column == column.name) ?? { column: "", options: [] }).options
				field_of({
					name: "v.${column.name}",
					id: "field-${i.to_str()}",
					label: Admin.column_label(shown, column.name),
					column,
					kind,
					current,
					creating,
					options,
					writable: Admin.writable(shown, given.access, column, doing),
					open: open_link(mount, given.tables, kind, current),
					cell: cell_of(mount, given.tables, shown, column, current.value, current.null, 0),
				})
			},
		)
		{
			table: name,
			label: Admin.label(shown),
			heading: if (creating) "Add to ${Admin.label(shown)}" else TablesView.row_title(shown, given.key, given.values),
			creating,
			list: TablesView.list_link(mount, name, []),
			key: given.key,
			writes: given.access == Edit and fields.any(|field| field.writable),
			delete: if (!creating and given.access == Edit and shown.options.delete) TablesView.delete_link(mount, name, given.key) else "",
			fields,
			notice: TablesView.notice(given.done),
		}
	}

	## The question before deleting the row of `key`, called `title`.
	deleting : { mount : Str, shown : Admin.Shown, key : List({ name : Str, value : Str }), title : Str } -> Deleting
	deleting = |given| {
		name = given.shown.table.name
		{
			table: name,
			label: Admin.label(given.shown),
			title: given.title,
			list: TablesView.list_link(given.mount, name, []),
			key: given.key,
			described: Str.join_with(given.key.map(|{ name: column, value: value }| "${Admin.column_label(given.shown, column)} ${value}"), ", "),
			keep: TablesView.row_link(given.mount, name, given.key),
		}
	}

	## A table's list (`/books`), with a query's params (each that isn't "").
	list_link : Str, Str, List({ name : Str, value : Str }) -> Str
	list_link = |mount, table, params| Form.link("${mount}/${Form.encode(table)}", params)

	## A row's page (`/books/row?k.id=7`).
	row_link : Str, Str, List({ name : Str, value : Str }) -> Str
	row_link = |mount, table, key| Form.link("${mount}/${Form.encode(table)}/row", key.map(|{ name: column, value: value }| { name: "k.${column}", value: value }))

	## A table's new row's page (`/books/new`).
	new_link : Str, Str -> Str
	new_link = |mount, table| "${mount}/${Form.encode(table)}/new"

	## The question before deleting a row (`/books/delete?k.id=7`).
	delete_link : Str, Str, List({ name : Str, value : Str }) -> Str
	delete_link = |mount, table, key| Form.link("${mount}/${Form.encode(table)}/delete", key.map(|{ name: column, value: value }| { name: "k.${column}", value: value }))

	## What a row's page calls it: its title column's value, else its key's values.
	row_title : Admin.Shown, List({ name : Str, value : Str }), List({ name : Str, value : Str, null : Bool }) -> Str
	row_title = |shown, key, values| {
		titled =
			match Admin.title(shown) {
				Ok(column) =>
					match values.find_first(|each| each.name == column.name) {
						Ok(found) if !found.null and !found.value.is_empty() and !shown.table.key.contains(column.name) => Ok(Widget.cut(found.value.replace_each("\n", " "), 80))
						_ => Err(Untitled)
					}
				Err(NoTitle) => Err(Untitled)
			}
		titled ?? "#${Str.join_with(key.map(|each| each.value), ", ")}"
	}

	## What a page says a form did ("" for `Nothing`).
	notice : Done -> Str
	notice = |done|
		match done {
			Created => "Added."
			Saved => "Saved."
			Unchanged => "Nothing changed."
			Deleted => "Deleted."
			Nothing => ""
		}

	## What a link's `done=` says of what a form did.
	done_text : Done -> Str
	done_text = |done|
		match done {
			Created => "created"
			Saved => "saved"
			Unchanged => "unchanged"
			Deleted => "deleted"
			Nothing => ""
		}

	## What a form did, as a link's `done=` says it (`TablesView.done_text`); `Nothing` for anything
	## else.
	done_of : Str -> Done
	done_of = |text|
		match text {
			"created" => Created
			"saved" => Saved
			"unchanged" => Unchanged
			"deleted" => Deleted
			_ => Nothing
		}

	## `id is 7`, `book id is 1 and tag is new`: a row's key, said.
	described : Admin.Shown, List({ name : Str, value : Str }) -> Str
	described = |shown, key| Str.join_with(key.map(|{ name: column, value: value }| "${Admin.column_label(shown, column).with_ascii_lowercased()} is ${value}"), " and ")
}

## Whether someone may add rows to a table here: they may edit, its options allow it, and it has a
## column a new row's form writes.
may_create : Admin.Access, Admin.Shown -> Bool
may_create = |access, shown| access == Edit and shown.options.create and Admin.visible(shown).any(|column| Admin.writable(shown, Edit, column, Creating))

## A list's state as its query, without the table (its path says it).
list_params : Str, Listing.State -> List({ name : Str, value : Str })
list_params = |table, state| Listing.params(table, state).drop_if(|each| each.name == "table")

## A value as a page shows it, through its widget; a foreign key's, the row it refers to (when the
## admin shows that table, and the column is its whole key).
cell_of : Str, List(Admin.Shown), Admin.Shown, Catalog.Column, Str, Bool, U64 -> TablesView.Cell
cell_of = |mount, tables, shown, column, value, null, longest| {
	kind = Admin.widget(shown, column)
	plain = { text: "", null, utc: Bool.False, code: Bool.False, href: "" }
	if null {
		{ ..plain, text: "null" }
	} else {
		href =
			match refers_to(tables, column) {
				Ok(other) => TablesView.row_link(mount, other.table, [{ name: other.column, value: value }])
				Err(Unlinked) => ""
			}
		match kind {
			Checkbox | MaybeBool => { ..plain, text: if (value == "true") "yes" else if (value == "false") "no" else value, href }
			Moment => { ..plain, text: value.replace_first("T", " "), href }
			MomentUtc => { ..plain, text: value.replace_first("T", " "), utc: Bool.True, href }
			Json => { ..plain, text: Widget.cut(value, longest), code: Bool.True, href }
			_ => { ..plain, text: Widget.cut(value.replace_each("\r\n", " ").replace_each("\n", " "), longest), href }
		}
	}
}

## The table and column a foreign key refers to, if the admin shows that table and the column is
## its whole key.
refers_to : List(Admin.Shown), Catalog.Column -> Try({ table : Str, column : Str }, [Unlinked])
refers_to = |tables, column|
	match column.refers {
		To(other) =>
			match Admin.find(tables, other.table) {
				Ok(target) if target.table.key == [other.column] => Ok(other)
				_ => Err(Unlinked)
			}
		Nothing => Err(Unlinked)
	}

## Beside a foreign key's input: the row it refers to now ("" for none).
open_link : Str, List(Admin.Shown), Widget.Kind, { name : Str, value : Str, null : Bool } -> Str
open_link = |mount, tables, kind, current|
	match kind {
		Reference(other) =>
			if current.null or current.value.is_empty() {
				""
			} else {
				match Admin.find(tables, other.table) {
					Ok(target) if target.table.key == [other.column] => TablesView.row_link(mount, other.table, [{ name: other.column, value: current.value }])
					_ => ""
				}
			}
		_ => ""
	}

## A row's field, from its column, widget, value and options.
field_of : { name : Str, id : Str, label : Str, column : Catalog.Column, kind : Widget.Kind, current : { name : Str, value : Str, null : Bool }, creating : Bool, options : List((Str, Str)), writable : Bool, open : Str, cell : TablesView.Cell } -> TablesView.Field
field_of = |given| {
	column = given.column
	value = if (given.current.null) "" else given.current.value
	may_be_empty = column.nullable or (given.creating and column.defaulted)
	empty = if (!may_be_empty) "" else if (column.nullable) "—" else "(its default)"
	about = column.comment
	type = "${column.type}${if (column.nullable) "" else ", not null"}"
	base = {
		name: given.name,
		id: given.id,
		label: given.label,
		about,
		type,
		writable: given.writable,
		kind: Text,
		value,
		null: given.current.null,
		required: !may_be_empty,
		longest: 0,
		options: [],
		empty: "",
		rows: U64.max(3, U64.min(16, value.split_on("\n").len() + 1)),
		open: given.open,
		cell: given.cell,
	}
	# The value it has, if no choice is it (a choice taken away since).
	choices = |listed| if (given.current.null or listed.any(|(key, _)| key == value)) listed else listed.prepend((value, value))
	match given.kind {
		Text => if (value.contains("\n") or value.count_utf8_bytes() > 160) { ..base, kind: Area, required: Bool.False } else { ..base, required: Bool.False, longest: Widget.length_limit(column) }
		LongText => { ..base, kind: Area, required: Bool.False }
		Json => { ..base, kind: Code, required: Bool.False }
		Uuid => { ..base, kind: Uuid, longest: 36 }
		Integer => { ..base, kind: Integer }
		Decimal => { ..base, kind: Decimal }
		Checkbox => { ..base, kind: Checkbox, required: Bool.False }
		MaybeBool => { ..base, kind: Select, options: choices([("true", "yes"), ("false", "no")]), empty }
		Day => { ..base, kind: Day }
		Moment => { ..base, kind: Moment }
		MomentUtc => { ..base, kind: MomentUtc }
		TimeOfDay => { ..base, kind: Time }
		Choice(values) => { ..base, kind: Select, options: choices(values.map(|each| (each, each))), empty }
		Reference(_) => if (given.options.is_empty()) base else { ..base, kind: Select, options: choices(given.options), empty }
		ReadOnly => { ..base, writable: Bool.False }
	}
}

## A column's filter, under its heading, from its type (`Listing.kind`): an input of a text it
## contains, a range's two (from, to), a select of a boolean's or a choice's values, or an input of
## the value it is (a foreign key); and, for a column that may be null, empty and not empty. A value
## the list ignored stays in its input, marked, with a note of what it should be.
filter_of : Admin.Shown, Listing.State, Catalog.Column -> TablesView.Filter
filter_of = |shown, state, column| {
	name = column.name
	label = Admin.column_label(shown, name)
	equal = filter_value(state, name, Equal)
	nulls = if (state.filters.contains({ column: name, is: Null })) "null" else if (state.filters.contains({ column: name, is: Set })) "set" else ""
	no_input = { field: "", type: "text", step: "", value: "", invalid: Bool.False, label: "", placeholder: "" }
	no_select = { field: "", options: [], selected: "", invalid: Bool.False, label: "", class: "" }
	input = |field, type, step, value, described, placeholder| {
		(said, invalid) =
			match state.invalid.find_first(|each| each.field == field) {
				Ok(bad) => (bad.value, Bool.True)
				Err(_) => (value, Bool.False)
			}
		{ field, type, step, value: said, invalid, label: described, placeholder }
	}
	select = |field, class, options, selected, described| {
		# A value no option is (a check's value since taken away) is kept, as an option of its own.
		kept = if (selected.is_empty() or options.any(|(value, _)| value == selected)) options else options.append((selected, selected))
		{ field, options: kept, selected, invalid: state.invalid.any(|each| each.field == field), label: described, class }
	}
	empties = [("null", "empty"), ("set", "not empty")]
	nullable = if (column.nullable) select("is.${name}", "nulls", empties, nulls, "${label}: empty or not") else no_select
	notes = state.invalid.keep_if(|each| each.column == name).map(|each| "Ignored: not ${each.expected}").fold([], |seen, note| if (seen.contains(note)) seen else seen.append(note))
	plain = { kind: Text, text: no_input, from: no_input, to: no_input, select: no_select, nulls: nullable, notes }
	# A select of values, with empty and not empty among them (`is.`) for a column that may be null;
	# unless a value is called null or set, which then has a select of its own.
	choose = |values| {
		together = column.nullable and !values.any(|(value, _)| value == "null" or value == "set")
		if together {
			{ ..plain, kind: Select, select: select("is.${name}", "", values.concat(empties), equal ?? nulls, label), nulls: no_select }
		} else {
			{ ..plain, kind: Select, select: select("f.${name}", "", values, equal ?? "", label) }
		}
	}
	match Listing.kind(shown, column) {
		Contains =>
			match equal {
				# An equal's value (`f.title=…`, from a link) has an input of its own.
				Ok(value) => { ..plain, text: input("f.${name}", "text", "", value, "${label} is", "equals") }
				Err(_) => { ..plain, text: input("has.${name}", "text", "", filter_value(state, name, Contains) ?? "", "${label} contains", "contains") }
			}
		Exact => { ..plain, text: input("f.${name}", "text", "", equal ?? "", "${label} is", "equals") }
		Range(scale) => {
			(type, step) =
				match scale {
					Integer => ("number", "1")
					Decimal => ("number", "any")
					Day => ("date", "")
					Moment => ("datetime-local", "1")
					Time => ("time", "1")
				}
			# An equal's value (`f.price=…`, from a link) is a range of one.
			{ ..plain, kind: Range, from: input("from.${name}", type, step, filter_value(state, name, AtLeast) ?? (equal ?? ""), "${label} from", ""), to: input("to.${name}", type, step, filter_value(state, name, AtMost) ?? (equal ?? ""), "${label} to", "") }
		}
		YesNo => choose([("true", "yes"), ("false", "no")])
		OneOf(values) => choose(values.map(|value| (value, value)))
	}
}

## The value of a column's filter of one kind, if it has one.
filter_value : Listing.State, Str, [Equal, Contains, AtLeast, AtMost] -> Try(Str, [None])
filter_value = |state, column, wanted| {
	found = state.filters.keep_oks(
		|each|
			match (each.is, wanted) {
				(Equal(value), Equal) if each.column == column => Ok(value)
				(Contains(value), Contains) if each.column == column => Ok(value)
				(AtLeast(value), AtLeast) if each.column == column => Ok(value)
				(AtMost(value), AtMost) if each.column == column => Ok(value)
				_ => Err(None)
			},
	)
	match found.first() {
		Ok(value) => Ok(value)
		Err(_) => Err(None)
	}
}
