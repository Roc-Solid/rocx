import pf.Db
import pf.Endpoint
import pf.Server
import Admin
import Catalog
import Form
import Listing
import Paging
import Sql
import TablesView
import Widget

## The tables admin: a Django-style admin of the app's tables, as a route tree an app mounts (D-167),
## its pages and endpoints in `Tables/routes/`, behind the middleware of the folder the app mounts
## it in. It reads the schema's catalog on each request (Postgres's, or SQLite's), lists a table's
## rows with a search, a filter in every column, sorting and pages, and adds, changes and deletes
## rows with a form each, every statement built from the catalog's names and parameters.
##
## ```roc
## # routes/(admin)/admin/db/+mount.roc, behind routes/(admin)/+middleware.roc
## import admin.Tables
##
## mount = Tables.mount({
##     title: "Status",
##     access: |_| Edit,
##     tables: [{ name: "monitors", list: ["id", "name", "url"], search: ["name"] }],
## })
## ```
##
## Its endpoints' handlers are this module's: the frame of every page (`frame!`), a table's list
## (`listed!`), a row (`row!`), a new row's form (`blank!`), the question before deleting one
## (`deleting!`), and the forms: a row added (`create!`), changed (`update!`) or deleted (`delete!`),
## each answered with a redirect to the page that says so. `access` decides, from the context the
## folders' middleware handed on, whether someone may change anything (`Edit`), only look
## (`ReadOnly`), or neither (`Refused`: a 403).
Tables := [].{

	## The admin's config, from what the app's `+mount.roc` says (`Admin.Config`).
	mount : Admin.Config(context) -> Admin.Config(context)
	mount = |config| config

	## Every page's frame: the admin's title, its link back, what the visitor may do, and the tables
	## (`mount` is where the app mounts it).
	frame! : Admin.Config(context), context, Str => Try(TablesView.Frame, Endpoint.Refusal)
	frame! = |config, context, at| {
		opened = open!(config, context)?
		Ok(TablesView.frame({ mount: at, title: config.title, dialect: opened.on.dialect, back: config.back, access: opened.access, tables: opened.tables, problems: opened.problems }))
	}

	## A table's list, a page of it, as the query asks (`q`, `f.…`, `sort`, `page`; `done` says what
	## a form just did).
	listed! : Admin.Config(context), context, Str, Str, Str => Try(TablesView.Listed, Endpoint.Refusal)
	listed! = |config, context, at, name, query| {
		opened = open!(config, context)?
		shown = table(opened, name)?
		asked = Form.fields(query)
		state = Listing.read(shown, asked)
		conditions = Listing.conditions(shown, state)
		counted = rows!(Sql.count(opened.on, shown.table, conditions)).map_err(|why| BadRequest("Its rows can't be read: ${why}"))?
		total = U64.from_str(Catalog.cell(counted.first() ?? { cells: [], nulls: [] }, 0)) ?? 0
		paged = Paging.of(total, shown.options.per_page, state.page)
		statement = Sql.rows(
			opened.on,
			shown.table,
			{ columns: Admin.listed(shown), whole: Admin.key(shown), conditions, order: Listing.order(shown, state), limit: paged.size, offset: Paging.offset(paged), longest: 81 },
		)
		found = rows!(statement).map_err(|why| BadRequest("Its rows can't be read: ${why}"))?
		Ok(TablesView.listed({ mount: at, tables: opened.tables, access: opened.access, shown, state, page: paged, rows: found, done: TablesView.done_of(Form.get(asked, "done")) }))
	}

	## A row's page, as the query names it (`k.id=7`), with the choices of its foreign keys.
	row! : Admin.Config(context), context, Str, Str, Str => Try(TablesView.Row, Endpoint.Refusal)
	row! = |config, context, at, name, query| {
		opened = open!(config, context)?
		shown = table(opened, name)?
		asked = Form.fields(query)
		key = keyed(shown, asked)?
		values = current!(opened.on, shown, key)?
		options = choices!(opened, shown, Editing)
		Ok(TablesView.row({ mount: at, tables: opened.tables, access: opened.access, shown, key: named(key), values, options, done: TablesView.done_of(Form.get(asked, "done")) }))
	}

	## A new row's form: each column's default where that is a constant.
	blank! : Admin.Config(context), context, Str, Str => Try(TablesView.Row, Endpoint.Refusal)
	blank! = |config, context, at, name| {
		opened = open!(config, context)?
		shown = table(opened, name)?
		if opened.access != Edit or !shown.options.create {
			return Err(Forbidden)
		}
		values = Admin.visible(shown).map(|column| { name: column.name, value: Widget.initial(column), null: Bool.False })
		Ok(TablesView.row({ mount: at, tables: opened.tables, access: opened.access, shown, key: [], values, options: choices!(opened, shown, Creating), done: Nothing }))
	}

	## The question before deleting the row the query names.
	deleting! : Admin.Config(context), context, Str, Str, Str => Try(TablesView.Deleting, Endpoint.Refusal)
	deleting! = |config, context, at, name, query| {
		opened = open!(config, context)?
		shown = table(opened, name)?
		if opened.access != Edit or !shown.options.delete {
			return Err(Forbidden)
		}
		key = keyed(shown, Form.fields(query))?
		values = current!(opened.on, shown, key)?
		Ok(TablesView.deleting({ mount: at, shown, key: named(key), title: TablesView.row_title(shown, named(key), values) }))
	}

	## A new row's form, sent (`v.<column>` for each field): the row added, then on to its page (or
	## the list, for a table with no key), saying so. What the database refused, it says why (422).
	create! : Admin.Config(context), context, Str, Str, Str => Try(Server.Response, Endpoint.Refusal)
	create! = |config, context, at, name, body| {
		opened = open!(config, context)?
		shown = table(opened, name)?
		if opened.access != Edit or !shown.options.create {
			return Err(Forbidden)
		}
		form = Form.fields(body)
		columns = Admin.visible(shown).keep_if(|column| Admin.writable(shown, Edit, column, Creating) and Form.asks(form, "v.${column.name}"))
		values = columns.keep_oks(
			|column|
				match Widget.param(Admin.widget(shown, column), column, Form.get(form, "v.${column.name}"), Creating) {
					Value(param) => Ok((column, param))
					Default => Err(Default)
				},
		)
		key = Admin.key(shown)
		found = rows!(Sql.insert(opened.on, shown.table, values, key)).map_err(|why| Status(422, why))?
		row = found.first() ?? { cells: [], nulls: [] }
		if key.is_empty() {
			Ok(Server.redirect(TablesView.list_link(at, name, [{ name: "done", value: TablesView.done_text(Created) }])))
		} else {
			created = key.map_with_index(|column, i| { name: column.name, value: Catalog.cell(row, i) })
			Ok(Server.redirect("${TablesView.row_link(at, name, created)}&done=${TablesView.done_text(Created)}"))
		}
	}

	## A row's form, sent (`k.<column>` for its key, `v.<column>` for each field): what changed
	## written, then back to its page, saying so. What the database refused, it says why (422).
	update! : Admin.Config(context), context, Str, Str, Str => Try(Server.Response, Endpoint.Refusal)
	update! = |config, context, at, name, body| {
		opened = open!(config, context)?
		shown = table(opened, name)?
		if opened.access != Edit {
			return Err(Forbidden)
		}
		form = Form.fields(body)
		key = keyed(shown, form)?
		now = current!(opened.on, shown, key)?
		columns = Admin.visible(shown).keep_if(|column| Admin.writable(shown, Edit, column, Editing) and Form.asks(form, "v.${column.name}"))
		changed = columns.keep_oks(
			|column| {
				submitted = Form.get(form, "v.${column.name}")
				kind = Admin.widget(shown, column)
				was = now.find_first(|each| each.name == column.name) ?? { name: column.name, value: "", null: Bool.True }
				if Widget.same(kind, { value: was.value, null: was.null }, submitted) {
					Err(Same)
				} else {
					match Widget.param(kind, column, submitted, Editing) {
						Value(param) => Ok((column, param))
						Default => Err(Same)
					}
				}
			},
		)
		back = TablesView.row_link(at, name, named(key))
		if changed.is_empty() {
			Ok(Server.redirect("${back}&done=${TablesView.done_text(Unchanged)}"))
		} else {
			statement = Sql.update(opened.on, shown.table, changed, key)
			match Db.run!(statement.sql, statement.params) {
				Ok(0) => Err(Status(404, "${Admin.label(shown)} has no row whose ${TablesView.described(shown, named(key))}: it may have been deleted."))
				Ok(_) => Ok(Server.redirect("${back}&done=${TablesView.done_text(Saved)}"))
				Err(DbErr(why)) => Err(Status(422, why))
			}
		}
	}

	## The question before deleting a row, answered (`k.<column>` for its key): the row deleted,
	## then on to the list, saying so. What the database refused (a row others refer to), it says
	## why (409).
	delete! : Admin.Config(context), context, Str, Str, Str => Try(Server.Response, Endpoint.Refusal)
	delete! = |config, context, at, name, body| {
		opened = open!(config, context)?
		shown = table(opened, name)?
		if opened.access != Edit or !shown.options.delete {
			return Err(Forbidden)
		}
		key = keyed(shown, Form.fields(body))?
		statement = Sql.delete(opened.on, shown.table, key)
		match Db.run!(statement.sql, statement.params) {
			Ok(0) => Err(Status(404, "${Admin.label(shown)} has no row whose ${TablesView.described(shown, named(key))}: it may have been deleted already."))
			Ok(_) => Ok(Server.redirect(TablesView.list_link(at, name, [{ name: "done", value: TablesView.done_text(Deleted) }])))
			Err(DbErr(why)) => Err(Conflict(why))
		}
	}
}

