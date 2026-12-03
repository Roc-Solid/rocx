## Reactions over HTTP (`rocx test examples/journal`), as readers' browsers send them: counted once
## per reader, taken back, refused when wrong, posted by a plain form, and rate limited by guard.
## Each test reacts to a post of its own, as readers of their own, so the counts and the limits of
## one don't reach another's.
import pf.Http
import pf.Server
import pf.Test
import testing.Dom
import ../Reaction
import ../Generated/Api

Reacting := [].{

	counted_once = Test.define(
		"reactions: counted once per reader, taken back, refused when wrong",
		|| {
			page = Test.visit!("garden-reader", "/en/posts/winter-garden", html)?
			# A page gives the browser a reader cookie.
			cookie = Test.cookies!("garden-reader").find_first(|each| each.name == "reader").map_ok(|each| each.value) ?? ""
			expect cookie.starts_with("r") and cookie.count_utf8_bytes() > 1 and cookie.drop_prefix("r").to_utf8().all(|b| b >= '0' and b <= '9')
			expect Dom.parse(page.text()).contains(Named("region", "Did this one land?"))
			tally = Api.get_posts_lang_slug_reactions({ lang: "en", slug: "winter-garden" })
			toggle = Api.post_posts_lang_slug_reactions({ lang: "en", slug: "winter-garden" })
			before = Test.send!("garden-reader", tally, {})?
			expect before.mine == []

			given = Test.send!("garden-reader", toggle, { kind: Clap, on: Bool.True })?
			expect claps(given) == claps(before) + 1
			expect given.mine == [Clap]
			# Given again: no change. The Polish page counts the same post.
			again = Test.send!("garden-reader", toggle, { kind: Clap, on: Bool.True })?
			expect claps(again) == claps(before) + 1
			polish = Test.send!("garden-reader", Api.get_posts_lang_slug_reactions({ lang: "pl", slug: "winter-garden" }), {})?
			expect claps(polish) == claps(before) + 1
			# Another reader sees the count, but not as theirs.
			_ = Test.visit!("garden-other", "/en/posts/winter-garden", html)?
			seen = Test.send!("garden-other", tally, {})?
			expect claps(seen) == claps(before) + 1
			expect seen.mine == []
			# Taken back.
			taken = Test.send!("garden-reader", toggle, { kind: Clap, on: Bool.False })?
			expect claps(taken) == claps(before)
			expect taken.mine == []

			url = "/api/posts/en/winter-garden/reactions"
			boo = Test.visit!("garden-reader", url, json("{\"kind\":\"boo\",\"on\":true}"))?
			expect boo.status == 400
			maybe = Test.visit!("garden-reader", url, json("{\"kind\":\"Clap\",\"on\":\"maybe\"}"))?
			expect maybe.status == 400
			english_only = Test.visit!("garden-reader", "/api/posts/pl/rain-sounds/reactions", json("{\"kind\":\"Clap\",\"on\":true}"))?
			expect english_only.status == 404
			stranger = Test.visit!("garden-stranger", url, json("{\"kind\":\"Clap\",\"on\":true}"))?
			expect stranger.status == 403
			expect stranger.text().contains("reader cookie")
			Ok({})
		},
	)

	plain_forms = Test.define(
		"reactions without JavaScript: each button is a form that posts and comes back",
		|| {
			post_url = "${Test.url!()}/en/posts/json-by-hand"
			page = Test.visit!("json-reader", "/en/posts/json-by-hand", html)?
			tally = Api.get_posts_lang_slug_reactions({ lang: "en", slug: "json-by-hand" })
			before = Test.send!("json-reader", tally, {})?
			idea = made_me_think(Dom.parse(page.text()))?
			expect idea.attr("aria-pressed") == Ok("false")
			form = [{ name: "accept", value: "text/html,application/xhtml+xml,*/*;q=0.8" }, { name: "content-type", value: "application/x-www-form-urlencoded" }, { name: "referer", value: post_url }]
			posted = Test.visit!("json-reader", "/api/posts/en/json-by-hand/reactions", { method: Post, headers: form, body: Http.plain_text("kind=Idea&on=true"), redirect: Manual })?
			expect posted.status == 303
			location = posted.header("location") ?? ""
			expect location.ends_with("/en/posts/json-by-hand")
			back = Test.visit!("json-reader", location.drop_prefix(Test.url!()), html)?
			pressed = made_me_think(Dom.parse(back.text()))?
			expect pressed.attr("aria-pressed") == Ok("true")
			after = Test.send!("json-reader", tally, {})?
			expect ideas(after) == ideas(before) + 1
			Ok({})
		},
	)

	rate_limited = Test.define(
		"reactions are rate limited by guard: 20 a minute from each reader",
		|| {
			_ = Test.visit!("wheel-reader", "/en/posts/truing-a-wheel", html)?
			url = "/api/posts/en/truing-a-wheel/reactions"
			var $statuses = []
			for i in (0.U64).until(20) {
				on = if (i % 2 == 0) "true" else "false"
				sent = Test.visit!("wheel-reader", url, json("{\"kind\":\"Smile\",\"on\":${on}}"))?
				$statuses = $statuses.append(sent.status)
			}
			statuses = $statuses
			expect statuses == List.repeat(200, 20)
			limited = Test.visit!("wheel-reader", url, json("{\"kind\":\"Smile\",\"on\":true}"))?
			expect limited.status == 429
			wait = U64.from_str(limited.header("retry-after") ?? "") ?? 0
			expect wait > 0
			expect limited.header("ratelimit-policy") == Ok("20;w=60")
			# Reading isn't limited, and another reader has a limit of their own.
			read = Test.visit!("wheel-reader", url, { headers: [{ name: "accept", value: "application/json" }] })?
			expect read.status == 200
			_ = Test.visit!("wheel-other", "/en/posts/truing-a-wheel", html)?
			other = Test.visit!("wheel-other", url, json("{\"kind\":\"Smile\",\"on\":true}"))?
			expect other.status == 200
			# Without the cookie, guard counts the connection's address (`request.peer`): each is refused
			# (403) until the limit is reached, and then 429.
			var $strangers = []
			for i in (0.U64).until(21) {
				if !$strangers.contains(429) {
					sent = Test.visit!("wheel-stranger-${i.to_str()}", url, json("{\"kind\":\"Smile\",\"on\":true}"))?
					$strangers = $strangers.append(sent.status)
				}
			}
			strangers = $strangers
			expect strangers.last() == Ok(429)
			expect strangers.drop_last(1).all(|status| status == 403)
			Ok({})
		},
	)
}

## A page, as a browser asks for one.
html : Http.Init
html = { headers: [{ name: "accept", value: "text/html" }] }

## JSON sent to an endpoint, as a page's script sends it.
json : Str -> Http.Init
json = |body| { method: Post, headers: [{ name: "content-type", value: "application/json" }, { name: "accept", value: "application/json" }], body: Http.plain_text(body) }

## The post's claps.
claps : Reaction.Tally -> I64
claps = |tally| count(tally, Clap)

## The post's ideas.
ideas : Reaction.Tally -> I64
ideas = |tally| count(tally, Idea)

count : Reaction.Tally, Reaction.Kind -> I64
count = |tally, kind| tally.counts.find_first(|each| each.kind == kind).map_ok(|each| each.count) ?? 0

## The "Made me think" button: its name has the count beside it.
made_me_think : Dom -> Try(Dom, [NotFound(Str)])
made_me_think = |dom| dom.all(Role("button")).find_first(|button| button.text().contains("Made me think") or (button.attr("aria-label") ?? "").contains("Made me think")).map_err(|_| NotFound("a button named Made me think"))
