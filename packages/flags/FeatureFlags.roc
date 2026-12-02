import pf.Db
import pf.Env
import pf.Kv
import pf.Log
import pf.Middleware
import pf.Plugin
import pf.Server
import Flag
import Flags

## Feature flags while the server runs: the environment it is in, and the rules set in place of
## the code's (overrides), kept in the server's memory (`Kv`, D-043) under `flags:overrides`. An
## admin page lists the flags and sets or resets their rules here. Without more, a restart forgets
## the overrides, and the code's rules stand again; an app with a database that lists the plugin
## (`FeatureFlags.plugin({})`, D-057) keeps them in it too, and they outlive a restart. Two
## middlewares ride on the flags: `required` (a route only for those who have a flag on) and
## `maintenance` (every request answered 503 while a flag is on).
##
##     on = FeatureFlags.is_on!(Features.new_checkout, { user: context.user, groups: [] })
##     FeatureFlags.set!(Features.new_checkout, Flags.rollout(50))?
FeatureFlags := [].{

	## The overrides kept in the app's database as well as in memory, so a restart (a deploy)
	## keeps them: a plugin (D-033) with a table of its own, `flags_overrides` (migration
	## `flags/0001_overrides`, for Postgres and for SQLite and Turso), a row a flag. At start it
	## reads the table into memory; after that `set!` and `reset!` write the flag's row and change
	## memory in one transaction. It needs a database: an app without one doesn't list it, and its
	## overrides are in memory alone.
	##
	##     program = App.program({ …, plugins: [FeatureFlags.plugin({})] })
	plugin : {} -> Plugin.Value(context)
	plugin = |{}| {
		name: "flags",
		migrations: [{ name: "0001_overrides", sql: flags_table("timestamptz not null default now()"), on: Postgres }, { name: "0001_overrides", sql: flags_table("text not null default current_timestamp"), on: Sqlite }],
		starts: [|_context| loaded!({})],
		needs: [Database],
	}

	## Only for those who have `flag` on (`who` reads them from the context); anyone else is
	## answered 404, as if the route weren't there. In the route's folder's `+middleware.roc`:
	##
	##     middleware = FeatureFlags.required(Features.new_checkout, |context| { user: User(context.user.id), groups: [] })
	required : Flag, (c -> Flags.Who) -> Middleware(c, c)
	required = |flag, who|
		Middleware.make(
			|request, context, next!|
				if FeatureFlags.is_on!(flag, who(context)) {
					next!(request, context)
				} else {
					Server.refused(404, "Not found.")
				},
		)

	## While `flag` is on (an admin turns it on: `set!`), every request but those under `except`
	## (`/admin`, to turn it off again; `/health`) is answered 503, with `message` (a small page for
	## a browser, text for anything else) and `Retry-After`.
	maintenance : { flag : Flag, message : Str, retry_after_s : U64, except : List(Str) } -> Middleware(c, c)
	maintenance = |config|
		Middleware.make(
			|request, context, next!| {
				spared = config.except.any(|prefix| request.path == prefix.drop_suffix("/") or request.path.starts_with("${prefix.drop_suffix("/")}/"))
				if !spared and FeatureFlags.is_on!(config.flag, Flags.anyone) {
					answer = down(config.message, config.retry_after_s, Server.wants_html(request))
					Server.response({ status: answer.status, headers: answer.headers, body: Text(answer.body) })
				} else {
					next!(request, context)
				}
			},
		)

	## The environment the server runs in, for `Flag.in_env`: `APP_ENV`, if it is set; or else
	## `dev`, when the server was started with `--dev`; or else `production`.
	env! : {} => Str
	env! = |{}|
		match Env.var!("APP_ENV") {
			Ok(value) => value
			Err(NotFound) => default_env!({})
		}

	## The overrides set. None, and a warning in the log, when they can't be read: the code's rules
	## stand.
	overrides! : {} => List(Flags.Override)
	overrides! = |{}| {
		found : Try(List(Flags.Override), [NotFound, BadValue(Str)])
		found = Kv.get!(kept)
		match found {
			Ok(overrides) => overrides
			Err(NotFound) => []
			Err(BadValue(why)) => {
				Log.warn!("flags: the overrides couldn't be read; the code's rules stand", { error: why })
				[]
			}
		}
	}

	## What flags are decided with now: the environment, and the overrides.
	settings! : {} => Flags.Settings
	settings! = |{}| { env: FeatureFlags.env!({}), overrides: FeatureFlags.overrides!({}) }

	## Whether `who` has `flag` on now.
	is_on! : Flag, Flags.Who => Bool
	is_on! = |flag, who| Flags.is_on(flag, FeatureFlags.settings!({}), who)

	## Each of `flags`, decided for `who` now: what a page sends the browser (a GET endpoint's
	## answer, which the page reads as it renders), so the browser shows what the server rendered.
	values! : List(Flag), Flags.Who => Flags.Values
	values! = |flags, who| Flags.values(flags, FeatureFlags.settings!({}), who)

	## Each of `flags` as an admin page shows it (`Flags.describe`): the rule in force, the code's,
	## and whether an override replaces it.
	describe! : List(Flag) => List({ name : Str, about : Str, rule : Flag.Rule, code : Flag.Rule, overridden : Bool })
	describe! = |flags| Flags.describe(flags, FeatureFlags.settings!({}))

	## Sets `rule` for `flag`, in place of the code's, until `reset!`. `FlagErr` when it couldn't
	## be kept: the database's error, or memory that kept changing under it.
	##
	##     FeatureFlags.set!(Features.new_checkout, Flags.on)?
	set! : Flag, Flag.Rule => Try({}, [FlagErr(Str)])
	set! = |flag, rule| changed!(Set({ name: flag.name, rule }))

	## Drops the override for `flag`: the code's rule again.
	reset! : Flag => Try({}, [FlagErr(Str)])
	reset! = |flag| changed!(Reset(flag.name))
}

