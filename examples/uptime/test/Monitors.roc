## The app over HTTP (`rocx test examples/uptime`), as a browser and as other programs ask it: the
## status page and its JSON, monitors' and incidents' pages, subscribing, and, through
## packages/jobs, a monitor driven up, down and up again: checks stored, an incident opened after
## three failures and closed on recovery, the alert mails, the admin's actions, and the nightly
## roll-up. The tests share one database, in this order. What needs `ADMIN_PASSWORD` (the
## password's sign-in and its limit), a collector for the metrics and spans, or a restart stays in
## test/http.test.mjs.
import pf.Db
import pf.Test
import pf.Time
import jobs.Job
import testing.Dom
import ../Generated/Api
import ../Jobs
import Watching

Monitors := [].{

	status_page = Test.define(
		"the status page: the banner, each monitor by group with its uptime and 90 days, and the past incident",
		|| {
			Watching.pause_example!()?
			page = Watching.page!("reader", "/")?
			expect page.status == 200
			dom = Dom.parse(page.text())
			banner = dom.text_of(Role("status")).map_err(|missing| Page(missing))?
			expect !banner.is_empty()
			expect level(dom, "h1", "All systems operational")
			expect ["Platform", "Websites"].all(|group| level(dom, "h2", group))
			expect ["Status page", "Payments API", "example.com"].all(|monitor| dom.count(Named("link", monitor)) == 1)
			expect level(dom, "h2", "Past incidents")
			expect dom.count(Named("link", "Payments API is down")) == 1
			expect dom.roles().count_if(|each| each.role == "img" and each.name.starts_with("The last 90 days: ")) == 3
			expect dom.count(Label("Get an email when an incident opens or closes")) == 1

			# The same as JSON, for programs: the seeded history gives every monitor 90 days.
			found = Watching.monitor_named!("Payments API")?
			expect found.overview.groups.map(|group| group.name) == ["Platform", "Websites"]
			expect found.monitor.days.len() == 90
			expect found.monitor.trend.len() == 24
			expect is_nineties(found.monitor.uptime_90d)
			past = found.overview.incidents.first()?
			expect past.title == "Payments API is down"
			expect past.updates.map(|update| update.state) == ["resolved", "monitoring", "identified", "investigating"]
			paused = Watching.monitor_named!("example.com")?
			expect paused.monitor.state == "paused"
			Ok({})
		},
	)

	own_monitors = Test.define(
		"the app's own monitors check /health and /demo/flaky, and the flaky one breaks on purpose",
		|| {
			health = Api.get_health({}).send!({})?
			expect health == { ok: Bool.True, database: "up" }
			ids : List({ id : I64 })
			ids = Db.all!("select id from monitors where url like '/%' and group_name <> 'Tests' order by id", [])?
			for each in ids {
				Watching.check!(each.id)?
			}
			stored : List({ url : Str, up : Bool, status : Db.Nullable(I64) })
			stored = Db.all!("select m.url, c.up, c.status from checks c join monitors m on m.id = c.monitor_id where m.url like '/%' and c.at > $1 order by c.id", [Int(Time.now_millis!() - 60_000)])?
			expect stored.any(|row| row.url == "/health" and row.up and row.status == Some(200))

			person = Watching.admin!("admin")?
			broken = Test.send!(person, Api.post_admin_demo({}), { broken: "yes" })
			expect broken.is_ok()
			flaky = Test.fetch!("/demo/flaky", {})?
			expect flaky.status == 503
			mended = Test.send!(person, Api.post_admin_demo({}), { broken: "no" })
			expect mended.is_ok()
			# About one answer in 250 fails anyway, on purpose: one of three passes.
			var $answers = []
			for _ in [1, 2, 3] {
				answer = Test.fetch!("/demo/flaky", {})?
				$answers = $answers.append(answer.status)
			}
			answers = $answers
			expect answers.contains(200)
			Ok({})
		},
	)

	monitor_page = Test.define(
		"a monitor's page and its JSON; a 404 for one that isn't there",
		|| {
			flaky : { id : I64 }
			flaky = Db.one!("select id from monitors where url = '/demo/flaky'", [])?
			page = Watching.page!("reader", "/monitors/${flaky.id.to_str()}")?
			expect page.status == 200
			dom = Dom.parse(page.text())
			expect level(dom, "h1", "Payments API")
			expect ["Response time, last 24 hours", "Failed checks, last 7 days", "90 days", "Last checks", "Incidents, last 90 days"].all(|heading| level(dom, "h2", heading))
			expect dom.roles().count_if(|each| each.role == "img" and each.name.starts_with("Average response time")) == 1
			expect dom.count(Role("table")) == 1

			detail = Api.get_monitors_id({ id: flaky.id }).send!({})?
			expect detail.latency.len() == 48
			expect detail.failures.len() == 7
			expect detail.failures.all(|row| row.len() == 24)
			expect !detail.checks.is_empty()
			expect detail.incidents.len() == 1
			expect detail.interval_s == 30

			var $statuses = []
			for path in ["/monitors/9999", "/incidents/9999", "/no/such/page", "/monitors/payments"] {
				answer = Watching.page!("reader", path)?
				$statuses = $statuses.append(answer.status)
			}
			# An id that isn't a number is no route at all (D-092: the params are { id : I64 }): 404 for the
			# page, the JSON and the admin's posts alike, before a handler or a middleware runs.
			for path in ["/monitors/1.5", "/incidents/x"] {
				answer = Watching.read!("reader", path)?
				$statuses = $statuses.append(answer.status)
			}
			pause = Watching.submit!("reader", "/api/admin/monitors/x/pause", [("paused", "true")])?
			statuses = $statuses.append(pause.status)
			expect statuses == [404, 404, 404, 404, 404, 404, 404]
			Ok({})
		},
	)

	subscribing = Test.define(
		"subscribing: a plain form, the runtime's, a wrong address, and the unsubscribe link",
		|| {
			_ = Watching.page!("grace", "/")?
			posted = Watching.post!("grace", "/api/subscribe", [("email", "grace@example.com")], "/")?
			expect posted.status == 303
			expect Watching.flash(posted).status == 200
			back = Test.visit!("grace", posted.header("location") ?? "/", { headers: [{ name: "accept", value: "text/html" }] })?
			expect Dom.parse(back.text()).contains(Text("Subscribed: grace@example.com hears about incidents as they open and close."))

			again = Watching.submit!("grace", "/api/subscribe", [("email", "GRACE@example.com")])?
			expect again.status == 200
			wrong = Watching.submit!("grace", "/api/subscribe", [("email", "grace")])?
			expect wrong.status == 400
			expect wrong.text().contains("doesn't look like an email address")
			counted : { count : I64 }
			counted = Db.one!("select count(*) as count from subscribers where lower(email) = 'grace@example.com'", [])?
			expect counted.count == 1

			row : { token : Str }
			row = Db.one!("select token from subscribers where email = 'grace@example.com'", [])?
			page = Watching.page!("grace", "/unsubscribe?token=${row.token}")?
			expect Dom.parse(page.text()).contains(Named("button", "Unsubscribe"))
			gone = Watching.submit!("grace", "/api/unsubscribe", [("token", row.token)])?
			expect gone.status == 200
			expect gone.text() == "\"grace@example.com\""
			twice = Watching.submit!("grace", "/api/unsubscribe", [("token", row.token)])?
			expect twice.status == 400
			Ok({})
		},
	)
	an_incident = Test.define(
		"up, down three times, up: checks stored, an incident opened and closed, mailed, and the status page says so",
		|| {
			_ = Api.post_subscribe({}).send!({ email: "ada@example.com" })?
			id = Watching.watch!("Acme Widgets", 3)?
			mailed = Watching.last_mail!()?

			Watching.check!(id)?
			first = Watching.monitor_named!("Acme Widgets")?
			expect first.monitor.state == "operational"

			Watching.answers!(id, Down)?
			Watching.check!(id)?
			Watching.check!(id)?
			# Two failures: not an incident yet.
			failing = Watching.monitor_named!("Acme Widgets")?
			expect failing.monitor.state == "degraded"
			expect failing.overview.banner.level == Degraded
			Watching.check!(id)?

			down = Watching.monitor_named!("Acme Widgets")?
			expect down.monitor.state == "outage"
			expect down.overview.banner.title == "Partial outage"
			open = down.overview.incidents.find_first(|incident| incident.open)?
			expect open.title == "Acme Widgets is down"
			said = open.updates.first()?
			expect said.body == "Acme Widgets failed 3 checks in a row (expected 200, got 404)."
			opened = Watching.mail_for!({ to: "ada@example.com", subject: "[Status] Acme Widgets is down", after: mailed })?
			# Its link is where the app is (`Env.public_url!`): where the server listens, under `rocx test`.
			link = "${Test.url!()}/incidents/${open.id.to_str()}"
			expect opened.text.contains(link)
			expect opened.text.contains("unsubscribe?token=")
			_ = Watching.mail_for!({ to: "oncall@example.com", subject: "[Status] Acme Widgets is down", after: mailed })?
			page = Watching.page!("reader", "/")?
			dom = Dom.parse(page.text())
			expect level(dom, "h2", "Happening now")
			expect level(dom, "h1", "Partial outage")

			# A fourth failure changes nothing: one incident, one alert each.
			Watching.check!(id)?
			incidents : { n : I64 }
			incidents = Db.one!("select count(*) as n from incidents where monitor_id = $1", [Int(id)])?
			expect incidents.n == 1

			Watching.answers!(id, Up)?
			Watching.check!(id)?
			up = Watching.monitor_named!("Acme Widgets")?
			expect up.monitor.state == "operational"
			closed = up.overview.incidents.find_first(|incident| incident.id == open.id)?
			expect !closed.open
			last = closed.updates.first()?
			expect last.body.starts_with("Acme Widgets answers again (200 in ") and last.body.ends_with(" ms) after 1 minute.")
			resolved = Watching.mail_for!({ to: "ada@example.com", subject: "[Status] Resolved: Acme Widgets is back", after: mailed })?
			expect resolved.html.contains("Acme Widgets is back")
			all = Watching.mail!()?
			alerts = all.keep_if(|mail| mail.id > mailed and mail.to == "ada@example.com")
			expect alerts.len() == 2

			stored : List({ status : Db.Nullable(I64), error : Str })
			stored = Db.all!("select status, error from checks where monitor_id = $1 order by id", [Int(id)])?
			expect stored.map(|row| row.status) == [Some(200), Some(404), Some(404), Some(404), Some(404), Some(200)]
			expect stored.get(1).map_ok(|row| row.error) == Ok("expected 200, got 404")
			jobs : List({ state : Str })
			jobs = Db.all!("select state from rocx_jobs where kind = 'check' and input = $1", [Text(Json.to_str({ monitor: id }))])?
			expect jobs.len() == 6 and jobs.all(|job| job.state == "done")
			Ok({})
		},
	)

	an_admins_update = Test.define(
		"an admin's update on an incident, and a resolved one that closes it and mails",
		|| {
			id = Watching.watch!("Acme Search", 1)?
			Watching.answers!(id, Down)?
			Watching.check!(id)?
			Watching.answers!(id, Up)?
			row : { id : I64 }
			row = Db.one!("select id from incidents where monitor_id = $1 and closed_at is null", [Int(id)])?
			incident = row.id
			path = "/api/admin/incidents/${incident.to_str()}"
			person = Watching.admin!("admin")?
			said = Watching.submit!(person, path, [("state", "identified"), ("body", "The search index is rebuilding.")])?
			expect said.status == 200
			refused = Watching.submit!(person, path, [("state", "fixed"), ("body", "?")])?
			expect refused.status == 400
			read = Api.get_incidents_id({ id: incident }).send!({})?
			expect read.updates.map(|update| (update.state, update.author)) == [("identified", "Status team"), ("investigating", "Status")]

			mailed = Watching.last_mail!()?
			closing = Watching.submit!(person, path, [("state", "resolved"), ("body", "The index is back.")])?
			expect closing.status == 200
			after = Api.get_incidents_id({ id: incident }).send!({})?
			expect !after.open
			Watching.settle!()?
			_ = Watching.mail_for!({ to: "oncall@example.com", subject: "[Status] Resolved: Acme Search is back", after: mailed })?
			again = Watching.submit!(person, path, [("state", "monitoring"), ("body", "Again?")])?
			expect again.status == 409
			stranger = Watching.submit!("stranger", path, [("state", "monitoring"), ("body", "Me too")])?
			expect stranger.status == 401
			Ok({})
		},
	)

	check_now_and_pause = Test.define(
		"the admin's Check now and Pause",
		|| {
			id = Watching.watch!("Acme Docs", 3)?
			person = Watching.admin!("admin")?
			at = |rest| "/api/admin/monitors/${id.to_str()}${rest}"
			checked = Watching.submit!(person, at("/check"), [])?
			expect checked.status == 200
			Watching.settle!()?
			count! = || {
				counted : { n : I64 }
				counted = Db.one!("select count(*) as n from checks where monitor_id = $1", [Int(id)])?
				Ok(counted.n)
			}
			before = count!()?
			expect before == 1

			# The form says what the row showed: sent again, or from a page that was behind, it changes
			# nothing.
			paused = Watching.submit!(person, at("/pause"), [("paused", "true")])?
			expect paused.text() == "\"Paused.\""
			twice = Watching.submit!(person, at("/pause"), [("paused", "true")])?
			expect twice.text() == "\"Paused.\""
			state = Watching.monitor_named!("Acme Docs")?
			expect state.monitor.state == "paused"
			Watching.check!(id)?
			# A paused monitor's check does nothing.
			after = count!()?
			expect after == 1
			running = Watching.submit!(person, at("/pause"), [("paused", "false")])?
			expect running.text() == "\"Running again.\""
			stranger = Watching.submit!("stranger", at("/pause"), [("paused", "true")])?
			expect stranger.status == 401

			# A monitor deleted meanwhile: both say so.
			gone = Watching.submit!(person, "/api/admin/monitors/9999/check", [])?
			expect gone.status == 404
			missing = Watching.submit!(person, "/api/admin/monitors/9999/pause", [("paused", "true")])?
			expect missing.status == 404
			Ok({})
		},
	)

	nightly = Test.define(
		"the nightly roll-up: past days into `daily`, checks older than a week deleted, today's kept",
		|| {
			id = Watching.watch!("Acme Archive", 3)?
			now = Time.now_millis!()
			day = 24 * 60 * 60 * 1000
			_ = Db.run!("insert into checks (monitor_id, at, up, status, latency_ms) values ($1, $2, true, 200, 100), ($1, $2, false, 500, 300), ($1, $3, true, 200, 50), ($1, $4, true, 200, 70)", [Int(id), Int(now - 9 * day), Int(now - 2 * day), Int(now)])?
			Job.enqueue!(Jobs.nightly, {}, {})?
			Watching.settle!()?
			ran : List({ state : Str })
			ran = Db.all!("select state from rocx_jobs where kind = 'nightly'", [])?
			expect ran.any(|job| job.state == "done")
			# Days back from today (UTC), as julianday counts them.
			days : List({ ago : I64, checks : I64, up : I64, latency : I64 })
			days = Db.all!("select cast(julianday(date('now')) - julianday(day) as integer) as ago, checks, up, latency_ms_sum as latency from daily where monitor_id = $1 order by day", [Int(id)])?
			expect days == [{ ago: 9, checks: 2, up: 1, latency: 400 }, { ago: 2, checks: 1, up: 1, latency: 50 }]
			kept : List({ ago : I64 })
			kept = Db.all!("select cast(julianday(date('now')) - julianday(date(at / 1000, 'unixepoch')) as integer) as ago from checks where monitor_id = $1 order by at", [Int(id)])?
			expect kept.map(|row| row.ago) == [2, 0]

			# Run again, it changes nothing.
			Job.enqueue!(Jobs.nightly, {}, {})?
			Watching.settle!()?
			rows : { n : I64 }
			rows = Db.one!("select count(*) as n from daily where monitor_id = $1", [Int(id)])?
			expect rows.n == 2
			found = Watching.monitor_named!("Acme Archive")?
			expect found.monitor.uptime_90d == "75.00%"
			expect found.monitor.uptime_7d == "100%"
			Ok({})
		},
	)

	unshowable = Test.define(
		"a monitor's or an incident's page that can't be shown: a 404 for one that isn't there, a 500 for one whose data can't be read (monitor 404 among them)",
		|| {
			absent = Watching.page!("reader", "/monitors/9999")?
			expect absent.status == 404
			expect level(Dom.parse(absent.text()), "h1", "There's no monitor here")
			gone = Watching.page!("reader", "/incidents/9999")?
			expect gone.status == 404
			expect level(Dom.parse(gone.text()), "h1", "There's no incident here")
			# Monitor 404, with a check its row can't be read from (text where a number goes): its read is
			# refused with a 500, whose path has a "404" in it, and the page is a 500 all the same: only a
			# `Refused` whose status is 404 is a monitor that isn't there (`Ui/Missing.rocx`).
			_ = Db.run!("insert into monitors (id, name, url, interval_s, group_name, next_check_at) values (404, 'Acme Broken', '/nowhere', 3600, 'Tests', $1)", [Int(Time.now_millis!() + 24 * 60 * 60 * 1000)])?
			_ = Db.run!("insert into checks (monitor_id, up, status, latency_ms) values (404, true, 200, $1)", [Text("slow")])?
			read = Watching.read!("reader", "/api/monitors/404")
			broken = Watching.page!("reader", "/monitors/404")
			_ = Db.run!("delete from checks where monitor_id = 404", [])?
			_ = Db.run!("delete from monitors where id = 404", [])?
			refused = read?
			expect refused.status == 500
			page = broken?
			expect page.status == 500
			expect level(Dom.parse(page.text()), "h1", "This monitor couldn't be shown")
			Ok({})
		},
	)

	no_address = Test.define(
		"a monitor that can't be connected to: the public JSON and the alert mail say so without its address",
		|| {
			id = Watching.watch!("Acme Intranet", 1)?
			# Port 1, where nothing listens: the connection is refused.
			_ = Db.run!("update monitors set url = 'http://127.0.0.1:1/internal' where id = $1", [Int(id)])?
			mailed = Watching.last_mail!()?
			Watching.check!(id)?
			detail = Api.get_monitors_id({ id: id }).send!({})
			alert = Watching.mail_for!({ to: "oncall@example.com", subject: "[Status] Acme Intranet is down", after: mailed })
			# Its open incident gone before the test can fail: other tests read the banner.
			_ = Db.run!("delete from monitors where id = $1", [Int(id)])?

			found = detail?
			expect found.checks.map(|check| check.error) == ["no connection"]
			said = found.incidents.join_map(|incident| incident.updates).map(|update| update.body)
			expect said.len() == 1 and said.all(|body| body.contains("(no connection)"))
			mail = alert?
			expect mail.text.contains("(no connection)") and mail.html.contains("(no connection)")
			Ok({})
		},
	)
}

## Whether `dom` has one heading named `name`, and it is a `tag` (`h1`, `h2`).
level : Dom, Str, Str -> Bool
level = |dom, tag, name| dom.all(Named("heading", name)).map(|heading| heading.tag()) == [tag]

## Whether `text` is an uptime in the nineties, as `98.76%`.
is_nineties : Str -> Bool
is_nineties = |text| {
	bytes = text.to_utf8()
	digit = |byte| byte >= '0' and byte <= '9'
	bytes.len() == 6 and bytes.first() == Ok('9') and bytes.fold_with_index(Bool.True, |ok, byte, i| ok and (if (i == 2) byte == '.' else if (i == 5) byte == '%' else digit(byte)))
}

expect is_nineties("98.76%")
expect !is_nineties("100%") and !is_nineties("89.00%") and !is_nineties("99.9%")
