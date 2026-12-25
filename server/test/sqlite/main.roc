## An app on the server platform whose database is SQLite (D-045), for its tests
## (`server/test/sqlite.test.mjs`, which builds a copy saying `Turso(…)` too, D-046): its file where
## its program says, or at `--database-url`;
## parameters bound as what they are, at their names; rows read into records (a column declared
## boolean, one declared json, a real, a null); transactions, and a script that fails; writes taking
## turns, and reads going on beside one; what is notified, heard once its transaction commits; a
## plugin's migrations for SQLite alone; an actor's state, kept; jobs (queued in a transaction or
## not, tried again, keyed, cancelled, moved, cut off past their time limit), cron (and none under
## `--test`, where a schedule's job is queued by its name), and the jobs console's data;
## transactions inside transactions (D-076), as `server/test/nested-checks.mjs` asks them.
app [program] { admin: "../../../packages/admin/main.roc", jobs: "../../../packages/jobs/main.roc", pf: platform "../../platform/main.roc" }

import admin.Admin
import admin.Tables
import admin.Jobs
import admin.JobsView
import jobs.Cron
import jobs.Job
import pf.Actor
import pf.Db
import pf.Endpoint
import pf.Kv
import pf.Live
import pf.Plugin
import pf.Server
import pf.Time
import "migrations/0001_tables.sql" as tables : Str
import "migrations/0002_admin.sql" as admin_tables : Str
import "migrations/0003_nested.sql" as nested_tables : Str

program = {
	# The context is what the server was started with (`--context-file`), as it was before `init!`.
	init!: |started| Ok(started),
	respond!,
	# A file beside where the server starts, unless --database-url says `sqlite:<path>`.
	database: Sqlite("data/sqlite-test.db"),
	migrations: [{ name: "0001_tables.sql", sql: tables }, { name: "0002_admin.sql", sql: admin_tables }, { name: "0003_nested.sql", sql: nested_tables }],
	actors: [Actor.handler(Counter.add)],
	plugins: plugins.map(Plugin.running),
	routes: [],
}

## The jobs (packages/jobs), with a schedule each second, a short first retry and a sweep twice a
## second; the jobs console's data (packages/admin), open to all; and a plugin that works with SQLite alone
## (`needs`), with a migration for each database (the server applies SQLite's) and one for any.
plugins : List(Plugin.Value(Str))
plugins = [
	Job.plugin({
		jobs: [Job.handler(note_job), Job.handler(flaky_job), Job.handler(slow_job), Job.handler(tick_job)],
		crons: [Cron.every("* * * * * *", tick_job, {})],
		retry_ms: 20,
		# Finished jobs kept an hour when done, two when failed or canceled, and swept twice a
		# second: what the sweep's test ages its rows past (`/jobs/aged`).
		keep_done_ms: 3_600_000,
		keep_failed_ms: 7_200_000,
		sweep_ms: 500,
	}),
	{
		name: "lite",
		needs: [Sqlite],
		migrations: [
			{ name: "0001_lite", sql: "create table lite_only (x integer)", on: Sqlite },
			{ name: "0001_lite", sql: "create table pg_only (x bigserial)", on: Postgres },
			{ name: "0002_any", sql: "create table any_flavor (x integer)" },
		],
	},
]

## The app's own types: what its `init!` makes (the text it was started with), and the type of its
## actors' methods with that filled in.
SqliteApp := [].{
	Context : Str

	Method(kind, input, reply) : Actor.Method(kind, SqliteApp.Context, input, reply)
}

## A count, one per key: a kind (D-068, a type with `name` and `initial`) and its one method.
Counter := [].{
	State : { count : I64 }

	name = || "counter"
	initial : Str -> State
	initial = |_key| { count: 0 }

	## Adds `input` to the count: the count after.
	add : SqliteApp.Method(Counter, I64, I64)
	add = Actor.method("add", |{ state, input, .. }| { state: { count: state.count + input }, reply: state.count + input })
}

## The app's routes: every URL is one (D-116).
respond! : Server.Request, Str => Server.Response
respond! = |request, context| route!(request, context)

