// packages/consent's example app: a banner until the reader answers, by a form posted without a
// script or by the page; the answer kept in the `consent` cookie, and on the account of whoever is
// signed in (`keep: Account`), the latest of the two holding; what the server checks before it
// tracks (`/tracked`); and in each engine (Chromium, and Gecko: Zen or Firefox), the analytics
// script loaded only once it is allowed, and what it kept removed when it isn't any more.
// Run it with `node --test 'packages/consent/example/test/*.test.mjs'`.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, eachEngine, launchBrowser, startServer, testSqlite } from "../../../testing/index.mjs";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..");
let built;
let app;
const db = testSqlite({ prefix: "rocx-consent-" });
before(async () => {
	built = await buildForTests(dir, { dev: true });
	app = await startServer(built.server, { database: db.url, statics: built.statics });
});
after(() => app?.stop());

/** A client, signed in as `user` when given (the example's stand-in for a session). */
const reader = (user) => {
	const client = app.client();
	if (user) client.cookies.set("user", user);
	return client;
};

const nothingSaid = { purposes: ["Analytics", "Marketing"], said: [], resync: false };
const all = [
	{ purpose: "Analytics", granted: true },
	{ purpose: "Marketing", granted: true },
];
const none = [
	{ purpose: "Analytics", granted: false },
	{ purpose: "Marketing", granted: false },
];

test("nothing said is no: the banner asks, the video waits, the server tracks nothing", async () => {
	const client = reader();
	assert.deepEqual(await client.read("/api/consent"), nothingSaid);
	const page = await client.get("/");
	assert.equal(page.status, 200);
	assert.match(page.text, /consent-banner/);
	assert.match(page.text, /id="no-video"/);
	assert.doesNotMatch(page.text, /id="video"/);
	assert.deepEqual(await client.read("/tracked"), { analytics: false, marketing: false });
});

test("a form posted without a script: kept in the cookie, back to the page it came from, the banner gone", async () => {
	const client = reader();
	await client.get("/");
	const posted = await client.post("/api/consent", { answer: "All" });
	assert.equal(posted.status, 303);
	assert.equal(posted.headers.get("location"), "/");
	assert.match(client.cookies.get("consent"), /^v%3D1%3Bat%3D\d+%3BAnalytics%3D1%3BMarketing%3D1$/);
	const cookie = posted.headers.getSetCookie().find((line) => line.startsWith("consent="));
	assert.match(cookie, /Max-Age=15724800/, "six months");
	assert.match(cookie, /HttpOnly/);
	assert.match(cookie, /SameSite=Lax/);
	const page = await client.get("/");
	assert.doesNotMatch(page.text, /consent-banner/);
	assert.match(page.text, /id="video"/);
	assert.deepEqual(await client.read("/tracked"), { analytics: true, marketing: true });
});

test("some purposes and not others: the boxes ticked", async () => {
	const client = reader();
	await client.get("/privacy");
	const posted = await client.post("/api/consent", [
		["answer", "Picked"],
		["granted", "Analytics"],
	]);
	assert.equal(posted.status, 303);
	assert.equal(posted.headers.get("location"), "/privacy");
	assert.deepEqual(await client.read("/tracked"), { analytics: true, marketing: false });
	assert.match((await client.get("/")).text, /id="no-video"/);
});

test("the page's answer, as JSON: 204, the cookie kept, nothing read again", async () => {
	const client = reader();
	const posted = await client.json("/api/consent", { answer: "None", granted: [] });
	assert.equal(posted.status, 204);
	assert.equal(posted.headers.get("x-rocx-revalidate"), "[]");
	assert.deepEqual((await client.read("/api/consent")).said, none);
});

test("an answer that isn't one is refused, and keeps nothing", async () => {
	const client = reader();
	assert.equal((await client.json("/api/consent", { answer: "Maybe", granted: [] })).status, 400);
	assert.equal((await client.json("/api/consent", { answer: "Picked", granted: ["Tracking"] })).status, 400);
	assert.equal(client.cookies.has("consent"), false);
});

test("a form's post goes back to a page of this site, whatever its Referer says", async () => {
	const posted = await reader().post("/api/consent", { answer: "None" }, { referer: "https://elsewhere.example.com/phish?x=1" });
	assert.equal(posted.status, 303);
	assert.equal(posted.headers.get("location"), "/phish?x=1");
});

test("a cookie of another version, or one that isn't, asks again", async () => {
	for (const value of ["v%3D0%3Bat%3D1764633600000%3BAnalytics%3D1", "granted"]) {
		const client = reader();
		client.cookies.set("consent", value);
		assert.deepEqual(await client.read("/api/consent"), nothingSaid);
	}
});

test("signed in, the answer follows the person to another browser, and the latest one holds", async () => {
	const laptop = reader("ada");
	assert.equal((await laptop.json("/api/consent", { answer: "All", granted: [] })).status, 204);
	// Another browser, signed in as ada, with no cookie of its own: her answer, and the page is told
	// its cookie is behind (it sends the answer back, so the cookie catches up).
	const phone = reader("ada");
	assert.deepEqual(await phone.read("/api/consent"), { purposes: ["Analytics", "Marketing"], said: all, resync: true });
	assert.deepEqual(await phone.read("/tracked"), { analytics: true, marketing: true });
	// She says no on the phone: no on the laptop too, newer than the laptop's cookie.
	await new Promise((resolve) => setTimeout(resolve, 5));
	assert.equal((await phone.json("/api/consent", { answer: "None", granted: [] })).status, 204);
	assert.deepEqual(await phone.read("/api/consent"), { purposes: ["Analytics", "Marketing"], said: none, resync: false });
	assert.deepEqual(await laptop.read("/api/consent"), { purposes: ["Analytics", "Marketing"], said: none, resync: true });
	assert.deepEqual(await laptop.read("/tracked"), { analytics: false, marketing: false });
	// Someone else on the laptop's browser (signed out) is the cookie's alone.
	const signedOut = reader();
	signedOut.cookies.set("consent", laptop.cookies.get("consent"));
	assert.deepEqual((await signedOut.read("/api/consent")).said, all);
});

