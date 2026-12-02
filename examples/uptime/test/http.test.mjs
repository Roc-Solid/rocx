// The app over HTTP, as a browser and as other programs ask it, against a SQLite file of its own:
// the status page and its JSON, monitors' and incidents' pages, subscribing, the admin's sign-in
// and actions, and, through packages/jobs, a fake target driven up, down and up again: checks
// stored, an incident opened after three failures and closed on recovery, the alert mails, the
// nightly roll-up, and the metrics a collector gets. No database server is needed.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { admin, build, check, fakeTarget, password, start, watch } from "./uptime.mjs";

let target;
let running;
let app;
let db;

/** A day, in milliseconds: a moment is milliseconds since the epoch in the tables. */
const day = 24 * 60 * 60 * 1000;

before(async () => {
	target = await fakeTarget();
	running = await start(await build(), target);
	({ app, db } = running);
});

after(async () => {
	await running?.stop();
	await target?.close();
});

/** The monitor called `name` on the status page's JSON, and the JSON. */
async function monitorNamed(name) {
	const overview = await app.client().read("/api");
	const monitor = overview.groups.flatMap((group) => group.monitors).find((each) => each.name === name);
	return { overview, monitor };
}

test("the status page: the banner, each monitor by group with its uptime and 90 days, and the past incident", async () => {
	const page = await app.client().get("/");
	assert.equal(page.status, 200);
	const { dom } = page;
	assert.match(dom.getByRole("status", { name: "" }).text ?? "", /./);
	dom.getByRole("heading", { level: 1, name: "All systems operational" });
	for (const group of ["Platform", "Websites"]) dom.getByRole("heading", { level: 2, name: group });
	for (const monitor of ["Status page", "Payments API", "example.com"]) dom.getByRole("link", { name: monitor });
	dom.getByRole("heading", { level: 2, name: "Past incidents" });
	dom.getByRole("link", { name: "Payments API is down" });
	assert.equal(dom.getAllByRole("img", { name: /^The last 90 days: / }).length, 3);
	dom.getByLabelText("Get an email when an incident opens or closes");

	// The same as JSON, for programs: the seeded history gives every monitor 90 days.
	const { overview, monitor } = await monitorNamed("Payments API");
	assert.deepEqual(overview.groups.map((group) => group.name), ["Platform", "Websites"]);
	assert.equal(monitor.days.length, 90);
	assert.equal(monitor.trend.length, 24);
	assert.match(monitor.uptime_90d, /^9\d\.\d\d%$/);
	assert.equal(overview.incidents[0].title, "Payments API is down");
	assert.deepEqual(overview.incidents[0].updates.map((update) => update.state), ["resolved", "monitoring", "identified", "investigating"]);
	const paused = (await monitorNamed("example.com")).monitor;
	assert.equal(paused.state, "paused");
});

test("the app's own monitors check /health and /demo/flaky, and the flaky one breaks on purpose", async () => {
	assert.deepEqual(await app.client().read("/health"), { ok: true, database: "up" });
	const ids = await db.sql`select id, url from monitors where url like '/%' order by id`;
	for (const { id } of ids) await check(db, Number(id));
	const stored = await db.sql`select m.url, c.up, c.status from checks c join monitors m on m.id = c.monitor_id where m.url like '/%' and c.at > ${Date.now() - 60_000} order by c.id`;
	// SQLite keeps a boolean as 1 or 0, which is what node:sqlite reads (Db reads `up` as a Bool).
	assert.ok(stored.some((row) => row.url === "/health" && row.up === 1 && row.status === 200), JSON.stringify(stored));

	const person = await admin(app);
	assert.equal((await person.json("/api/admin/demo", { broken: "yes" })).status, 200);
	const broken = await app.client().request("/demo/flaky");
	assert.equal(broken.status, 503);
	assert.equal((await person.json("/api/admin/demo", { broken: "no" })).status, 200);
	// About one answer in 250 fails anyway, on purpose: one of three passes.
	const answers = [];
	for (let i = 0; i < 3; i++) answers.push((await app.client().request("/demo/flaky")).status);
	assert.ok(answers.includes(200), JSON.stringify(answers));
});

