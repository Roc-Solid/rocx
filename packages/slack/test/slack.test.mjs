// packages/slack against a stand-in for Slack (./stand-in.mjs): the example app (../example, Acme's
// helpdesk, whose handler is written for packages/chat and knows nothing of Slack) built, started
// with its Web API pointed at the stand-in, and sent Slack's events at its route the way Slack sends
// them (signed with the signing secret, no Origin). Each test checks what the bot asked of Slack.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer, testSqlite, until } from "../../testing/index.mjs";
import { BOT, TOKEN, slackStandIn } from "./stand-in.mjs";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..", "example");
const SECRET = "acme-signing-secret";

let built;
let slack;
let app;
const db = testSqlite({ prefix: "rocx-slack-" });

before(async () => {
	built = await buildForTests(dir, { opt: process.env.ROCX_TEST_OPT ?? "dev" });
	slack = await slackStandIn();
	app = await startServer(built.server, { database: db.url, env: { SLACK_BOT_TOKEN: TOKEN, SLACK_SIGNING_SECRET: SECRET, SLACK_API_URL: `${slack.url}/api`, SLACK_APP_TOKEN: "" } });
});

after(async () => {
	await app?.stop();
	await slack?.close();
	await db.drop();
});

const now = () => Math.floor(Date.now() / 1000);

/** Sends `payload` to the app's events route as Slack does: signed (unless `signature` says otherwise), no Origin. */
async function send(payload, { ts = now(), signature, retry } = {}) {
	const body = JSON.stringify(payload);
	const signed = signature ?? `v0=${createHmac("sha256", SECRET).update(`v0:${ts}:${body}`).digest("hex")}`;
	const headers = { "content-type": "application/json", "x-slack-request-timestamp": String(ts), "x-slack-signature": signed };
	if (retry) headers["x-slack-retry-num"] = String(retry);
	const response = await fetch(`${app.url}/slack/events`, { method: "POST", headers, body });
	return { status: response.status, text: await response.text() };
}

let counter = 0;
/** An event callback around `event`, with an id of its own unless given. */
const callback = (event, id = `Ev${(counter += 1)}`) => ({ token: "unused", team_id: "T1", type: "event_callback", event_id: id, event_time: now(), event });

/** The posts the bot made after `from` calls, once there are `count` (within 5 s). */
async function posts(from, count = 1) {
	await until(() => slack.calls.slice(from).filter((call) => call.method === "chat.postMessage").length >= count, { ms: 5000 });
	return slack.calls.slice(from).filter((call) => call.method === "chat.postMessage");
}

test("the start asks Slack who the bot is, and says it", async () => {
	await until(() => JSON.stringify(app.logs()).includes("slack.bot"), { ms: 5000 });
	assert.ok(JSON.stringify(app.logs()).includes("Slack bot @helpdesk (UBOT), hearing events at the app's events route"), JSON.stringify(app.logs().slice(-5)));
	assert.equal(slack.of("auth.test")[0].headers.authorization, `Bearer ${TOKEN}`);
});

test("outside --dev, a server whose bot is required (the default) doesn't start without a bot token, and says why", async () => {
	const lonely = testSqlite({ prefix: "rocx-slack-none-" });
	try {
		await assert.rejects(
			startServer(built.server, { database: lonely.url, env: { SLACK_BOT_TOKEN: "", SLACK_APP_TOKEN: "", SLACK_SIGNING_SECRET: "", SLACK_API_URL: `${slack.url}/api` } }),
			/no SLACK_BOT_TOKEN: the Slack plugin needs its bot's token/,
		);
	} finally {
		await lonely.drop();
	}
});

test("the URL's check, when the app is set up, is answered with its challenge", async () => {
	const answer = await send({ type: "url_verification", token: "unused", challenge: "3eZbrw1aBm2rZgRNFdxV2595E9CY3gmdALWMmHkvFXO7tYXAYM8P" });
	assert.equal(answer.status, 200);
	assert.equal(answer.text, "3eZbrw1aBm2rZgRNFdxV2595E9CY3gmdALWMmHkvFXO7tYXAYM8P");
});

test("a request that isn't Slack's is refused: a wrong signature, an old timestamp", async () => {
	const sent = slack.calls.length;
	const event = { type: "app_mention", user: "U2", text: `<@${BOT.user_id}> hi`, ts: "1700000000.000100", channel: "C1" };
	assert.equal((await send(callback(event), { signature: "v0=00" })).status, 401);
	assert.equal((await send(callback(event), { ts: now() - 600 })).status, 401);
	await new Promise((resolve) => setTimeout(resolve, 300));
	assert.equal(slack.of("chat.postMessage").length, slack.calls.slice(0, sent).filter((call) => call.method === "chat.postMessage").length, "nothing answered");
});

