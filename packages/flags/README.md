# flags

Feature flags for Roc Solid apps. A flag is defined in code: a new checkout for staff first, then a
quarter of everyone, then everyone; maintenance mode, off until an admin turns it on. Who has a flag
on is decided by plain Roc, the same function on the server and in the browser, so a page renders
the part its flag says and hydrates with the same values. An admin overrides a flag's rule while
the server runs, and, with the plugin, the override outlives a restart.

The docs site's [Feature flags page](https://roc-solid.github.io/ecosystem/flags) is the reference:
who has a flag on (with tables the package worked out), overrides, the middlewares, `<Flagged>` in a
page, the modules and what is tested.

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
4. Optional, for an app with a database: list the plugin, so overrides outlive a restart:

   ```roc
   import flags.FeatureFlags

   program = App.program({ …, database: Sqlite("data/app.db"), plugins: [FeatureFlags.plugin({})] })
   ```

The environment that picks among a flag's rules is `APP_ENV` if it is set, or else `dev` when the
server was started with `--dev`, or else `production`. `example/` does all four steps. The package
names packages/crypto (for `Hash`, a rollout's bucket) in its own header, so the app doesn't have
to.

## API

| `FeatureFlags` | What it does |
|---|---|
| `plugin({})` | the plugin: the `flags_overrides` table, loaded as the server starts |
| `is_on!(flag, { user, groups })` | whether `who` has the flag on now: `user` is `User(id)`, the app's id for them, or `Nobody` (signed out: the union packages/guard, packages/posthog and packages/push take too), `groups` the groups they are in |
| `values!(flags, who)` | each flag decided for `who`: what a page sends the browser |
| `describe!(flags)` | each flag as an admin page shows it: the rule in force, the code's, and whether an override replaces it |
| `set!(flag, rule)`, `reset!(flag)` | an override, and dropping it; `Err(FlagErr(why))` when the database refuses |
| `env!({})`, `overrides!({})`, `settings!({})` | the environment, the overrides, and both together (`Flags.Settings`) |
| `required(flag, who)` | middleware: answers 404 to anyone who doesn't have the flag on (`who` reads them from the context), as if the route weren't there |
| `maintenance({ flag, message, retry_after_s, except })` | middleware: while the flag is on, answers 503 with `Retry-After` and a small page, except under the paths in `except` |

An admin's form posts a flag's name; `Flags.find(Features.all, name)` reads it back as the flag,
or `Unknown`, so a name the app doesn't have is refused rather than kept:

```roc
match Flags.find(Features.all, body.name) {
	Ok(flag) => FeatureFlags.set!(flag, Flags.on)
	Err(Unknown) => …   # example/routes/admin/flags/+server.roc answers 400
}
```

`PROPOSALS.md` says what it waits on.
