## The site's program, on the server platform (`server/platform`: native code, in a Rust host). rocx
## writes nearly all of it from site/routes (`Generated/App`: every page and endpoint, behind each
## directory's middleware, routes/+middleware.roc around every request); this says what only the
## site can: what its middleware is given, and its plugins. The OpenAPI document and its page are
## route files (routes/openapi.json, routes/openapi.html). The browser's half is the same pages,
## compiled to WebAssembly from the browser's copy of the site (`rocx generate site --client
## site/build/client` writes its main.roc).
app [program] { admin: "../packages/admin/main.roc", charts: "../packages/charts/main.roc", device: "../packages/device/main.roc", flags: "../packages/flags/main.roc", forms: "../packages/forms/main.roc", guard: "../packages/guard/main.roc", intl: "../packages/intl/main.roc", markdown: "../packages/markdown/main.roc", mcp: "../packages/mcp/main.roc", openapi: "../packages/openapi/main.roc", pf: platform "../server/platform/main.roc", presence: "../packages/presence/main.roc", push: "../packages/push/main.roc", qr: "../packages/qr/main.roc", testing: "../packages/testing/main.roc", time: "../packages/time/main.roc", tools: "../packages/tools/main.roc", video: "../packages/video/main.roc", virtual: "../packages/virtual/main.roc" }

import device.AudioPlayer
import Generated/App

# The count (Demos/Count.rocx) is on no page: a copy of the site as files can't stream its events.
# The calls page shows its code, so the server's program imports it, and the compiler checks it.
import Demos/Count

## Every request: the site's middleware (routes/+middleware.roc), given the context its init! keeps
## (the facts the server was started with, `--context-file`); then the routes. The site has no
## database tables, jobs or schedules; its one plugin is the audio player (packages/device), whose
## script plays the showcase's sounds.
program = App.program({
	init!: |started| Ok({ facts: started }),
	# Postgres at DATABASE_URL when `rocx site dev` is given one (`--database-url`), and none without.
	database: Postgres,
	plugins: [AudioPlayer.plugin({})],
})
