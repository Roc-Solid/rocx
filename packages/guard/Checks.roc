import pf.Server
import Ip

## Small checks on a request, each deciding whether it may go on or what to refuse it with: its
## method, its `Host`, its body's size, the address it came from.
## The server's middleware (`Guard`) runs them; here they are plain functions of what they look
## at.
##
##     Checks.methods([Get, Post], request.method)                # Err: 405, with `Allow`
##     Checks.hosts(["example.com", "*.example.com"], request.headers)
Checks := [].{

	## What a request is refused with: its status, headers and body (text).
	Refusal : { status : U16, headers : List({ name : Str, value : Str }), body : Str }

	## Allowed when its method is one of `allowed`; else 405, with `Allow`.
	methods : List(Server.Method), Server.Method -> Try({}, Refusal)
	methods = |allowed, method|
		if allowed.contains(method) {
			Ok({})
		} else {
			names = Str.join_with(allowed.map(Server.method_name), ", ")
			Err(refusal(405, [{ name: "allow", value: names }], "${Server.method_name(method)} isn't allowed here: ${names}"))
		}

	## Allowed when its `Host` is one of `allowed`: a name (`example.com`), any subdomain of one
	## (`*.example.com`, not `example.com` itself), with a port only when the pattern has one
	## (`localhost:3000`). Else, or with no `Host`, 400. A server that answers any `Host` can be
	## made to write links and redirects to another site's name (DNS rebinding, poisoned caches).
	hosts : List(Str), List({ name : Str, value : Str }) -> Try({}, Refusal)
	hosts = |allowed, headers|
		match headers.find_first(|each| each.name == "host") {
			Ok(found) =>
				if allowed.any(|pattern| Checks.host_matches(pattern, found.value)) {
					Ok({})
				} else {
					Err(refusal(400, [], "This server doesn't answer for ${found.value}."))
				}
			Err(_) => Err(refusal(400, [], "The request has no Host."))
		}

	## Whether the host `host` (as `Host` sends it: maybe with a port) is what `pattern` names.
	host_matches : Str, Str -> Bool
	host_matches = |pattern, host| {
		wanted = pattern.trim().with_ascii_lowercased()
		given = host.trim().with_ascii_lowercased()
		compared = if (has_port(wanted)) given else without_port(given)
		if wanted.starts_with("*.") {
			suffix = wanted.drop_prefix("*")
			compared.ends_with(suffix) and compared.count_utf8_bytes() > suffix.count_utf8_bytes()
		} else {
			compared == wanted
		}
	}

	## Allowed when its body is at most `max` bytes: as `Content-Length` says, and as it came.
	## Else 413.
	body_size : U64, List({ name : Str, value : Str }), U64 -> Try({}, Refusal)
	body_size = |max, headers, length| {
		said =
			match headers.find_first(|each| each.name == "content-length") {
				Ok(found) => U64.from_str(found.value.trim()) ?? 0
				Err(_) => 0
			}
		if said > max or length > max {
			Err(refusal(413, [], "The request's body is larger than ${max.to_str()} bytes."))
		} else {
			Ok({})
		}
	}

	## Allowed unless its address is in `deny`; and, when `allow` lists any, only if it is in
	## `allow`. An address not known is let through a deny list alone, and refused by an allow
	## list. Refused, 403.
	ips : { allow : List(Ip.Cidr), deny : List(Ip.Cidr) }, Try(Ip, [Unknown]) -> Try({}, Refusal)
	ips = |{ allow, deny }, client| {
		refused = Err(refusal(403, [], "Requests from this address aren't allowed."))
		match client {
			Ok(ip) =>
				if Ip.within_any(ip, deny) {
					refused
				} else if allow.is_empty() or Ip.within_any(ip, allow) {
					Ok({})
				} else {
					refused
				}
			Err(Unknown) => if (allow.is_empty()) Ok({}) else refused
		}
	}
}

