## The admin package as the browser's half of an app sees it: the modules that use no platform
## (the tables admin's, the jobs console's data and look), which a page may show (`rocx generate
## --client` names this header there). `main.roc` has these and the server's (`Jobs`, `AdminHtml`).
package [Admin, AdminPage, Catalog, Console, Form, JobsView, Listing, Look, Paging, Sql, View, Widget] {}
