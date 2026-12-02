# guard

Rate limits and small request guards for Roc Solid apps, as middleware. A login form takes 5
tries a minute from each client, an API 100 a minute for each user, and every answer carries
security headers. What a guard decides is plain Roc: a rate limit is state and time in, a decision
and the next state out, so a test runs it with a fake clock. Feature flags, and maintenance mode,
which rides on one, are packages/flags.

The docs site's [Guard page](https://roc-solid.github.io/ecosystem/guard) is the reference: rate
limits with tables the package worked out and a live one, who is counted and what a client is told,
trusting a proxy, the other guards and the security headers, the modules, and what is tested.

## Installing it

Name the package in the app's header (`main.roc`). The app must be on the server platform, since
the middleware uses it. The package names packages/crypto (for `Hash`) in its own header, so the
app doesn't have to.

```roc
app [program] { guard: "../packages/guard/main.roc", pf: platform "../server/platform/main.roc" }
```

`import guard.Guard` in the server's modules, your middleware (this is `example/Middlewares.roc`;
`example/` is a whole app that builds and runs with the package):

```roc
# Middlewares.roc
import pf.Middleware
import pf.Server
import guard.RateLimit
import guard.Security
import guard.Guard

Middlewares := [].{

	Context : { facts : Str, user : Guard.Who }

	## Every request (routes/+middleware.roc): who is signed in, then the guards.
	default : Middleware({ facts : Str }, Context)
	default =
		signed_in
			.then(Guard.security_headers(Security.defaults))
			.then(Guard.body_limit(1_000_000))

	## 5 a minute from each client, behind one proxy.
	login_limit : Middleware(Context, Context)
	login_limit = Guard.rate_limit({ name: "login", policy: RateLimit.per_minute(5), key: Guard.ip(Hops(1)) })

	## 100 a minute for each user, or each address when signed out.
	api_limit : Middleware(Context, Context)
	api_limit = Guard.rate_limit({ name: "api", policy: RateLimit.per_minute(100), key: Guard.user(|context| context.user, Hops(1)) })
}

## Who is signed in: the `user` cookie, handed on as `context.user`. A stand-in for the app's own
## sign-in: the cookie isn't signed, so anyone can claim any name. A real app reads its session.
signed_in : Middleware({ facts : Str }, Middlewares.Context)
signed_in = Middleware.make(
	|request, context, next!| {
		user =
			match Server.cookie(request, "user") {
				Ok(name) if !name.is_empty() => User(name)
				_ => Nobody
			}
		next!(request, { facts: context.facts, user: user })
	},
)
```

Each goes in the `+middleware.roc` of the directory it guards, which runs around every route in it
and below it (D-103):

```roc
# routes/+middleware.roc: every request
middleware = Middlewares.default

# routes/api/+middleware.roc: the whole API
middleware = Middlewares.api_limit

# routes/login/+middleware.roc
middleware = Middlewares.login_limit
```

## API

```roc
Guard.rate_limit({ name, policy, key })                                 # up to 10,000 clients
Guard.rate_limit({ name, policy, key, max_keys: 50_000 })
```

A key says who a request is counted as: `Limit(text)`, or `Unlimited`, not counted. `Guard.ip(trust)`
counts each client's address, `Guard.user(who, trust)` each signed-in user, and someone signed out
by their address, `Guard.route` each method and path, and `Guard.both(a, b)` each pair. `who`
reads `Guard.Who`, `[Nobody, User(Str)]`, from the context, the union packages/posthog,
packages/push and packages/flags take too. An app's own key returns `Unlimited` only where there
is nothing to count by and the route refuses the request anyway (a sign-in post with no address):

```roc
key: |request, _| match Middlewares.address_in(request) { Ok(address) => Limit(address), Err(NoAddress) => Unlimited }
```

| Guard | Does |
|---|---|
| `Guard.security_headers(Security.defaults)` | adds `Content-Security-Policy`, `Strict-Transport-Security` (a year), `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `X-Frame-Options: SAMEORIGIN` and `Cross-Origin-Opener-Policy: same-origin` to every answer; a header the answer sets itself is kept. Under `--dev`, no HSTS, and the CSP only reports |
| `Guard.body_limit(bytes)` | refuses a larger body, 413 |
| `Guard.methods([Get, Post])` | refuses any other method, 405, with `Allow` |
| `Guard.hosts(["example.com", "*.example.com"])` | refuses any other `Host`, 400 |
| `Guard.ips({ allow, deny, trust })` | refuses an address in `deny`, or (when `allow` lists any) one not in `allow`, 403 |
| `Guard.under("/jobs", guard)` | runs `guard` for `/jobs` and the paths under it only (not `/jobsite`), whichever directories their files are in; a route is usually guarded by its directory's `+middleware.roc`, a package's handlers too (D-116) |

## On a phone

The guards are the server's: a phone app's pages ask the same server, so its requests are limited
and checked as a browser's are, counted by the address `trust` finds or the user the context names.
The security headers are for a browser; a phone's views don't read them. The logic modules
(`RateLimit`, `Tally`, `ClientIp`, `Ip`, `Security`, `Checks`) are plain Roc with no platform, so a
page that uses them runs them alike in a browser, on Android and on iOS. The package has no script,
`Browser.call!` or custom element, so there is no native half to write.

`PROPOSALS.md` says what it waits on.
