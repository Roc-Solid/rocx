import pf.Db
import pf.Plugin
import pf.Server
import pf.Time
import pf.Trace
import Cron
import CronTicker
import JobSweeper
import JobWorker
import Queue
import Registry
import "migrations/0001_jobs.sql" as jobs_table : Str
import "migrations/0001_jobs_sqlite.sql" as lite_jobs_table : Str
import "migrations/0002_trace.sql" as trace_column : Str
import "migrations/0002_trace_sqlite.sql" as lite_trace_column : Str

## Work to do outside any request: queued in the app's database (`rocx_jobs`, on Postgres or
## SQLite), run in the background by the
## jobs plugin's workers (`JobWorker`), and run again if it fails (an `Err`, a crash, or its time
## limit passing), a little later each time, as many times as its kind says (five unless it says
## otherwise). Queued in a transaction (`Db.transaction!`), a job is a row in it: there only if it
## commits, and the workers hear of it then.
##
## ```roc
## welcome : Job.Kind(_, { member : I64 })
## welcome = Job.define({ name: "welcome" }, |_context, { member }| { … Email.send!(…) … })
##
## # Once, within 20 minutes: a reminder sent twice is worse than one missed.
## reminder = Job.define({ name: "reminder", attempts: 1, timeout_ms: 20 * 60_000 }, |_context, { member }| …)
##
## Job.enqueue!(welcome, { member: 7 }, {})                                             # now
## Job.enqueue!(welcome, { member: 7 }, { when: At(Time.now_millis!() + 60_000) })    # a minute from now
## Job.enqueue_keyed!(reminder, { member: "ada" }, { key: "reminder:ada" })             # Queued, or Exists
## Job.cancel!(Key("reminder:ada"))                                                      # how many were
## ```
##
## Each function's error is an open union (`[JobErr(Str), ..others]`), as `Db`'s are, so a
## transaction's body `?`s a job, its statements and the app's own errors together, and the caller
## matches `JobErr` beside `DbErr`.
##
## The app lists the plugin, with the kinds its workers run and its schedules:
##
## ```roc
## plugins: [Job.plugin({ jobs: App.jobs, crons: [Cron.every("0 3 * * *", Jobs.tidy, {})] })]
## ```
##
## `App.jobs` is every kind the app's modules define (`rocx generate` finds each `Job.define` at the
## top of a module's block); a program written by hand lists `Job.handler(kind)` for each. `list!`,
## `get!` and `counts!` read the queue, `retry!`, `cancel!` and `move!` act on jobs (by id or by
## key), and `kinds!` and `changes` say what the plugin runs and when the queue changes: what a jobs
## console is made of (packages/admin's jobs tree, `Jobs`).
Job := [].{

	## A kind of job: its name, how many times one is tried, its time limit (milliseconds, 0 for
	## none) and what running one does, given the app's context (what its `init!` made) and its
	## input. A kind defined without an annotation, or annotated `Job.Kind(_, input)`, takes the
	## context as the app has it.
	Kind(context, input) : { name : Str, attempts : U64, timeout_ms : U64, run! : context, input => Try({}, Str) }

	## A kind as the workers run it (`Job.handler`): its input as JSON.
	Handler(context) : { name : Str, attempts : U64, timeout_ms : U64, run! : context, Str => Try({}, Str) }

	## What the jobs plugin runs: the app's kinds of job (`App.jobs`, which rocx generate lists, or
	## `Job.handler(kind)` for each), its schedules (`Cron.every`), how many workers take jobs at
	## once (each a background loop), how long a failed job waits before its second attempt
	## (milliseconds; doubled for each after), and what is done when a job has failed for good,
	## after it is logged (`on_failed!`: nothing more, unless the app says; an error tracker's
	## report, `PostHog.job_failed!`). And how long finished jobs are kept (`JobSweeper`), in
	## milliseconds after they finished: a done one a week (`keep_done_ms`), a failed or canceled
	## one 30 days (`keep_failed_ms`), swept when the server starts and every hour after
	## (`sweep_ms`, more than 0).
	Options(context) := {
		jobs : List(Handler(context)),
		crons : List({ name : Str, schedule : Str, job : Str, input : Str }) ?? [],
		workers : U64 ?? 4,
		retry_ms : U64 ?? 1000,
		on_failed! : (Failure => {}) ?? ignored!,
		keep_done_ms : U64 ?? 604_800_000,
		keep_failed_ms : U64 ?? 2_592_000_000,
		sweep_ms : U64 ?? 3_600_000,
	}

	## A job that failed for good, as the plugin's `on_failed!` is given it: its kind, its id, how
	## many times it was tried and why the last attempt failed (its `Err`, a crash, or "timed out
	## after …"). Its row stays in `rocx_jobs`, failed, until it is tried again (`retry!`) or swept
	## (`keep_failed_ms` after it failed).
	Failure : { kind : Str, id : I64, attempts : U64, error : Str }

	## The jobs plugin: the queue's table (`jobs/0001_jobs`), the workers (`jobs.worker`, with a
	## database and a kind to run: the app's, and those other plugins bring, `Job.adopt!`), the
	## schedules' loop (`jobs.schedules`, with one, and not under `--test`: a test queues a schedule's
	## job itself, `Cron.trigger!`, `CronTicker`) and the sweep (`jobs.sweep`, with a database:
	## `JobSweeper`), the call a job runs in (`jobs.run`), and at start what the jobs console reads kept
	## (the kinds, the schedules, how long finished jobs stay: `kinds!`, `Cron.schedules!`, `keeps!`),
	## every schedule checked (a bad one, or one naming a job the plugin doesn't run, stops the
	## server, as a `sweep_ms` of 0 does), and the jobs a stop cut short queued again. Under `--dev`
	## or `--debug`, `POST /__rocx/jobs/wake` tells the workers to look for a due job now, as queuing
	## one does: for a job another process wrote into the queue itself, which on SQLite can't tell
	## them (a test's: packages/testing's `enqueue` and `settleJobs`).
	plugin : Options(context) -> Plugin.Value(context)
	plugin = |options| {
		handlers = options.jobs
		crons = options.crons
		retry_ms = options.retry_ms
		on_failed! = options.on_failed!
		kinds = handlers.map(|job| { name: job.name, attempts: job.attempts, timeout_ms: job.timeout_ms })
		own = kinds.map(|kind| kind.name)
		# The workers run the app's kinds and other plugins' (`Job.adopt!`, known once every start
		# has run): one with none to run ends at once.
		workers = List.repeat({ name: "jobs.worker", run!: |_context| JobWorker.run!(own, retry_ms, on_failed!) }, options.workers)
		ticker = if (crons.is_empty()) [] else [{ name: "jobs.schedules", run!: |_context| CronTicker.run!(crons) }]
		kept = { keep_done_ms: options.keep_done_ms, keep_failed_ms: options.keep_failed_ms, sweep_ms: options.sweep_ms }
		keeps = { keep_done_ms: kept.keep_done_ms, keep_failed_ms: kept.keep_failed_ms }
		sweeper = { name: "jobs.sweep", run!: |_context| JobSweeper.run!(kept) }
		{
			name: "jobs",
			migrations: [{ name: "0001_jobs", sql: jobs_table, on: Postgres }, { name: "0001_jobs", sql: lite_jobs_table, on: Sqlite }, { name: "0002_trace", sql: trace_column, on: Postgres }, { name: "0002_trace", sql: lite_trace_column, on: Sqlite }],
			early: [{ method: Post, path: "/__rocx/jobs/wake", under: [Dev, Debug], answer!: woken! }],
			calls: [{ name: "jobs.run", run!: |context, input| ran!(handlers, context, input) }],
			loops: workers.concat(ticker).append(sweeper),
			starts: [|_context| started!(kinds, crons, keeps, kept.sweep_ms)],
		}
	}

	## A kind of job another plugin brings (push's `push.deliver`), for that plugin's `calls`: the call
	## the workers run each of its jobs in, named as the kind is (`<plugin>.<name>`), its input
	## decoded from JSON. With `Job.adopt!` in its `starts`, and `Plugin("jobs")` in its `needs`:
	##
	## ```roc
	## calls: [Job.call(deliver)],
	## starts: [|_context| Job.adopt!(deliver)],
	## needs: [Plugin("jobs")],
	## ```
	call : Kind(context, input) -> Plugin.Call(context)
		where [input.Json.Parseable([InvalidJson(Str)])]
	call = |kind| {
		handled = Job.handler(kind)
		run_job! = handled.run!
		{ name: kind.name, run!: |context, payload| run_job!(context, payload).map_ok(|{}| "") }
	}

	## Tells the jobs plugin of a kind another plugin brings (`call`), from that plugin's start: its
	## workers run its jobs too, the jobs console lists it, and its jobs a stop cut short are queued
	## again. Without the jobs plugin started first (`Plugin("jobs")` in the plugin's needs), why
	## not.
	adopt! : Kind(context, input) => Try({}, Str)
	adopt! = |kind| {
		if !Registry.installed!() {
			return Err("${kind.name} is a job: list Job.plugin({ jobs: App.jobs }) in the app's plugins, and Plugin(\"jobs\") in this plugin's needs")
		}
		Registry.adopt!({ name: kind.name, attempts: kind.attempts, timeout_ms: kind.timeout_ms })
		if Db.connected!() {
			JobWorker.recover!([kind.name])
		} else {
			Ok({})
		}
	}

	## A kind of job the plugin runs: its name, attempts and time limit (milliseconds; 0, none).
	KindInfo : { name : Str, attempts : U64, timeout_ms : U64 }

	## The kinds of job the plugin runs.
	kinds! : () => List(KindInfo)
	kinds! = || Registry.kinds!()

	## How long the plugin keeps finished jobs, in milliseconds after they finished, before the sweep
	## deletes them (its `keep_done_ms` and `keep_failed_ms`): what the jobs console says.
	keeps! : () => { keep_done_ms : U64, keep_failed_ms : U64 }
	keeps! = || Registry.keeps!()

	## The live topic (`Live.listen!`) the workers say on what they start and finish: `<id> running`,
	## `<id> done`, `<id> queued`, `<id> failed`. (The database notifies `rocx_jobs` too, when a job
	## is queued or changed: `Db.listen!`.)
	changes : Str
	changes = "rocx:jobs"

	## What a kind of job is (`define`): its name, how many times one is tried (`attempts`, one at
	## least; five unless it says), and each attempt's time limit (`timeout_ms`, milliseconds; 0, the
	## default, for none). The first effect that waits past the limit (Postgres, a socket, `Http`)
	## ends the run, which fails with "timed out after …", and is tried again if it has attempts left;
	## Roc that never waits is ended where it runs (D-057), as a crash would end it.
	KindOpts := { name : Str, attempts : U64 ?? 5, timeout_ms : U64 ?? 0 }

	## A kind of job: `opts` (`KindOpts`: its name, and its attempts and time limit when they aren't
	## five and none), and what running one does.
	##
	## ```roc
	## welcome = Job.define({ name: "welcome" }, |_context, { member }| …)
	## reminder = Job.define({ name: "reminder", attempts: 1, timeout_ms: 20 * 60_000 }, |_context, { member }| …)
	## ```
	define : KindOpts, (context, input => Try({}, Str)) -> Kind(context, input)
	define = |opts, run!| { name: opts.name, attempts: U64.max(opts.attempts, 1), timeout_ms: opts.timeout_ms, run! }

	## When a job runs: `Now`, as soon as a worker is free; or `At(ms)`, not before that moment, in
	## milliseconds since the epoch (`Time.now_millis!`), one in the past being due now.
	When : [Now, At(I64)]

	## How a job is queued: `when` it runs, `Now` unless it says. A record whose fields have
	## defaults, so a call says only what it changes (`{}` for none), and more can be said later
	## without any call changing.
	Opts := { when : When ?? Now }

	## How a job is queued with a key (`enqueue_keyed!`): its `key`, which every call says, and `when`
	## it runs, `Now` unless it says.
	KeyedOpts := { key : Str, when : When ?? Now }

	## Queues a job of `kind` with `input`, to run when `opts` says. The workers hear of it
	## (`rocx_jobs` is notified) once it is there for them: now, or when its transaction commits. A `JobErr`
	## when the app has no jobs plugin (`Job.plugin`), or the database refuses.
	enqueue! : Kind(context, input), input, Opts => Try({}, [JobErr(Str), ..others])
		where [input.Json.Encodable([])]
	enqueue! = |kind, input, opts|
		match queue!(kind.name, Json.to_str(input), kind.attempts, opts.when, Null) {
			Ok(_) => Ok({})
			Err(why) => Err(JobErr(why))
		}

	## Queues a job as `enqueue!` does, with a key no other pending job (queued or running) has:
	## `Queued`; or nothing, if one has it (`Exists`). Once that one is done, failed or canceled,
	## the key is free again. A key names what the job is for (`reminder:ada`), so that it can be
	## cancelled or moved by it.
	enqueue_keyed! : Kind(context, input), input, KeyedOpts => Try([Queued, Exists], [JobErr(Str), ..others])
		where [input.Json.Encodable([])]
	enqueue_keyed! = |kind, input, opts|
		match queue!(kind.name, Json.to_str(input), kind.attempts, opts.when, if (opts.key.is_empty()) Null else Text(opts.key)) {
			Ok(0) => Ok(Exists)
			Ok(_) => Ok(Queued)
			Err(why) => Err(JobErr(why))
		}

	## Which jobs a call acts on: the one with an id (`Id`), or those with a key (`Key`,
	## `enqueue_keyed!`'s).
	Which : [Id(I64), Key(Str)]

	## Cancels the queued jobs `which` picks: how many there were (0 when none is queued: done,
	## failed, canceled, running, or not there). One that is running isn't stopped.
	cancel! : Which => Try(U64, [JobErr(Str), ..others])
	cancel! = |which| {
		(column, param) = picked(which)
		changed!(
			"update rocx_jobs set state = 'canceled', finished_at = now() where ${column} = $1 and state = 'queued' returning id",
			"update rocx_jobs set state = 'canceled', finished_at = $2 where ${column} = $1 and state = 'queued'",
			[param],
		)
	}

	## Moves the queued jobs `which` picks to run `when` instead (`Now`: due now, a job queued for
	## later or waiting to be tried again): how many there were.
	move! : Which, When => Try(U64, [JobErr(Str), ..others])
	move! = |which, when| {
		(column, param) = picked(which)
		changed!(
			"update rocx_jobs set run_at = coalesce(to_timestamp($2::bigint / 1000.0), now()) where ${column} = $1 and state = 'queued' returning id",
			"update rocx_jobs set run_at = coalesce($2, $3) where ${column} = $1 and state = 'queued'",
			[param, at(when)],
		)
	}

	## How the workers run jobs of `kind`, for the plugin's `jobs`: their input decoded from JSON.
	handler : Kind(context, input) -> Handler(context)
		where [input.Json.Parseable([InvalidJson(Str)])]
	handler = |kind| {
		name: kind.name,
		attempts: kind.attempts,
		timeout_ms: kind.timeout_ms,
		run!: |context, payload|
			match Json.parse(payload) {
				Ok(input) => (kind.run!)(context, input)
				Err(InvalidJson(why)) => Err("${kind.name}: its input isn't what it takes: ${why}")
			},
	}

	## Where a job is: waiting (`Queued`, due now or later), being run (`Running`), or finished:
	## `Done`, `Failed` (its last attempt failed) or `Canceled`.
	State : [Queued, Running, Done, Failed, Canceled]

	## A state as the queue's `state` column has it (`queued`, `failed`): what its statements and a
	## jobs console's addresses say.
	state_name : State -> Str
	state_name = |state|
		match state {
			Queued => "queued"
			Running => "running"
			Done => "done"
			Failed => "failed"
			Canceled => "canceled"
		}

	## A job, as the queue has it: its `state`; `attempts` how many times it has been tried; times in
	## milliseconds since the epoch (`run_at`: when it is due, or was; `locked_at`: when its last
	## attempt began).
	Row : {
		id : I64,
		kind : Str,
		input : Str,
		state : State,
		attempts : U64,
		max_attempts : U64,
		key : Db.Nullable(Str),
		run_at : I64,
		locked_at : Db.Nullable(I64),
		finished_at : Db.Nullable(I64),
		last_error : Db.Nullable(Str),
		created_at : I64,
	}

	## Which jobs `list!` reads: in a `state` (`Any`, or `Only(Failed)`), of a `kind` (`Any`, or
	## `Only("welcome")`), older than `before_id` (0 for any), `limit` at most (0 for all).
	Filter : { state : [Any, Only(State)], kind : [Any, Only(Str)], before_id : I64, limit : U64 }

	## The jobs `filter` picks, newest first. A page goes on with `before_id` set to the last one's id.
	list! : Filter => Try(List(Row), [JobErr(Str), ..others])
	list! = |filter| {
		filtered =
			if Queue.lite!() {
				"where ($1 = '' or state = $1) and ($2 = '' or kind = $2) and ($3 = 0 or id < $3) order by id desc limit case when $4 = 0 then -1 else $4 end"
			} else {
				"where ($1 = '' or state = $1) and ($2 = '' or kind = $2) and ($3::int8 = 0 or id < $3::int8) order by id desc limit nullif($4::int8, 0)"
			}
		# The statement's own "": any.
		state =
			match filter.state {
				Any => ""
				Only(wanted) => Job.state_name(wanted)
			}
		kind =
			match filter.kind {
				Any => ""
				Only(wanted) => wanted
			}
		rows!("${columns!()} ${filtered}", [Text(state), Text(kind), Int(filter.before_id), Int(filter.limit.to_i64_wrap())])
	}

	## The job with this id; `NotFound` if there is none.
	get! : I64 => Try(Row, [NotFound, JobErr(Str), ..others])
	get! = |id|
		match rows!("${columns!()} where id = $1", [Int(id)]) {
			Ok([row]) => Ok(row)
			Ok(_) => Err(NotFound)
			Err(JobErr(why)) => Err(JobErr(why))
		}

	## How many jobs there are of each kind in each state.
	counts! : () => Try(List({ kind : Str, state : State, count : U64 }), [JobErr(Str), ..others])
	counts! = || {
		counted : Try(List({ kind : Str, state : Str, count : U64 }), [DbErr(Str), BadRow(Str)])
		counted = Db.all!("select kind, state, count(*) as count from rocx_jobs group by kind, state order by kind, state", [])
		match counted {
			Ok(counts) => {
				var $read = []
				for each in counts {
					state = state_of(each.state)?
					$read = $read.append({ kind: each.kind, state, count: each.count })
				}
				Ok($read)
			}
			Err(DbErr(why)) => Err(JobErr(why))
			Err(BadRow(why)) => Err(JobErr(why))
		}
	}

	## Queues a failed or canceled job again, due now, its attempts back to none. A job with a key
	## another pending job has now can't be: the statement leaves it as it is (`pending_key`), and
	## the error says why.
	retry! : I64 => Try({}, [NotFound, JobErr(Str), ..others])
	retry! = |id|
		match changed!(
			"update rocx_jobs set state = 'queued', attempts = 0, run_at = now(), locked_at = null, finished_at = null where id = $1 and state in ('failed', 'canceled') and ${pending_key} returning id",
			"update rocx_jobs set state = 'queued', attempts = 0, run_at = $2, locked_at = null, finished_at = null where id = $1 and state in ('failed', 'canceled') and ${pending_key}",
			[Int(id)],
		) {
			Ok(0) =>
				match Job.get!(id) {
					Ok({ state: Failed, .. }) | Ok({ state: Canceled, .. }) => Err(JobErr("job #${id.to_str()} can't be retried: another job with its key is pending"))
					Ok(row) => Err(JobErr("job #${id.to_str()} is ${Job.state_name(row.state)}: it can't be retried"))
					Err(NotFound) => Err(NotFound)
					Err(JobErr(why)) => Err(JobErr(why))
				}
			Ok(_) => Ok({})
			Err(JobErr(why)) => Err(JobErr(why))
		}
}