test("a mention is answered in a thread of its own, by a handler written for packages/chat: working, the reply, done", async () => {
	const sent = slack.calls.length;
	const event = { type: "app_mention", user: "U2", text: `<@${BOT.user_id}> where is **my order** & the invoice?`, ts: "1700000000.000200", channel: "C1", event_ts: "1700000000.000200" };
	const answer = await send(callback(event));
	assert.equal(answer.status, 200, "acknowledged at once");
	const [post] = await posts(sent);
	assert.equal(post.headers.authorization, `Bearer ${TOKEN}`);
	assert.equal(post.body.channel, "C1");
	assert.equal(post.body.thread_ts, "1700000000.000200");
	assert.equal(post.body.text, "Hi Ana, you said: _where is *my order* &amp; the invoice?_", "Markdown in Slack's mrkdwn, the mention out, the name looked up");
	assert.equal(post.body.unfurl_links, false);
	await until(() => slack.calls.slice(sent).some((call) => call.method === "reactions.remove"), { ms: 5000 });
	const order = slack.calls.slice(sent).map((call) => call.method);
	assert.deepEqual(order, ["users.info", "reactions.add", "chat.postMessage", "reactions.remove"], "the writer's name (before the handler), 👀 on, the reply, 👀 off");
	assert.deepEqual(slack.of("reactions.add").at(-1).body, { channel: "C1", timestamp: "1700000000.000200", name: "eyes" });
});

test("an event Slack sends again (a retry, the same id) is answered once", async () => {
	const sent = slack.calls.length;
	const event = { type: "app_mention", user: "U2", text: `<@${BOT.user_id}> once please`, ts: "1700000000.000300", channel: "C1" };
	const payload = callback(event, "EvOnce");
	assert.equal((await send(payload)).status, 200);
	assert.equal((await send(payload, { retry: 1 })).status, 200);
	await posts(sent);
	await new Promise((resolve) => setTimeout(resolve, 500));
	assert.equal(slack.calls.slice(sent).filter((call) => call.method === "chat.postMessage").length, 1);
});

test("a direct message is answered at the conversation's top level; the bot's own messages and edits aren't", async () => {
	const sent = slack.calls.length;
	await send(callback({ type: "message", channel_type: "im", user: BOT.user_id, text: "my own", ts: "1700000000.000400", channel: "D1" }));
	await send(callback({ type: "message", channel_type: "im", subtype: "message_changed", ts: "1700000000.000401", channel: "D1" }));
	await send(callback({ type: "message", channel_type: "im", user: "U2", text: "help", ts: "1700000000.000402", channel: "D1" }));
	const [post] = await posts(sent);
	assert.equal(post.body.channel, "D1");
	assert.equal(post.body.thread_ts, undefined, "no thread in a direct conversation");
	assert.equal(post.body.text, "*Acme helpdesk.* Ask me anything, or say `history` to count this thread's messages.");
	await new Promise((resolve) => setTimeout(resolve, 500));
	assert.equal(slack.calls.slice(sent).filter((call) => call.method === "chat.postMessage").length, 1, "only the person's message was answered");
});

test("history: the thread's messages, the bot's own told apart", async () => {
	const sent = slack.calls.length;
	slack.threads["1700000000.000500"] = [
		{ type: "message", user: "U2", text: `<@${BOT.user_id}> hello`, ts: "1700000000.000500" },
		{ type: "message", user: BOT.user_id, bot_id: BOT.bot_id, text: "Hi Ana", ts: "1700000000.000501", thread_ts: "1700000000.000500" },
		{ type: "message", user: "U2", text: `<@${BOT.user_id}> history`, ts: "1700000000.000502", thread_ts: "1700000000.000500" },
	];
	await send(callback({ type: "app_mention", user: "U2", text: `<@${BOT.user_id}> history`, ts: "1700000000.000502", thread_ts: "1700000000.000500", channel: "C1" }));
	const [post] = await posts(sent);
	assert.equal(post.body.thread_ts, "1700000000.000500", "in the thread it was asked in");
	assert.equal(post.body.text, "This thread has 3 messages, 1 of them mine.");
	assert.deepEqual(slack.of("conversations.replies").at(-1).body, { channel: "C1", ts: "1700000000.000500", limit: 50 });
});