test("a monitor's page and its JSON; a 404 for one that isn't there", async () => {
	const [{ id }] = await db.sql`select id from monitors where url = '/demo/flaky'`;
	const page = await app.client().get(`/monitors/${id}`);
	assert.equal(page.status, 200);
	page.dom.getByRole("heading", { level: 1, name: "Payments API" });
	for (const heading of ["Response time, last 24 hours", "Failed checks, last 7 days", "90 days", "Last checks", "Incidents, last 90 days"]) page.dom.getByRole("heading", { level: 2, name: heading });
	page.dom.getByRole("img", { name: /^Average response time/ });
	page.dom.getByRole("table");

	const detail = await app.client().read(`/api/monitors/${id}`);
	assert.equal(detail.latency.length, 48);
	assert.equal(detail.failures.length, 7);
	assert.ok(detail.failures.every((row) => row.length === 24));
	assert.ok(detail.checks.length > 0);
	assert.equal(detail.incidents.length, 1);
	assert.equal(detail.interval_s, 30);

	assert.equal((await app.client().get("/monitors/9999")).status, 404);
	assert.equal((await app.client().get("/incidents/9999")).status, 404);
	assert.equal((await app.client().get("/no/such/page")).status, 404);
	// An id that isn't a number is no route at all (D-092: the params are { id : I64 }): 404 for the
	// page, the JSON and the admin's posts alike, before a handler or a middleware runs.
	assert.equal((await app.client().get("/monitors/payments")).status, 404);
	assert.equal((await app.client().request("/monitors/1.5", { headers: { accept: "application/json" } })).status, 404);
	assert.equal((await app.client().request("/incidents/x", { headers: { accept: "application/json" } })).status, 404);
	assert.equal((await app.client().submit("/api/admin/monitors/x/pause", {})).status, 404);
});

