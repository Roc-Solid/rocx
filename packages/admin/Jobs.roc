import pf.Db
import pf.Endpoint
import pf.Events
import pf.Live
import pf.Server
import pf.Time
import jobs.Cron
import jobs.Job
import JobsView

## The jobs console: packages/jobs's queue, as a route tree an app mounts (D-167), its pages and
## endpoints in `Jobs/routes/`, behind the middleware of the folder the app mounts it in (only the
## app knows who may see it). How many jobs are queued, running, failed, done and canceled; what
## finished in the last hour, and the latest failures; each kind, with its attempts, time limit and
## jobs; the schedules and when each runs next; and the jobs, newest first, each opening in a drawer
## with its input, attempts, times and last error, and retried, canceled or run now. It needs the
## jobs plugin (`Job.plugin`), whose queue it shows.
##
## ```roc
## # routes/(admin)/admin/jobs/+mount.roc, behind routes/(admin)/+middleware.roc (`Middlewares.admin`)
## import admin.Jobs
##
## mount = Jobs.mount({ back: { label: "Status", href: "/admin" } })
## ```
##
## Its own endpoints are this module's handlers: the console's data for a query (`view!`), one job
## (`detail!`), an action (`act!`) and the stream of changes its pages follow (`changes!`).
Jobs := [].{

	## What a mount gives the console: a link back to the app's own pages, first in its sidebar
	## (`back`: `{ label: "Status", href: "/admin" }`); none unless the app says (`href` "").
	Config : { back : { label : Str, href : Str } }

	## What the app's `+mount.roc` says (`mount = Jobs.mount({ … })`): `back`, or nothing.
	Given := { back : { label : Str, href : Str } ?? { label: "", href: "" } }

	## The console's config, from what the app's `+mount.roc` says.
	mount : Given -> Config
	mount = |given| { back: given.back }

	## How many jobs a page lists at a time.
	per_page : U64
	per_page = 50

	## The console's data for a query (`state=failed&kind=email&before=120`): see `JobsView.View`.
	## A queue that can't be read is a refusal that says why.
	view! : Config, Str => Try(JobsView.View, Endpoint.Refusal)
	view! = |config, query| {
		state = JobsView.asked(query)
		kind = param(query, "kind")
		before = I64.from_str(param(query, "before")) ?? 0
		now = Time.now_millis!({}).to_i64_wrap()
		known = Job.kinds!({})
		keeps = Job.keeps!({})
		of_kind = if (kind.is_empty()) Any else Only(kind)
		read =
			match (Job.counts!({}), Job.list!({ state, kind: of_kind, before_id: before, limit: Jobs.per_page })) {
				(Ok(counts), Ok(rows)) => Ok((counts, rows))
				(Err(JobErr(why)), _) => Err(why)
				(_, Err(JobErr(why))) => Err(why)
			}
		match read {
			Err(why) => Err(Status(500, "The queue can't be read: ${why}"))
			Ok((counts, rows)) => {
				overview = state == Any and kind.is_empty() and before == 0
				kinds = known.map(|each| { name: each.name, attempts: each.attempts, timeout_ms: each.timeout_ms, own: Bool.True })
				hour = if (state == Any and before == 0) activity!(kind) else { problem: "", columns: [] }
				failures =
					if overview {
						match Job.list!({ state: Only(Failed), kind: Any, before_id: 0, limit: 5 }) {
							Ok(found) => { problem: "", rows: found.map(row_of) }
							Err(JobErr(why)) => { problem: why, rows: [] }
						}
					} else {
						{ problem: "", rows: [] }
					}
				schedules =
					if overview {
						Cron.schedules!({}).map(
							|each| {
								next_at =
									match each.next_at {
										Some(at) => at
										Null => 0
									}
								{ name: each.name, job: each.job, schedule: each.schedule, next_at }
							},
						)
					} else {
						[]
					}
				Ok({
					now,
					note: JobsView.queue_note(Db.engine!({})),
					back: config.back,
					keeps: { done_ms: keeps.keep_done_ms, failed_ms: keeps.keep_failed_ms },
					counts,
					kinds,
					hour,
					failures,
					schedules,
					jobs: rows.map(row_of),
					per_page: Jobs.per_page,
				})
			}
		}
	}

	## One job, for its drawer: `found` is false when there is no such job (it may have been swept).
	detail! : I64 => Try(JobsView.Detail, Endpoint.Refusal)
	detail! = |id| {
		now = Time.now_millis!({}).to_i64_wrap()
		keeps = Job.keeps!({})
		kept = { done_ms: keeps.keep_done_ms, failed_ms: keeps.keep_failed_ms }
		nobody = { name: "", attempts: 0, timeout_ms: 0, own: Bool.False }
		match Job.get!(id) {
			Ok(found) => {
				row = row_of(found)
				kind =
					match Job.kinds!({}).find_first(|each| each.name == row.kind) {
						Ok(each) => { name: each.name, attempts: each.attempts, timeout_ms: each.timeout_ms, own: Bool.True }
						Err(_) => { ..nobody, name: row.kind }
					}
				Ok({ now, found: Bool.True, row, kind, keeps: kept })
			}
			Err(NotFound) => Ok({ now, found: Bool.False, row: { ..empty_row, id }, kind: nobody, keeps: kept })
			Err(JobErr(why)) => Err(Status(500, "The queue can't be read: ${why}"))
		}
	}

	## An action, done (`JobsView.Action`): retry, cancel or run now a job, or run a schedule now.
	## What was done, or why it couldn't be: 400 for an action the console doesn't know, 404 for a
	## job or a schedule that isn't there, 409 for a job in a state that doesn't allow it.
	act! : JobsView.Action => Try(Str, Endpoint.Refusal)
	act! = |asked| {
		match JobsView.act_of(asked) {
			Err(why) => Err(BadRequest(why))
			Ok(RunSchedule(name)) =>
				match Cron.trigger!(name) {
					Ok({}) => Ok("${name} is queued now.")
					Err(NotFound) => Err(Status(404, "There is no schedule called ${name}."))
					Err(JobErr(why)) => Err(Conflict(why))
				}
			Ok(Retry(id)) =>
				match Job.retry!(id) {
					Ok({}) => Ok("Job #${id.to_str()} is queued again.")
					Err(NotFound) => Err(Status(404, "There is no job #${id.to_str()}."))
					Err(JobErr(why)) => Err(Conflict(why))
				}
			Ok(Cancel(id)) => queued!(id, "canceled", Job.cancel!(Id(id)), "Job #${id.to_str()} is canceled.")
			Ok(RunNow(id)) => queued!(id, "run now", Job.move!(Id(id), Now), "Job #${id.to_str()} runs now.")
		}
	}

	## The console's stream of changes: `changed` (at most once a second) when the workers start,
	## finish, queue or change a job (packages/jobs says so on `Job.changes`, and Postgres's
	## `rocx_jobs` channel when another process does), `open` once it is open, and `quiet` every 15 s
	## otherwise, which a page doesn't read again for.
	changes! : {} => Try(Events(Str), Endpoint.Refusal)
	changes! = |{}|
		Ok(
			Events.stream(
				|{ send!, sleep! }| {
					Live.listen!(Job.changes)
					_ = Db.listen!("rocx_jobs")
					send!("open")?
					var $open = Bool.True
					while $open {
						match Live.next!(15_000) {
							Heard(_) => {
								# What else comes within half a second is the same change.
								sleep!(500)
								var $draining = 0
								while $draining < 1000 {
									$draining =
										match Live.next!(1) {
											Heard(_) => $draining + 1
											_ => 1000
										}
								}
								send!("changed")?
							}
							Quiet => send!("quiet")?
							Gone => {
								$open = Bool.False
							}
						}
					}
					Ok({})
				},
			),
		)
}

