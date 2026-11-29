// A stand-in for Slack, for packages/slack's tests: its Web API (`POST /api/<method>`, JSON, with the
// bot's token), answering as Slack does for the methods the package calls, and a file to download.
// It keeps every call (`calls`: the method, its body and headers), and answers what a test queued
// for a method first (`answer`), so a test can make Slack refuse or rate-limit. Socket Mode too:
// `apps.connections.open` (with the app-level token) answers the URL of a WebSocket the stand-in
// serves, which says `hello`, sends what a test gives it (`push`), and keeps what the app sends
// back (`acks`). Slack itself is never asked.
//
//   const slack = await slackStandIn();   // SLACK_API_URL=`${slack.url}/api`, SLACK_BOT_TOKEN=TOKEN
//   slack.answer("chat.postMessage", { status: 429, headers: { "retry-after": "0" }, body: { ok: false } });
import { createServer } from "node:http";
import { createHash } from "node:crypto";

/** The bot token the stand-in takes; any other is `invalid_auth`. */
export const TOKEN = "xoxb-acme-standin";

/** The app-level token Socket Mode takes. */
export const APP_TOKEN = "xapp-acme-standin";

/** Who the bot is (`auth.test`). */
export const BOT = { user_id: "UBOT", bot_id: "BBOT", user: "helpdesk" };

export async function slackStandIn() {
	let posted = 0;
	const slack = {
		url: "",
		/** Every Web API call, oldest first: `{ method, body, headers }`. */
		calls: [],
		/** What a thread holds (`conversations.replies`), by its `ts`. */
		threads: {},
		/** Answers queued per method, used before the usual one. */
		queued: {},
		/** Queues an answer for `method`: `{ status, headers, body }`. */
		answer(method, reply) {
			(slack.queued[method] ??= []).push(reply);
		},
		/** How many Socket Mode connections were opened, and the open one's socket. */
		connections: 0,
		socket: null,
		/** What the app sent over Socket Mode, parsed (its acknowledgements). */
		acks: [],
		/** Sends `value` (JSON) to the app over the open Socket Mode connection. */
		push(value) {
			slack.socket?.write(frame(JSON.stringify(value)));
		},
		/** Closes the open Socket Mode connection without a word, as a network that drops does. */
		drop() {
			slack.socket?.destroy();
			slack.socket = null;
		},
		/** The calls of `method`. */
		of(method) {
			return slack.calls.filter((call) => call.method === method);
		},
		close: () => {},
	};
	const usual = (method, body) => {
		switch (method) {
			case "auth.test":
				return { ok: true, url: "https://acme.slack.com/", team: "Acme", ...BOT };
			case "chat.postMessage":
				posted += 1;
				return { ok: true, channel: body.channel, ts: `1800000000.${String(posted).padStart(6, "0")}`, message: { text: body.text } };
			case "chat.update":
				return { ok: true, channel: body.channel, ts: body.ts };
			case "reactions.add":
			case "reactions.remove":
				return { ok: true };
			case "users.info":
				return { ok: true, user: { id: body.user, name: "ana", profile: { display_name: "Ana", real_name: "Ana Acme" } } };
			case "conversations.replies":
				return { ok: true, messages: slack.threads[body.ts] ?? [] };
			case "conversations.history":
				return { ok: true, messages: [] };
			default:
				return { ok: false, error: "unknown_method" };
		}
	};
	const server = createServer((request, response) => {
		if (request.url === "/api/apps.connections.open" && request.method === "POST") {
			slack.calls.push({ method: "apps.connections.open", body: {}, headers: request.headers });
			request.resume();
			const ok = request.headers.authorization === `Bearer ${APP_TOKEN}`;
			const body = ok ? { ok: true, url: `ws://127.0.0.1:${server.address().port}/socket?ticket=${slack.connections + 1}` } : { ok: false, error: "invalid_auth" };
			return response.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(body));
		}
		let text = "";
		request.on("data", (chunk) => (text += chunk));
		request.on("end", () => {
			if (request.method === "GET" && request.url === "/files/report.txt") {
				if (request.headers.authorization !== `Bearer ${TOKEN}`) return response.writeHead(403).end();
				return response.writeHead(200, { "content-type": "text/plain" }).end("the report");
			}
			const method = (request.url ?? "").replace(/^\/api\//, "");
			if (request.method !== "POST" || method === request.url) return response.writeHead(404).end();
			const body = text ? JSON.parse(text) : {};
			slack.calls.push({ method, body, headers: request.headers });
			const reply = slack.queued[method]?.shift() ?? { status: 200, body: request.headers.authorization === `Bearer ${TOKEN}` ? usual(method, body) : { ok: false, error: "invalid_auth" } };
			response.writeHead(reply.status ?? 200, { "content-type": "application/json", ...(reply.headers ?? {}) }).end(JSON.stringify(reply.body));
		});
	});
	server.on("upgrade", (request, socket) => {
		if (!request.url.startsWith("/socket")) return socket.destroy();
		const accept = createHash("sha1").update(`${request.headers["sec-websocket-key"]}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest("base64");
		socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`);
		slack.connections += 1;
		slack.socket = socket;
		let pending = Buffer.alloc(0);
		socket.on("data", (chunk) => {
			pending = Buffer.concat([pending, chunk]);
			for (;;) {
				const read = unframe(pending);
				if (!read) break;
				pending = pending.subarray(read.length);
				if (read.opcode === 0x1) slack.acks.push(JSON.parse(read.payload.toString("utf8")));
				if (read.opcode === 0x8) socket.end();
			}
		});
		socket.on("error", () => {});
		socket.write(frame(JSON.stringify({ type: "hello", num_connections: 1, debug_info: { host: "standin" }, connection_info: { app_id: "A1" } })));
	});
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	slack.url = `http://127.0.0.1:${server.address().port}`;
	slack.close = () =>
		new Promise((resolve) => {
			slack.socket?.destroy();
			server.closeAllConnections();
			server.close(resolve);
		});
	return slack;
}

/** A server's text frame (unmasked), as RFC 6455 writes one. */
function frame(text) {
	const payload = Buffer.from(text, "utf8");
	const head = payload.length < 126 ? Buffer.from([0x81, payload.length]) : payload.length < 65536 ? Buffer.from([0x81, 126, payload.length >> 8, payload.length & 0xff]) : Buffer.concat([Buffer.from([0x81, 127]), (() => { const size = Buffer.alloc(8); size.writeBigUInt64BE(BigInt(payload.length)); return size; })()]);
	return Buffer.concat([head, payload]);
}

/** A client's frame (masked) at the start of `bytes`: its opcode, payload and length; null until whole. */
function unframe(bytes) {
	if (bytes.length < 2) return null;
	const opcode = bytes[0] & 0x0f;
	let size = bytes[1] & 0x7f;
	let at = 2;
	if (size === 126) {
		if (bytes.length < 4) return null;
		size = bytes.readUInt16BE(2);
		at = 4;
	} else if (size === 127) {
		if (bytes.length < 10) return null;
		size = Number(bytes.readBigUInt64BE(2));
		at = 10;
	}
	const masked = (bytes[1] & 0x80) !== 0;
	const key = masked ? bytes.subarray(at, at + 4) : null;
	if (masked) at += 4;
	if (bytes.length < at + size) return null;
	const payload = Buffer.from(bytes.subarray(at, at + size));
	if (key) for (let i = 0; i < payload.length; i += 1) payload[i] ^= key[i % 4];
	return { opcode, payload, length: at + size };
}
