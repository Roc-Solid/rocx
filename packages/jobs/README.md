# jobs

Jobs and cron for a Roc Solid app's server, as a plugin. A job is work queued in the app's database
(Postgres or SQLite) and run in the background by workers, each job in a call of its own. A job
that fails runs again, a little later each time. Schedules queue jobs when their time comes. The
plugin brings the queue's table and its statements for both databases. The package names the
server platform, so only the server's half of an app names it.

The docs site's [Jobs and cron page](https://roc-solid.github.io/ecosystem/jobs) is the reference:
defining and queueing a job, schedules, attempts, time limits and keys, how jobs run and are swept,
a plugin's own kinds, reading the queue, the jobs console, and the plugin's options and types.

## Installing it

Name the package in the app's header, and list its plugin with the app's kinds of job
(`App.jobs`) and its schedules:

```roc
# main.roc
app [program] { jobs: "../packages/jobs/main.roc", pf: platform "../server/platform/main.roc" }

import jobs.Cron
import jobs.Job
import Generated/App
import Jobs

program = App.program({
    init!: |started| Ok({ facts: started }),
    plugins: [Job.plugin({ jobs: App.jobs, crons: [Cron.every("0 3 * * *", Jobs.nightly, {})] })],
})
```

```roc
# Jobs.roc: rocx generate (and every build) finds each kind at the top of a module's block, and
# lists it in App.jobs.
import jobs.Job

Jobs := [].{
    welcome : Job.Kind(_, { member : I64 })
    welcome = Job.define({ name: "welcome" }, |_context, { member }| { … Email.send!(…) … })    # Ok({}), or Err(why)

    # Tried once (five times unless it says), within 20 minutes (no limit unless it says).
    nightly = Job.define({ name: "nightly", attempts: 1, timeout_ms: 20 * 60_000 }, |_context, {}| …)
}
```

It reads no variables of its own: the queue is in the app's database. It adds no routes of the
app's. It adds the table `rocx_jobs` (migration `jobs/0001_jobs`, and `jobs/0002_trace`: the trace each
job was queued in), the workers, the schedules' loop and the sweep, and under `--dev` or `--debug` `POST /__rocx/jobs/wake` (for packages/testing).

Under `rocx test` (a server started with `--test`, D-218) no schedule comes round: a test does the
same whenever it runs, and a scheduled job that calls another server never calls it because a test
ran past its minute. A test that wants a schedule's job queues it itself, by the schedule's name
(`Cron.trigger!("nightly 0 3 * * *")`: its job's name, then its schedule) or as any job
(`Job.enqueue!(Jobs.nightly, {}, {})`), and the workers run it as they run any other.

A job is part of the trace of the request (or the job) that queued it (D-199): `enqueue!` keeps
the current span (`Trace.current!`), and the worker runs the job in a span of that trace,
`job <kind>` (with `job.kind`, `job.id` and `job.attempt`; an error if it failed), what the job
records inside it. The trace's baggage comes along: who it was for (`enduser.id`).

## API

| Module | What it has |
|---|---|
| `Job` | kinds (`define` with its `KindOpts`, `handler`; a plugin's, `call` and `adopt!`), queueing (`enqueue!`, `enqueue_keyed!`), acting on queued jobs by id or key (`cancel!(Id(id))`, `move!(Key(key), when)`), reading the queue (`list!` with its `Filter`, `get!`, `counts!`; a job's `State`, `state_name`), `retry!`, `kinds!`, `keeps!`, `changes`, and the plugin (`Options`, `plugin`) |
| `Cron` | `every`, the parser (`parse`, `after`), `check`, `schedules!`, `trigger!` |
| `JobWorker`, `CronTicker`, `JobSweeper`, `Registry`, `Queue` | the package's own: the workers, the schedules' loop, the sweep, what the plugin keeps at start, and what the queue's statements share across the two databases |

A job's state is a tag, `Job.State : [Queued, Running, Done, Failed, Canceled]`, read once from
the table's text, so a page that matches one covers every state. Its errors follow the packages'
rule: what a call can refuse is a tag (`NotFound`), and anything else is `JobErr(why)`.

## On a phone

Nothing runs on the phone. The queue, the workers and the schedules are the server's, and a phone
app's pages reach the same server, so what they queue runs there as a browser's does. The jobs
console (packages/admin) is a page of that server's too.

`PROPOSALS.md` says what it waits on.
