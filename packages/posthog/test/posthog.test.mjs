// packages/posthog against a fake PostHog: the example app (../example) built, started with its key
// and host pointed at an HTTP server here that keeps each batch it is sent, and asked for a 5xx, an
// error it deals with, a page's error and a Roc crash in the page (in each browser engine) and (with DATABASE_URL) a job that
// fails for good; each must
// arrive as an `$exception` event, grouped, capped, and sent again when PostHog didn't take it. And
// what people do: an event tracked, a person's properties set, and page views, with no cookie.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, eachEngine, launchBrowser, startServer, testDatabase, until } from "../../testing/index.mjs";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..", "example");

/** A fake PostHog: `POST /batch/` kept in `batches` (each body, parsed), answered `status`; with
 * `huge`, its 200 answer is 100 KB long. */
async function fakePostHog() {
	const fake = { status: 200, huge: false, batches: [], url: "", close: () => {} };
	const server = createServer((request, response) => {
		let body = "";
		request.on("data", (chunk) => (body += chunk));
		request.on("end", () => {
			if (request.method === "POST" && request.url === "/batch/") {
				const status = fake.status;
				if (status === 200) fake.batches.push(JSON.parse(body));
				response.writeHead(status, { "content-type": "application/json" }).end(status !== 200 ? "{}" : fake.huge ? JSON.stringify({ status: "Ok", padding: "x".repeat(100_000) }) : '{"status":"Ok"}');
				return;
			}
			response.writeHead(404).end();
		});
	});
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	fake.url = `http://127.0.0.1:${server.address().port}`;
	fake.close = () => new Promise((resolve) => server.close(resolve));
	return fake;
}

/** Every event the fake was sent so far. */
const events = (fake) => fake.batches.flatMap((batch) => batch.batch);

/** The events whose exception says `value`, once there are `count` (within 5 s). */
async function arrived(fake, value, count = 1) {
	const said = (event) => event.properties.$exception_list?.[0].value === value;
	await until(() => events(fake).filter(said).length >= count, { ms: 5000 });
	return events(fake).filter(said);
}

/** The events named `name` that `pick` keeps, once there are `count` (within 5 s). */
async function named(fake, name, pick = () => true, count = 1) {
	const kept = (event) => event.event === name && pick(event);
	await until(() => events(fake).filter(kept).length >= count, { ms: 5000 });
	return events(fake).filter(kept);
}

let built;
let fake;
let app;
let db = null;

before(async () => {
	built = await buildForTests(dir, { opt: process.env.ROCX_TEST_OPT ?? "dev" });
	fake = await fakePostHog();
	db = process.env.DATABASE_URL ? await testDatabase() : null;
	app = await startServer(built.server, { database: db?.url, statics: [...built.statics, join(dir, "static")], env: { POSTHOG_KEY: "phc_test", POSTHOG_HOST: fake.url, POSTHOG_RELEASE: "abc123" } });
});

after(async () => {
	await app?.stop();
	await db?.drop();
	await fake?.close();
});

test("the start says where errors go", async () => {
	await until(() => app.logs().some((line) => line.msg?.includes("posthog.reporting") || JSON.stringify(line).includes("errors and events go to")), { ms: 5000 });
	assert.ok(JSON.stringify(app.logs()).includes(`errors and events go to ${fake.url}, every 200 ms`), JSON.stringify(app.logs()));
});