## What every request starts from: what the visitor may do (refused: a 403), where the statements
## run (the app's database, D-045; SQLite's schema is `main`), the tables the admin shows, and what
## its options name that the schema doesn't have.
open! : Admin.Config(context), context => Try({ access : Admin.Access, on : Sql.On, tables : List(Admin.Shown), problems : List(Str) }, Endpoint.Refusal)
open! = |config, context| {
	access = (config.access)(context)
	if access == Refused {
		return Err(Forbidden)
	}
	on =
		match Db.engine!() {
			Sqlite | Turso => { schema: "main", dialect: Sqlite }
			Postgres | None => { schema: config.schema, dialect: Postgres }
		}
	catalog = read_catalog!(on).map_err(|why| Status(500, "The database can't be read: ${why}"))?
	problems = Admin.problems(config, catalog)
	# A misspelt name (`hidden: ["pasword_hash"]`) would show what it meant to hide: no table then.
	tables = if (problems.is_empty()) Admin.showing(config, catalog) else []
	Ok({ access, on, tables, problems })
}

## The table called `name`, among those the admin shows.
table : { access : Admin.Access, on : Sql.On, tables : List(Admin.Shown), problems : List(Str) }, Str -> Try(Admin.Shown, Endpoint.Refusal)
table = |opened, name|
	match Admin.find(opened.tables, name) {
		Ok(shown) => Ok(shown)
		Err(NotFound) => Err(Status(404, "There is no table called ${name} here."))
	}