## Inserts a job; how many were queued (0 when a pending job has its key).
queue! : Str, Str, U64, Job.When, Db.Value => Try(U64, Str)
queue! = |kind, input, attempts, when, key| {
	if !Registry.installed!() {
		return Err("the app has no jobs plugin to run ${kind}: list Job.plugin({ jobs: App.jobs }) in its plugins")
	}
	# The span queueing it, which the worker runs it in (D-199): one trace from the request to the job.
	params = [Text(kind), Text(input), Int(attempts.to_i64_wrap()), at(when), key, Text(Trace.current!())]
	queued =
		if Queue.lite!() {
			Queue.told!(
				Db.run!(
					"insert into rocx_jobs (kind, input, max_attempts, run_at, unique_key, trace, created_at) values ($1, $2, $3, coalesce($4, $7), $5, $6, $7) on conflict (unique_key) where state in ('queued', 'running') do nothing",
					params.append(Int(Time.now_millis!())),
				),
			)
		} else {
			Db.run!(
				"with queued as (insert into rocx_jobs (kind, input, max_attempts, run_at, unique_key, trace) values ($1, $2, $3::int, coalesce(to_timestamp($4::bigint / 1000.0), now()), $5, $6) on conflict (unique_key) where state in ('queued', 'running') do nothing returning id) select pg_notify('rocx_jobs', id::text) from queued",
				params,
			)
		}
	match queued {
		Ok(count) => Ok(count)
		Err(DbErr(why)) => Err(why)
	}
}

