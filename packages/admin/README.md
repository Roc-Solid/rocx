# admin

A Django-style admin for a Roc Solid app's tables, on Postgres or SQLite: an index of tables, each
table's rows with a search, a filter in every column, sorting and pages, and a form for each row to
add, change or delete it. It reads the tables from the database's own catalog on each request, so
there is no code to generate and nothing to keep in step with the schema. Its pages are a route
tree of the package's (D-167), Roc Solid pages like the app's own, which you mount with one file,
`+mount.roc`, behind your app's own middleware.

The package also has the jobs console ([below](#the-jobs-console)), which shows the queue of
packages/jobs: a route tree of its own, mounted the same way. The docs site's page,
`/ecosystem/admin`, shows the admin's pages drawn from made-up tables.

```roc
# routes/admin/+middleware.roc: who is asking, around every route under admin/
import ../../Middlewares

middleware = Middlewares.staff
```

```roc
# routes/admin/db/+mount.roc: the tables admin at /admin/db and below it
import admin.Tables

mount = Tables.mount({
    access: |context| if (context.staff) Edit else Refused,
    tables: [
        { name: "books", list: ["id", "title", "author_id", "state", "price"], search: ["title"], ordering: ["-published_at"] },
        { name: "authors", title: "name", hidden: ["password_hash"] },
        { name: "tags" },
    ],
})
```

## Setting it up

1. Name the package in the app's header (`main.roc`), by its directory's name:

   ```roc
   app [program] { admin: "../packages/admin/main.roc", pf: platform "…/server/platform/main.roc" }
   ```

   The package names the server platform (for its endpoints), so its `pf` must be the same platform
   file the app names. The browser's half of the app sees `browser.roc` instead, which lists only
   the modules that use no platform: the pages' data (`TablesView`, `JobsView`), the look and the
   package's components.

2. Add a `+mount.roc` in the folder at the path the admin should have (`routes/admin/db/+mount.roc`
   is `/admin/db`), with `mount = Tables.mount({ … })` of its options, as above. Nothing else of the
   app's may be in that folder or below it: the tree answers every path under it. The folders above
   it guard it with their middleware, as they guard any page.

The tree is its own document: none of the app's layouts or styles reach it, and it brings its own
(`Console`'s stylesheet). A link between it and the app's pages loads the other document. Its pages
read and send to its endpoints, under the mount's `api/` (`/admin/db/api/books?q=dune`), which
answer JSON (`TablesView`'s records) and run on the server (`Tables`'s handlers, which call `Db`
themselves). `rocx routes` lists them all, with the middleware around each.

## Who may use it

The middleware of the mount's folders runs first, as it does for any route, so it can send a
stranger to sign in.
Then `access` decides, from the context the middleware handed on:

| `access` says | Then |
|---|---|
| `Edit` | every page, and adding, changing and deleting rows |
| `ReadOnly` | the tables, rows and values; no forms |
| `Refused` | a 403, and nothing is read |

A form's POST must come from a page of the app's own (its `Origin` header): one from another site's
page is refused with a 403 before a table is read. The platform checks that for every app, and the
tree's endpoints check it again (`Middleware.same_origin({})`, in `Tables/routes/api/+middleware.roc`),
so an app that lets other sites post to it (`cross_site: Allowed`) keeps its admin's forms its own.

## Pages

| Path | Page |
|---|---|
| `/admin/db` | the tables, each with roughly how many rows it has (Postgres's estimate; none on SQLite), its comment, and a link to add a row |
| `/admin/db/books` | its rows, 50 a page (`?page=2`), counted and paged by the database (`limit`, `offset`); a search box (`q=`), a filter under each column's heading (`has.title=dune`, `from.price=10`, `f.state=draft`, `is.mood=null`: [Filters](#filters)), and a sort when you click a column's heading (`sort=title`, `sort=-title`) |
| `/admin/db/books/row?k.id=7` | a row's form; `k.<column>` for each column of its primary key, so a table whose key is two columns works too |
| `/admin/db/books/new` | a new row's form, with its constant defaults filled in (`true`, `'draft'`, `0`) |
| `/admin/db/books/delete?k.id=7` | the question before a row is deleted |

Every page is drawn in the consoles' look (`Console`), which the jobs console has too: the tables in
a sidebar (a row of links across the top on a phone), a header with the page's actions (Add,
Delete), panels, and light or dark to match the reader's system.

Sending a form adds, changes or deletes the row, then goes on to the page that says so: the row's
("Added.", "Saved.") or, for a row deleted, the list's ("Deleted."). An update writes only the
columns that changed. When the database refuses (a value that isn't a number, a row that another
row's foreign key still needs), the form comes back with what was sent and the database's reason.
The forms work without script too: the browser posts them, and the server's redirect, or the form
again with what was sent, is the answer.

A table without a primary key is listed, but its rows can't be opened.

## Filters

Each column a table's list shows has a filter, in a row under the column headings. A hidden column
never has one. The column's type (as the catalog reports it; a generated column's too) picks the
filter:

| Column | Filter | Query |
|---|---|---|
| `text`, `varchar`, `uuid`, `json` and any other type | the text it contains, in any case (`ilike`; `%`, `_` and `\` match themselves) | `has.title=dune` |
| `smallint`, `integer`, `bigint`, `numeric`, `real`, `double precision` | from, to, or both, inclusive | `from.price=10&to.price=20` |
| `date`, `timestamp`, `timestamptz` (in UTC, as the admin shows it), `time` | from, to, or both, inclusive, with the browser's pickers | `from.published_at=2026-11-01T00:00` |
| `boolean` | a select: any, yes, no | `f.in_print=true` |
| an enum, a check that it is one of a few values, or a column given the `Choice` widget | a select of its values | `f.state=draft` |
| a foreign key | the value it equals | `f.author_id=2` |
| any of these, if it may be null | also empty (null) and not empty: in its select, or in a small select under its inputs | `is.mood=null`, `is.mood=set` |

The filters are one GET form, with no JavaScript. Enter in any of them sends it, and so does the
Filter button beside the search. Filtering keeps the search and the sort and starts again at the
first page; Clear filters drops every filter. The page links, a heading's sort and the search keep
the filters.

The query's rules, for building links by hand:

- `f.<column>=<value>` (equal) works for any column the list shows, and wins over the column's other
  filters.
- `is.<column>` is `null`, `set`, or a value the column equals (a select with empty and not empty
  among its values sends `is.mood=happy`). `null` replaces the column's other filters; `set` goes
  with them.
- `has.<column>` (contains) applies to a text-like column, `from.<column>` and `to.<column>` to a
  range's.
- A column the list doesn't show, or a search on a table with none, is ignored.

Each filter's value is checked in Roc before it reaches SQL: a number for a number (a whole one, in
its type's range, for an integer), `2026-11-21` for a date (one that exists), `2026-11-21T14:05`
(seconds optional) for a moment, `14:05` for a time, `true` or `false` for a boolean, a UUID's 36
characters, one of an enum's labels. A value of the wrong kind is ignored, and its filter says so
("Ignored: not a number"), so the page is never an error. A range's value is cast to its column's
type (`"price" >= $1::numeric`).

There is no option for which columns have a filter: every column the list shows has one, since
filtering a column the list shows reveals nothing a visitor can't see. To filter by a column, list
it.

## Options

`Admin.Config(context)`, which `Tables.mount` takes: only `access` is required.

| Field | Default | What it is |
|---|---|---|
| `access : context -> [Edit, ReadOnly, Refused]` | (required) | what someone may do, from the middleware's context |
| `tables : List(Admin.Table)` | `[]` | the tables it shows, in order, with their options |
| `include : [Listed, All]` | `Listed` | `Listed`: only those tables; `All`: every other table of the schema too, with default options, except the platform's own (`rocx_…`) |
| `schema : Str` | `"public"` | the Postgres schema (on SQLite it is always `main`) |
| `title : Str` | `"Database"` | what its pages call it |
| `back : { label : Str, href : Str }` | none (`href` `""`) | a link back to the app's own pages, first in every page's sidebar (`{ label: "Status admin", href: "/admin" }`) |

`Admin.Table`: only `name` is required. Columns are named as the table names them. A table in
`tables` the schema doesn't have, or a column a table's options name that it doesn't have, stops
the admin: its pages say what is wrong (a 500) and show nothing else until it is mended, since a
misspelt `hidden` would show the column it was meant to hide (`Admin.problems`).

| Field | Default | What it is |
|---|---|---|
| `name : Str` | (required) | the table |
| `label : Str` | its name, made readable (`book_tags`: "Book tags") | what the pages call it |
| `list : List(Str)` | its first seven columns | the columns of its list of rows, each with a filter ([Filters](#filters)) |
| `search : List(Str)` | none: no search box | where the search looks, for the text anywhere, in any case (`ilike`) |
| `ordering : List(Str)` | its key, newest first | the list's order, `-` for descending: `["-published_at", "title"]`; a click on a heading sorts by that column instead |
| `read_only : List(Str)` | none | shown on the form, never written |
| `hidden : List(Str)` | none | never read, shown or written: a password's hash |
| `labels : List((Str, Str))` | each column's name, made readable | `[("email", "Email address")]` |
| `title : Str` | its first text column that isn't its key, else its key | the column that names a row: its page's heading, and its name in a foreign key's select |
| `per_page : U64` | 50 | rows a page |
| `widgets : List((Str, Widget.Kind))` | the column's type's | another widget for a column: `[("body", LongText)]` |
| `create`, `delete : Bool` | `Bool.True` | whether rows may be added or deleted here |

## Widgets

A widget is the input a column gets on a row's form. By default the column's type picks it, as the
catalog reports the type (for a domain, its base type):

| Column | Widget | `Widget.Kind` |
|---|---|---|
| a foreign key to a table the admin shows | a select of that table's rows, by their `title` (an input, when it has more than 200), and a link to the row | `Reference({ table, column })` |
| an enum, or a check that it is one of a few values (`check (state in ('draft', 'sent'))`) | a select of them | `Choice(values)` |
| `boolean` | a checkbox; a select of yes, no and null when it may be null | `Checkbox`, `MaybeBool` |
| `smallint`, `integer`, `bigint` | a number | `Integer` |
| `numeric`, `real`, `double precision` | a decimal's input | `Decimal` |
| `date`, `timestamp`, `timestamptz`, `time` | the browser's pickers; a `timestamptz` in UTC | `Day`, `Moment`, `MomentUtc`, `TimeOfDay` |
| `json`, `jsonb` | a text area, in a monospace font | `Json` |
| `uuid` | an input of 36 characters | `Uuid` |
| `text`, `varchar(n)` and anything else | an input (`maxlength` for a `varchar(n)`), or a text area for a value of several lines or over 160 bytes; the database reads what is typed as the column's type | `Text` |
| generated columns, `bytea` | shown, never written | `ReadOnly` |

`LongText` (always a text area) is chosen only by the app, in a table's `widgets`.

An empty input is null for a column that may be null, and an empty text for a text column that may
not. In a new row, an empty input for a column with a default leaves the default to the database.

## Safe by construction

- A table or a column a request names is looked up in the catalog, among the tables and columns
  the app lets the admin show. Only the catalog's names are written into SQL, double-quoted
  (`Sql.ident`).
- Every value is a parameter (`$1`). A search's or a filter's `%` and `_` match themselves. A
  filter's value is checked in Roc first, and a range's is cast to its column's type, whose name
  comes from a fixed list (`::numeric`, `::date`, …), never from the catalog or the request.
- A hidden column is never selected.
- Every value a page shows is text in its markup, never HTML, as on any Roc Solid page. The pages go
  out with the app's headers and ask search engines to pass them by (`noindex`).

## How it works

On each request to its endpoints, `Tables` checks `access`, reads the catalog, checks the options
against it (`Admin.problems`), then answers the page's data (`TablesView`) or runs the form.

- **The tree.** `Tables/routes/`: its root layout (`+layout.rocx`, its own document, the sidebar of
  the tables from `GET api`, the frame), its pages (`+page.rocx`, the tables; `[table]/+page.rocx`,
  a list, `TablesList`; `[table]/row/`, `[table]/new/`, a row's form, `RowForm`; `[table]/delete/`),
  its error page, and its endpoints under `api/`, whose handlers are `Tables`'s (`frame!`,
  `listed!`, `row!`, `blank!`, `deleting!`, `create!`, `update!`, `delete!`), reading what the mount
  gives (`Mount.config`) and where (`Mount.path`).

- **The catalog.** On Postgres, four small statements over `pg_catalog`; on SQLite,
  `pragma_table_list`, `pragma_table_xinfo`, `pragma_foreign_key_list`, and each table's
  `create table` for its checks. `Catalog.read` (`Catalog.read_sqlite`) turns the answers into
  tables: columns and types, which may be null or have defaults, primary keys, foreign keys, enums,
  and the values a check allows.
- **On SQLite**, a column's declared type is read as Postgres would name it (`integer` as `int8`,
  `real` as `float8`, `boolean` as `bool`, `json`, `date`, `timestamp`), so it gets the same widget
  and filter. A boolean is written as 1 or 0, and tables have no row estimate and no comment.
- **One shape of row.** Every statement answers with rows of one shape (each cell as text, plus
  which were null: `Catalog.Row`), so one `Db.all!` reads them all, whatever the table.
- **A list** is two statements built by `Sql`: the count, then the page's rows. A cell in a list is
  cut to 81 characters by the database (so the page can tell it was cut); a key never is.

## The jobs console

The queue of packages/jobs as a console: how many jobs are in each state, what finished in the last
hour, the latest failures, each kind, the schedules, and the jobs, each in a drawer, with retry,
cancel and run now. packages/jobs's README and the docs site's `/ecosystem/jobs#page` describe what
it shows.

It is a route tree (D-167): pages and endpoints of its own, in `Jobs/routes/`, which an app puts at
a path with a `+mount.roc`, in a folder whose `+middleware.roc` decides who may see it, as for any of
the app's pages:

```roc
# routes/(admin)/admin/jobs/+mount.roc, behind routes/(admin)/+middleware.roc (`middleware = Middlewares.admin`)
import admin.Jobs

mount = Jobs.mount({ back: { label: "Status admin", href: "/admin" } })
```

| Field | Default | What it is |
|---|---|---|
| `back : { label : Str, href : Str }` | none | a link back to the app's own pages, first in the console's sidebar |

The tree is a Roc Solid app's routes in small: its root layout (`+layout.rocx`, its own document,
with `Console`'s stylesheet), its page (`+page.rocx`: the console, its own parts as components of the
file's, the package's components for the shared ones), its error page, and its endpoints:
`api/+server.roc` (`get!`, the data for a query, `JobsView.View`; `post!`, an action; `events!`, its
changes) and `api/jobs/[id]/+server.roc` (one job). Their handlers are `Jobs`'s (`view!`, `act!`,
`changes!`, `detail!`), which read what the mount gives (`Mount.config`). The page reads its data
again when the stream says a job changed (not on its `quiet`, every 15 s), so only what changed is
drawn again; its filters and drawer navigate in place; its forms work without script.

`rocx routes` lists its routes with the middleware around them. It needs the jobs plugin
(`Job.plugin`), whose queue it shows.

## One look

The tables admin and the jobs console share one look: `Console`, their stylesheet (the shared rules
of `Look`, then the tables admin's own, `Look.tables_rules`), and the package's components. The dev
mailbox (packages/email) looks the same, drawn as HTML for now: `Look` has the look on no platform,
the rules every admin page shares, part by part (`Look.shared`: tokens for light and dark, the
shell, the header, panels, tables, buttons, an empty panel, narrow screens), and the helpers
(`side`, `nav_link`, `back_link`, `nav_label`, `header`, `panel`, `empty`, `icon`, `button`,
`button_with`, `escape`, `brand_mark`, `brand_icon`, `brand_icon_url`, `brand_shapes`). `AdminHtml`
(server only) draws the dev mailbox's pages with the shared rules among theirs, plus a few lines of
script: a stream of changes that refreshes the page, times that count on, Escape to close a
drawer, and its own links and forms answered in place as View Transitions (the sidebar stays still,
the page fades through, a drawer slides in and out, the stream stays open; none when less motion is
asked for). Without script the page is the same, with a button that refreshes it, and its links
load whole pages.

Each page names whose it is (`Look.Brand`), and shows that mark at the top of its sidebar and as
its tab's icon, inline in its head, so the browser asks the app for no `/favicon.ico`. Each is Roc
Solid's bird: on a conveyor belt, a parcel riding it, on the jobs page; on its slab with a letter in
its beak in the dev mailbox; perched on a table in the tables admin. The stories catalog (`rocx
dev`'s `/__rocx/stories`) has its own too, the bird on an open book (`Stories`, which
rocx-cli/catalog.html copies). The docs site's stories show them all together, as these pages draw
them (`site/stories/Marks.rocx`, in `just dev`'s catalog).

Each sidebar ends with **Back to the app**. The consoles' goes to the app's front page, `/`. The
dev mailbox's goes to the page of the app's the reader came from (`Look.back_to_app`: this site's
`Referer`, outside the mailbox, which its other pages remember in a cookie, `rocx_back`, until the
browser closes), or to `/` when they came from nowhere (an address typed, a bookmark) or from
another site. `back`, where an app gives it, is a different link: to a place of the app's it names,
first in the sidebar.

## Modules

`Tables`, `Jobs` and `AdminHtml` run on the server platform. The others are plain Roc, which the
browser has too: `roc test packages/admin/main.roc` runs their `expect`s.

| Module | What it does |
|---|---|
| `Admin` | the options (`Config`, `Table`, `Access`), what they name that the schema doesn't have (`problems`), and what they mean for a table: `showing`, `listed`, `searchable`, `writable`, `title`, `ordering`, `widget` |
| `Tables` | the tables admin's mount (`mount(config)`, for a `+mount.roc`) and its endpoints' handlers: `frame!`, `listed!`, `row!`, `blank!`, `deleting!`, `create!`, `update!`, `delete!` (server only) |
| `TablesView` | the tables admin's data as its endpoints send it (`Frame`, `Listed`, `Row`, `Deleting`, and their parts: `Cell`, `Field`, `Filter`), made from the catalog and the options, and its links (`list_link`, `row_link`, `new_link`, `delete_link`) and words (`notice`, `row_title`, `described`) |
| `Catalog` | the statements that read the schema from `pg_catalog` (or SQLite's pragmas), and `read` (`read_sqlite`): their rows as tables, columns, keys, foreign keys, enums and a check's values |
| `Sql` | `ident` (a quoted name), `contains` (a search's or a filter's pattern), the conditions (`Equals`, `IsNull`, `NotNull`, `Contains`, `AtLeast`, `AtMost`, `Search`), and the statements: `rows`, `count`, `one`, `insert`, `update`, `delete`, `titles` |
| `Widget` | `Kind`; a column's widget from its type (`of`), its input (`input`), what a form's text writes (`param`), whether it changed (`same`), a new row's value (`initial`) |
| `Listing` | a list's search, filters, sort and page, read from the query and written back (`read`, `params`, `conditions`, `order`); each column's filter (`kind`) and the check of its values (`check`) |
| `Paging` | `of(total, size, asked)`, `offset`, `shows`, `links` (Django's: the first two, three each side, the last two) |
| `Look` | the admin look as HTML (`shared`, the rules every admin page shares, the helpers and `document`), the marks (`Brand`), and the tables admin's own rules (`tables_rules`) |
| `Form` | a query's or a form's fields, decoded; links, encoded |
| `Jobs` | the jobs console's mount (`mount({ back })`, for a `+mount.roc`) and its endpoints' handlers: `view!`, `detail!`, `act!`, `changes!` (server only) |
| `JobsView` | the jobs console's data as its endpoints send it (`View`, `Row`, `Detail`, `Action`), and the words and numbers its pages say |
| `Console` | the consoles' stylesheet: the jobs console's and the tables admin's |
| `AdminHtml` | the dev mailbox's pages, on `Look`: a page, a stream of changes, times, links (server only) |

The consoles' trees are `Jobs/routes/` and `Tables/routes/`; their parts are components
(`components/`): `Side`, `NavLink`, `Panel`, `Empty`, `Icon`, `Moment` and `Notice`, shared; and the
tables admin's `TablesList`, `ListFilter`, `Cell`, `RowForm`, `RowPage` and `Field`. Those given only
values (`TablesList`, `RowPage` and what they draw) are pure, so a page draws them with no runtime
too (`Html.to_str`: the docs site's previews).

## Tests

Besides the `expect`s, the server's tests drive the tables admin's endpoints over HTTP on Postgres
and on SQLite (`server/test/admin-checks.mjs`): the frame, a new row's form (a check's values and a
foreign key's rows as choices, a boolean as a checkbox), a row created, shown, found by a search and
a filter, changed, refused and deleted. They test the jobs console's handlers behind a guard too,
and examples/uptime's tests mount both trees and drive their pages, in Chromium and Gecko.

## Limits, for now

- A list counts its rows (`count(*)`) and pages with `offset`: fine for thousands of rows, slow for
  millions.
- A foreign key shows its value in a list, not the row's title; its filter takes a value.
- A filter on the text a column contains reads every row (`ilike '%…%'` uses no index), as the
  search does.
- A foreign key or a check over several columns gives no widget; each column is edited alone.
- No actions on several rows at once, and no history of changes.
- The catalog is read on each request (four small statements on Postgres).
- **Back to the app** in the consoles goes to the front page, not to the page the reader came from
  (as the dev mailbox's does).