route! : Server.Request, Str => Server.Response
route! = |request, context| {
	query = request.query
	match (request.method, request.path) {
		# The jobs console's data (packages/admin's `Jobs`, D-167), as its tree's endpoint answers it,
		# open to all.
		(Get, "/admin/jobs/api") => Endpoint.respond!(console_view, request, context)
		(Get, "/flavor") =>
			text(
				200,
				match Db.engine!() {
					Postgres => "postgres"
					Sqlite | Turso => "sqlite"
					None => "none"
				},
			)
		(Get, "/engine") =>
			text(
				200,
				match Db.engine!() {
					Postgres => "postgres"
					Sqlite => "sqlite"
					Turso => "turso"
					None => "none"
				},
			)

		# ---- Parameters, bound as what they are; rows, read into records ----
		(Post, "/items") => {
			note = param(query, "note")
			weight = param(query, "weight")
			added : Try(List({ id : I64 }), [DbErr(Str), BadRow(Str)])
			added = Db.all!(
				"insert into items (name, count, done, note, meta, weight) values ($1, $2, $3, $4, $5, $6) returning id",
				[
					Text(param(query, "name")),
					Int(I64.from_str(param(query, "count")) ?? 0),
					Bool(param(query, "done") == "yes"),
					if (note.is_empty()) Null else Text(note),
					Text("{\"tags\":[\"a\",\"b\"]}"),
					match Dec.from_str(weight) {
						Ok(kg) => Dec(kg)
						Err(_) => Null
					},
				],
			)
			lines(added, |row| row.id.to_str())
		}
		(Get, "/items") => {
			found : Try(List({ id : I64, name : Str, count : I64, done : Bool, note : Db.Nullable(Str), meta : Db.Nullable({ tags : List(Str) }), weight : Db.Nullable(Dec) }), [DbErr(Str), BadRow(Str)])
			found = Db.all!("select id, name, count, done, note, meta, weight from items order by id", [])
			lines(found, |row| "${row.id.to_str()} ${row.name} ${row.count.to_str()} ${if (row.done) "done" else "open"} ${shown(row.note)} ${tagged(row.meta)} ${weighed(row.weight)}")
		}
		# One row (`Db.one!`, D-096): the item called `name`, or none; the newest of them all.
		(Get, "/items/one") => {
			found : Try({ id : I64, name : Str, note : Db.Nullable(Str) }, [NotFound, DbErr(Str), BadRow(Str)])
			found = Db.one!("select id, name, note from items where name = $1", [Text(param(query, "name"))])
			one(found, |row| "${row.id.to_str()} ${row.name} ${shown(row.note)}")
		}
		(Get, "/items/newest") => {
			found : Try({ name : Str }, [NotFound, DbErr(Str), BadRow(Str)])
			found = Db.one!("select name from items order by id desc", [])
			one(found, |row| row.name)
		}
		# Zero or one row (`Db.maybe!`, D-242): the item called `name` (any, with none given), the
		# first in the statement's order; `Missing`, an answer, when there is none.
		(Get, "/items/maybe") => {
			found : Try([Found({ id : I64, name : Str }), Missing], [DbErr(Str), BadRow(Str)])
			found = Db.maybe!("select id, name from items where name = $1 or $1 = '' order by id", [Text(param(query, "name"))])
			maybe(found, |row| "${row.id.to_str()} ${row.name}")
		}
		# A row that doesn't fit is `BadRow`, as `all!`'s: a null note read as a plain `Str`.
		(Get, "/items/maybe-note") => {
			found : Try([Found({ note : Str }), Missing], [DbErr(Str), BadRow(Str)])
			found = Db.maybe!("select note from items where name = $1", [Text(param(query, "name"))])
			maybe(found, |row| row.note)
		}
		# `$2` before `$1`, and `$1` twice: each bound at its name.
		(Get, "/params/order") => {
			ordered : Try(List({ second : Str, first : Str, again : Str }), [DbErr(Str), BadRow(Str)])
			ordered = Db.all!("select $2 as second, $1 as first, $1 as again", [Text("a"), Text("b")])
			lines(ordered, |row| "${row.second} ${row.first} ${row.again}")
		}
		# What each parameter is, in SQLite: an Int and a Bool are integers, a Text text, a Dec a real.
		(Get, "/params/types") => {
			typed : Try(List({ i : Str, b : Str, t : Str, n : Str, d : Str }), [DbErr(Str), BadRow(Str)])
			typed = Db.all!("select typeof($1) as i, typeof($2) as b, typeof($3) as t, typeof($4) as n, typeof($5) as d", [Int(7), Bool(Bool.True), Text("7"), Null, Dec(12.5)])
			lines(typed, |row| "${row.i} ${row.b} ${row.t} ${row.n} ${row.d}")
		}
		# A decimal there and back (D-207): bound as a real, read back as the same Dec.
		(Get, "/params/dec") => {
			read : Try({ x : Dec, sum : Dec }, [NotFound, DbErr(Str), BadRow(Str)])
			read = Db.one!("select $1 as x, $1 + $2 as sum", [Dec(Dec.from_str(param(query, "x")) ?? 0), Dec(0.5)])
			one(read, |row| "${row.x.to_str()} ${row.sum.to_str()}")
		}
		(Get, "/params/missing") => {
			missing : Try(List({ x : Str }), [DbErr(Str), BadRow(Str)])
			missing = Db.all!("select $2 as x", [Text("a")])
			lines(missing, |row| row.x)
		}
		(Get, "/params/unused") => {
			unused : Try(List({ x : Str }), [DbErr(Str), BadRow(Str)])
			unused = Db.all!("select $1 as x", [Text("a"), Text("b")])
			lines(unused, |row| row.x)
		}
		# A boolean SQLite works out is 0 or 1: an `I64`.
		(Get, "/exists") => {
			exists : Try(List({ found : I64 }), [DbErr(Str), BadRow(Str)])
			exists = Db.all!("select exists (select 1 from items where name = $1) as found", [Text(param(query, "name"))])
			lines(exists, |row| row.found.to_str())
		}
		# How many rows a statement changed (`run!`): an update's, none for a table made.
		(Post, "/changed") => {
			made = Db.run!("create table if not exists scratch (x integer)", []) ?? 99
			updated = Db.run!("update items set count = count + 1 where name = $1", [Text(param(query, "name"))]) ?? 99
			text(200, "${made.to_str()} ${updated.to_str()}")
		}

		# ---- Transactions, and a script that fails ----
		(Post, "/tx") => {
			name = param(query, "name")
			failing = param(query, "fail") == "yes"
			outcome = Db.transaction!(
				|| {
					_ = Db.run!("insert into items (name) values ($1)", [Text(name)])?
					if (failing) Err(DbErr("on purpose")) else Ok({})
				},
			)
			match outcome {
				Ok({}) => text(200, "committed")
				Err(DbErr(why)) => text(200, "rolled back: ${why}")
			}
		}
		(Post, "/script/bad") =>
			match Db.script!("insert into counters (name, value) values ('half', 1); insert into nowhere values (1)") {
				Ok({}) => text(200, "ran")
				Err(DbErr(why)) => text(200, "failed: ${why}")
			}
		(Get, "/counters") => {
			named : Try(List({ name : Str, value : I64 }), [DbErr(Str), BadRow(Str)])
			named = Db.all!("select name, value from counters order by name", [])
			lines(named, |row| "${row.name}=${row.value.to_str()}")
		}

		# ---- Writes take turns; reads go on beside one ----
		# Reads the counter, waits `ms`, writes it back one more: in a transaction, which holds the
		# write lock from its start, so many at once each see the one before.
		(Post, "/bump") => {
			pause = number(query, "ms")
			# The counter `name` (hits unless it says), made at 0 when missing.
			named = if (param(query, "name").is_empty()) "hits" else param(query, "name")
			_ = Db.run!("insert into counters (name, value) values ($1, 0) on conflict (name) do nothing", [Text(named)])
			bumped = Db.transaction!(
				|| {
					now : List({ value : I64 })
					now = Db.all!("select value from counters where name = $1", [Text(named)])?
					was =
						match now.get(0) {
							Ok(row) => row.value
							Err(_) => 0
						}
					if pause > 0 {
						_ = Live.next!(pause)
						{}
					}
					_ = Db.run!("update counters set value = $1 where name = $2", [Int(was + 1), Text(named)])?
					Ok(was + 1)
				},
			)
			match bumped {
				Ok(value) => text(200, value.to_str())
				Err(DbErr(why)) => text(500, why)
				Err(BadRow(why)) => text(500, why)
			}
		}
		(Get, "/count") => {
			counted : Try(List({ n : I64 }), [DbErr(Str), BadRow(Str)])
			counted = Db.all!("select count(*) as n from items", [])
			lines(counted, |row| row.n.to_str())
		}

		# ---- What is notified: heard once its transaction commits, never if it rolls back ----
		(Get, "/listen") =>
			match Db.listen!("pings") {
				Err(DbErr(why)) => text(500, why)
				Ok({}) => {
					until = Time.now_millis!() + number(query, "ms").to_i64_wrap()
					var $heard = []
					var $going = Bool.True
					while $going {
						now = Time.now_millis!()
						if now >= until {
							$going = Bool.False
						} else {
							match Live.next!((until - now).to_u64_wrap()) {
								Heard(said) => {
									$heard = $heard.append(said.message)
								}
								_ => {}
							}
						}
					}
					text(200, Str.join_with($heard, ","))
				}
			}
		(Post, "/notify") => {
			payload = param(query, "payload")
			match param(query, "mode") {
				"outside" => notified(Db.notify!("pings", payload))
				"commit" => notified(Db.transaction!(|| Db.notify!("pings", payload)))
				"rollback" =>
					notified(
						Db.transaction!(
							|| {
								_ = Db.notify!("pings", payload)?
								Err(DbErr("rolled back on purpose"))
							},
						),
					)
				"crash" =>
					notified(
						Db.transaction!(
							|| {
								_ = Db.notify!("pings", payload)?
								if (payload != "") crash "a crash in a transaction" else Ok({})
							},
						),
					)
				_ => text(400, "which mode?")
			}
		}

		# ---- Transactions inside transactions (D-076): each a level of the one around it ----
		# `outer` written, then `inner` in a transaction inside, which ends as `inner` says: `ok`, `err`
		# (its own error), `statement` (a failing statement, `?`d), `swallow` (a failing statement
		# whose error it drops, then `Ok`) or `crash`. The outer body says how the inner ended, writes
		# `after`, and ends as `outer` says: `ok` or `err`.
		(Post, "/nested") => {
			run = param(query, "run")
			ends = param(query, "inner")
			outcome = Db.transaction!(
				|| {
					_ = Db.run!("insert into nested_marks (run, label) values ($1, 'outer')", [Text(run)])?
					inner = Db.transaction!(
						|| {
							_ = Db.run!("insert into nested_marks (run, label) values ($1, 'inner')", [Text(run)])?
							match ends {
								"err" => Err(DbErr("inner on purpose"))
								"statement" => {
									_ = Db.run!("insert into nowhere values (1)", [])?
									Ok("?")
								}
								"swallow" => {
									dropped : Try(U64, [DbErr(Str)])
									dropped = Db.run!("insert into nowhere values (1)", [])
									_ = dropped
									Ok("inner swallowed its error")
								}
								"crash" => if (run != "") crash "a crash in a level" else Ok("?")
								_ => Ok("inner committed")
							}
						},
					)
					said =
						match inner {
							Ok(done) => done
							Err(DbErr(why)) => "inner rolled back: ${why}"
						}
					_ = Db.run!("insert into nested_marks (run, label) values ($1, 'after')", [Text(run)])?
					if (param(query, "outer") == "err") Err(DbErr("outer on purpose")) else Ok(said)
				},
			)
			match outcome {
				Ok(said) => text(200, said)
				Err(DbErr(why)) => text(200, "rolled back: ${why}")
			}
		}
		# Three levels, each writing and telling `nested` its name (`deep!`); level `fail` errs.
		(Post, "/nested/deep") =>
			match deep!(param(query, "run"), param(query, "payload"), number(query, "fail"), 1) {
				Ok(said) => text(200, said)
				Err(DbErr(why)) => text(200, "rolled back: ${why}")
			}
		# The marks a run's levels left, in the order they were written.
		(Get, "/nested/marks") => {
			marks : Try(List({ label : Str }), [DbErr(Str), BadRow(Str)])
			marks = Db.all!("select label from nested_marks where run = $1 order by id", [Text(param(query, "run"))])
			match marks {
				Ok(rows) => text(200, Str.join_with(rows.map(|row| row.label), ","))
				Err(DbErr(why)) => text(500, why)
				Err(BadRow(why)) => text(500, why)
			}
		}
		# What is told on `nested` for `ms` milliseconds, in order.
		(Get, "/nested/listen") =>
			match Db.listen!("nested") {
				Err(DbErr(why)) => text(500, why)
				Ok({}) => {
					until = Time.now_millis!() + number(query, "ms").to_i64_wrap()
					var $heard = []
					var $going = Bool.True
					while $going {
						now = Time.now_millis!()
						if now >= until {
							$going = Bool.False
						} else {
							match Live.next!((until - now).to_u64_wrap()) {
								Heard(said) => {
									$heard = $heard.append(said.message)
								}
								_ => {}
							}
						}
					}
					text(200, Str.join_with($heard, ","))
				}
			}
		# A job queued in a transaction (`<run>-kept`), and one queued in a level inside it that rolls
		# back (`<run>-dropped`), the outer body going on: only the first is queued, and runs.
		(Post, "/nested/job") => {
			run = param(query, "run")
			outcome = Db.transaction!(
				|| {
					Job.enqueue!(note_job, { said: "${run}-kept" }, {})?
					dropped = Db.transaction!(
						|| {
							Job.enqueue!(note_job, { said: "${run}-dropped" }, {})?
							Err(JobErr("dropped on purpose"))
						},
					)
					match dropped {
						Ok({}) => Ok("the inner level committed")
						Err(JobErr(why)) => Ok(why)
						Err(DbErr(why)) => Err(DbErr(why))
					}
				},
			)
			match outcome {
				Ok(said) => text(200, said)
				Err(DbErr(why)) => text(500, why)
				Err(JobErr(why)) => text(500, why)
			}
		}
		# How many of a run's two jobs (`/nested/job`) are in the queue, and how many ran.
		(Get, "/nested/jobs") => {
			run = param(query, "run")
			counts : Try(List({ queued_kept : I64, queued_dropped : I64, ran_kept : I64, ran_dropped : I64 }), [DbErr(Str), BadRow(Str)])
			counts = Db.all!(
				"select (select count(*) from rocx_jobs where input like $1) as queued_kept, (select count(*) from rocx_jobs where input like $2) as queued_dropped, (select count(*) from job_log where said = $3) as ran_kept, (select count(*) from job_log where said = $4) as ran_dropped",
				[Text("%${run}-kept%"), Text("%${run}-dropped%"), Text("${run}-kept"), Text("${run}-dropped")],
			)
			lines(counts, |row| "queued ${row.queued_kept.to_str()} ${row.queued_dropped.to_str()}, ran ${row.ran_kept.to_str()} ${row.ran_dropped.to_str()}")
		}
		# Reads the counter `name`, waits `ms`, and writes it back one more, in a level inside a
		# transaction, counting in Kv how many times each level's body ran and how many times the
		# inner level lost to another's write (`nested:<run>:outer`, `…:inner`, `…:lost`). With
		# `handle=yes` the outer body takes the inner's error in its stride: it writes a mark
		# (`after a lost level`), drops that write's error, and returns `Ok(0)`.
		(Post, "/nested/bump") => {
			run = param(query, "run")
			named = param(query, "name")
			pause = number(query, "ms")
			_ = Db.run!("insert into counters (name, value) values ($1, 0) on conflict (name) do nothing", [Text(named)])
			bumped = Db.transaction!(
				|| {
					_ = Kv.increment!("nested:${run}:outer", 1, {})
					inner = Db.transaction!(
						|| {
							_ = Kv.increment!("nested:${run}:inner", 1, {})
							now : List({ value : I64 })
							now = Db.all!("select value from counters where name = $1", [Text(named)])?
							was =
								match now.get(0) {
									Ok(row) => row.value
									Err(_) => 0
								}
							if pause > 0 {
								_ = Live.next!(pause)
								{}
							}
							_ = Db.run!("update counters set value = $1 where name = $2", [Int(was + 1), Text(named)])?
							Ok(was + 1)
						},
					)
					match inner {
						Ok(value) => Ok(value)
						Err(DbErr(why)) => {
							if why.starts_with("Conflict: ") {
								_ = Kv.increment!("nested:${run}:lost", 1, {})
								{}
							}
							if param(query, "handle") == "yes" {
								marked : Try(U64, [DbErr(Str)])
								marked = Db.run!("insert into nested_marks (run, label) values ($1, 'after a lost level')", [Text(run)])
								_ = marked
								Ok(0)
							} else {
								Err(DbErr(why))
							}
						}
						Err(BadRow(why)) => Err(BadRow(why))
					}
				},
			)
			match bumped {
				Ok(value) => text(200, value.to_str())
				Err(DbErr(why)) => text(500, why)
				Err(BadRow(why)) => text(500, why)
			}
		}
		(Get, "/nested/runs") => {
			run = param(query, "run")
			outer = Kv.increment!("nested:${run}:outer", 0, {}) ?? 0
			inner = Kv.increment!("nested:${run}:inner", 0, {}) ?? 0
			lost = Kv.increment!("nested:${run}:lost", 0, {}) ?? 0
			text(200, "outer=${outer.to_str()} inner=${inner.to_str()} lost=${lost.to_str()}")
		}

		# ---- The schema: the app's, the platform's, and the plugin's for SQLite ----
		(Get, "/tables") => {
			named : Try(List({ name : Str }), [DbErr(Str), BadRow(Str)])
			named = Db.all!("select name from sqlite_master where type = 'table' and name not like 'sqlite_%' and name not like '\\_\\_turso\\_internal\\_%' escape '\\' order by name", [])
			lines(named, |row| row.name)
		}
		(Get, "/migrated") => {
			named : Try(List({ name : Str }), [DbErr(Str), BadRow(Str)])
			named = Db.all!("select name from rocx_migrations order by name", [])
			lines(named, |row| row.name)
		}

		# ---- An actor's state, kept in the database ----
		(Post, "/actors/add") =>
			match Counter.add.ask!(param(query, "key"), 1) {
				Ok(count) => text(200, count.to_str())
				Err(ActorErr(why)) => text(500, why)
			}
		# A timer (D-057): the counter told to add `by` in `ms` milliseconds; kept in the file.
		(Post, "/actors/later") => {
			timer = Counter.add.tell_after!(param(query, "key"), number(query, "ms"), U64.to_i64_wrap(number(query, "by")))
			text(200, timer.to_str())
		}
		(Post, "/actors/cancel") => {
			Actor.cancel!(number(query, "timer"))
			text(200, "cancelled")
		}
		(Get, "/actors/count") =>
			match Counter.add.ask!(param(query, "key"), 0) {
				Ok(count) => text(200, count.to_str())
				Err(ActorErr(why)) => text(500, why)
			}
		(Get, "/actors/timers") => {
			kept : Try(List({ timers : I64 }), [DbErr(Str), BadRow(Str)])
			kept = Db.all!("select count(*) as timers from rocx_actor_timers where key = $1", [Text(param(query, "key"))])
			lines(kept, |row| row.timers.to_str())
		}

		# ---- Jobs ----
		(Post, "/jobs/note") => enqueued(Job.enqueue!(note_job, { said: param(query, "said") }, {}))
		# Queued in a transaction: there only if it commits.
		(Post, "/jobs/note-tx") => {
			failing = param(query, "fail") == "yes"
			said = param(query, "said")
			outcome = Db.transaction!(
				|| {
					Job.enqueue!(note_job, { said: said }, {})?
					if (failing) Err(JobErr("on purpose")) else Ok({})
				},
			)
			match outcome {
				Ok({}) => text(200, "committed")
				Err(JobErr(why)) => text(200, "rolled back: ${why}")
				Err(DbErr(why)) => text(500, why)
			}
		}
		(Post, "/jobs/flaky") => enqueued(Job.enqueue!(flaky_job, { name: param(query, "name"), fails: I64.from_str(param(query, "fails")) ?? 0 }, {}))
		(Post, "/jobs/slow") => enqueued(Job.enqueue!(slow_job, { said: param(query, "said") }, {}))
		# Keyed, `in_ms` from now: `Queued`, or `Exists` while one with the key is pending.
		(Post, "/jobs/keyed") => {
			due = Time.now_millis!() + number(query, "in_ms").to_i64_wrap()
			match Job.enqueue_keyed!(note_job, { said: param(query, "said") }, { when: At(due), key: param(query, "key") }) {
				Ok(Queued) => text(200, "queued")
				Ok(Exists) => text(200, "exists")
				Err(JobErr(why)) => text(500, why)
			}
		}
		# A job of a kind no worker runs (`aged`), keyed `key`, in `state`, finished (or, queued,
		# made) `age` milliseconds ago: what the sweep keeps or deletes; and the keys of those left.
		(Post, "/jobs/aged") => {
			state = param(query, "state")
			at = Time.now_millis!() - (I64.from_str(param(query, "age")) ?? 0)
			added = Db.run!(
				"insert into rocx_jobs (kind, input, state, unique_key, run_at, finished_at, created_at) values ('aged', '{}', $1, $2, $3, case when $1 = 'queued' then null else $3 end, $3)",
				[Text(state), Text(param(query, "key")), Int(at)],
			)
			match added {
				Ok(_) => text(201, "added")
				Err(DbErr(why)) => text(500, why)
			}
		}
		(Get, "/jobs/aged") => {
			keys : Try(List({ key : Str }), [DbErr(Str), BadRow(Str)])
			keys = Db.all!("select coalesce(unique_key, '') as key from rocx_jobs where kind = 'aged' order by id", [])
			lines(keys, |row| row.key)
		}
		(Post, "/jobs/cancel") => count_said(Job.cancel!(Key(param(query, "key"))))
		(Post, "/jobs/move") => count_said(Job.move!(Key(param(query, "key")), Now))
		(Post, "/jobs/retry") =>
			match Job.retry!(I64.from_str(param(query, "id")) ?? 0) {
				Ok({}) => text(200, "retried")
				Err(NotFound) => text(404, "no such job")
				Err(JobErr(why)) => text(409, why)
			}
		(Get, "/jobs/log") => {
			logged : Try(List({ kind : Str, said : Str }), [DbErr(Str), BadRow(Str)])
			logged = Db.all!("select kind, said from job_log where kind <> 'tick' order by id", [])
			lines(logged, |row| "${row.kind} ${row.said}")
		}
		# A schedule's job queued now, by the schedule's name (`Cron.trigger!`): how a test runs one
		# under `--test`, where no schedule comes round.
		(Post, "/jobs/trigger") =>
			match Cron.trigger!(param(query, "name")) {
				Ok({}) => text(200, "queued")
				Err(NotFound) => text(404, "no such schedule")
				Err(JobErr(why)) => text(500, why)
			}
		(Get, "/jobs/ticks") => {
			ticks : Try(List({ n : I64 }), [DbErr(Str), BadRow(Str)])
			ticks = Db.all!("select count(*) as n from job_log where kind = 'tick'", [])
			lines(ticks, |row| row.n.to_str())
		}
		# The queue, as `Job.list!` reads it: `id kind state attempts`, newest first, and `last_error`.
		(Get, "/jobs/list") =>
			match Job.list!({ state: asked_state(param(query, "state")), kind: asked_kind(param(query, "kind")), before_id: 0, limit: 0 }) {
				Ok(rows) => text(200, Str.join_with(rows.map(|row| "${row.id.to_str()} ${row.kind} ${Job.state_name(row.state)} ${row.attempts.to_str()} ${shown(row.last_error)}"), "\n"))
				Err(JobErr(why)) => text(500, why)
			}
		(Get, "/jobs/counts") =>
			match Job.counts!() {
				Ok(rows) => text(200, Str.join_with(rows.map(|row| "${row.kind} ${Job.state_name(row.state)} ${row.count.to_str()}"), "\n"))
				Err(JobErr(why)) => text(500, why)
			}
		# packages/admin's tables admin, on the app's SQLite.
		(_, path) if path == "/admin/db/api" or path.starts_with("/admin/db/api/") => tables_answer!(request, context)
		_ => text(404, "no such route")
	}
}