## What an action on a queued job (`Job.cancel!`, `Job.move!`) answers: `done` when it changed the
## job, else why not (404 for a job that isn't there, 409 for one that isn't queued); a queue that
## can't be read or written is a 500, its why logged.
queued! : I64, Str, Try(U64, [JobErr(Str)]), Str => Try(Str, Endpoint.Refusal)
queued! = |id, verb, changed, done|
	match changed {
		Ok(0) =>
			match Job.get!(id) {
				Ok(row) => Err(Conflict("job #${id.to_str()} is ${JobsView.state_name(row.state)}: only a queued job can be ${verb}"))
				Err(NotFound) => Err(Status(404, "There is no job #${id.to_str()}."))
				Err(JobErr(why)) => Err(Failed(why))
			}
		Ok(_) => Ok(done)
		Err(JobErr(why)) => Err(Failed(why))
	}

## A query's value for `name` ("" when it has none), its `+` a space and its `%XX` decoded.
param : Str, Str -> Str
param = |encoded, name| {
	decoded = |text| Server.decode_segment(text.replace_each("+", " "))
	found = encoded.split_on("&").keep_oks(
		|pair|
			match pair.split_first("=") {
				Ok({ before, after }) => if (decoded(before) == name) Ok(decoded(after)) else Err(Elsewhere)
				Err(_) => Err(Elsewhere)
			},
	)
	found.first() ?? ""
}

