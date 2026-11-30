## The admin package as the browser's half of an app sees it: the modules that use no platform
## (the consoles' data and look: the tables admin's and the jobs console's), which their pages show
## (`rocx generate --client` names this header there). `main.roc` has these and the server's
## (`Tables`, `Jobs`, `AdminHtml`).
package [Admin, Catalog, Console, Form, JobsView, Listing, Look, Paging, Sql, TablesView, Widget] { crypto: "../crypto/main.roc", time: "../time/main.roc" }