at : Job.When -> Db.Value
at = |when|
	match when {
		Now => Null
		At(ms) => Text(ms.to_str())
	}

## A row of `rocx_jobs` as `Job.Row` reads it: times in milliseconds (on SQLite, as they are kept).
columns! : () => Str
columns! = ||
	if Queue.lite!() {
		"select id, kind, input, state, attempts, max_attempts, unique_key as key, run_at, locked_at, finished_at, last_error, created_at from rocx_jobs"
	} else {
		"select id, kind, input, state, attempts, max_attempts, unique_key as key, (extract(epoch from run_at) * 1000)::int8 as run_at, (extract(epoch from locked_at) * 1000)::int8 as locked_at, (extract(epoch from finished_at) * 1000)::int8 as finished_at, last_error, (extract(epoch from created_at) * 1000)::int8 as created_at from rocx_jobs"
	}

## The rows `sql` reads, each job's state read once, here, from the column's text.
rows! : Str, List(Db.Value) => Try(List(Job.Row), [JobErr(Str), ..others])
rows! = |sql, params| {
	found : Try(List({ id : I64, kind : Str, input : Str, state : Str, attempts : U64, max_attempts : U64, key : Db.Nullable(Str), run_at : I64, locked_at : Db.Nullable(I64), finished_at : Db.Nullable(I64), last_error : Db.Nullable(Str), created_at : I64 }), [DbErr(Str), BadRow(Str)])
	found = Db.all!(sql, params)
	match found {
		Ok(rows) => {
			var $read = []
			for row in rows {
				state = state_of(row.state)?
				$read = $read.append({ id: row.id, kind: row.kind, input: row.input, state, attempts: row.attempts, max_attempts: row.max_attempts, key: row.key, run_at: row.run_at, locked_at: row.locked_at, finished_at: row.finished_at, last_error: row.last_error, created_at: row.created_at })
			}
			Ok($read)
		}
		Err(DbErr(why)) => Err(JobErr(why))
		Err(BadRow(why)) => Err(JobErr(why))
	}
}