## packages/admin's tables admin at /admin/db (`server/test/admin-checks.mjs`), open to all: an
## author, and books with a foreign key, a check that is a choice, a boolean, a number and JSON.
## packages/admin's tables admin's endpoints at /admin/db/api (D-167), as its tree answers them
## (`Tables`'s handlers), open to all: the frame, a table's list, a new row's form and its post, a
## row and its post, and a delete (`server/test/admin-checks.mjs`).
tables_answer! : Server.Request, Str => Server.Response
tables_answer! = |request, context| {
	at = "/admin/db"
	parts = request.path.drop_prefix("${at}/api").split_on("/").keep_if(|part| !part.is_empty())
	match (request.method, parts) {
		(Get, []) => Endpoint.respond!(Endpoint.local(Get, request.path, |_, handed, {}| Tables.frame!(db_admin, handed, at)), request, context)
		(Get, [table]) => Endpoint.respond!(Endpoint.local(Get, request.path, |asked, handed, {}| Tables.listed!(db_admin, handed, at, table, asked.query)), request, context)
		(Get, [table, "new"]) => Endpoint.respond!(Endpoint.local(Get, request.path, |_, handed, {}| Tables.blank!(db_admin, handed, at, table)), request, context)
		(Post, [table, "new"]) => Endpoint.respond_as_is!(Endpoint.local(Post, request.path, |asked, handed, {}| Tables.create!(db_admin, handed, at, table, Server.text_of(asked))), request, context)
		(Get, [table, "row"]) => Endpoint.respond!(Endpoint.local(Get, request.path, |asked, handed, {}| Tables.row!(db_admin, handed, at, table, asked.query)), request, context)
		(Post, [table, "row"]) => Endpoint.respond_as_is!(Endpoint.local(Post, request.path, |asked, handed, {}| Tables.update!(db_admin, handed, at, table, Server.text_of(asked))), request, context)
		(Post, [table, "delete"]) => Endpoint.respond_as_is!(Endpoint.local(Post, request.path, |asked, handed, {}| Tables.delete!(db_admin, handed, at, table, Server.text_of(asked))), request, context)
		_ => Server.refused(404, "nothing at ${request.path}")
	}
}