refusal : U16, List({ name : Str, value : Str }), Str -> Checks.Refusal
refusal = |status, headers, body| { status, headers: headers.append({ name: "content-type", value: "text/plain; charset=utf-8" }), body }

## Whether a host (as `Host` sends it) has a port: `example.com:8080`, `[::1]:3000`.
has_port : Str -> Bool
has_port = |host|
	if host.starts_with("[") {
		host.contains("]:")
	} else {
		host.contains(":")
	}

without_port : Str -> Str
without_port = |host|
	if host.starts_with("[") {
		match host.split_first("]") {
			Ok({ before, .. }) => "${before}]"
			Err(_) => host
		}
	} else {
		match host.split_first(":") {
			Ok({ before, .. }) => before
			Err(_) => host
		}
	}

## The status a check comes to, for the `expect`s below: 200 when it lets the request on.
status_of : Try({}, Checks.Refusal) -> U16
status_of = |checked|
	match checked {
		Ok({}) => 200
		Err(refused) => refused.status
	}

host_header : Str -> List({ name : Str, value : Str })
host_header = |value| [{ name: "host", value }]

# Methods: any case; refused, 405 with what is allowed.
expect status_of(Checks.methods([Get, Post], Post)) == 200
expect status_of(Checks.methods([Get, Post], Delete)) == 405
expect Checks.methods([Get, Post], Put) == Err({ status: 405, headers: [{ name: "allow", value: "GET, POST" }, { name: "content-type", value: "text/plain; charset=utf-8" }], body: "PUT isn't allowed here: GET, POST" })

# Hosts: a name, with or without a port; subdomains by `*.`, not the name itself; nothing else.
expect status_of(Checks.hosts(["example.com"], host_header("example.com"))) == 200
expect status_of(Checks.hosts(["example.com"], host_header("Example.COM:443"))) == 200
expect status_of(Checks.hosts(["example.com"], host_header("evil.com"))) == 400
expect status_of(Checks.hosts(["example.com"], host_header("example.com.evil.com"))) == 400
expect status_of(Checks.hosts(["*.example.com"], host_header("app.example.com"))) == 200
expect status_of(Checks.hosts(["*.example.com"], host_header("example.com"))) == 400
expect status_of(Checks.hosts(["*.example.com"], host_header("badexample.com"))) == 400
expect status_of(Checks.hosts(["localhost:3000"], host_header("localhost:3000"))) == 200
expect status_of(Checks.hosts(["localhost:3000"], host_header("localhost:4000"))) == 400
expect status_of(Checks.hosts(["[::1]"], host_header("[::1]:3000"))) == 200
expect status_of(Checks.hosts(["example.com"], [])) == 400

# Body size: by what `Content-Length` says, and by what came.
expect status_of(Checks.body_size(10, [{ name: "content-length", value: "10" }], 10)) == 200
expect status_of(Checks.body_size(10, [{ name: "content-length", value: "11" }], 0)) == 413
expect status_of(Checks.body_size(10, [], 11)) == 413

# Addresses: deny wins; an allow list lets in only its own; an unknown address passes a deny list
# alone, not an allow list.
office = Ip.cidrs(["192.0.2.0/24"])

at : Str -> Try(Ip, [Unknown])
at = |text|
	match Ip.parse(text) {
		Ok(ip) => Ok(ip)
		Err(_) => Err(Unknown)
	}
expect status_of(Checks.ips({ allow: office, deny: Ip.cidrs(["192.0.2.66"]) }, at("192.0.2.7"))) == 200
expect status_of(Checks.ips({ allow: office, deny: Ip.cidrs(["192.0.2.66"]) }, at("192.0.2.66"))) == 403
expect status_of(Checks.ips({ allow: office, deny: [] }, at("198.51.100.1"))) == 403
expect status_of(Checks.ips({ allow: [], deny: office }, at("198.51.100.1"))) == 200
expect status_of(Checks.ips({ allow: [], deny: office }, Err(Unknown))) == 200
expect status_of(Checks.ips({ allow: office, deny: [] }, Err(Unknown))) == 403
