import pf.Middleware
import pf.Server
import pf.Endpoint
import pf.Time
import pf.Env
import pf.Log
import Checks
import ClientIp
import Ip
import RateLimit
import Security
import Kept

## Guards, as middleware: each runs around a request, and lets it on or refuses it. Name them in
## routes/+middleware.roc (every request) or in a directory's `+middleware.roc` (the routes in it
## and below it, D-103):
##
##     # Middlewares.roc
##     default = Guard.security_headers(Security.defaults)
##         .then(Guard.body_limit(1_000_000))
##
##     login_limit = Guard.rate_limit({ name: "login", policy: RateLimit.per_minute(5), key: Guard.ip(Hops(1)) })
##
##     # routes/login/+middleware.roc
##     middleware = Middlewares.login_limit
##
## Every guard hands on the context it was given, unchanged (`Middleware(c, c)`), so they go
## anywhere in a chain.
Guard := [].{

	## Who is asking, as the app knows them: `User(id)`, the app's id for someone signed in, or
	## `Nobody`. The same union packages/posthog, packages/push and packages/flags take, so one
	## function of the context serves them all (`|context| context.member.map_ok(|m| m.id)`, say).
	Who : [Nobody, User(Str)]

	## Who a rate limit counts a request as, from the request and the context its middleware so far
	## handed on: `Limit(key)`, counted with every request whose key is the same, or `Unlimited`, not
	## counted at all. Say `Unlimited` only where there is nothing to count by and the route refuses
	## such a request anyway (a sign-in post with no address, counted by its address): it is never a
	## fallback a client can pick to go around the limit.
	Key(c) : Server.Request, c -> [Limit(Str), Unlimited]

	## A rate limit: `name` keeps its count apart from other limits' (`"login"`, `"api"`); `policy` is
	## how many it allows (`RateLimit.per_minute(5)`); `key` says who is counted (`Guard.ip`,
	## `Guard.user`, or the app's own); and it keeps up to `max_keys` clients (10,000), past which the
	## one seen longest ago is forgotten (and starts again), those whose limit is back to whole first.
	LimitOptions(c) := { name : Str, policy : RateLimit, key : Key(c), max_keys : U64 ?? 10_000 }

	## Refuses a client past its limit with a 429 (`Retry-After`, `RateLimit-*`), and tells an allowed
	## one where it stands (`RateLimit-*`). A browser's form posted without the runtime is refused as
	## an endpoint refuses one: back to its page, with a flash of the 429 and when to try again, and
	## what was typed (`Endpoint.posted_by`, `Server.flash_back!`). A request its key says is
	## `Unlimited` goes on, uncounted. When the count can't be reached, the request goes on, and the
	## log says why.
	##
	##     Guard.rate_limit({ name: "login", policy: RateLimit.per_minute(5), key: Guard.ip(Hops(1)) })
	rate_limit : LimitOptions(c) -> Middleware(c, c)
	rate_limit = |options| {
		name = options.name
		policy = options.policy
		key = options.key
		max_keys = options.max_keys
		Middleware.make(
			|request, context, next!|
				match key(request, context) {
					Unlimited => next!(request, context)
					Limit(who) =>
						match Kept.hit!(name, policy, who, Time.now_millis!({}), max_keys) {
							Ok(decision) =>
								if decision.allowed {
									answer = next!(request, context)
									{ ..answer, headers: answer.headers.concat(RateLimit.headers(policy, decision)) }
								} else {
									Log.info!("guard: rate limited", { limit: name, path: request.path, retry_after_ms: decision.retry_after_ms })
									match Endpoint.posted_by(request) {
										PlainForm => Server.flash_back!(request, { url: request.path, input: Server.text_of(request), status: 429, body: RateLimit.explain(decision) })
										_ => Server.response({ status: 429, type: "text/plain; charset=utf-8", headers: RateLimit.headers(policy, decision), body: Text(RateLimit.explain(decision)) })
									}
								}
							Err(KeptErr(why)) => {
								Log.warn!("guard: rate limit not checked; let through", { limit: name, error: why })
								next!(request, context)
							}
						}
				},
		)
	}

	## The client's address, as `trust` says to find it (`ClientIp`): an IPv6 one by its /64.
	## `unknown` when it can't be told (no connection's address, or what is trusted to say isn't an
	## address: an `X-Forwarded-For` a client wrote, behind fewer proxies than `Hops` says), one count
	## for every such client, so a header that isn't an address doesn't make a client unlimited.
	ip : ClientIp.Trust -> Key(c)
	ip = |trust|
		|request, _context|
			match ClientIp.of(trust, peer(request), request.headers) {
				Ok(found) => Limit(Ip.key(found))
				Err(Unknown) => Limit("unknown")
			}

	## The signed-in user, as `who` reads them from the context (`|context| User(context.member.id)`),
	## each counted apart; `Nobody` is counted by their address, as `ip` finds it with `trust`.
	user : (c -> Who), ClientIp.Trust -> Key(c)
	user = |who, trust|
		|request, context|
			match who(context) {
				User(id) => Limit("user:${id}")
				Nobody =>
					match (Guard.ip(trust))(request, context) {
						Limit(address) => Limit("ip:${address}")
						Unlimited => Unlimited
					}
			}

	## Each method and path counted apart: with another key, `Guard.both(Guard.ip(trust),
	## Guard.route)`, each client's count on each route.
	route : Key(c)
	route = |request, _context| Limit("${Server.method_name(request.method)} ${request.path}")

	## Both keys: counted apart for each pair; `Unlimited` when either is.
	both : Key(c), Key(c) -> Key(c)
	both = |first, second|
		|request, context|
			match (first(request, context), second(request, context)) {
				(Limit(a), Limit(b)) => Limit("${a}|${b}")
				_ => Unlimited
			}

	## `middleware` for requests whose path is `prefix` or under it (`"/jobs"`: `/jobs`, `/jobs/x`,
	## not `/jobsite`); others pass by it, in a middleware that runs for more than those paths
	## (routes/+middleware.roc). A route is better guarded by its directory's `+middleware.roc`, which
	## every URL has (D-116: a package's handlers are the app's route files too).
	under : Str, Middleware(c, c) -> Middleware(c, c)
	under = |prefix, middleware| {
		trimmed = prefix.drop_suffix("/")
		Middleware.when(|request, _| request.path == trimmed or request.path.starts_with("${trimmed}/"), middleware)
	}

	## Every answer with the headers `config` says (`Security.defaults`), but those it sets itself.
	## Under `--dev`, no HSTS, and the CSP only reports (`Security.headers`).
	security_headers : Security.Config -> Middleware(c, c)
	security_headers = |config|
		Middleware.make(
			|request, context, next!| {
				answer = next!(request, context)
				{ ..answer, headers: Security.added(answer.headers, Security.headers(config, { dev: Env.dev!({}) })) }
			},
		)

	## A body larger than `max` bytes refused, 413. (The server refuses one past 16 MiB, or its
	## `--max-body`, before the app sees it.)
	body_limit : U64 -> Middleware(c, c)
	body_limit = |max| checked(|request, _| Checks.body_size(max, request.headers, request.body.len()))

	## Only these methods; any other refused, 405, with `Allow`.
	methods : List(Server.Method) -> Middleware(c, c)
	methods = |allowed| checked(|request, _| Checks.methods(allowed, request.method))

	## Only requests for these hosts (`example.com`, `*.example.com`, `localhost:3000`); any other
	## `Host` refused, 400.
	hosts : List(Str) -> Middleware(c, c)
	hosts = |allowed| checked(|request, _| Checks.hosts(allowed, request.headers))

	## Requests from addresses in `deny` refused, 403; and, if `allow` lists any, from addresses
	## not in it. `Ip.cidrs` reads the lists; `trust` says how to find the client's address.
	ips : { allow : List(Ip.Cidr), deny : List(Ip.Cidr), trust : ClientIp.Trust } -> Middleware(c, c)
	ips = |{ allow, deny, trust }| checked(|request, _| Checks.ips({ allow, deny }, ClientIp.of(trust, peer(request), request.headers)))
}

## A guard from a check: on when it passes, its refusal when it doesn't.
checked : (Server.Request, c -> Try({}, Checks.Refusal)) -> Middleware(c, c)
checked = |check|
	Middleware.make(
		|request, context, next!|
			match check(request, context) {
				Ok({}) => next!(request, context)
				Err(refused) => answered(refused)
			},
	)

answered : Checks.Refusal -> Server.Response
answered = |refused| Server.response({ status: refused.status, headers: refused.headers, body: Text(refused.body) })

## The address the connection came from (`Server.Request`'s `peer`, D-041): the client's, or the
## proxy's in front of the server, which `Hops` and `Proxies` look past. `""` only for a request
## made by hand.
peer : Server.Request -> Str
peer = |request| request.peer