db_admin : Admin.Config(Str)
db_admin = {
	access: |_| Edit,
	tables: [
		{ name: "admin_books", list: ["id", "title", "author_id", "state", "done", "price"], search: ["title"] },
		{ name: "admin_authors", title: "name" },
	],
}

## The jobs console's data for a query, as its tree's endpoint answers it (D-167).
console_view : Endpoint(c, {}, JobsView.View)
console_view = Endpoint.local(Get, "/admin/jobs/api", |asked, _, {}| Jobs.view!({ back: { label: "Tests", href: "/" } }, asked.query))

text : U16, Str -> Server.Response
text = |status, body| Server.response({ status: status, type: "text/plain; charset=utf-8", body: Text(body) })

## Each row, as `line` says, a line each; or the error, a 500.
lines : Try(List(row), [DbErr(Str), BadRow(Str)]), (row -> Str) -> Server.Response
lines = |rows, line|
	match rows {
		Ok(found) => text(200, Str.join_with(found.map(line), "\n"))
		Err(DbErr(why)) => text(500, why)
		Err(BadRow(why)) => text(500, why)
	}

## The one row, as `line` says; a 404 when there is none; or the error, a 500.
one : Try(row, [NotFound, DbErr(Str), BadRow(Str)]), (row -> Str) -> Server.Response
one = |found, line|
	match found {
		Ok(row) => text(200, line(row))
		Err(NotFound) => text(404, "none")
		Err(DbErr(why)) => text(500, why)
		Err(BadRow(why)) => text(500, why)
	}