test("an answer longer than a message holds goes in pieces, each within Slack's limit", async () => {
	const sent = slack.calls.length;
	await send(callback({ type: "app_mention", user: "U2", text: `<@${BOT.user_id}> long`, ts: "1700000000.000600", channel: "C1" }));
	await until(() => slack.calls.slice(sent).some((call) => call.method === "reactions.remove"), { ms: 5000 });
	const pieces = slack.calls.slice(sent).filter((call) => call.method === "chat.postMessage");
	assert.ok(pieces.length >= 3, `${pieces.length} pieces`);
	assert.ok(pieces.every((piece) => Buffer.byteLength(piece.body.text) <= 3500));
	assert.ok(pieces[0].body.text.startsWith("Line 1 of a long answer."));
	assert.ok(pieces.at(-1).body.text.endsWith("Line 400 of a long answer."));
	assert.ok(pieces.every((piece) => piece.body.thread_ts === "1700000000.000600"));
});

test("a rate limit is waited out, as retry-after says", async () => {
	const sent = slack.calls.length;
	slack.answer("chat.postMessage", { status: 429, headers: { "retry-after": "0" }, body: { ok: false, error: "ratelimited" } });
	await send(callback({ type: "app_mention", user: "U2", text: `<@${BOT.user_id}> again`, ts: "1700000000.000700", channel: "C1" }));
	const tries = await posts(sent, 2);
	assert.equal(tries.length, 2, "asked again after the 429");
	await until(() => app.logs().some((line) => line.msg === "slack: rate limited, waiting"), { ms: 5000, what: "the wait on the log" });
});

test("a handler that fails is logged, and the next message is still answered", async () => {
	const sent = slack.calls.length;
	slack.answer("chat.postMessage", { status: 200, body: { ok: false, error: "channel_not_found" } });
	await send(callback({ type: "app_mention", user: "U2", text: `<@${BOT.user_id}> into the void`, ts: "1700000000.000800", channel: "C404" }));
	await until(() => app.logs().some((line) => line.msg === "slack: the handler failed" && line.error === "channel_not_found"), { ms: 5000 });
	await send(callback({ type: "app_mention", user: "U2", text: `<@${BOT.user_id}> still there?`, ts: "1700000000.000801", channel: "C1" }));
	const answered = await posts(sent, 2);
	assert.equal(answered.at(-1).body.text, "Hi Ana, you said: _still there?_");
});

// Socket Mode: a second server, given an app-level token, hears events over the stand-in's
// WebSocket instead of a route.
test("Socket Mode: connected with the app-level token, each envelope acknowledged and its event answered; a new connection when Slack asks, and after a drop", async () => {
	const { APP_TOKEN } = await import("./stand-in.mjs");
	const socketDb = testSqlite({ prefix: "rocx-slack-socket-" });
	const sent = slack.calls.length;
	const before = slack.connections;
	const socketApp = await startServer(built.server, { database: socketDb.url, env: { SLACK_BOT_TOKEN: TOKEN, SLACK_APP_TOKEN: APP_TOKEN, SLACK_SIGNING_SECRET: "", SLACK_API_URL: `${slack.url}/api` } });
	try {
		await until(() => slack.connections > before, { ms: 10000 });
		const opened = slack.calls.slice(sent).find((call) => call.method === "apps.connections.open");
		assert.equal(opened.headers.authorization, `Bearer ${APP_TOKEN}`, "asked with the app-level token");
		await until(() => socketApp.logs().some((line) => line.msg === "slack: connected over Socket Mode"), { ms: 5000 });

		const acked = slack.acks.length;
		slack.push({ envelope_id: "env-1", type: "events_api", accepts_response_payload: false, payload: { type: "event_callback", event_id: "EvSocket1", event: { type: "app_mention", user: "U2", text: `<@${BOT.user_id}> over the socket`, ts: "1700000000.000900", channel: "C1" } } });
		await until(() => slack.acks.length > acked, { ms: 5000 });
		assert.deepEqual(slack.acks.at(-1), { envelope_id: "env-1" });
		const [post] = await posts(sent);
		assert.equal(post.body.text, "Hi Ana, you said: _over the socket_");
		assert.equal(post.body.thread_ts, "1700000000.000900");

		// Slack asks for a new connection: one at once.
		const count = slack.connections;
		slack.push({ type: "disconnect", reason: "refresh_requested", debug_info: { host: "standin" } });
		await until(() => slack.connections > count, { ms: 5000 });

		// The connection drops: another, after a wait.
		const dropped = slack.connections;
		slack.drop();
		await until(() => slack.connections > dropped, { ms: 10000 });
		await until(() => socketApp.logs().some((line) => line.msg === "slack: the Socket Mode connection broke, connecting again"), { ms: 5000, what: "the broken connection on the log" });
	} finally {
		await socketApp.stop();
		await socketDb.drop();
	}
});
