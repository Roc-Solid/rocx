# posthog

Send a Roc Solid app's errors to [PostHog's error tracking](https://posthog.com/docs/error-tracking):
answers with a 5xx status, errors the app dealt with but wants seen, jobs that failed for good, and
a page's uncaught errors, rejected promises, Roc's crashes and errors the app didn't handle in the
browser (`RocCrash`, `RocError`), and hydration mismatches. Everything runs in the app: a
middleware, two handlers for the app's route files and a plugin's interval
(`Process.set_interval!`, D-151), so it needs nothing from the platform beyond what any plugin has.
Errors wait in the server's memory and go to PostHog in batches; a request never waits on PostHog.

It also tracks what people do, from the server, with no cookie and no script of PostHog's: events
the app names (`track!`), properties on someone's person (`identify!`), and every page view
(the middleware, with `pageviews: Bool.True`), in the same batches. A page view's path is its route's pattern
(`/posts/[id]`): ids and queries stay on the server. Someone signed in is who the app says; a
visitor nobody knows is a hash of their address and browser with a secret that changes each day,
so they are counted for a day and never followed further, and make no person in PostHog. Neither
the address nor the browser's words are kept, and PostHog's own look-up of a place is off
(`$geoip_disable`).

A page that runs posthog-js (for session replay, with the reader's consent: packages/consent's
`<ConsentScript>` loads it once they allow it) has its errors tied to the person and the session
posthog-js has, so an issue in PostHog links to the replay. The server-side tracking above stores
nothing on the device, so it usually needs no banner; it is still personal data, and packages/
consent's README says what an app still owes for it.

And it sends a model's calls to [PostHog's AI observability](https://posthog.com/docs/ai-observability),
from the spans packages/ai records (the server platform's `Trace`, D-199), with nothing for the app
to do but say who: a call to the model is an `$ai_generation` (its model, tokens in, out and from
the cache, cost, time and why it stopped), a tool's run and an agent's an `$ai_span`, each with its
trace, span and parent, so PostHog draws a run as a tree and adds up what it cost. Who it was for
is the trace's `enduser.id` (`Trace.baggage!([{ name: "enduser.id", value: Text(member.id) }])`; else nobody,
and no person). What was asked and answered isn't sent; no other span goes to PostHog
(packages/otel sends a trace whole, to a collector).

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

# routes/rocx-errors/+server.roc: where the script sends errors (Nobody: the person posthog-js
# names, if the page runs it; or the app's own, User(id), from its context)
respond! = |{ request, .. }| PostHog.errors_route!(request, Nobody)
```

Each file imports `posthog.PostHog`. Every page sends its errors there, so keep the two files out
of a folder whose middleware turns a signed-out visitor away.

```roc
# routes/+middleware.roc
import posthog.PostHog
import ../Middlewares

# After the middleware that knows who is signed in, so an error and a page view say who.
middleware = Middlewares.member.then(PostHog.middleware({ user: |c| User(c.member.id), pageviews: Bool.True }))
```

And where something happens that is worth counting:

```roc
PostHog.track!(User(member.id), "order placed", { items: 3, total: 12.5 })
PostHog.identify!(User(member.id), { plan: "pro" })
```

And in the layout, so pages send their errors too:

```html
<script src="/rocx-errors.js" defer></script>
```

The plugin reads its settings from the environment as the server starts, unless its options
(every one optional) give them (D-177):

| Variable | Or the option | Default |
| --- | --- | --- |
| `POSTHOG_KEY` | `key! : () => Str`, a function called once as the server starts (the key is the project's credential, kept out of the code) | none: reporting and tracking are off |
| `POSTHOG_HOST` | `host : Str` (`""`: the variable's) | `https://us.i.posthog.com` (`https://eu.i.posthog.com` for EU Cloud) |
| `POSTHOG_RELEASE` | `release : Str` (`""`: the variable's) | none (set it to the commit a build is from) |
| | `interval_ms : U64` | `10000` (at least 100) |

## API

All of it is in the `PostHog` module (`import posthog.PostHog`). Who is asking is
`PostHog.Who : [Nobody, User(Str)]`, `User` with the app's id for someone signed in: the union
packages/guard, packages/push and packages/flags take too, so one function of the context serves
them all.

| Function | What it does |
| --- | --- |
| `plugin : Options -> Plugin.Value(context)` | The plugin: an interval that sends what was kept (and a last send as the server stops, `Process`), the AI's spans among it (`AiEvents`), and a check that logs, once the server has started, where errors go or `off: no POSTHOG_KEY` (`posthog.reporting`). No routes (D-116): the two below are the app's. |
| `script_route : Server.Request -> Server.Response` | The page's script, for `routes/rocx-errors.js/+server.roc`: a GET (HEAD too); 405 for any other method. It sends a page's uncaught errors, rejected promises, Roc's crashes and errors the app didn't handle (the engine's `rocx:error`) and hydration mismatches to its own path without `.js`. |
| `errors_route! : Server.Request, Who => Server.Response` | Where the script sends an error, for `routes/rocx-errors/+server.roc`: a POST of JSON (at most 16 KiB), kept to be sent; 405 for any other method. A `User(id)` the app knows makes their page's errors theirs; for `Nobody`, the error is the person posthog-js names, when the page runs it, and in its session. |
| `middleware : Watching(context) -> Middleware(context, context)` | Reports every answer with a 5xx status that passes through it, for `user`, a function of the context the middleware before it handed on (`Nobody` when it isn't given). With `pageviews: Bool.True` (off unless asked), it also tracks every page a browser loads or navigates to in place (not a prefetch, a read, or an answer but 200) as a `$pageview`: the route's pattern, the host, where the visitor came from (another site's origin or `$direct`), `navigation` (`load` or `in place`), the browser's user agent; who, or for `Nobody` the day's visitor. Put it after the middleware that knows who is signed in. |
| `capture! : Who, Str, fields => {}` | Reports an error the app dealt with, for whom (so PostHog counts the people an issue reached), with fields (a record, as `Log.error!` takes them). While answering a request, the report also carries the request's path and method. |
| `job_failed! : { kind : Str, id : I64, attempts : U64, error : Str } => {}` | Reports a job that failed for good. Give it to the jobs plugin as `on_failed!`. |
| `track! : Who, Str, properties => {}` | Tracks an event: who (`Nobody`'s event makes no person), its name, and its properties (a record: `{ org: org }`, since `{ org }` alone is a block that answers `org`; properties that aren't a record go, said on the log). |
| `identify! : Who, properties => {}` | Sets properties on someone's person (`$identify` with `$set`); nothing for `Nobody`. |

The package also exposes `Event` (the `$exception` event, a tracked event and the batch body; a
problem's `source` is a tag, `Server`, `Browser` or `Job`, sent as `server`, `browser` or `job`),
`Fingerprint` (`of` and `normalized`) and `AiEvents` (`AiEvents.of(span)`: the AI's span as the
event the plugin sends, `$ai_generation` or `$ai_span`, or `NotAi` for any other), which the plugin
uses and its tests check.

## On a phone

The server's half reports as it does for a browser: a phone app's pages talk to the same server, so
its 5xx answers, `capture!`, failed jobs, `track!`, `identify!` and a model's calls arrive the same
way. Page views don't: the page the app opens at is counted, and the ones it goes to from there are
drawn from the app, with no request for the page, so they aren't (`track!` in an endpoint they read
says what people do there). The page's script doesn't run on a
phone: Android and iOS draw the pages as native views, with no JavaScript
([native/README.md](../../native/README.md)), and no phone half does the script's work, so a
phone's own page errors aren't reported.