## The row there may be, as `line` says; `missing` (a 200: none is an answer); or the error, a 500.
maybe : Try([Found(row), Missing], [DbErr(Str), BadRow(Str)]), (row -> Str) -> Server.Response
maybe = |found, line|
	match found {
		Ok(Found(row)) => text(200, line(row))
		Ok(Missing) => text(200, "missing")
		Err(DbErr(why)) => text(500, why)
		Err(BadRow(why)) => text(500, why)
	}

enqueued : Try({}, [JobErr(Str)]) -> Server.Response
enqueued = |result|
	match result {
		Ok({}) => text(200, "queued")
		Err(JobErr(why)) => text(500, why)
	}

count_said : Try(U64, [JobErr(Str)]) -> Server.Response
count_said = |result|
	match result {
		Ok(count) => text(200, count.to_str())
		Err(JobErr(why)) => text(500, why)
	}

## Writes what it was given to the job log.
note_job : Job.Kind(_, { said : Str })
note_job = Job.define(
	{ name: "note" },
	|_context, { said }|
		match Db.run!("insert into job_log (kind, said) values ('note', $1)", [Text(said)]) {
			Ok(_) => Ok({})
			Err(DbErr(why)) => Err(why)
		},
)

## Fails `fails` times, then writes to the job log.
flaky_job : Job.Kind(_, { name : Str, fails : I64 })
flaky_job = Job.define(
	{ name: "flaky" },
	|_context, { name, fails }| {
		tried : Try(List({ tries : I64 }), [DbErr(Str), BadRow(Str)])
		tried = Db.all!("insert into flaky (name, tries) values ($1, 1) on conflict (name) do update set tries = tries + 1 returning tries", [Text(name)])
		match tried {
			Ok([{ tries }]) if tries <= fails => Err("not yet (try ${tries.to_str()})")
			Ok(_) =>
				match Db.run!("insert into job_log (kind, said) values ('flaky', $1)", [Text("${name} done")]) {
					Ok(_) => Ok({})
					Err(DbErr(why)) => Err(why)
				}
			Err(DbErr(why)) => Err(why)
			Err(BadRow(why)) => Err(why)
		}
	},
)

