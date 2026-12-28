# admin

A Django-style admin for a Roc Solid app's tables, on Postgres or SQLite: an index of tables, each
table's rows with a search, a filter in every column, sorting and pages, and a form for each row to
add, change or delete it. It reads the tables from the database's own catalog on each request, so
there is no code to generate and nothing to keep in step with the schema. Its pages are a route
tree of the package's (D-167), Roc Solid pages like the app's own, which you mount with one file,
`+mount.roc`, behind your app's own middleware. The package also has the jobs console, which shows
the queue of [packages/jobs](https://roc-solid.github.io/ecosystem/jobs), mounted the same way.

The docs site's [Admin page](https://roc-solid.github.io/ecosystem/admin) is the reference: its
pages drawn from made-up tables, their paths and filters, who may use it, the options and widgets,
how it works, the jobs console and its look, the modules, and what it doesn't do yet.

## Installing it

Name the package in the app's header (`main.roc`), by its directory's name. Its `pf` must be the
platform file the app names:

```roc
app [program] { admin: "../packages/admin/main.roc", pf: platform "…/server/platform/main.roc" }
```

Mount the tables admin with a `+mount.roc` in the folder at its path, behind the middleware of the
folders above it. Nothing else of the app's may be in that folder or below it:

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

The jobs console is mounted the same way, and needs the jobs plugin (`Job.plugin`):

```roc
# routes/(admin)/admin/jobs/+mount.roc
import admin.Jobs

mount = Jobs.mount({ back: { label: "Status admin", href: "/admin" } })
```

`rocx routes` lists both trees' routes, with the middleware around each.

## API

`Admin.Config(context)`, which `Tables.mount` takes: only `access` is required. Each table's own
options (`Admin.Table`) and the widgets are on the docs page.

| Field | Default | What it is |
|---|---|---|
| `access : context -> [Edit, ReadOnly, Refused]` | (required) | what someone may do, from the middleware's context |
| `tables : List(Admin.Table)` | `[]` | the tables it shows, in order, with their options |
| `include : [Listed, All]` | `Listed` | `Listed`: only those tables; `All`: every other table of the schema too, with default options, except the platform's own (`rocx_…`) |
| `schema : Str` | `"public"` | the Postgres schema (on SQLite it is always `main`) |
| `title : Str` | `"Database"` | what its pages call it |
| `back : { label : Str, href : Str }` | none (`href` `""`) | a link back to the app's own pages, first in every page's sidebar (`{ label: "Status admin", href: "/admin" }`) |

`Jobs.mount` takes `back` alone, as above (none by default). The console's data is `JobsView`: a
job's state is packages/jobs' tag (`Queued`, `Running`, `Done`, `Failed`, `Canceled`), read once
from the address (`?state=failed`, `asked`), and a form's action once (`act_of`: an unknown one is a
400). Its endpoints send a state as the tag's name (`"Failed"`).

The tables admin's data holds tags the same way. A column's type is a `Catalog.Base` (`Int8`,
`Timestamptz`, `Varchar`, … or `Other("inet")`), read once from the catalog's name (`base_of`), so a
widget, a filter and a cast each match every type. What a form just did is a `TablesView.Done`
(`Created`, `Saved`, `Unchanged`, `Deleted`, or `Nothing`), read once from the address
(`?done=saved`, `done_of`). A field's editor (`Field.kind`: `Text`, `Area`, `Select`, …) and a
filter's kind (`Text`, `Range`, `Select`) are tags the components match, and its endpoints send each
as the tag's name (`"Select"`). The consoles' icons are
`Look.Icon`s, drawn by `Look.icon` as HTML and by the `Icon` component as markup, and their colours
`Look.Tone`s (`Good`, `Warn`, `Bad`, `Active`, `Neutral`, `Accent`; `Look.tone_class` writes one's
class): `<Icon name={Retry} />`, `<Empty icon={Check} … />`, `<Notice tone={Bad} icon={Alert} … />`,
`<NavLink icon={Icon(Table)} tone={Neutral} …>` (`icon={Dot}` for a dot of its tone).

## On a phone

The consoles are made for admins in a browser (a phone's browser too: they fit a narrow screen), and
a phone app doesn't need them. They are in documents of their own, so a link to one from the app's
pages opens the phone's browser, where the admin signs in again. An app opened at a console's path
(`rocx run --path /admin/jobs`) does draw it, and its forms and buttons work, but a table's columns don't line up
(native/README.md, "Gaps").

`PROPOSALS.md` says what it waits on.
