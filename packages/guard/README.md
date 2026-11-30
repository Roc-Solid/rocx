# guard

Rate limits and small request guards for Roc Solid apps, as middleware. A login form takes 5
tries a minute from each client, an API 100 a minute for each user, and every answer carries
security headers.

What a guard decides is plain Roc: a rate limit is state and time in, a decision and the next
state out, so a test runs it with a fake clock. Feature flags, and maintenance mode, which rides on
one, are packages/flags.

The user guide, with tables the package worked out and a live rate limit, is the docs site's
Guard page (`/ecosystem/guard`). This README is the reference.

```roc
# Middlewares.roc
import pf.Middleware
import pf.Server
import guard.RateLimit
import guard.Security
import guard.Guard

Middlewares := [].{

	Context : { facts : Str, user : Str }

	## Every request (routes/+middleware.roc): who is signed in, then the guards.
	default : Middleware({ facts : Str }, Context)
	default =
		signed_in
			.then(Guard.security_headers(Security.defaults))
			.then(Guard.body_limit(1_000_000))

	## 5 a minute from each client, behind one proxy.
	login_limit : Middleware(Context, Context)
	login_limit = Guard.rate_limit("login", RateLimit.per_minute(5), Guard.ip(Hops(1)))

	## 100 a minute for each user, or each address when signed out.
	api_limit : Middleware(Context, Context)
	api_limit = Guard.rate_limit("api", RateLimit.per_minute(100), Guard.user(|context| context.user, Hops(1)))
}

## Who is signed in: the `user` cookie, handed on as `context.user`. A stand-in for the app's own
## sign-in: the cookie isn't signed, so anyone can claim any name. A real app reads its session.
signed_in : Middleware({ facts : Str }, Middlewares.Context)
signed_in = Middleware.make(|request, context, next!| next!(request, { facts: context.facts, user: Server.cookie(request, "user") ?? "" }))
```

Each goes in the `+middleware.roc` of the directory it guards, which runs around every route in
it and below it (D-103):

```roc
# routes/+middleware.roc: every request
middleware = Middlewares.default

# routes/api/+middleware.roc: the whole API
middleware = Middlewares.api_limit

# routes/login/+middleware.roc
middleware = Middlewares.login_limit
```

The sixth try in a minute is answered `429 Too Many Requests`, with `Retry-After` and the
`RateLimit-*` headers. (A browser's plain form goes back to its page with a flash instead.) Every
guard hands on the context it is given, unchanged, so you can put guards anywhere in a chain.

This is `example/Middlewares.roc`. `example/` is a whole app that builds and runs with the package,
and `example/test/` asks it over HTTP.

## Installing it

1. Name the package in the app's header (`main.roc`). The app must be on the server platform,
   since the middleware uses it:

   ```roc
   app [program] { guard: "../packages/guard/main.roc", pf: platform "../server/platform/main.roc" }
   ```

2. `import guard.Guard` in the server's modules: your middleware.

`example/` does both. The package names packages/crypto (for `Hash`) in its own header, so the app
doesn't have to.

## How it is built

**The logic is plain Roc on no platform**, so both halves of an app, and a test, can use it.
`browser.roc` lists these modules for the browser's half.

| Module | What it does |
|---|---|
| `RateLimit` | a limit, as arithmetic: `per_second(n)`, `per_minute(n)`, `per_hour(n)`, `per(n, window_ms)` (token buckets), `.sliding()`; `fresh(now)`, `check(state, now)`, `idle(state, now)`; `headers` and `explain` for a refusal; the `State` and `Decision` records |
| `Tally` | many clients' states by key, bounded: `Tally.empty`, `Tally.hit(tally, limit, key, now, room)`, `len`, `keeps`, `to_str`, `from_str`, `shard(key, count)` |
| `ClientIp` | who sent a request, behind the proxies the app trusts: `ClientIp.of(trust, peer, headers)` with a `Trust` of `Direct`, `Header(name)`, `Hops(n)` or `Proxies(cidrs)`; `forwarded_for(headers)` |
| `Ip` | IPv4 and IPv6 addresses and CIDR ranges: `parse`, `to_str`, `cidr`, `cidrs`, `within`, `within_any`, `key` (an IPv6 client by its /64), `private` |
| `Security` | security headers: `defaults`, the CSP's `directives`, `directive` to change one, `csp`, `headers(config, { dev })`, `added` |
| `Checks` | plain checks on a request, each `Ok({})` or a `Refusal` (status, headers, body): `methods`, `hosts`, `body_size`, `ips` |

`roc test packages/guard/main.roc` runs their `expect`s.

A tally's shard is packages/crypto's `Hash` (`Hash.bucket(key, count)`).

**The middleware is the server's half.** `Guard` (every guard) and `Kept` (the rate limits'
tallies between requests) import the server platform (`Middleware`, `Server`, `Endpoint`, `Time`,
`Env`, `Log`, `Kv`). So `main.roc` names the server platform, and the browser's half of an app sees
only `browser.roc`'s modules.

## Rate limits

```roc
Guard.rate_limit(name, policy, key)                                     # up to 10,000 clients
Guard.rate_limit_with({ name, policy, key, max_keys: 50_000 })
```

- **The policy.** `RateLimit.per_second(n)`, `per_minute(n)`, `per_hour(n)` and `per(n, window_ms)`
  are token buckets: a client may send `n` at once, and then one each `window / n`. `.sliding()`
  counts a sliding window instead: never more than `n` in any window, and no burst at a window's
  edge. Its count is estimated from this window's requests and the last one's (as Cloudflare and
  nginx count), so each client costs two numbers, however high the limit. A refused request isn't
  counted, so hammering doesn't push the next allowed one back. Every number is whole
  (milliseconds), so nothing drifts however long the server runs.