test("a 5xx answer arrives as an unhandled ServerError, with its route, who asked and the release", async () => {
	const answer = await app.client({ headers: { "x-user": "ada" } }).get("/boom");
	assert.equal(answer.status, 500);
	const [event] = await arrived(fake, "answered 500: the ledger is locked by job 42");
	assert.equal(event.event, "$exception");
	assert.match(event.uuid, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
	assert.match(event.timestamp, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/);
	const { properties } = event;
	assert.equal(properties.distinct_id, "ada");
	assert.equal(properties.$process_person_profile, undefined);
	assert.deepEqual(properties.$exception_list[0].mechanism, { handled: false, synthetic: false });
	assert.equal(properties.$exception_list[0].type, "ServerError");
	assert.deepEqual(properties.$exception_list[0].stacktrace.frames[0], { platform: "custom", lang: "roc", function: "GET /boom", filename: "/boom", in_app: true });
	assert.equal(properties.$exception_fingerprint, "server | ServerError | /boom | answered <n>: the ledger is locked by job <n>");
	assert.equal(properties.source, "server");
	assert.equal(properties.status, 500);
	assert.equal(properties.release, "abc123");
	const batch = fake.batches.find((one) => one.batch.includes(event));
	assert.equal(batch.api_key, "phc_test");
	assert.equal(batch.historical_migration, false);
});

test("an error the app dealt with arrives handled, with its fields, from nobody known", async () => {
	const answer = await app.client().get("/refund");
	assert.equal(answer.status, 200);
	const [event] = await arrived(fake, "the payment provider refused a refund");
	const { properties } = event;
	assert.equal(properties.$exception_list[0].mechanism.handled, true);
	assert.equal(properties.$exception_list[0].type, "Error");
	assert.deepEqual(properties.fields, { order: 42, why: "expired card" });
	assert.equal(properties.place, "/refund");
	assert.equal(properties.method, "GET");
	assert.equal(properties.distinct_id, event.uuid);
	assert.equal(properties.$process_person_profile, false);
	assert.equal(properties.$exception_fingerprint, "server | Error | the payment provider refused a refund");
});

test("a page's script, and the errors it sends", async () => {
	const script = await app.client().get("/rocx-errors.js");
	assert.equal(script.status, 200);
	assert.match(script.headers.get("content-type"), /javascript/);
	assert.match(script.text, /sendBeacon/);
	assert.match(script.text, /"rocx:mismatch",\(e\)=>send\("HydrationMismatch"/, "a page that isn't what the app renders is sent too");

	const page = app.client();
	const sent = await page.json("/rocx-errors", { kind: "TypeError", message: "x.map is not a function", stack: "TypeError: x.map is not a function\n    at render (app.js:3:9)", page: "/posts/12" });
	assert.equal(sent.status, 204);
	const [event] = await arrived(fake, "x.map is not a function");
	const { properties } = event;
	assert.equal(properties.source, "browser");
	assert.equal(properties.$exception_list[0].type, "TypeError");
	assert.equal(properties.$exception_list[0].stacktrace.frames[0].lang, "javascript");
	assert.equal(properties.place, "/posts/12");
	assert.match(properties.stack, /at render/);
	assert.equal(properties.$exception_fingerprint, "browser | TypeError | x.map is not a function");

	const junk = await page.request("/rocx-errors", { method: "POST", headers: { "content-type": "application/json" }, body: "not json" });
	assert.equal(junk.status, 400);
	const huge = await page.json("/rocx-errors", { kind: "Error", message: "x".repeat(20_000), stack: "", page: "/" });
	assert.equal(huge.status, 413);
});

test("an error from a page running posthog-js is its person's, in its session", async () => {
	const sent = await app.client().json("/rocx-errors", { kind: "Error", message: "the chart has no data", stack: "", page: "/stats", person: "0193-person", session: "0193-session" });
	assert.equal(sent.status, 204);
	const [event] = await arrived(fake, "the chart has no data");
	assert.equal(event.properties.distinct_id, "0193-person");
	assert.equal(event.properties.$process_person_profile, undefined);
	assert.equal(event.properties.$session_id, "0193-session");

	const script = await app.client().get("/rocx-errors.js");
	assert.match(script.text, /get_session_id\(\)/, "the script sends posthog-js's session when the page runs it");
});

test("an event the app tracks arrives, with its properties, who did it and the release", async () => {
	assert.equal((await app.client({ headers: { "x-user": "grace" } }).get("/order")).status, 200);
	const [placed] = await named(fake, "order placed", (event) => event.properties.distinct_id === "grace");
	assert.match(placed.uuid, /^[0-9a-f]{8}-[0-9a-f]{4}-4/);
	assert.equal(placed.properties.items, 3);
	assert.equal(placed.properties.total, 12.5);
	assert.equal(placed.properties.release, "abc123");
	assert.equal(placed.properties.$lib, "rocx-posthog");
	assert.equal(placed.properties.$geoip_disable, true);
	assert.equal(placed.properties.$process_person_profile, undefined);
	const [identified] = await named(fake, "$identify", (event) => event.properties.distinct_id === "grace");
	assert.deepEqual(identified.properties.$set, { plan: "pro" });

	// Nobody known: the event makes no person, and nobody is identified.
	assert.equal((await app.client().get("/order")).status, 200);
	const [anonymous] = await named(fake, "order placed", (event) => event.properties.$process_person_profile === false);
	assert.equal(anonymous.properties.distinct_id, anonymous.uuid);
	await new Promise((resolve) => setTimeout(resolve, 500));
	assert.equal(events(fake).filter((event) => event.event === "$identify" && event.properties.distinct_id !== "grace").length, 0);
});

test("a model's calls arrive as AI observability (D-199): a generation with its model, tokens, cost and time, a tool's and an agent's spans, one trace, the person the trace's", async () => {
	assert.equal((await app.client({ headers: { "x-user": "lin" } }).get("/answer")).status, 200);
	const [generation] = await named(fake, "$ai_generation", (event) => event.properties.distinct_id === "lin");
	const p = generation.properties;
	assert.equal(p.$ai_model, "claude-haiku-5-5");
	assert.equal(p.$ai_provider, "anthropic");
	assert.equal(p.$ai_input_tokens, 12);
	assert.equal(p.$ai_output_tokens, 40);
	assert.equal(p.$ai_cache_read_input_tokens, 300);
	assert.equal(p.$ai_total_cost_usd, 0.0021);
	assert.equal(p.$ai_stop_reason, "tool_use");
	assert.equal(p.$ai_is_error, false);
	assert.equal(typeof p.$ai_latency, "number");
	assert.match(p.$ai_trace_id, /^[0-9a-f]{32}$/);
	const spans = await named(fake, "$ai_span", (event) => event.properties.$ai_trace_id === p.$ai_trace_id, 2);
	const agent = spans.find((event) => event.properties.$ai_span_name === "support");
	const tool = spans.find((event) => event.properties.$ai_span_name === "lookup_order");
	assert.equal(p.$ai_parent_id, agent.properties.$ai_span_id, "the call inside the agent's run");
	assert.equal(tool.properties.$ai_parent_id, agent.properties.$ai_span_id);
	assert.equal(tool.properties.$ai_is_error, true);
	assert.equal(tool.properties.$ai_error, "no such order");
	assert.equal(tool.properties.distinct_id, "lin");
	// Nothing of the request itself: PostHog gets the AI's spans alone.
	await new Promise((resolve) => setTimeout(resolve, 500));
	assert.equal(events(fake).filter((event) => event.properties?.$ai_trace_id === p.$ai_trace_id).length, 3);
});

test("properties that aren't a record go, and the log says why", async () => {
	assert.equal((await app.client().get("/bare")).status, 200);
	const [bare] = await named(fake, "bare visit");
	assert.equal(bare.properties.shop, undefined);
	await until(() => app.logs().some((line) => line.msg?.startsWith("posthog: an event's properties aren't a record")), { ms: 5000, what: "why on the log" });
});

test("a page view: the route's pattern, how the page was reached, and who; no prefetch, no read", async () => {
	const firefox = { "user-agent": "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0", "x-forwarded-for": "203.0.113.7, 10.0.0.1" };
	const viewsOf = (pick) => events(fake).filter((event) => event.event === "$pageview" && pick(event));
	const item = (event) => event.properties.$pathname === "/items/[id]";

	const loaded = await app.client({ headers: { ...firefox, referer: "https://www.example.org/search?q=private" } }).get("/items/shelf-42?ref=mail");
	assert.equal(loaded.status, 200);
	const [view] = await named(fake, "$pageview", (event) => item(event) && event.properties.navigation === "load");
	assert.equal(view.properties.$referrer, "https://www.example.org");
	assert.ok(view.properties.$current_url.endsWith("/items/[id]"), view.properties.$current_url);
	assert.equal(view.properties.$raw_user_agent, firefox["user-agent"]);
	assert.equal(view.properties.$process_person_profile, false);
	assert.match(view.properties.distinct_id, /^[0-9a-f]{32}$/);
	// The id is a word no random field (the event's uuid, its time, the visitor's hash, a port) can hold.
	assert.doesNotMatch(JSON.stringify(view), /shelf|ref=mail|203\.0\.113\.7|q=private/, "no id, query, address or another site's path is sent");

	// The same visitor again, navigating in place: the same id. Another address: another visitor.
	await app.client({ headers: { ...firefox, "x-rocx-navigate": "1" } }).get("/items/7");
	const [inPlace] = await named(fake, "$pageview", (event) => item(event) && event.properties.navigation === "in place");
	assert.equal(inPlace.properties.distinct_id, view.properties.distinct_id);
	assert.equal(inPlace.properties.$referrer, undefined);
	await app.client({ headers: { ...firefox, "x-forwarded-for": "198.51.100.9" } }).get("/items/8");
	const [, other] = await named(fake, "$pageview", (event) => item(event) && event.properties.navigation === "load", 2);
	assert.notEqual(other.properties.distinct_id, view.properties.distinct_id);

	// Someone known is themselves.
	await app.client({ headers: { "x-user": "ada" } }).get("/");
	const [ada] = await named(fake, "$pageview", (event) => event.properties.distinct_id === "ada");
	assert.equal(ada.properties.$pathname, "/");
	assert.equal(ada.properties.$process_person_profile, undefined);

	// A prefetch, a 404 and what isn't a page aren't page views.
	const before = viewsOf(() => true).length;
	await app.client({ headers: { "x-rocx-navigate": "preload" } }).get("/items/9");
	await app.client().get("/nowhere");
	await app.client().get("/order");
	await app.client().get("/rocx-errors.js");
	await new Promise((resolve) => setTimeout(resolve, 600));
	assert.equal(viewsOf(() => true).length, before);
});

// The page's script, in each engine: each says the null read in its own words.
const NULL_READ = { chromium: "Cannot read properties of null (reading 'total')", gecko: `can't access property "total" of null` };

eachEngine("in a browser", (engine) => {
	test("the script sends an error and a rejection nothing caught", async () => {
		const browser = await launchBrowser({ engine });
		// The rejection's words are the page's own, the same in each engine: this one's comes after those before it.
		const rejectedBefore = events(fake).filter((event) => event.properties.$exception_list?.[0].value === "price 12.50 is out of range").length;
		try {
			await browser.open(`${app.url}/`, { strict: false });
			const [error] = await arrived(fake, NULL_READ[engine]);
			assert.equal(error.properties.source, "browser");
			assert.equal(error.properties.$exception_list[0].type, "TypeError");
			assert.equal(error.properties.place, "/");
			assert.match(error.properties.stack, /broken-[0-9a-f]{16}\.js/);
			const rejected = (await arrived(fake, "price 12.50 is out of range", rejectedBefore + 1)).at(-1);
			assert.equal(rejected.properties.$exception_list[0].type, "RangeError");
			assert.equal(rejected.properties.$exception_fingerprint, "browser | RangeError | price <n>.<n> is out of range");
		} finally {
			await browser.close();
		}
	});

	test("a Roc crash in the browser arrives as a RocCrash, with its message", async () => {
		const browser = await launchBrowser({ engine });
		const before = events(fake).filter((event) => event.properties.$exception_list?.[0].value === "the basket has no items").length;
		try {
			const tab = await browser.open(`${app.url}/basket`, { strict: false });
			await (await tab.getByRole("button", { name: "Check out" })).click();
			const crashed = (await arrived(fake, "the basket has no items", before + 1)).at(-1);
			assert.equal(crashed.properties.source, "browser");
			assert.equal(crashed.properties.$exception_list[0].type, "RocCrash");
			assert.equal(crashed.properties.place, "/basket");
			assert.equal(crashed.properties.$exception_fingerprint, "browser | RocCrash | the basket has no items");
		} finally {
			await browser.close();
		}
	});
});

test("one issue is sent 20 times a minute at most", async () => {
	for (let i = 0; i < 25; i++) assert.equal((await app.client().get("/boom")).status, 500);
	await new Promise((resolve) => setTimeout(resolve, 1000));
	const boom = events(fake).filter((event) => event.properties.$exception_fingerprint?.startsWith("server | ServerError | /boom"));
	assert.equal(boom.length, 20);
});

test("what PostHog didn't take is sent again", async () => {
	fake.status = 503;
	await app.client().get("/refund");
	await until(() => app.logs().some((line) => line.msg === "posthog: PostHog didn't take the events, sent again next time"), { ms: 5000 });
	const before = events(fake).filter((event) => event.properties.$exception_list?.[0].value === "the payment provider refused a refund").length;
	fake.status = 200;
	const after = await arrived(fake, "the payment provider refused a refund", before + 1);
	assert.equal(after.length, before + 1);
});

test("an answer too large to read drops the batch, and says so", async () => {
	fake.huge = true;
	try {
		await app.client().get("/refund");
		await until(() => app.logs().some((line) => line.msg === "posthog: the answer to the events sent was too large to read, so they may not have been taken, and go"), { ms: 5000 });
	} finally {
		fake.huge = false;
	}
});

test("a job that failed for good arrives as a JobFailed", { skip: !process.env.DATABASE_URL && "needs DATABASE_URL" }, async () => {
	await db.enqueue("charge", { order: 7 }, { attempts: 1 });
	await db.settleJobs();
	const [event] = await arrived(fake, "the card for order 7 was declined");
	const { properties } = event;
	assert.equal(properties.$exception_list[0].type, "JobFailed");
	assert.equal(properties.$exception_list[0].mechanism.handled, false);
	assert.equal(properties.source, "job");
	assert.equal(properties.place, "charge");
	assert.equal(properties.fields.attempts, 1);
	assert.equal(typeof properties.fields.job, "number");
	assert.equal(properties.$exception_fingerprint, "job | charge | the card for order <n> was declined");
});

test("without a key, nothing is kept or sent", async () => {
	const quiet = await startServer(built.server, { env: { POSTHOG_KEY: "", POSTHOG_HOST: fake.url } });
	try {
		await until(() => JSON.stringify(quiet.logs()).includes("off: no POSTHOG_KEY"), { ms: 5000 });
		const count = events(fake).length;
		assert.equal((await quiet.client().get("/boom")).status, 500);
		await new Promise((resolve) => setTimeout(resolve, 600));
		assert.equal(events(fake).length, count);
	} finally {
		await quiet.stop();
	}
});