## Writes to the job log in a transaction, then counts for far longer than its 300 ms: cut off, its
## statement interrupted, its transaction rolled back with its connection. Tried once.
slow_job : Job.Kind(_, { said : Str })
slow_job = Job.define(
	{ name: "slow", attempts: 1, timeout_ms: 300 },
	|_context, { said }| {
		counted_up = Db.transaction!(
			|| {
				_ = Db.run!("insert into job_log (kind, said) values ('slow', $1)", [Text(said)])?
				many : List({ n : I64 })
				many = Db.all!("with recursive c(x) as (select 1 union all select x + 1 from c where x < 1000000000) select count(*) as n from c", [])?
				Ok(many)
			},
		)
		match counted_up {
			Ok(_) => Ok({})
			Err(DbErr(why)) => Err(why)
			Err(BadRow(why)) => Err(why)
		}
	},
)

## The schedule's job: a tick in the job log.
tick_job : Job.Kind(_, {})
tick_job = Job.define(
	{ name: "tick" },
	|_context, {}|
		match Db.run!("insert into job_log (kind, said) values ('tick', 'tick')", []) {
			Ok(_) => Ok({})
			Err(DbErr(why)) => Err(why)
		},
)

## Level `depth` of /nested/deep (D-076), and the levels inside it down to the third: each writes
## its name (`l1`, `l2`, `l3`) and tells `nested` `<payload>-<name>`, then runs the next; the level
## numbered `fail` ends with an error, which the level around it says and goes on from. What each
## level saw, from this one down.
deep! : Str, Str, U64, U64 => Try(Str, [DbErr(Str)])
deep! = |run, payload, fail, depth|
	Db.transaction!(
		|| {
			label = "l${depth.to_str()}"
			_ = Db.run!("insert into nested_marks (run, label) values ($1, $2)", [Text(run), Text(label)])?
			Db.notify!("nested", "${payload}-${label}")?
			below =
				if depth >= 3 {
					""
				} else {
					match deep!(run, payload, fail, depth + 1) {
						Ok(said) => " ${said}"
						Err(DbErr(why)) => " (${why})"
					}
				}
			if (depth == fail) Err(DbErr("${label} failed")) else Ok("${label}${below}")
		},
	)

