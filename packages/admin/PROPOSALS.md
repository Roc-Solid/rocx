# Proposals: what the admin would like next

The admin works today without any of these: every page, form and check on its docs page
(https://roc-solid.github.io/ecosystem/admin) runs on the server platform as it is. Each proposal
below makes it simpler to use.

## Rows of any shape from `Db`

**Problem.** `Db.all!` decodes each row into a record the caller names, which an admin can't: its
tables are known when the request comes. The admin wraps every statement's columns in
`array_to_json(array[coalesce(x::text, ''), …]) as "cells", array_to_json(array[x is null, …]) as
"nulls"`, which works for every type (each is cast to text), but every statement it builds has to
be written that way.

**Options.**

1. Keep the wrapping (today's).
2. `Db.texts! : Str, List(Value) => Try(List(List([Null, Text(Str)])), [DbErr(Str)])`: each row's
   columns in order, as Postgres's text output (the host asks for the text format, so any type is
   read, with no cast).
3. `Db.all!` with a `Dict(Str, …)` row: the compiler's `Json` decoding would need a dynamic value
   type first.

**Recommended: 2**, in `server/platform/Db.roc` beside `all!`, and in the host
(`server/host/src/db/`: Postgres, SQLite and Turso): a `query_texts` that answers a JSON array of
arrays of strings and nulls, as `query` answers objects. On Postgres, `tokio_postgres` asks for
binary results, so the host
either asks for text results at the protocol level, or does what the admin does now, in one place:
wraps the statement (`select array_to_json(array[…::text]) from (<statement>) as row`) once it
knows its columns from `prepare`. Any package that runs SQL it builds (a CSV export, an MCP tool
that queries) would use it.

**What depends on it.** `Sql.cells` and `Catalog.Row`: the statements would select the columns
themselves, and `Sql.text_of` would keep only its formatting of moments.

**Undoing it.** Remove `texts!`; the wrapping still works.

## Settled

- **One admin look** (D-033, D-034): the jobs page and its look moved into this package. `Look`
  holds the rules every admin page shares and the helpers; `AdminHtml` (the dev mailbox) builds on
  it. The copy and the guard that kept two looks in step are gone.
- **The jobs console is a route tree** (D-167): Roc Solid pages in its own document, mounted by the
  app's `+mount.roc`, not HTML a route's handler wrote. Its look is `Console` (the shared rules, as
  one stylesheet) and the package's components.
- **The tables admin is a route tree too** (D-167): its pages are `Tables/routes/`, mounted by a
  `+mount.roc`, and its endpoints' handlers (`Tables`) run on the server and call `Db` themselves,
  so an app hands in no effects (what the proposal "`AdminPage` taking `Db` itself" asked). Its
  pages' data is `TablesView`, on no platform, and the docs site draws its pages with its pure
  components. Its paths name the table (`/admin/db/books/row?k.id=7`), which the tree's own
  folders give, with no routing feature (the old open question on URLs).
- **A package, not a platform feature** (D-034): nothing in the admin needs the host, most of it is
  pure Roc with `expect`s, and an app that doesn't use it doesn't build it. The jobs console moved here,
  not the admin into the platform.

## Open questions

- **Which tables by default.** `include` is `Listed` unless the app says `All`, so a table of
  passwords or tokens never shows by accident. Django's admin is the same (only registered models).
  Should `All` be the default instead, for a quicker start?
- **Counting rows.** A list counts its rows exactly (`count(*)`) and pages with `offset`. For very
  large tables, keyset paging and Postgres's estimate would be faster but say "about 1.2M rows" and
  only offer next and previous. Wanted now, or when an app needs it?
- **A foreign key in a list.** It shows the value (`author_id` 1, a link to the author), not the
  author's name; showing names costs a join for each foreign key. Worth it by default?
- **History.** Django's admin keeps a log of who changed what. The admin could write one through
  `Log.info!` (`Tables` runs on the server), or to a table of its own (a migration of the package's,
  which a plugin can bring now, as packages/jobs does; the admin would have to become one). Which,
  if any?