default_env! : {} => Str
default_env! = |{}| if (Env.dev!({})) "dev" else "production"

## Where the overrides are kept (`Kv`).
kept : Str
kept = "flags:overrides"

## A change to the overrides.
Change : [Set(Flags.Override), Reset(Str)]

## Applies `change` to the overrides: with the plugin, the flag's row and memory in one
## transaction; else memory alone.
changed! : Change => Try({}, [FlagErr(Str)])
changed! = |change|
	if Plugin.kept!(in_database).is_ok() {
		(name, rule) =
			match change {
				Set(given) => (given.name, Json.to_str(given.rule))
				Reset(given) => (given, "")
			}
		# The row first: every change to a flag writes its row (a reset too, its rule ""), which
		# holds that row until the commit (Postgres's lock, SQLite's write lock, or Turso's conflict,
		# which runs the body again), so changes to one flag reach memory in the order they reach the
		# table. Memory changes before the commit for that reason; a commit that fails then leaves
		# memory ahead of the table until a restart, and says so.
		done = Db.transaction!(
			|{}| {
				_ = Db.run!("insert into flags_overrides (name, rule) values ($1, $2) on conflict (name) do update set rule = excluded.rule, updated_at = current_timestamp", [Text(name), Text(rule)])?
				match in_memory!(change) {
					Ok({}) => Ok({})
					Err(FlagErr(why)) => Err(FlagErr(why))
				}
			},
		)
		match done {
			Ok({}) => Ok({})
			Err(FlagErr(why)) => Err(FlagErr(why))
			Err(DbErr(why)) => {
				Log.warn!("flags: an override couldn't be kept in the database", { flag: name, error: why })
				Err(FlagErr("the flags' overrides couldn't be kept: ${why}"))
			}
		}
	} else {
		in_memory!(change)
	}

