# Notes

Notes is a personal notebook in Markdown that AI agents can use too. You sign in with a link sent
by email, write notes with a live preview, tag, pin and archive them, and find them again with
full-text search. An AI client (Claude Code, an IDE, the MCP Inspector) can search, read and write
the same notes over MCP, using a personal access token you make for it. Each person sees only their
own notes, whichever way they ask.

Read it to see how Roc Solid handles signing in without passwords (packages/auth's plugin), access
tokens, middleware for three kinds of caller (a browser, a script, an AI agent), an MCP server built
from the app's own endpoints, a JSON API with an OpenAPI document, rate limits, full-text search in
SQLite, and Markdown rendered both on the server and in the browser.

## Run it

From the repository's root, once the toolchain is set up (`just setup`):

```sh
cd examples/notes
../../bin/rocx dev
```

Open http://127.0.0.1:8080 and sign in as `ada@example.com` (the seeded person with notes). The
sign-in link is in the dev mailbox, http://127.0.0.1:8080/__rocx/mail.

`rocx dev` builds the app (the server and the browser's WebAssembly), serves it with the server's
`--dev` flag, and builds and restarts it each time you save a file. Run it from the example's
directory: the database is the file `data/notes.db`, relative to where the server starts
(`database: Sqlite("data/notes.db")` in `main.roc`; `*.db` files are git-ignored). The server makes
the file, its tables and the seed data as it starts. Under `--dev`, mail goes to the dev mailbox
unless `SMTP_URL` is set.

The full form is `rocx dev [dir] [--port N] [-- server options…]`. Options after `--` go to the
server, for example `../../bin/rocx dev -- --database-url sqlite:/tmp/notes.db`.

The app reads these settings from the environment:

| Setting | What it is |
|---|---|
| `DATABASE_URL` | Where the notes are, as `sqlite:<path>` (or `--database-url`). Unset, `data/notes.db` from where the server starts. |
| `PUBLIC_URL` | The app's address (or `--public-url`), for the links in emails and the MCP address that Settings shows. Unset, the address the server listens on (`http://127.0.0.1:8080` above). On `https://`, the session cookie is `Secure` and named `__Host-notes_session`. |
| `SMTP_URL` | A mail server (`smtp://user:password@smtp.example.com:587?tls=required`). Unset, mail goes to the dev mailbox under `--dev`, and without `--dev` the server doesn't start. |
| `NOTES_MCP_PER_MINUTE` | MCP calls a minute for each token (120). |

Mail is sent from `Notes <notes@example.com>` (the `from` given to `Email.plugin` in `main.roc`).

`rocx dev` gives its server the `.env` in `examples/notes`, if there is one, so the settings can go
there. A server you start yourself reads a file only when `--env-file` names it.

### Build it as it would ship

`rocx dev` builds quickly, without optimizations. `rocx build` builds to deploy: the server optimized
for speed, the browser's wasm for size.

```sh
cd examples/notes
../../bin/rocx build                  # dist/server and dist/static
dist/server --static dist/static      # with SMTP_URL set; on PORT, 8080 unless set
```

Without `--dev` the server needs `SMTP_URL`, to send the sign-in links: it doesn't start without one
(add `--dev` to try it locally, with the dev mailbox). `rocx build --image` makes a container image
instead, `notes.tar`, with `/app/data` for the database's volume.

## A tour

1. Open the app and you are sent to sign in. Type `ada@example.com` (the seeded person with notes)
   or any address. A link is mailed; on a local run it lands in the dev mailbox,
   http://127.0.0.1:8080/__rocx/mail. The link opens a page with a **Sign in** button, so a mail
   scanner that follows links doesn't use it up. A link works once, for 15 minutes; one used
   already, or too late, brings you back to sign in, saying so. Someone new starts with a welcome
   note.
2. The notebook shows cards with the start of each note, pinned ones first, and your tags down the
   side with their counts. A tag's link shows its notes; **Archive** shows the archived ones.
3. Search from the box at the top. It takes words (`rehearsals` finds "rehearsal"),
   `"an exact phrase"`, `or`, `-without`, and `#tag` to look only at a tag's notes
   (`launch #meetings`). Results come best first, archived notes included, with the words found
   highlighted.
4. Open a note to see its Markdown rendered, its tags, and **Edit**, **Pin** and **Archive**. An
   archived note can be restored, or deleted for good. Deleting takes these two steps, so a slip
   loses nothing.
5. **New note** or **Edit** has the title, the tags (`work, ideas`) and the Markdown, with a preview
   beside it that renders as you type. On a phone, two buttons switch between Write and Preview.
6. **Settings** makes a personal access token, read-only or able to write. The token is shown once,
   with the command that connects Claude Code to it. You can revoke a token, see when each was last
   used, or sign out of every browser at once.
7. Connect an AI client with that token ([below](#connect-an-ai-client)) and ask it about your
   notes: "what did I plan for launch week?", "add 'buy rye flour' to my sourdough note", "capture
   this as a note".
8. Turn JavaScript off. Signing in, the editor (without its live preview), every button and the
   search still work, as plain forms and links.

## What it shows

Where to look in the code for each Roc Solid feature the app uses.

### Signing in and sessions

| Feature | Where |
|---|---|
| Sign-in by packages/auth: its plugin listed in `main.roc`, and its link step a route file of the app's, given the app's `admit!` (D-116): anyone with a mailed link gets in, as the person with that address or someone new (with a notebook of their own). | `main.roc`, `routes/auth/link/`, `Account.admit!`, `Store.person_for!` |
| A sign-in link made by the plugin (`Auth.link!`: kept by its hash, good once, for 15 minutes) and mailed in the app's own words (`Email.send!`, packages/email's plugin). | `routes/sign-in/` (the page), `routes/api/sign-in/` (its endpoint), `Account.send_link!` |
| The page a link opens: whom it signs in (`Auth.link_for!`, which doesn't use the link), and a plain form whose button posts the token to `/auth/link` (`Auth.link_route!`). A mail scanner that follows links doesn't use yours up. | `routes/sign-in/link/`, `routes/api/sign-in/link/`, `routes/auth/link/` |
| A sign-in that didn't work comes back to the sign-in page with `?error=` (a link used or expired, an address turned away), and the page says why. | `routes/sign-in/+page.rocx` (packages/auth's `SignInError.message`) |
| Sessions kept by the plugin: a random token in the `notes_session` cookie, its hash in the database, for 30 days, kept going while in use, by the pages and the JSON API alike (the API's middleware reads the session itself, so it renews it: `Auth.renew!`). | `Middlewares.signed_in` (`Auth.required_with(Middlewares.person!)`), `Middlewares.api` |
| Signing out (packages/auth's route, `Auth.sign_out_route!`), and signing out of every browser (every session of yours ended). Both are forms the browser posts, so the sign-in page is loaded whole and nothing of the signed-in pages stays: the bar's goes to a route that isn't an endpoint, and Settings' is marked `data-rocx-reload`. | `routes/auth/sign-out/`, `Ui/Topbar.rocx`, `routes/(signed-in)/api/settings/everywhere/` (`Auth.sign_out_everywhere!`) |
| Middleware by folder (D-103), each putting the person into the request's context: the pages and the endpoints only they use (`signed_in`, the `(signed-in)` group), the JSON API (`api`, the `(api)` group) and MCP (`agent`, `routes/mcp/`). A group, a directory in brackets, adds nothing to the path; the sign-in pages sit outside both. | `Middlewares.roc`, each directory's `+middleware.roc` |

### Tokens, the JSON API and MCP

| Feature | Where |
|---|---|
| Personal access tokens: made, shown once, kept only as a SHA-256 hash, named, last use noted, read-only or not, revoked. | `routes/(signed-in)/settings/`, `routes/(signed-in)/api/settings/`, `Token.roc` (with `expect`s), `Account.make_token!`, `Store.bearer!` |
| A form whose body is read by its endpoint's types: the token form's checkbox "It may write too" is `write : Bool`, and a box left unticked is `Bool.False`. | `routes/(signed-in)/api/settings/+server.roc`, `routes/(signed-in)/settings/+page.rocx` |
| An MCP server (packages/mcp) at `/mcp`: six tools with their hints, notes as resources, and two prompts. | `Agents.roc` |
| MCP tools made from the JSON API's endpoints (`McpHttp.endpoint`). A tool's arguments fill the endpoint's path parameters too (`read_note`'s `id`), so an agent may do exactly what a script may, checked by the same code. | `Agents.roc` (`server`) |
| The MCP server as a route, `/mcp` (its `respond!`), behind its directory's middleware; its tools are the JSON API's endpoints, sent with the MCP request's token through their own middleware. | `routes/mcp/`, `Agents.roc` |
| A bearer token turned into its person, so a token never reaches another person's notes. Read-only tokens are refused for writes. | `Middlewares.agent`, `Notebook.writer`, `Store.roc` (every query names the person) |
| The JSON API, and its OpenAPI document with Scalar to read it, at `/openapi.json` and `/openapi.html`: two route files of the app's (D-116), `OpenApi.document_route(request, Api.openapi)` and `OpenApi.page_route(request, Scalar)`. | `routes/(api)/api/notes/`, `routes/(api)/api/search/`, `routes/(api)/api/me/`, `routes/openapi.json/`, `routes/openapi.html/` |
| Rate limits (packages/guard): sign-in links for each address, MCP calls for each token. | `Middlewares.mail_limit`, `Middlewares.agent_limit` |

### Search and Markdown

| Feature | Where |
|---|---|
| Full-text search in SQLite: an FTS5 index kept in step by triggers, each word matched by its stem (porter). A search engine's syntax is read in Roc (`Store.matching`). Titles rank first (`bm25`), and `snippet()` shows the matches in what the body reads as (`Note.plain`). | `migrations/0001_notes.sql`, `Store.search!`, `Store.matching`, `Note.plain`, `Note.query_of` |
| Matches highlighted as text, never as markup, so nothing a note says is read as HTML. | `Note.pieces`, `NoteCard.snippet` in `Ui/NoteCard.rocx` |
| Markdown rendered by packages/markdown: on a note's page by the server alone (inside `<NoHydration>`), and in the editor's preview by the browser as you type. | `Ui/Prose.rocx`, `routes/(signed-in)/notes/[id]/+page.rocx`, `Ui/Editor.rocx` |

### Notes, pages and components

| Feature | Where |
|---|---|
| One rule set for a note's title, body and tags, whoever writes it (a page, a script, an agent), tested with `expect`s, and one module of operations that every way in calls. | `Note.roc`, `Notebook.roc` |
| Appends that never overwrite each other: the note is read and written in one transaction, and SQLite's transactions take turns. | `Store.append!`, `Note.appended` |
| Tags, pinning and archiving. | `Notebook.tag!`, `Notebook.pin!`, `Notebook.archive!`, `routes/(api)/api/notes/[id]/+server.roc` (`post!`, the note page's buttons) |
| Pages that read their endpoints inside a memo (`note! = create_memo!(\|\| Api.get_notes_id({ id: params.id }).read!())`), read where they are shown (`note!().title`), with the types they answer with in one module, shared by the server and the browser. A page's endpoints are under `api/` at the page's path (`/settings` reads and posts to `/api/settings`): a path is a page or an endpoint, never both. A note's page reads the JSON API's note, `GET /api/notes/<id>`, and posts its buttons there. | `Pages.roc`, each `+page.rocx`, `routes/(signed-in)/api/`, `routes/(api)/api/` |
| A 404 for a note that doesn't exist or isn't yours. The endpoint refuses both alike, so ids tell nothing, and the page's `read!()` turns the refusal into the app's error page. | `routes/(signed-in)/notes/[id]/+page.rocx`, `routes/+error.rocx` |
| A note's id is a number in its paths (D-092): the endpoints' `params : { id : I64 }` and the pages' `Params : { id : I64 }`, so `/notes/abc` is a 404 before anything runs, and the store gives it to SQL as `Int(id)`. Links are `Paths.notes_id({ id })`, `Paths.new`, `Paths.settings`, which rocx writes from the routes. | `routes/(api)/api/notes/[id]/`, `routes/(signed-in)/notes/[id]/`, `Store.roc`, `Ui/NoteCard.rocx` |
| The notebook's query (`?q=`, `?tag=`, `?archived=true`) read through `use_search_params!` inside its memo, never once in the page's body: a tag, the archive or a search changes only the query, so the page stays and reads `GET /api` again for it. The endpoint reads it with `Search.pairs`. | `routes/(signed-in)/+page.rocx`, `routes/(signed-in)/api/+server.roc` |
| Forms that work without JavaScript. With it, the runtime sends each form with `fetch` and the page stays (D-095). A form a page reads (`use_action!`) gets its answer as JSON; one nothing reads is answered as a plain form would be, in place (D-118), and a form that succeeded starts empty again (D-122). | every `<form method="post">`; `use_action!` in `routes/(signed-in)/settings/+page.rocx` and the note's pages |
| An endpoint that answers with a response of its own, a redirect, as its `Ok` (`Try(Server.Response, Endpoint.Refusal)`, D-106). | `routes/(signed-in)/api/new/+server.roc`, `routes/(signed-in)/api/notes/[id]/edit/+server.roc` |
| Pure components (`view`) for what only shows its props; an effectful component (`view!`) for what keeps state, here the editor's draft and which pane shows (`create_signal!`). | `Ui/NoteCard.rocx`, `Ui/Topbar.rocx`, `Ui/Prose.rocx`, `Ui/Brand.rocx` (pure); `Ui/Editor.rocx` (effectful) |
| Pure components tested in `expect`s with packages/testing's `Dom`. | `Ui/NoteCard.rocx`, `Ui/Topbar.rocx` |
| Scoped styles and a look of its own (ink, paper, a highlighter), light and dark, narrow screens. | each component's `<style>`; the design tokens in `routes/+layout.rocx` |
| Stories for the component catalog (`<story>`, shown at `/__rocx/stories` under `rocx dev`). | `Ui/*.rocx` |
| SQLite in the server's process, built by migrations, with seed data that is safe to run again. | `main.roc`, `migrations/` |

## Connect an AI client

Make a token in **Settings** (tick "It may write too" if the agent should change notes), then give
it to the client. The token below is made up; use your own. The address is where the app runs:
Settings shows it.

**Claude Code:**

```sh
claude mcp add --transport http acme-notes http://127.0.0.1:8080/mcp \
  --header "Authorization: Bearer acme_pat_q7Vd2LkM9xR4tB8nW1yZ5cH3jF6gP0sAeUoIiOuYtRe"
```

Then, in Claude Code, `/mcp` lists `acme-notes` and its tools. Ask "search my notes for launch".

**A client that reads a JSON file** (Claude Code's `.mcp.json`, and others in the same shape):

```json
{
  "mcpServers": {
    "acme-notes": {
      "type": "http",
      "url": "http://127.0.0.1:8080/mcp",
      "headers": { "Authorization": "Bearer acme_pat_q7Vd2LkM9xR4tB8nW1yZ5cH3jF6gP0sAeUoIiOuYtRe" }
    }
  }
}
```

**The MCP Inspector** (`npx @modelcontextprotocol/inspector`): choose the transport "Streamable
HTTP", the URL `http://127.0.0.1:8080/mcp`, and an `Authorization` header with `Bearer acme_pat_…`.

**By hand**, to see what a client sends:

```sh
curl -s http://127.0.0.1:8080/mcp \
  -H "Authorization: Bearer acme_pat_q7Vd2LkM9xR4tB8nW1yZ5cH3jF6gP0sAeUoIiOuYtRe" \
  -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"search_notes","arguments":{"query":"launch"}}}'
```

What the server offers:

| Tool, resource or prompt | What it does |
|---|---|
| `search_notes { query }` (read-only) | Words, `"phrases"`, `or`, `-without`, `#tag`; best first, archived notes too, the matches marked. Runs `POST /api/search`. |
| `read_note { id }` (read-only) | A whole note. Runs `GET /api/notes/<id>`. |
| `create_note { title, body, tags }` | A new note (`tags` may be `[]`). Runs `POST /api/notes`. |
| `append_to_note { id, text }` | Text added at the end, never overwriting. Runs `POST /api/notes/<id>/append`. |
| `tag_note { id, tags }` | Sets all of the note's tags. Runs `PUT /api/notes/<id>/tags`. |
| `archive_note { id, archived }` | Archives a note, or brings it back. Runs `PUT /api/notes/<id>/archived`. |
| `notes://index` | A resource: every note that isn't archived, as a Markdown list. |
| `notes://note/{id}` | A resource: a note as Markdown. |
| `summarize_note { id }`, `capture { text, tags? }` | Prompts: summarize a note and suggest tags; turn rough text into a note, or add it to a similar one if there is one. |

A read-only token's writes are refused as a tool error that the model reads ("This token can only
read"). No tool deletes a note.

The same token works for the JSON API (`curl -H "Authorization: Bearer acme_pat_…"
http://127.0.0.1:8080/api/me`), and http://127.0.0.1:8080/openapi.html describes it.

## Test it

```sh
just examples notes           # build, check, the SQL, the expects, the Roc tests and the node tests
just examples-release notes   # rocx build, then the node tests against a server built --opt=speed
```

`just examples` builds the app, checks it (the server's and the browser's programs type-checked),
checks its SQL (`rocx check --sql`), and runs the `expect`s, the Roc tests and the node tests. For a
quick type check alone, run `../../bin/rocx check` in `examples/notes` (exit 1 on an error, 2 on
warnings).

To run the parts by hand from the repository's root (`rocx test` runs the expects, then starts the
app's server with `--dev --test` on a SQLite file of its own and runs the Roc tests in it; each node
test file builds the app and starts its own server; the browser test runs in Chromium and in Gecko,
and skips an engine it can't find):

```sh
bin/rocx test examples/notes                  # the expects, then the tests in test/*.roc
node --test 'examples/notes/test/*.test.mjs'
```

- **77 `expect`s** in the app's modules: `Token.roc` (shapes, the hash being SHA-256's, the hint,
  names), `Note.roc` (titles, bodies, tags, the search box's `#tags`, snippets' marks, dates, what a
  body reads as, appending), `Store.matching` (a search box's words as an FTS5 query),
  `Address.roc`, the editor's word count, `NoteCard` and `Topbar` rendered and read
  with packages/testing's `Dom`, and `Mcp.problems(Agents.server)`. packages/auth has its own, for
  its tokens, cookies and where a sign-in may go after.
- **`test/NotesOverHttp.roc`** (15 tests, `Test.define`; `test/Visitor.roc` signs in through the
  dev mailbox and sends forms, JSON and tokens as a browser or a script does):
  - signed out, pages send you to sign in, and the API and MCP refuse;
  - signing in through the mailed link, back where you were going, and someone new getting a
    welcome note; the database keeping only the tokens' hashes;
  - a link used again, a made-up one, and one past its time (aged in the database), all sent back
    to the sign-in page;
  - the sign-in page saying why a sign-in didn't work, and a session whose person is gone ended;
  - signing out, and signing out everywhere;
  - the seed, which adds nothing when run again;
  - a note through the pages' forms, without JavaScript and with the runtime (written, refused,
    edited, pinned, archived, deleted);
  - search (stemming, phrases, `-without`, `#tags`, highlighting, archived notes);
  - the JSON API with a token (every operation, every refusal);
  - tokens (kept only as a hash, never listed, last use, read-only refused, shown once through a
    plain form's flash, revoked);
  - one person never reaching another's notes through a page, an endpoint, the API or a token;
  - the OpenAPI document, and the limit on sign-in mail.
- **`test/NotesOverMcp.roc`** (10 tests; `test/JsonRpc.roc` talks JSON-RPC to /mcp): `initialize`;
  `tools/list` with its hints and schemas; `tools/call` of every tool; refusals going back to the
  model; no token, a bad one, or a cookie alone refused (401); a read-only token's writes refused
  with nothing changed; another person's notes out of reach of tools, resources and prompts;
  resources; prompts; and the limit on calls.
- **`test/http.test.mjs`** (1 test): ten appends to a note at once, each landing, none over
  another (a Roc test sends one request at a time).
- **`test/browser.test.mjs`** (6 tests, in each engine: Chromium and Gecko, `eachEngine`): sign in
  with the mailed link; write a note and see its preview render as it is typed, then save it; edit
  it, a save refused and then sent again, what was typed staying while it is saved; make a token,
  shown until it is revoked; find the note by searching, the word highlighted; sign out, the sign-in
  page loaded whole. Every page hydrates with strict checks and no errors.

Also tried by hand: the official MCP TypeScript SDK's v2 client (`@modelcontextprotocol/client`
2.4.0), at protocol version 2026-07-28 and in `auto`, listed the tools, searched, read the index and
got a prompt. With a wrong token it got 401.

## Product calls

- **No passwords, and no sign-up.** Anyone who can read an address's mail may sign in as it, and an
  address new to the app gets a notebook. The answer to "mail me a link" is the same whether the
  address has notes or not, so the form tells nobody who uses the app.
- **A link opens a page with a button**, rather than signing in by itself, because mail scanners
  follow links.
- **Links and sessions are packages/auth's**, in the app's database, each by its token's hash: a
  link for 15 minutes, used once (in one statement, so two clicks can't both sign in); a session for
  30 days, kept going while in use. "Sign out everywhere" ends every session of yours. The `people`
  table's `session_epoch` column is from before, when the app signed its own cookies; nothing uses
  it now.
- **People are the app's own `people` table.** `Account.admit!` answers its person's id, and the
  plugin keeps it in the session. packages/auth keeps users of its own now (`auth_users`,
  `Auth.user_for!`, D-134); notes doesn't use them yet.
- **Tokens start read-only** in the form: writing is the choice you make. A token's last use is
  written at most once a minute, so a busy agent writes one row a minute, not one per call.
- **An AI client needs a token**, even from the browser the person is signed in on. An agent acts
  for you only with a token you made for it, and that you can revoke.
- **Deleting takes two steps** (archive, then delete for good), on the pages and in the JSON API
  alike (`Notebook.delete!`: `DELETE /api/notes/<id>` of a note that isn't archived is a 409), and
  no MCP tool deletes.
- **Search covers archived notes** (marked as archived); the lists don't. A note's id is a number,
  but a note that isn't yours is answered exactly as one that doesn't exist.
- **`tag_note` sets all of a note's tags**, as the API's `PUT` does, so an agent reads the note
  first.
- **Limits:** five sign-in links an hour to an address (then one every 12 minutes), and 120 MCP calls
  a minute for each token (then two a second). Sign-in links are limited by the address they are
  mailed to, because the inbox is what needs protecting; MCP calls by the token.

## What it asked of the platform

Writing the app turned up gaps in the platform and the packages. Most are fixed now (a form's
unticked checkbox, the app's public address, a plain form's flash, guard's refusal of a plain form,
404s from a page's read, typed submissions in the browser). These are still worth knowing:

1. **A tool call is a second request.** A tool made from an endpoint is sent through the
   endpoint's route, in-process, with the MCP request's token (D-103), so the API's middleware
   (`api`) reads the token again for each call, and each call shows on the log beside the MCP
   request.
2. **Every field of a tool's arguments is required** (the MCP page's [Limits](https://roc-solid.github.io/ecosystem/mcp#limits)), so an agent sends
   `"tags": []` to `create_note`. The search box's `#tag` syntax keeps `search_notes` to one field.
3. **guard's Content-Security-Policy refuses the OpenAPI page**, which loads Scalar from jsDelivr.
   `Middlewares.security` leaves `/openapi.html` out.
4. **Roc gotchas met on the way:**
   - `{ ttl_ms }` alone is a block, not a record: write `{ ttl_ms: ttl_ms }`.
   - A tag isn't a function: write `map_err(|why| BadRequest(why))`, not `map_err(BadRequest)`.
   - A list's `keep_if` takes a pure function, so a page reads its endpoint once before filtering.
5. **SQLite has no regular expressions, and no search engine's syntax.** The app moved from
   Postgres to SQLite, and two things are now done in Roc:
   - What a body reads as (`Note.plain`, the text without Markdown's marks) was a column Postgres
     generated with `regexp_replace`. Now `Store` writes it with every body, so an append reads the
     body and writes it back, in a transaction. The seed carries its own.
   - Postgres's `websearch_to_tsquery` is `Store.matching`, which makes an FTS5 query of the words
     (`"launch" NOT "rehearsal"`).

   What differs from Postgres: FTS5 keeps stopwords, so every word asked for (`the`, `for`) must be
   in the note; a link's address isn't searched, because `Note.plain` leaves it out; and a snippet
   is one piece of about 24 words, not two.
6. **Tags are a JSON column.** SQLite has no arrays, so a note's tags are a column declared `json`:
   written as `Text(Json.to_str(tags))`, read back as a list, and searched with `json_each`
   (`Store.tagged`, and the sidebar's counts).
