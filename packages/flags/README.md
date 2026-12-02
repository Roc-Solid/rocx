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
| `set!(flag, rule)`, `reset!(flag)` | an override, and dropping it; `Err(FlagErr(why))` when it couldn't be kept (the database refused, or memory kept changing under it) |
| `env!({})`, `overrides!({})`, `settings!({})` | the environment, the overrides, and both together (`Flags.Settings`) |
| `required(flag, who)` | middleware: answers 404 to anyone who doesn't have the flag on (`who` reads them from the context), as if the route weren't there |
| `maintenance({ flag, message, retry_after_s, except })` | middleware: while the flag is on, answers 503 with `Retry-After` and a small page, except under the paths in `except` |

`Flag` and `Flags` are plain Roc, for both halves of an app:

| Function | What it does |
|---|---|
| `Flag.define(name, about, rule)`, `.in_env(env, rule)`, `.rule_in(env)` | a flag in code, with a rule of its own in some environments |
| `Flags.on`, `Flags.off`, `Flags.rollout(percent)`, `Flags.only(users, groups)` | the usual rules (`Flag.Rule`: `{ on, percent, users, groups }`); `{ ..Flags.rollout(25), groups: ["staff"] }` mixes them |
| `Flags.anyone` | a `Flags.Who` for no one signed in |
| `Flags.find(flags, name)` | the flag called `name`, or `Err(Unknown)` |
| `Flags.is_on(flag, settings, who)`, `Flags.decide(rule, name, who)`, `Flags.rule_for(flag, settings)`, `Flags.bucket(name, user)` | who has a flag on, and why |
| `Flags.values(flags, settings, who)`, `Flags.enabled(values, name)` | the flags decided for a page, and one of them read there |
| `Flags.set`, `Flags.reset`, `Flags.overrides_to_str`, `Flags.overrides_from_str`, `Flags.describe` | overrides as a list, as text, and as an admin page shows them |

In a page, `<Flagged name="new_checkout" fallback={<OldCheckout />}>` shows its children when the
flag is on, from the values a `<FlagsContext value={…}>` above it provides (`Flagged.flags_context`;
none: every flag off).

An admin's form posts a flag's name; `Flags.find(Features.all, name)` reads it back as the flag,
or `Unknown`, so a name the app doesn't have is refused rather than kept:

```roc
match Flags.find(Features.all, body.name) {
	Ok(flag) => FeatureFlags.set!(flag, Flags.on)
	Err(Unknown) => …   # example/routes/admin/flags/+server.roc answers 400
}
```

## On a phone

Flags are decided on the server, so a phone app's pages get the same values as a browser's: its
requests pass through `required` and `maintenance`, and a page reads its values from the server
(`FeatureFlags.values!` behind a GET endpoint) as a browser's does.
`<Flagged>` is a plain `.rocx` component reading a context, and `Flag` and `Flags` are plain Roc,
so they run alike in a browser, on Android and on iOS. The package has no script, `Browser.call!`
or custom element, so there is no native half to write.

`PROPOSALS.md` says what it waits on.
