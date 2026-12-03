## packages/guard's example app over HTTP (`rocx test packages/guard/example`): the package's
## middleware, imported (`guard.Guard`), its state in the server's memory (`Kv`, D-043). A limit
## counts each client by its address and refuses the sixth try in a minute (a plain form back to its
## page, with a flash).
import pf.Http
import pf.Server
import pf.Test

Limits := [].{

	sixth_try_refused = Test.define(
		"a limit counts each client by its address: the sixth try in a minute is refused, with when to try again",
		|| {
			json : Http.Init
			json = { method: Post, headers: [{ name: "content-type", value: "application/json" }, { name: "accept", value: "application/json" }], body: Http.plain_text("{}") }
			var $statuses = []
			for _ in [1, 2, 3, 4, 5, 6] {
				tried = Test.visit!("api", "/login", json)?
				$statuses = $statuses.append(tried.status)
			}
			statuses = $statuses
			expect statuses == [200, 200, 200, 200, 200, 429]
			refused = Test.visit!("api", "/login", json)?
			expect refused.status == 429
			wait = U64.from_str(refused.header("retry-after") ?? "") ?? 0
			expect wait > 0
			expect refused.header("ratelimit-policy") == Ok("5;w=60")
			# A browser's form posted without the runtime goes back to its page, as any refusal does: a
			# 303 and a flash of the 429 and when to try again, not a page of text.
			_ = Test.visit!("browser", "/", {})?
			form = [{ name: "accept", value: "text/html" }, { name: "content-type", value: "application/x-www-form-urlencoded" }, { name: "referer", value: "${Test.url!()}/" }]
			plain = Test.visit!("browser", "/login", { method: Post, headers: form, body: Http.plain_text(""), redirect: Manual })?
			expect plain.status == 303
			expect plain.header("location") == Ok("/")
			expect plain.header("retry-after") == Err(Missing)
			# What the flash holds, as the server says it under --dev (`x-rocx-flash`).
			told = Server.decode_segment(plain.header("x-rocx-flash") ?? "")
			expect told.contains("\"url\":\"/login\"")
			expect told.contains("\"status\":429")
			expect told.contains("Too many requests: try again in ")
			Ok({})
		},
	)

	unknown_address_shares_a_count = Test.define(
		"a client whose address can't be told (an X-Forwarded-For that isn't one, with no proxy in front) isn't let off: every such client shares one count",
		|| {
			var $statuses = []
			for i in [0, 1, 2, 3, 4, 5] {
				headers = [{ name: "content-type", value: "application/json" }, { name: "accept", value: "application/json" }, { name: "x-forwarded-for", value: "not-an-address-${i.to_str()}" }]
				tried = Test.visit!("client-${i.to_str()}", "/login", { method: Post, headers, body: Http.plain_text("{}") })?
				$statuses = $statuses.append(tried.status)
			}
			statuses = $statuses
			expect statuses == [200, 200, 200, 200, 200, 429]
			Ok({})
		},
	)
}