## A state as the queue's `state` column has it, read: the column's check allows only these five.
state_of : Str -> Try(Job.State, [JobErr(Str), ..others])
state_of = |text|
	match text {
		"queued" => Ok(Queued)
		"running" => Ok(Running)
		"done" => Ok(Done)
		"failed" => Ok(Failed)
		"canceled" => Ok(Canceled)
		_ => Err(JobErr("a job's state the jobs package doesn't know: ${text}"))
	}

## The column and the value a call's `Job.Which` picks its jobs by.
picked : Job.Which -> (Str, Db.Value)
picked = |which|
	match which {
		Id(id) => ("id", Int(id))
		Key(key) => ("unique_key", Text(key))
	}

## Runs `sql` (an `update … returning id`), on SQLite `lite_sql` (an `update`, given now after
## `params`), then tells the workers and the jobs console (`rocx_jobs` is notified, when its
## transaction commits): how many jobs it changed.
changed! : Str, Str, List(Db.Value) => Try(U64, [JobErr(Str), ..others])
changed! = |sql, lite_sql, params| {
	done =
		if Queue.lite!() {
			Queue.told!(Db.run!(lite_sql, params.append(Int(Time.now_millis!()))))
		} else {
			Db.run!("with changed as (${sql}) select pg_notify('rocx_jobs', id::text) from changed", params)
		}
	match done {
		Ok(count) => Ok(count)
		Err(DbErr(why)) => Err(JobErr(why))
	}
}

