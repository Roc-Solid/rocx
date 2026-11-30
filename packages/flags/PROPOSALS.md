# flags: proposals

What packages/flags is waiting on. Nothing from outside its folder today; one open question.

## Open questions

1. **Which environment variable names the environment.** `FeatureFlags.env!` reads `APP_ENV`, or
   else `dev` under `--dev`, or else `production`, for `Flag.in_env`. Should the platform name it
   (`Env.name!`), so every package reads the same one?
