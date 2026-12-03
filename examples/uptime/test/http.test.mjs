// The app over HTTP, against a SQLite file of its own: what test/Monitors.roc (`rocx test`) can't
// do. The admin's sign-in with the password and its limit (`rocx test` starts the server without
// ADMIN_PASSWORD), the metrics and spans a collector gets (a fake one, which the server's
// OTEL_EXPORTER_OTLP_ENDPOINT names), and the admin's session across a restart. No database server
// is needed.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { admin, build, check, fakeTarget, password, start, watch } from "./uptime.mjs";

let target;
let running;
let app;
let db;

before(async () => {
	target = await fakeTarget();
	running = await start(await build(), target);
	({ app, db } = running);
});

after(async () => {
	await running?.stop();
	await target?.close();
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
	// A check queued and run, for the jobs console to list (the tests that ran checks before this one
	// are in test/Monitors.roc now).
	const [health] = await db.sql`select id from monitors where url = '/health'`;
	await check(db, Number(health.id));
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
