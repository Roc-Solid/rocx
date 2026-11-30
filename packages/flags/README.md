# flags

Feature flags for Roc Solid apps. A flag is defined in code: a new checkout for staff first, then a
quarter of everyone, then everyone; maintenance mode, off until an admin turns it on. Who has a flag
on is decided by plain Roc, the same function on the server and in the browser, so a page renders
the part its flag says and hydrates with the same values. An admin overrides a flag's rule while
the server runs, and, with the plugin, the override outlives a restart.

The user guide, with tables the package worked out, is the docs site's Feature flags page
(`/ecosystem/flags`). This README is the reference.

## Installing it

1. Name the package in the app's header (`main.roc`). The app must be on the server platform,
   since `FeatureFlags` uses it:

   ```roc
   app [program] { flags: "../packages/flags/main.roc", pf: platform "../server/platform/main.roc" }
   ```

2. `import flags.Flag` and `flags.Flags` where the app defines its flags, and `flags.FeatureFlags`
   in the server's modules: your middleware, your endpoints.
3. `import flags.Flagged` in a `.rocx` file, for `<Flagged>`. `rocx build` copies the component
   into the app.
4. Optional, for an app with a database: list the plugin, so overrides outlive a restart (see
   "Changed while the server runs"):

   ```roc
   import flags.FeatureFlags

   program = App.program({ …, database: Sqlite("data/app.db"), plugins: [FeatureFlags.plugin({})] })
   ```

`example/` does all four. The package names packages/crypto (for `Hash`, a rollout's bucket) in its
own header, so the app doesn't have to.

## Who has a flag on

```roc
# Features.roc
Features := [].{
	new_checkout : Flag
	new_checkout = Flag.define("new_checkout", "The one-page checkout", { ..Flags.rollout(25), users: ["ada"], groups: ["staff"] })
		.in_env("dev", Flags.on)

	maintenance : Flag
	maintenance = Flag.define("maintenance", "Down for maintenance", Flags.off)

	all : List(Flag)
	all = [Features.new_checkout, Features.maintenance]
}
```

A rule (`Flag.Rule`, `{ on, percent, users, groups }`) says who has a flag on:

- `on`: when it is false, the flag is off for everyone, whatever the rest says (a kill switch).
- `users`: these users have it on.
- `groups`: and anyone in one of these groups.
- `percent`: and this share of everyone else who is signed in. At 100, everyone, signed in or not.

Each user falls in or out of a rollout the same way every time (a hash of the flag's name and
theirs), so raising the share only adds people, and two flags at 50% don't pick the same half. A
visitor who isn't signed in has no id to be counted by, so a rollout reaches them only at 100.

The environment picks among a flag's rules (`in_env`): `APP_ENV` if it is set, or else `dev` when
the server was started with `--dev`, or else `production`.

## Changed while the server runs

What the code says is the default. A rule set while the server runs replaces the code's until it
is reset:

```roc
FeatureFlags.set!("new_checkout", Flags.rollout(50))?      # from an admin page
FeatureFlags.reset!("new_checkout")?                         # the code's rule again
FeatureFlags.describe!(Features.all)                         # each flag: the rule in force, the code's, overridden?
```

An override is kept in the server's memory (`Kv`, under `flags:overrides`), so a restart forgets it and
the code's rules stand again. An app with a database can list the package's plugin,
`FeatureFlags.plugin({})`. Then each override is also a row in the app's database (table
`flags_overrides`, migration `flags/0001_overrides`, for Postgres, SQLite and Turso), read back into memory
as the server starts, and `set!` and `reset!` write the row and memory in one transaction. The
plugin needs a database: an app without one doesn't list it, and keeps its overrides in memory
alone.

| `FeatureFlags` | What it does |
|---|---|
| `plugin({})` | the plugin: the `flags_overrides` table, loaded as the server starts |
| `is_on!(flag, { user, groups })` | whether `who` has the flag on now |
| `values!(flags, who)` | each flag decided for `who`: what a page sends the browser |
| `describe!(flags)` | each flag as an admin page shows it: the rule in force, the code's, and whether an override replaces it |
| `set!(name, rule)`, `reset!(name)` | an override, and dropping it; `Err(FlagErr(why))` when the database refuses |
| `env!({})`, `overrides!({})`, `settings!({})` | the environment, the overrides, and both together (`Flags.Settings`) |

## On the server