## A job as the console's data has it (`JobsView.Row`): its times 0, and its key and error "", when
## it has none.
row_of : Job.Row -> JobsView.Row
row_of = |row| {
	id: row.id,
	kind: row.kind,
	input: row.input,
	state: row.state,
	attempts: row.attempts,
	max_attempts: row.max_attempts,
	key: text_of(row.key),
	run_at: row.run_at,
	locked_at: time_of(row.locked_at),
	finished_at: time_of(row.finished_at),
	last_error: text_of(row.last_error),
	created_at: row.created_at,
}

text_of : Db.Nullable(Str) -> Str
text_of = |value|
	match value {
		Some(text) => text
		Null => ""
	}

time_of : Db.Nullable(I64) -> I64
time_of = |value|
	match value {
		Some(at) => at
		Null => 0
	}

empty_row : JobsView.Row
empty_row = { id: 0, kind: "", input: "", state: Canceled, attempts: 0, max_attempts: 0, key: "", run_at: 0, locked_at: 0, finished_at: 0, last_error: "", created_at: 0 }

## What finished in each five minutes of the last hour (of `kind`, or of all if ""): done, done
## after a retry, failed; or why it couldn't be read.
activity! : Str => { problem : Str, columns : List(JobsView.Column) }
activity! = |kind| {
	read =
		if Db.engine!({}) != Postgres {
			# The queue's times are milliseconds there (packages/jobs, D-045).
			Db.all!(
				"select max(0, min(11, ($2 - finished_at) / 300000)) as bucket, case when state = 'done' and attempts > 1 then 'retried' else state end as state, count(*) as count from rocx_jobs where finished_at > $2 - 3600000 and state in ('done', 'failed') and ($1 = '' or kind = $1) group by 1, 2",
				[Text(kind), Int(Time.now_millis!({}).to_i64_wrap())],
			)
		} else {
			Db.all!(
				"select greatest(0, least(11, floor(extract(epoch from (now() - finished_at)) / 300)))::int8 as bucket, case when state = 'done' and attempts > 1 then 'retried' else state end as state, count(*)::int8 as count from rocx_jobs where finished_at > now() - interval '60 minutes' and state in ('done', 'failed') and ($1 = '' or kind = $1) group by 1, 2",
				[Text(kind)],
			)
		}
	found : Try(List({ bucket : I64, state : Str, count : I64 }), [DbErr(Str), BadRow(Str)])
	found = read
	match found {
		Err(DbErr(why)) => { problem: why, columns: [] }
		Err(BadRow(why)) => { problem: why, columns: [] }
		Ok(rows) => {
			got = |bucket, wanted| rows.keep_if(|each| each.bucket == bucket and each.state == wanted).fold(0, |sum, each| sum + each.count)
			{ problem: "", columns: [11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0].map(|bucket| { bucket, done: got(bucket, "done"), retried: got(bucket, "retried"), failed: got(bucket, "failed") }) }
		}
	}
}

expect param("state=failed&kind=send+email", "kind") == "send email"
expect param("state=failed", "kind") == ""
