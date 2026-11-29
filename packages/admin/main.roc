## Admin: pages for a Roc Solid app's admins.
##
## - A Django-style admin for the app's tables, on Postgres or SQLite. It reads the tables from the
##   database's catalog when a page is asked for (`Catalog`), builds every statement from the
##   catalog's names and parameters (`Sql`), chooses each column's widget from its type (`Widget`),
##   lists rows with a search, filters, a sort and pages done in the database (`Listing`, `Paging`),
##   and draws its pages (`View`, `Look`). The app says which tables and how (`Admin`), and answers a
##   route with `AdminPage.respond!`, handing it `Db.all!`, `Db.run!`, `Random.bytes!` and
##   `Db.backend!`.
## - The jobs console: packages/jobs's queue, its kinds and schedules, as a route tree an app
##   mounts (D-167: `Jobs/routes/`, its pages and endpoints; `mount = Jobs.mount({ … })` in a
##   `+mount.roc`). Its server code is `Jobs`, its data and words `JobsView`, its look `Console`, and
##   its parts the package's components (`components/`: `Side`, `NavLink`, `Panel`, `Empty`, `Icon`,
##   `Moment`).
## - The dev mailbox's look (`AdminHtml`): whole pages in the shape of a console, the tables admin's
##   look beside it.
##
## It names the server platform, for the jobs console's server code; the browser's half sees the
## modules both halves can compile (`browser.roc`). See README.md.
package [Admin, AdminHtml, AdminPage, Catalog, Console, Form, Jobs, JobsView, Listing, Look, Paging, Sql, View, Widget] { jobs: "../jobs/main.roc", pf: platform "../../server/platform/main.roc" }