## The key of the row a query or a form names (`k.id=7`).
keyed : Admin.Shown, List(Form.Field) -> Try(List((Catalog.Column, Str)), Endpoint.Refusal)
keyed = |shown, given|
	match Listing.key(shown, given) {
		Ok(key) => Ok(key)
		Err(NoKey) => Err(BadRequest("This doesn't say which row of ${Admin.label(shown)} it means."))
	}

## A key's columns by name.
named : List((Catalog.Column, Str)) -> List({ name : Str, value : Str })
named = |key| key.map(|(column, value)| { name: column.name, value: value })

## The schema's tables, from its catalog: Postgres's, or SQLite's.
read_catalog! : Sql.On => Try(List(Catalog.Table), Str)
read_catalog! = |on| {
	asked! = |sql| rows!({ sql, params: [Text(on.schema)] })
	match on.dialect {
		Postgres => {
			tables = asked!(Catalog.tables_sql)?
			columns = asked!(Catalog.columns_sql)?
			enums = asked!(Catalog.enums_sql)?
			constraints = asked!(Catalog.constraints_sql)?
			Ok(Catalog.read(on.schema, { tables, columns, enums, constraints }))
		}
		Sqlite => {
			tables = asked!(Catalog.sqlite_tables_sql)?
			columns = asked!(Catalog.sqlite_columns_sql)?
			constraints = asked!(Catalog.sqlite_constraints_sql)?
			Ok(Catalog.read_sqlite(on.schema, { tables, columns, constraints }))
		}
	}
}