`FeatureFlags.is_on!(Features.new_checkout, { user, groups })` answers in an endpoint. To keep a whole
route from anyone who doesn't have a flag on (they get 404), use `FeatureFlags.required`; to answer
every request 503 while a flag is on (maintenance mode), `FeatureFlags.maintenance`:

```roc
# Middlewares.roc
default = signed_in.then(FeatureFlags.maintenance({ flag: Features.maintenance, message: "Back soon.", retry_after_s: 600, except: ["/admin"] }))
beta = FeatureFlags.required(Features.new_checkout, |context| { user: context.user, groups: [] })

# routes/beta/+middleware.roc
middleware = Middlewares.beta
```

| Middleware | Does |
|---|---|
| `FeatureFlags.required(flag, who)` | answers 404 to anyone who doesn't have the flag on (`who` reads them from the context), as if the route weren't there |
| `FeatureFlags.maintenance({ flag, message, retry_after_s, except })` | while the flag is on (for anyone: `Flags.anyone`), answers 503 with `Retry-After` and a small page (text for a client that isn't a browser), except under the paths in `except` (`/admin`, to turn it off again; `/health`) |

## In a page

The server decides the flags once for the visitor, and the page shows a part only when its flag is
on. The server renders the page with the flags and puts the answer in it, so the browser hydrates
with the same values, without asking again. The flags are a GET endpoint at a path of its own,
whose handler reads the visitor from its `context`. The layout reads it with `Endpoint.read!`:

```roc
# routes/flags/+server.roc: GET /flags (its handler runs on the server only)
get! : { request : Server.Request, params : {}, context : Middlewares.Context } => Try(Flags.Values, Endpoint.Refusal)
get! = |{ context, .. }| Ok(FeatureFlags.values!(Features.all, { user: context.user, groups: [] }))
```

```roc
# Visitor.rocx: read as the page renders, and carried in the page
flags! : {} => Flags.Values
flags! = |{}| Api.get_flags({}).read!()
```

```roc
# routes/+layout.rocx (needs `import pf.Context` and `import flags.Flagged`)
<FlagsContext value={Visitor.flags!({})}>
	<main>{...children}</main>
</FlagsContext>

# anywhere below it
<Flagged name="new_checkout" fallback={<OldCheckout />}>
	<NewCheckout />
</Flagged>
```

| `<Flagged>` prop | Is |
|---|---|
| `name : Str` | the flag's name |
| `fallback : Html` | what shows when it is off (nothing, unless given) |
| children | what shows when it is on |

`<FlagsContext>` is `Flagged.flags_context`, a context of `Flags.Values`. Where nothing provides
it, every flag is off. `Flags.enabled(values, name)` reads one flag where an `if` reads better:
`{if (Flags.enabled(flags, "beta")) <Beta /> else <Old />}`.

## How it is built

**The logic is plain Roc on no platform**, so both halves of an app, and a test, can use it.
`browser.roc` lists these modules for the browser's half.

| Module | What it does |
|---|---|
| `Flag` | a feature flag in code: `Flag.define(name, about, rule)`, `.in_env(env, rule)`, `.rule_in(env)`; the `Rule` record |
| `Flags` | who has a flag on: rules (`on`, `off`, `rollout(percent)`, `only(users, groups)`), `anyone`; `is_on`, `decide`, `rule_for`, `bucket`; `values` and `enabled` (for a page); overrides (`set`, `reset`, `overrides_to_str`, `overrides_from_str`); `describe` (for an admin page) |

`roc test packages/flags/main.roc` runs their `expect`s.

**`FeatureFlags` is the server's half**: the flags while the server runs, the plugin and the two
middlewares. It imports the server platform (`Middleware`, `Server`, `Env`, `Log`, `Kv`, `Db`,
`Plugin`), so `main.roc` names it, and the browser's half of an app sees only `browser.roc`'s
modules.

**The component is a `.rocx` file**, `components/Flagged.rocx`, which `rocx build` copies into the
app (into `Generated/flags/`), as it copies packages/charts' charts.

## Status

Works today. `Flag` and `Flags` are tested by their `expect`s, and `example/` by
`example/test/flags.test.mjs`, which asks it over HTTP (`just test-server` runs it). The tests
check that:

- the admin endpoint answers 403 to anyone but an admin;
- an admin's override turns maintenance mode on (503, but not under `/admin`) and the feature route
  on for everyone, and a reset brings the code's rule back;
- overrides outlive a restart in the example's SQLite file, and a reset one stays reset.

Checked by hand when the package was built, with no automated test: a page with `<Flagged>`
rendering the right part for each user and hydrating in Chromium under packages/guard's default
CSP.