## The condition a statement that queues a job again adds, so that it changes nothing when another
## pending job has the job's key (the unique index on pending jobs' keys would refuse it), rather
## than fail.
pending_key : Str
pending_key = "(unique_key is null or not exists (select 1 from rocx_jobs other where other.unique_key = rocx_jobs.unique_key and other.state in ('queued', 'running')))"

## What `on_failed!` does when the app doesn't say: nothing (the worker has logged it).
ignored! : Job.Failure => {}
ignored! = |_failure| {}

## `POST /__rocx/jobs/wake`: the workers told to look for a due job now (`rocx_jobs` notified, as
## queuing one does); 204, or 503 with why.
woken! : Server.Request => Server.Response
woken! = |_request|
	match Db.notify!("rocx_jobs", "") {
		Ok({}) => Server.response({ status: 204 })
		Err(DbErr(why)) => Server.response({ status: 503, body: Text(why) })
	}

## Runs a job (the plugin's call `jobs.run`): `input` is its kind, a newline, and its input as JSON.
ran! : List(Job.Handler(context)), context, Str => Try(Str, Str)
ran! = |handlers, context, input| {
	(kind, payload) =
		match input.split_first("\n") {
			Ok({ before, after }) => (before, after)
			Err(_) => (input, "")
		}
	match handlers.find_first(|job| job.name == kind) {
		Ok(job) =>
			match (job.run!)(context, payload) {
				Ok({}) => Ok("")
				Err(why) => Err(why)
			}
		Err(_) => Err("no job is called ${kind}: list it in the jobs plugin's `jobs`")
	}
}

## The plugin's start: what it runs and how long it keeps finished jobs kept, its schedules and how
## often it sweeps checked, and (with a database) the jobs a stop cut short queued again.
started! : List(Registry.Kind), List(Registry.Schedule), Registry.Keeps, U64 => Try({}, Str)
started! = |kinds, crons, keeps, sweep_ms| {
	names = kinds.map(|kind| kind.name)
	Registry.keep!(kinds, crons, keeps)
	Cron.check(crons, names)?
	if sweep_ms == 0 {
		return Err("jobs: sweep_ms is 0: say how often finished jobs are swept, in milliseconds (an hour unless the plugin's options say)")
	}
	if Db.connected!() {
		JobWorker.recover!(names)
	} else {
		Ok({})
	}
}

expect state_of("failed") == Ok(Failed)
expect Job.state_name(Canceled) == "canceled"
expect [Queued, Running, Done, Failed, Canceled].all(|state| state_of(Job.state_name(state)) == Ok(state))