test("subscribing: a plain form, the runtime's, a wrong address, and the unsubscribe link", async () => {
	const person = app.client();
	await person.get("/");
	const posted = await person.post("/api/subscribe", { email: "grace@example.com" });
	assert.equal(posted.status, 303);
	assert.equal(person.flash.status, 200);
	const back = await posted.follow();
	back.dom.getByText("Subscribed: grace@example.com hears about incidents as they open and close.");

	const again = await person.submit("/api/subscribe", { email: "GRACE@example.com" });
	assert.equal(again.status, 200);
	const wrong = await person.submit("/api/subscribe", { email: "grace" });
	assert.equal(wrong.status, 400);
	assert.match(wrong.text, /doesn't look like an email address/);
	const [{ count }] = await db.sql`select count(*) as count from subscribers where lower(email) = 'grace@example.com'`;
	assert.equal(count, 1);

	const [{ token }] = await db.sql`select token from subscribers where email = 'grace@example.com'`;
	const page = await person.get(`/unsubscribe?token=${token}`);
	page.dom.getByRole("button", { name: "Unsubscribe" });
	const gone = await person.submit("/api/unsubscribe", { token });
	assert.equal(gone.status, 200);
	assert.equal(JSON.parse(gone.text), "grace@example.com");
	assert.equal((await person.submit("/api/unsubscribe", { token })).status, 400);
});

test("the admin: sign-in required, a wrong password refused and never sent back, then the pages and the tables", async () => {
	const stranger = app.client();
	const sent = await stranger.get("/admin");
	assert.equal(sent.status, 303);
	assert.equal(sent.location, "/admin/sign-in?then=%2Fadmin");
	assert.equal((await stranger.request("/api/admin", { headers: { accept: "application/json" } })).status, 401);
	assert.equal((await stranger.get("/admin/jobs")).status, 303);
	assert.equal((await stranger.get("/admin/db")).status, 303);

	await stranger.get("/admin/sign-in?then=%2Fadmin");
	const wrong = await stranger.post("/api/admin/sign-in", { password: "hunter2", then: "/admin" });
	assert.equal(wrong.status, 303);
	assert.equal(wrong.location, "/admin/sign-in?then=%2Fadmin", "back to the form");
	assert.deepEqual([stranger.flash.status, stranger.flash.body], [401, "That isn't the admin password."]);
	for (const cookie of wrong.headers.getSetCookie()) assert.doesNotMatch(cookie, /hunter2/, "no cookie holds the password");
	assert.ok(!stranger.cookies.has("uptime_admin"), "no session for a wrong password");
	const again = await wrong.follow();
	assert.equal(again.dom.getByRole("alert").text, "That isn't the admin password.");
	assert.equal(again.dom.getByLabelText("Admin password").attr("value"), null, "the password isn't filled in again");
	assert.doesNotMatch(again.text, /hunter2/, "nor anywhere on the page");
	// Where a sign-in goes after is a path of this site, never another site.
	const elsewhere = app.client();
	await elsewhere.get("/admin/sign-in");
	assert.equal((await elsewhere.post("/api/admin/sign-in", { password, then: "//example.com/" })).location, "/admin");

	const person = await admin(app);
	// The session is packages/auth's: a random token in the `uptime_admin` cookie (HttpOnly, 12 hours),
	// and a row of the admin's in `auth_sessions` holding its hash, not the token.
	const token = person.cookies.get("uptime_admin");
	assert.match(token, /^[A-Za-z0-9_-]{43}$/);
	// Its row by the token's hash (SHA-256, base64url): the admin has another session, `elsewhere`'s,
	// made a moment before (in the same millisecond, on a fast machine), so "the newest" of theirs
	// could be that one, which this sign-out leaves.
	const [session] = await db.sql`select id, user_id, created_at, expires_at from auth_sessions where id = ${createHash("sha256").update(token).digest("base64url")}`;
	assert.ok(session, "a row holding the token's hash");
	assert.equal(session.user_id, "admin");
	assert.notEqual(session.id, token);
	assert.equal(Number(session.expires_at) - Number(session.created_at), 12 * 60 * 60 * 1000);
	const page = await person.get("/admin");
	assert.equal(page.status, 200);
	page.dom.getByRole("heading", { level: 1, name: "Admin" });
	page.dom.getByRole("button", { name: "Check Payments API now" });
	page.dom.getByRole("button", { name: "Break it" });
	page.dom.getByRole("button", { name: "Sign out" });
	assert.match(page.text, /<form[^>]* method="post" action="\/auth\/sign-out"><input[^>]* type="hidden" name="then" value="\/">/, "signing out posts to packages/auth");
	const data = await person.read("/api/admin");
	assert.ok(data.monitors.some((monitor) => monitor.url === "/demo/flaky"));
	const tables = await person.get("/admin/db/monitors");
	assert.equal(tables.status, 200);
	const jobs = await person.get("/admin/jobs");
	assert.equal(jobs.status, 200);
	assert.match(jobs.text, /check/);
	// Its sidebar names the database the queue is in: uptime's is SQLite.
	assert.match(jobs.text, /The queue, in SQLite/);
	// packages/admin's pages lead back to the app's own admin, first in their sidebars (`back`).
	assert.match(tables.text, /<a class="back" href="\/admin"[^>]*>/);
	assert.match(tables.text, /<span class="label">(<!--[^>]*-->)*Status admin(<!--[^>]*-->)*<\/span>/);
	assert.match(jobs.text, /<a class="back" href="\/admin"[^>]*>/);
	assert.match(jobs.text, /<span class="label">(<!--[^>]*-->)*Status admin(<!--[^>]*-->)*<\/span>/);
	// Its own mark, the bird on a conveyor belt: its tab's icon, inline, and its sidebar's.
	assert.match(jobs.text, /<link rel="icon" href="data:image\/svg\+xml,%3Csvg [^"]*class=(?:'|&#39;)mark-belt/);
	assert.match(jobs.text, /<a class="brand" href="\/admin\/jobs"[^>]*><svg class="mark" viewBox="0 0 64 64" aria-hidden="true">.*?<rect class="mark-belt"/);
	// The tables admin's own mark, the bird on a table, and its sidebar names the database it reads.
	assert.match(tables.text, /<link rel="icon" href="data:image\/svg\+xml,%3Csvg [^"]*class=(?:'|&#39;)mark-top/);
	assert.match(tables.text, /<a class="brand" href="\/admin\/db"[^>]*><svg class="mark" viewBox="0 0 64 64" aria-hidden="true">.*?<polygon class="mark-top"/);
	assert.match(tables.text, /Tables, in SQLite/);
	// Both are trees, mounted at /admin/db (D-168) and /admin/jobs (D-167): their data is their endpoints'.
	const frame = await person.read("/admin/db/api");
	assert.ok(frame.items.some((item) => item.name === "monitors" && item.href === "/admin/db/monitors"));
	const console = await person.read("/admin/jobs/api");
	assert.ok(console.jobs.some((job) => job.kind === "check"));

	// Signed out (the admin page's form): the session's row gone, its cookie cleared, and the old
	// cookie signs nobody in.
	const out = await person.post("/auth/sign-out", { then: "/" });
	assert.equal(out.status, 303);
	assert.equal(out.location, "/");
	assert.ok(!person.cookies.has("uptime_admin"), "the cookie cleared");
	assert.deepEqual(await db.sql`select id from auth_sessions where id = ${session.id}`, []);
	assert.equal((await person.get("/admin")).status, 303);
	const stale = app.client();
	stale.cookies.set("uptime_admin", token);
	assert.equal((await stale.get("/admin")).status, 303);
});

test("up, down three times, up: checks stored, an incident opened and closed, mailed, and the status page says so", async () => {
	await app.client().json("/api/subscribe", { email: "ada@example.com" });
	const id = await watch(db, target, { name: "Acme Widgets", path: "/widgets" });
	const mailed = (await app.mail()).length;

	target.status = 200;
	await check(db, id);
	assert.equal((await monitorNamed("Acme Widgets")).monitor.state, "operational");

	target.status = 500;
	await check(db, id);
	await check(db, id);
	const failing = await monitorNamed("Acme Widgets");
	assert.equal(failing.monitor.state, "degraded", "two failures: not an incident yet");
	assert.equal(failing.overview.banner.level, "Degraded");
	await check(db, id);

	const down = await monitorNamed("Acme Widgets");
	assert.equal(down.monitor.state, "outage");
	assert.equal(down.overview.banner.title, "Partial outage");
	const open = down.overview.incidents.find((incident) => incident.open);
	assert.equal(open.title, "Acme Widgets is down");
	assert.equal(open.updates[0].body, "Acme Widgets failed 3 checks in a row (expected 200, got 500).");
	const opened = await app.waitForMail({ to: "ada@example.com", subject: "[Status] Acme Widgets is down" }, { after: mailed });
	assert.match(opened.text, new RegExp(`${app.url}/incidents/${open.id}`));
	assert.match(opened.text, /unsubscribe\?token=/);
	await app.waitForMail({ to: "oncall@example.com", subject: "[Status] Acme Widgets is down" }, { after: mailed });
	const page = await app.client().get("/");
	page.dom.getByRole("heading", { level: 2, name: "Happening now" });
	page.dom.getByRole("heading", { level: 1, name: "Partial outage" });

	// A fourth failure changes nothing: one incident, one alert each.
	await check(db, id);
	const [{ incidents }] = await db.sql`select count(*) as incidents from incidents where monitor_id = ${id}`;
	assert.equal(incidents, 1);

	target.status = 200;
	await check(db, id);
	const up = await monitorNamed("Acme Widgets");
	assert.equal(up.monitor.state, "operational");
	const closed = up.overview.incidents.find((incident) => incident.id === open.id);
	assert.equal(closed.open, false);
	assert.match(closed.updates[0].body, /^Acme Widgets answers again \(200 in \d+ ms\) after 1 minute\.$/);
	const resolved = await app.waitForMail({ to: "ada@example.com", subject: "[Status] Resolved: Acme Widgets is back" }, { after: mailed });
	assert.match(resolved.html, /Acme Widgets is back/);
	const alerts = (await app.mail()).slice(mailed).filter((mail) => mail.to === "ada@example.com");
	assert.equal(alerts.length, 2);

	const stored = await db.sql`select up, status, error from checks where monitor_id = ${id} order by id`;
	assert.deepEqual(stored.map((row) => row.status), [200, 500, 500, 500, 500, 200]);
	assert.equal(stored[1].error, "expected 200, got 500");
	assert.equal(target.asked, 6);
	const done = await db.jobs({ kind: "check" });
	assert.ok(done.every((job) => job.state === "done"), JSON.stringify(done.filter((job) => job.state !== "done")));
});

test("an admin's update on an incident, and a resolved one that closes it and mails", async () => {
	const id = await watch(db, target, { name: "Acme Search", path: "/search", threshold: 1 });
	target.status = 500;
	await check(db, id);
	target.status = 200;
	const [{ id: incident }] = await db.sql`select id from incidents where monitor_id = ${id} and closed_at is null`;
	const person = await admin(app);
	const said = await person.submit(`/api/admin/incidents/${incident}`, { state: "identified", body: "The search index is rebuilding." });
	assert.equal(said.status, 200, said.text);
	const refused = await person.submit(`/api/admin/incidents/${incident}`, { state: "fixed", body: "?" });
	assert.equal(refused.status, 400);
	let read = await app.client().read(`/api/incidents/${incident}`);
	assert.deepEqual(read.updates.map((update) => [update.state, update.author]), [["identified", "Status team"], ["investigating", "Status"]]);

	const mailed = (await app.mail()).length;
	assert.equal((await person.submit(`/api/admin/incidents/${incident}`, { state: "resolved", body: "The index is back." })).status, 200);
	read = await app.client().read(`/api/incidents/${incident}`);
	assert.equal(read.open, false);
	await db.settleJobs();
	await app.waitForMail({ to: "oncall@example.com", subject: "[Status] Resolved: Acme Search is back" }, { after: mailed });
	assert.equal((await person.submit(`/api/admin/incidents/${incident}`, { state: "monitoring", body: "Again?" })).status, 409);
	assert.equal((await app.client().submit(`/api/admin/incidents/${incident}`, { state: "monitoring", body: "Me too" })).status, 401);
});

test("the admin's Check now and Pause", async () => {
	const id = await watch(db, target, { name: "Acme Docs", path: "/docs" });
	const person = await admin(app);
	target.status = 200;
	assert.equal((await person.submit(`/api/admin/monitors/${id}/check`, {})).status, 200);
	await db.settleJobs();
	const [{ count }] = await db.sql`select count(*) as count from checks where monitor_id = ${id}`;
	assert.equal(count, 1);

	assert.equal(JSON.parse((await person.submit(`/api/admin/monitors/${id}/pause`, {})).text), "Paused.");
	assert.equal((await monitorNamed("Acme Docs")).monitor.state, "paused");
	await check(db, id);
	const [{ after }] = await db.sql`select count(*) as after from checks where monitor_id = ${id}`;
	assert.equal(after, 1, "a paused monitor's check does nothing");
	assert.equal(JSON.parse((await person.submit(`/api/admin/monitors/${id}/pause`, {})).text), "Running again.");
	assert.equal((await app.client().submit(`/api/admin/monitors/${id}/pause`, {})).status, 401);
});

test("the nightly roll-up: past days into `daily`, checks older than a week deleted, today's kept", async () => {
	const id = await watch(db, target, { name: "Acme Archive", path: "/archive" });
	const now = Date.now();
	await db.sql`insert into checks (monitor_id, at, up, status, latency_ms) values (${id}, ${now - 9 * day}, ${true}, 200, 100), (${id}, ${now - 9 * day}, ${false}, 500, 300), (${id}, ${now - 2 * day}, ${true}, 200, 50), (${id}, ${now}, ${true}, 200, 70)`;
	await db.enqueue("nightly", {});
	const ran = await db.settleJobs();
	assert.ok(ran.some((job) => job.kind === "nightly" && job.state === "done"), JSON.stringify(ran));
	// Days back from today (UTC), as julianday counts them.
	const days = await db.sql`select cast(julianday(date('now')) - julianday(day) as integer) as ago, checks, up, latency_ms_sum as latency from daily where monitor_id = ${id} order by day`;
	assert.deepEqual(days, [
		{ ago: 9, checks: 2, up: 1, latency: 400 },
		{ ago: 2, checks: 1, up: 1, latency: 50 },
	]);
	const kept = await db.sql`select cast(julianday(date('now')) - julianday(date(at / 1000, 'unixepoch')) as integer) as ago from checks where monitor_id = ${id} order by at`;
	assert.deepEqual(kept.map((row) => row.ago), [2, 0]);

	// Run again, it changes nothing.
	await db.enqueue("nightly", {});
	await db.settleJobs();
	const [{ rows }] = await db.sql`select count(*) as rows from daily where monitor_id = ${id}`;
	assert.equal(rows, 2);
	const { monitor } = await monitorNamed("Acme Archive");
	assert.equal(monitor.uptime_90d, "75.00%");
	assert.equal(monitor.uptime_7d, "100%");
});

test("metrics reach the collector: the check latency histogram, and the up/down gauge per monitor, 1 then 0", async () => {
	const id = await watch(db, target, { name: "Acme Metrics", path: "/metrics" });
	target.status = 200;
	await check(db, id);
	const metrics = () => target.metrics.flatMap((body) => body.resourceMetrics.flatMap((resource) => resource.scopeMetrics.flatMap((scope) => scope.metrics)));
	const names = () => new Set(metrics().map((metric) => metric.name));
	// The gauge's value for this monitor in the newest export that has it.
	const up = () =>
		metrics()
			.filter((metric) => metric.name === "uptime.check.up")
			.flatMap((metric) => metric.gauge?.dataPoints ?? [])
			.filter((point) => point.attributes.some((attribute) => attribute.key === "monitor" && attribute.value.stringValue === "Acme Metrics"))
			.map((point) => point.asDouble)
			.at(-1);
	// Each instrument's sums are sent every second (OTEL_METRIC_EXPORT_INTERVAL), cumulative: wait
	// for an export that has this monitor's series.
	const seen = () => JSON.stringify(target.metrics).includes('"Acme Metrics"');
	const until = async (done) => {
		const deadline = Date.now() + 10_000;
		while (!done() && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 200));
	};
	await until(() => names().has("uptime.check.duration") && up() === 1 && seen());
	assert.ok(names().has("uptime.check.duration"), [...names()].join(", "));
	assert.ok(names().has("http.server.request.duration"), [...names()].join(", "));
	assert.ok(seen(), "the monitor's own series");
	assert.equal(up(), 1, "a gauge (OTLP's `gauge`, no histogram), 1 after a check that passed");
	assert.ok(JSON.stringify(target.metrics).includes('"acme-status"'), "the service's name");
	target.status = 500;
	await check(db, id);
	await until(() => up() === 0);
	assert.equal(up(), 0, "its last value: 0 after a check that failed");
	target.status = 200;
});

test("spans go to the collector (D-199): a page's request named by its route, a SERVER span with its status, and the service's name", async () => {
	await app.client().get("/");
	const spans = () => target.traces.flatMap((body) => body.resourceSpans.flatMap((resource) => resource.scopeSpans.flatMap((scope) => scope.spans)));
	const deadline = Date.now() + 15_000;
	while (!spans().some((span) => span.name === "GET /") && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 250));
	const page = spans().find((span) => span.name === "GET /");
	assert.ok(page, spans().map((span) => span.name).join(", "));
	assert.equal(page.kind, 2, "a request answered is a SERVER span");
	assert.match(page.traceId, /^[0-9a-f]{32}$/);
	assert.ok(page.attributes.some((attribute) => attribute.key === "http.response.status_code" && attribute.value.intValue === "200"));
	assert.ok(page.attributes.some((attribute) => attribute.key === "http.route" && attribute.value.stringValue === "/"));
	assert.ok(JSON.stringify(target.traces).includes('"acme-status"'), "the service's name, the metrics' resource");
});

test("the admin's session outlives a restart: it is kept in the database, not in the server's memory", async () => {
	const person = await admin(app);
	app = await running.restart();
	const returning = app.client();
	returning.cookies.set("uptime_admin", person.cookies.get("uptime_admin"));
	assert.equal((await returning.get("/admin")).status, 200);
	assert.equal((await returning.get("/admin/jobs")).status, 200);
});

test("a monitor's or an incident's page that can't be shown: a 404 for one that isn't there, a 500 for one whose data can't be read (monitor 404 among them)", async () => {
	const absent = await app.client().get("/monitors/9999");
	assert.equal(absent.status, 404);
	absent.dom.getByRole("heading", { level: 1, name: "There's no monitor here" });
	const gone = await app.client().get("/incidents/9999");
	assert.equal(gone.status, 404);
	gone.dom.getByRole("heading", { level: 1, name: "There's no incident here" });
	// Monitor 404, with a check its row can't be read from (text where a number goes): its read is
	// refused with a 500, whose words have "404" in them (`GET /api/monitors/404: 500: …`), and the
	// page is a 500 all the same (`Errored.status_of`), not a monitor that isn't there.
	await db.sql`insert into monitors (id, name, url, interval_s, group_name, next_check_at) values (404, ${"Acme Broken"}, ${"/nowhere"}, 3600, ${"Tests"}, ${Date.now() + day})`;
	await db.sql`insert into checks (monitor_id, up, status, latency_ms) values (404, ${true}, 200, ${"slow"})`;
	try {
		assert.equal((await app.client().request("/api/monitors/404", { headers: { accept: "application/json" } })).status, 500);
		const broken = await app.client().get("/monitors/404");
		assert.equal(broken.status, 500);
		broken.dom.getByRole("heading", { level: 1, name: "This monitor couldn't be shown" });
	} finally {
		await db.sql`delete from checks where monitor_id = 404`;
		await db.sql`delete from monitors where id = 404`;
	}
});

test("signing in is limited: ten tries at the password at once, for all clients together, then a 429 that says when to try again", async () => {
	// Counted since the restart above, in the server's memory (packages/guard, around
	// routes/api/admin/sign-in/): the try after ten is refused before the password is looked at, the
	// right one too.
	const guesser = app.client();
	await guesser.get("/admin/sign-in?then=%2Fadmin");
	const statuses = [];
	for (let guess = 0; guess < 10; guess++) statuses.push((await guesser.submit("/api/admin/sign-in", { password: `guess ${guess}`, then: "/admin" })).status);
	assert.deepEqual(statuses, Array(10).fill(401));
	const limited = await app.client().submit("/api/admin/sign-in", { password, then: "/admin" });
	assert.equal(limited.status, 429);
	assert.ok(Number(limited.headers.get("retry-after")) > 0);
	assert.equal(limited.headers.get("ratelimit-policy"), "10;w=60");
	assert.match(limited.text, /^Too many requests: try again in \d+ s\.$/);
	// A plain form goes back to the page, which says it where it says a wrong password.
	const again = await guesser.post("/api/admin/sign-in", { password, then: "/admin" });
	assert.equal(again.status, 303);
	assert.equal(again.location, "/admin/sign-in?then=%2Fadmin");
	assert.equal(guesser.flash.status, 429);
	const page = await again.follow();
	assert.match(page.dom.getByRole("alert").text, /^Too many requests: try again in \d+ s\.$/);
	assert.ok(!page.text.includes(password), "the password isn't sent back");
	assert.ok(!guesser.cookies.has("uptime_admin"), "not signed in");
});