## The rows a statement reads (each as `Catalog.Raw` reads them), or why it couldn't.
rows! : Sql.Statement => Try(List(Catalog.Row), Str)
rows! = |statement| {
	found : Try(List(Catalog.Raw), [DbErr(Str), BadRow(Str)])
	found = Db.all!(statement.sql, statement.params)
	Ok(found.map_err(failed)?.map(Catalog.parsed))
}

## The one row a statement reads, as `rows!` reads each, `Missing` when it reads none (D-242), or
## why it couldn't.
maybe_row! : Sql.Statement => Try([Found(Catalog.Row), Missing], Str)
maybe_row! = |statement| {
	found : Try([Found(Catalog.Raw), Missing], [DbErr(Str), BadRow(Str)])
	found = Db.maybe!(statement.sql, statement.params)
	match found.map_err(failed)? {
		Found(raw) => Ok(Found(Catalog.parsed(raw)))
		Missing => Ok(Missing)
	}
}

## Why a statement of `rows!` or `maybe_row!` couldn't be read: the database's words.
failed : [DbErr(Str), BadRow(Str)] -> Str
failed = |why|
	match why {
		DbErr(text) => text
		BadRow(text) => text
	}

## A row's visible columns, as the database has them now.
current! : Sql.On, Admin.Shown, List((Catalog.Column, Str)) => Try(List({ name : Str, value : Str, null : Bool }), Endpoint.Refusal)
current! = |on, shown, key| {
	columns = Admin.visible(shown)
	match maybe_row!(Sql.one(on, shown.table, columns, key)).map_err(|why| BadRequest(why))? {
		Found(row) => Ok(columns.map_with_index(|column, i| { name: column.name, value: Catalog.cell(row, i), null: Catalog.null_at(row, i) }))
		Missing => Err(Status(404, "${Admin.label(shown)} has no row whose ${TablesView.described(shown, named(key))}."))
	}
}

## The choices of a row's foreign keys: each of the other table's rows, its key and title, when the
## admin shows that table and it has no more than 200 (else an input instead).
choices! : { access : Admin.Access, on : Sql.On, tables : List(Admin.Shown), problems : List(Str) }, Admin.Shown, [Creating, Editing] => List({ column : Str, options : List((Str, Str)) })
choices! = |opened, shown, doing| {
	var $options = []
	for column in Admin.visible(shown).keep_if(|each| Admin.writable(shown, opened.access, each, doing)) {
		chosen =
			match Admin.widget(shown, column) {
				Reference(other) =>
					match Admin.find(opened.tables, other.table) {
						Ok(target) if target.table.key == [other.column] =>
							match (Catalog.column(target.table, other.column), Admin.title(target)) {
								(Ok(key_column), Ok(title)) =>
									match rows!(Sql.titles(opened.on, target.table, key_column, title, 201)) {
										# Too many to choose from: an input instead.
										Ok(found) if found.len() <= 200 => [{ column: column.name, options: found.map(|each| (Catalog.cell(each, 0), Widget.cut(Catalog.cell(each, 1), 60))) }]
										_ => []
									}
								_ => []
							}
						_ => []
					}
				_ => []
			}
		$options = $options.concat(chosen)
	}
	$options
}