- **The key: who is counted.** `Guard.ip(trust)` counts the client's address (an IPv6 one by its
  /64, the block one household is given). `Guard.user(|context| context.user, trust)` counts the
  signed-in user, or the address when signed out. `Guard.route` counts the method and path, and
  `Guard.both(key, key)` each pair. A key is any `Server.Request, context -> Str`. A request whose
  key is `""` isn't limited. A client whose address can't be told (an `X-Forwarded-For` that isn't
  an address, where it is trusted) counts as `unknown`, one count for every such client, not none.
- **Each limit its own name.** `name` keeps limits' counts apart. Put a limit in the
  `+middleware.roc` of the directory it guards (`routes/api/+middleware.roc` for the whole API).
  Every URL is a route file (D-116), a package's handlers included, so each is in a directory that
  can hold a limit; `Guard.under("/api", …)` in a middleware above them limits a path and those
  under it, whichever directories (groups) their files are in.
- **Answers.** An allowed request gets `RateLimit-Limit`, `RateLimit-Remaining`, `RateLimit-Reset`
  (seconds until the whole limit is back) and `RateLimit-Policy` (`5;w=60`). A refused one gets
  429, those headers, `Retry-After` (exactly the seconds until one more would be allowed), and the
  text `Too many requests: try again in 12 s.` A browser's form posted without the runtime
  (`Endpoint.posted_by` is `PlainForm`) is refused as an endpoint refuses one: a 303 back to its
  page, with what was typed and a flash of the 429 and that line (`Server.flash_back!`), so the
  form shows it where it shows any refusal.
- **Memory stays bounded.** Each limit keeps at most `max_keys` clients. A client whose limit is
  whole again is forgotten first (that changes nothing). Past `max_keys`, the client seen longest
  ago is forgotten (it starts again). A limit's clients are split over 64 tallies, so a request
  reads and writes about a hundred and fifty of them at most.
- **Kept in the server's memory** (`Kv`), each tally under `guard:<limit>/<shard>`, never written
  to the database; a restart starts every limit again. A hit reads its tally and swaps the next one
  in (`Kv.swap!`). Of two requests at once, one wins and the other reads again, so no hit is lost.
  When the tally changed under 50 tries in a row, the request goes on, and the log says so: a
  limiter that fails shouldn't take the site down with it.

### Behind a proxy

A client can send any `X-Forwarded-For` it likes, so the header is read only as far as the app
says its own proxies wrote it:

| `trust` | The client is |
|---|---|
| `Direct` | the connection's address; headers ignored |
| `Header("fly-client-ip")` | what that header says (`cf-connecting-ip`, `x-real-ip`), for a proxy that sets it, replacing the client's |
| `Hops(1)` | the address the outermost of so many proxies saw: that many places from the right of `X-Forwarded-For` |
| `Proxies(Ip.private)` | the first address, from the right, that isn't one of the app's proxies (`Ip.cidrs([…])`) |

The connection's address is the request's `peer` (`Server.Request`). With no proxy in front,
`Direct` is the client. Behind one, `peer` is the proxy, and `Hops` or `Proxies` read past it in
`X-Forwarded-For`. `Proxies` starts at `peer`, so a client that reaches the server directly is
itself the client, whatever it writes in the header: `Proxies(Ip.private)` is right with no proxy
and behind one in the server's own network (the app template's choice). `Hops(1)` with no proxy in
front believes the client's header, so anyone can name any address and never be limited.

## Other guards

| Guard | Does |
|---|---|
| `Guard.security_headers(Security.defaults)` | adds `Content-Security-Policy`, `Strict-Transport-Security` (a year), `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `X-Frame-Options: SAMEORIGIN` and `Cross-Origin-Opener-Policy: same-origin` to every answer; a header the answer sets itself is kept. Under `--dev`, no HSTS, and the CSP only reports |
| `Guard.body_limit(bytes)` | refuses a larger body, 413 |
| `Guard.methods(["GET", "POST"])` | refuses any other method, 405, with `Allow` |
| `Guard.hosts(["example.com", "*.example.com"])` | refuses any other `Host`, 400 |
| `Guard.ips({ allow, deny, trust })` | refuses an address in `deny`, or (when `allow` lists any) one not in `allow`, 403 |
| `Guard.under("/jobs", guard)` | runs `guard` for `/jobs` and the paths under it only (not `/jobsite`), whichever directories their files are in; a route is usually guarded by its directory's `+middleware.roc`, a package's handlers too (D-116) |

The default CSP fits a Roc Solid app: scripts and WebAssembly from the site's own origin
(`'wasm-unsafe-eval'`, which a page needs to start wasm under a CSP), styles inline too (components
write `style="…"`), and calls to its own server. To allow images from another host:

```roc
{ ..Security.defaults, content_security_policy: Security.csp(Security.directive(Security.directives, "img-src", ["'self'", "https://images.example.com"])) }
```

## Status

Works today. Every module of the package is tested by its `expect`s, and `example/` by
`example/test/guard.test.mjs`, which asks it over HTTP (`just test-server` runs it). The tests
check that:

- the login limit answers 429 on the sixth try, with `Retry-After` and `RateLimit-Policy`, and a
  plain form's refusal goes back to its page with a flash;
- clients whose `X-Forwarded-For` isn't an address share one count (`unknown`), so the sixth of
  them is refused too.

Checked by hand when the package was built, with no automated test: the `/api` limit counting users
and addresses apart.

Not yet:

- The server reads a request's body (up to 16 MiB, or its `--max-body`) before any middleware runs,
  so `body_limit` refuses a large body after it has arrived, not before.