test("an account's answer, read with no request of theirs (account_choice!), as a job would", async () => {
	assert.equal(await reader().read("/api/later/nobody-yet"), "Unasked");
	assert.equal((await reader("carol").json("/api/consent", { answer: "Picked", granted: ["Marketing"] })).status, 204);
	assert.equal(await reader().read("/api/later/carol"), "Denied");
	await new Promise((resolve) => setTimeout(resolve, 5));
	assert.equal((await reader("carol").json("/api/consent", { answer: "All", granted: [] })).status, 204);
	assert.equal(await reader().read("/api/later/carol"), "Granted");
});

test("an answer given before signing in is kept on the account once signed in", async () => {
	const client = reader();
	assert.equal((await client.json("/api/consent", { answer: "Picked", granted: ["Marketing"] })).status, 204);
	client.cookies.set("user", "grace");
	assert.deepEqual((await client.read("/api/consent")).resync, false);
	const [row] = await db.query("select record from consent_choices where person = 'grace'");
	assert.match(row.record, /^v=1;at=\d+;Analytics=0;Marketing=1$/);
	assert.deepEqual(await reader("grace").read("/tracked"), { analytics: false, marketing: true });
});

eachEngine("the banner in a browser", { parallel: true }, (engine) => {
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
	});
	after(async () => {
		await browser?.close();
	});

	/** What the analytics script left: whether it ran on the page, its cookie, its stored key. */
	const traces = (tab) =>
		tab.page.eval(`({ counted: document.documentElement.dataset.counted ?? "", cookie: document.cookie.includes("acme_id="), stored: localStorage.getItem("acme_seen") !== null })`);
	const untouched = { counted: "", cookie: false, stored: false };

	test("allowed: the script loads at once, the video shows, and the next page doesn't ask", async () => {
		const tab = await browser.open(`${app.url}/`, { cookies: [["user", `${engine}-allow`], ["consent", ""]] });
		assert.ok(await tab.getByRole("complementary", { name: "Cookies" }));
		assert.deepEqual(await traces(tab), untouched, "nothing runs before a yes");
		await (await tab.getByRole("button", { name: "Allow all" })).click();
		await tab.waitFor(async () => (await traces(tab)).counted === "yes");
		assert.equal(await tab.queryByRole("complementary", { name: "Cookies" }), null);
		assert.ok(await tab.findByText("The launch video plays here."));
		await tab.goto(`${app.url}/`);
		await tab.waitFor(async () => (await traces(tab)).counted === "yes");
		assert.equal(await tab.queryByRole("complementary", { name: "Cookies" }), null);
		assert.deepEqual(tab.errors, []);
	});

	test("the app's own rule restyles the banner, and the answer that holds is pressed on the privacy page", async () => {
		const tab = await browser.open(`${app.url}/`, { cookies: [["user", `${engine}-look`], ["consent", ""]] });
		// The package's default is 1rem; the example's plain :global(.consent-banner) rule wins.
		assert.equal(await tab.page.eval(`getComputedStyle(document.querySelector(".consent-banner")).borderTopLeftRadius`), "4px");
		const pressed = () => tab.page.eval(`[...document.querySelectorAll(".consent-buttons button")].filter((b) => b.getAttribute("aria-pressed") === "true").map((b) => b.textContent)`);
		assert.deepEqual(await pressed(), [], "nothing answered, nothing pressed");
		await (await tab.getByRole("button", { name: "Only necessary" })).click();
		await tab.goto(`${app.url}/privacy`);
		assert.deepEqual(await pressed(), ["Only necessary"]);
		await (await tab.getByRole("checkbox", { name: "Analytics" })).click();
		await (await tab.getByRole("button", { name: "Save choices" })).click();
		await tab.waitFor(async () => JSON.stringify(await pressed()) === JSON.stringify(["Save choices"]));
	});

	test("taken back from the settings: the page loads again without the script, and what it kept is gone", async () => {
		const tab = await browser.open(`${app.url}/`, { cookies: [["user", `${engine}-withdraw`], ["consent", ""]] });
		await (await tab.getByRole("button", { name: "Allow all" })).click();
		await tab.waitFor(async () => (await traces(tab)).cookie);
		await (await tab.getByRole("button", { name: "Privacy settings" })).click();
		await (await tab.findByRole("button", { name: "Only necessary" })).click();
		await tab.waitFor(async () => {
			// The page is loading again about now: asked in between, the browser has no page to ask.
			const now = await traces(tab).catch(() => null);
			return now !== null && !now.cookie && !now.stored && now.counted === "";
		});
		assert.ok(await tab.findByText("The launch video needs your OK to marketing."));
		assert.equal(await tab.queryByRole("complementary", { name: "Cookies" }), null);
	});

	test("one purpose ticked: analytics runs, the video still waits", async () => {
		const tab = await browser.open(`${app.url}/`, { cookies: [["user", `${engine}-pick`], ["consent", ""]] });
		await (await tab.getByRole("checkbox", { name: "Analytics" })).click();
		await (await tab.getByRole("button", { name: "Save choices" })).click();
		await tab.waitFor(async () => (await traces(tab)).counted === "yes");
		assert.ok(await tab.getByText("The launch video needs your OK to marketing."));
	});
});
