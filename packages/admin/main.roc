## Admin: pages for a Roc Solid app's admins.
##
## - A Django-style admin for the app's tables, on Postgres or SQLite, as a route tree an app mounts
##   (D-167: `Tables/routes/`; `mount = Tables.mount({ … })` in a `+mount.roc`). It reads the tables
##   from the database's catalog when a page is asked for (`Catalog`), builds every statement from
##   the catalog's names and parameters (`Sql`), chooses each column's widget from its type
##   (`Widget`), and lists rows with a search, filters, a sort and pages done in the database
##   (`Listing`, `Paging`). The app says which tables and how (`Admin`). Its endpoints' handlers are
##   `Tables`, its pages' data `TablesView`, and its parts the package's components.
## - The jobs console: packages/jobs's queue, its kinds and schedules, as a route tree an app
##   mounts (D-167: `Jobs/routes/`, its pages and endpoints; `mount = Jobs.mount({ … })` in a
##   `+mount.roc`). Its server code is `Jobs`, its data and words `JobsView`, and its parts the
##   package's components (`components/`: `Side`, `NavLink`, `Panel`, `Empty`, `Icon`, `Moment`).
##   Both consoles' look is `Console`.
## - The dev mailbox's look (`AdminHtml`, on `Look`): whole pages in the shape of a console, drawn
##   as HTML.
##
## It names the server platform, for the consoles' server code; the browser's half sees the
## modules both halves can compile (`browser.roc`). See README.md.
package [Admin, AdminHtml, Catalog, Console, Form, Jobs, JobsView, Listing, Look, Paging, Sql, Tables, TablesView, Widget] { crypto: "../crypto/main.roc", jobs: "../jobs/main.roc", pf: platform "../../server/platform/main.roc", time: "../time/main.roc" }