notified : Try({}, [DbErr(Str)]) -> Server.Response
notified = |result|
	match result {
		Ok({}) => text(200, "notified")
		Err(DbErr(why)) => text(200, why)
	}

shown : Db.Nullable(Str) -> Str
shown = |note|
	match note {
		Null => "-"
		Some(said) => said
	}

tagged : Db.Nullable({ tags : List(Str) }) -> Str
tagged = |meta|
	match meta {
		Null => "-"
		Some(read) => Str.join_with(read.tags, "+")
	}

weighed : Db.Nullable(Dec) -> Str
weighed = |weight|
	match weight {
		Null => "-"
		Some(kg) => kg.to_str()
	}

## A query's parameter (`name=a&count=2`), or "".
param : Str, Str -> Str
param = |query, name| {
	var $found = ""
	for pair in query.split_on("&") {
		match pair.split_first("=") {
			Ok({ before: key, after: value }) =>
				if key == name {
					$found = Server.decode_segment(value)
				} else {
					{}
				}
			Err(_) => {}
		}
	}
	$found
}

number : Str, Str -> U64
number = |query, name| U64.from_str(param(query, name)) ?? 0

## A state asked for in a query (`state=failed`), read once: any when there is none.
asked_state : Str -> [Any, Only(Job.State)]
asked_state = |said|
	match said {
		"queued" => Only(Queued)
		"running" => Only(Running)
		"done" => Only(Done)
		"failed" => Only(Failed)
		"canceled" => Only(Canceled)
		_ => Any
	}

## A kind asked for in a query: any when there is none.
asked_kind : Str -> [Any, Only(Str)]
asked_kind = |said| if (said.is_empty()) Any else Only(said)