## Where the plugin's start says the overrides are kept in the database too (`Plugin.keep!`).
in_database : Str
in_database = "flags:in-database"

## The plugin's table: a flag's name, its override as JSON ("" once reset: the code's rule), and
## when it last changed.
flags_table : Str -> Str
flags_table = |updated| "create table flags_overrides (name text primary key, rule text not null, updated_at ${updated})"

## The plugin's start: the overrides the database keeps, in memory (those it can't read are left
## out, with a warning), and the store told to keep each change there too.
loaded! : {} => Try({}, Str)
loaded! = |{}| {
	found : Try(List({ name : Str, rule : Str }), [DbErr(Str), BadRow(Str)])
	found = Db.all!("select name, rule from flags_overrides where rule <> '' order by name", [])
	match found {
		Ok(rows) => {
			var $overrides = []
			for row in rows {
				parsed : Try(Flag.Rule, [InvalidJson(Str)])
				parsed = Json.parse(row.rule)
				$overrides =
					match parsed {
						Ok(rule) => $overrides.append({ name: row.name, rule })
						Err(InvalidJson(why)) => {
							Log.warn!("flags: an override in the database can't be read; the code's rule stands", { flag: row.name, error: why })
							$overrides
						}
					}
			}
			overrides : List(Flags.Override)
			overrides = $overrides
			Kv.set!(kept, overrides, { ttl_ms: 0 })
			Plugin.keep!(in_database, "yes")
			Ok({})
		}
		Err(DbErr(why)) => Err("the flags' overrides: ${why}")
		Err(BadRow(why)) => Err("the flags' overrides: ${why}")
	}
}

## Applies `change` to the overrides in memory, reading them again when another request changed
## them first (`Kv.update!`).
in_memory! : Change => Try({}, [FlagErr(Str)])
in_memory! = |change| {
	changed = |overrides|
		match change {
			Set(given) => Ok({ value: Flags.set(overrides, given.name, given.rule), out: {} })
			Reset(name) => Ok({ value: Flags.reset(overrides, name), out: {} })
		}
	done : Try({}, [Busy, BadValue(Str), Refused([])])
	done = Kv.update!(kept, [], changed, {})
	match done {
		Ok({}) => Ok({})
		Err(Busy) => Err(FlagErr("the overrides kept changing while this change tried"))
		Err(BadValue(why)) => Err(FlagErr("the overrides: ${why}"))
	}
}

## The answer while the site is down for maintenance: 503, `Retry-After` (seconds), and `message`,
## as a small page for a browser (`html`) or as text.
down : Str, U64, Bool -> { status : U16, headers : List({ name : Str, value : Str }), body : Str }
down = |message, retry_after_s, html| {
	retry = { name: "retry-after", value: retry_after_s.to_str() }
	if html {
		page = "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\"><title>Down for maintenance</title><body style=\"font-family: system-ui, sans-serif; max-width: 32rem; margin: 4rem auto; padding: 0 1rem\"><h1>Down for maintenance</h1><p>${escaped(message)}</p></body></html>"
		{ status: 503, headers: [retry, { name: "content-type", value: "text/html; charset=utf-8" }, { name: "cache-control", value: "no-store" }], body: page }
	} else {
		{ status: 503, headers: [retry, { name: "cache-control", value: "no-store" }, { name: "content-type", value: "text/plain; charset=utf-8" }], body: message }
	}
}

## `text` for HTML: `&`, `<`, `>` and `"` escaped.
escaped : Str -> Str
escaped = |text| text.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;").replace_each("\"", "&quot;")

expect down("a <b>", 600, Bool.True).body.contains("<p>a &lt;b&gt;</p>")
expect down("Back soon.", 600, Bool.False) == { status: 503, headers: [{ name: "retry-after", value: "600" }, { name: "cache-control", value: "no-store" }, { name: "content-type", value: "text/plain; charset=utf-8" }], body: "Back soon." }
