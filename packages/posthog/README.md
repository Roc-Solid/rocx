# posthog

Send a Roc Solid app's errors to [PostHog's error tracking](https://posthog.com/docs/error-tracking):
answers with a 5xx status, errors the app dealt with but wants seen, jobs that failed for good, and
a page's uncaught errors, rejected promises and hydration mismatches. Everything runs in the app: a
middleware, two handlers for the app's route files and a plugin's interval
(`Process.set_interval!`, D-151), so it needs nothing from the platform beyond what any plugin has.
Errors wait in the server's memory and go to PostHog in batches; a request never waits on PostHog.

The docs site's [PostHog page](https://roc-solid.github.io/ecosystem/posthog) is the reference: what
it reports and the events it sends, how errors are grouped into issues, its limits and tests, and a
daily digest that reads them.

## Installing it

The package names the server platform, so only the server's half of an app sees it. Name it in the
app's header, add the plugin, give the jobs plugin `PostHog.job_failed!`, add the two route files
for the page's script and where it sends errors (D-116), and put the middleware in
`routes/+middleware.roc`, the one around every request:

```roc
# main.roc
app [program] { jobs: "…/packages/jobs/main.roc", posthog: "…/packages/posthog/main.roc", pf: platform "…/server/platform/main.roc" }

import jobs.Job
import posthog.PostHog
import Generated/App

program = App.program({
	init!: |started| Ok({ facts: started }),
	plugins: [
		Job.plugin({ jobs: App.jobs, on_failed!: PostHog.job_failed! }),
		PostHog.plugin({}),
	],
})
```

```roc
# routes/rocx-errors.js/+server.roc: the page's script, which sends to its own path without .js
respond! = |{ request, .. }| PostHog.script_route(request)

# routes/rocx-errors/+server.roc: where the script sends errors
respond! = |{ request, .. }| PostHog.errors_route!(request)
```

Each file imports `posthog.PostHog`. Every page sends its errors there, so keep the two files out
of a folder whose middleware turns a signed-out visitor away.

```roc
# routes/+middleware.roc
import posthog.PostHog
import ../Middlewares

# After the middleware that knows who is signed in, so an error says who it reached.
middleware = Middlewares.member.then(PostHog.middleware(|context| context.member.id))
```

And in the layout, so pages send their errors too:

```html
<script src="/rocx-errors.js" defer></script>
```

The plugin reads its settings from the environment as the server starts, unless its options
(every one optional) give them (D-177):

| Variable | Or the option | Default |
| --- | --- | --- |
| `POSTHOG_KEY` | `key! : {} => Str`, a function called once as the server starts (the key is the project's credential, kept out of the code) | none: reporting is off |
| `POSTHOG_HOST` | `host : Str` (`""`: the variable's) | `https://us.i.posthog.com` (`https://eu.i.posthog.com` for EU Cloud) |
| `POSTHOG_RELEASE` | `release : Str` (`""`: the variable's) | none (set it to the commit a build is from) |
| | `interval_ms : U64` | `10000` (at least 100) |

## API

All of it is in the `PostHog` module (`import posthog.PostHog`).

| Function | What it does |
| --- | --- |
| `plugin : Options -> Plugin.Value(context)` | The plugin: an interval that sends what was kept (and a last send as the server stops, `Process`), and a check that logs, once the server has started, where errors go or `off: no POSTHOG_KEY` (`posthog.reporting`). No routes (D-116): the two below are the app's. |
| `script_route : Server.Request -> Server.Response` | The page's script, for `routes/rocx-errors.js/+server.roc`: a GET (HEAD too); 405 for any other method. It sends a page's uncaught errors, rejected promises and hydration mismatches to its own path without `.js`. |
| `errors_route! : Server.Request => Server.Response` | Where the script sends an error, for `routes/rocx-errors/+server.roc`: a POST of JSON (at most 16 KiB), kept to be sent; 405 for any other method. |
| `middleware : (context -> Str) -> Middleware(context, context)` | Reports every answer with a 5xx status that passes through it. The function names who asked, from the context the middleware before it handed on (`""` for nobody known). Put it after the middleware that knows who is signed in, or first, with `\|_\| ""`. |
| `capture! : Str, fields => {}` | Reports an error the app dealt with, with fields (a record, as `Log.error!` takes them). While answering a request, the report also carries the request's path and method. |
| `capture_for! : Str, Str, fields => {}` | `capture!` for a person the app knows (the first argument, as the app names them), so PostHog counts the people an issue reached. |
| `job_failed! : { kind : Str, id : I64, attempts : U64, error : Str } => {}` | Reports a job that failed for good. Give it to the jobs plugin as `on_failed!`. |

## On a phone

The server's half reports as it does for a browser: a phone app's pages talk to the same server, so
its 5xx answers, `capture!` and failed jobs arrive the same way. The page's script doesn't run on a
phone: Android and iOS draw the pages as native views, with no JavaScript
([native/README.md](../../native/README.md)), and no phone half does the script's work, so a
phone's own page errors aren't reported.
