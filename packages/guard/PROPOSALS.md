# guard: proposals

What packages/guard needs from outside its folder. Nothing is waiting: what it needed has landed
(D-033, D-041, D-043, D-057). The open questions below are still open.

## Open questions

1. **Which `RateLimit` headers.** The package sends the IETF draft's headers as most APIs send them
   today: `RateLimit-Limit`, `RateLimit-Remaining`, `RateLimit-Reset`, `RateLimit-Policy: 5;w=60`.
   The draft's latest version folds them into `RateLimit: "default";r=4;t=12` and a structured
   `RateLimit-Policy`. Keep the separate headers, or send the new pair (or offer both)?
2. **Which environment variable names the environment.** The package reads `APP_ENV`, or else `dev`
   under `--dev`, or else `production`. Should the platform name it (`Env.name!`), so every
   package reads the same one?
3. **Failing open.** When a limit's count can't be changed (its tally changed under 50 tries in a
   row), the request is let through and logged, rather than refused. Right for a login form too?
4. **HSTS.** The default is a year, without `includeSubDomains` or `preload`, so one site can't put
   its subdomains on HTTPS-only by accident. Stricter by default?
