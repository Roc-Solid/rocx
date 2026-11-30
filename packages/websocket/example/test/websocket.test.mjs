// packages/websocket against a WebSocket server written here (node:http's `upgrade` event, frames
// read and written by hand, no npm dependencies): the example app (..) built, started with FEED_URL
// pointed at it, and driven through POST /session (a session step by step) and POST /listen (a
// heartbeat loop, as Discord's Gateway wants). Each path on the server behaves its own way: it
// echoes, sends a message in parts, a large one, a ping, nothing, a close, a frame too large, an
// accept key that isn't right. The server checks what the app sent too: the token, every frame
// masked with a key of its own, the close codes. Without FEED_URL the app doesn't start.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer, testSqlite } from "../../../testing/index.mjs";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..");
const TOKEN = "acme-token-1";
const GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
const [CONTINUATION, TEXT, BINARY, CLOSE, PING, PONG] = [0x0, 0x1, 0x2, 0x8, 0x9, 0xa];

const acceptOf = (key) => createHash("sha1").update(key + GUID).digest("base64");
const sum = (bytes) => bytes.reduce((total, byte) => total + byte, 0);
/** `count` bytes: 0, 1, … 255, 0, 1, … (the app's `binary <count>` step sends these). */
const counted = (count) => Buffer.from(Array.from({ length: count }, (_, at) => at % 256));

/** A frame from the server: unmasked, unless `mask` (which a server must never do). */
function frame(op, payload, { fin = true, mask = null } = {}) {
	const body = Buffer.from(payload);
	const count = body.length;
	const masked = mask ? 0x80 : 0;
	let header;
	if (count < 126) header = Buffer.from([(fin ? 0x80 : 0) | op, masked | count]);
	else if (count < 65536) {
		header = Buffer.from([(fin ? 0x80 : 0) | op, masked | 126, 0, 0]);
		header.writeUInt16BE(count, 2);
	} else {
		header = Buffer.from([(fin ? 0x80 : 0) | op, masked | 127, 0, 0, 0, 0, 0, 0, 0, 0]);
		header.writeBigUInt64BE(BigInt(count), 2);
	}
	if (!mask) return Buffer.concat([header, body]);
	return Buffer.concat([header, mask, Buffer.from(body.map((byte, at) => byte ^ mask[at % 4]))]);
}

/** Reads the client's frames off `socket` as they come: `each({ fin, op, payload, mask, length })`,
 * the payload unmasked, `length` the form its length took (7, 16 or 64 bits). */
function readFrames(socket, each) {
	let buffered = Buffer.alloc(0);
	socket.on("data", (chunk) => {
		buffered = Buffer.concat([buffered, chunk]);
		for (;;) {
			if (buffered.length < 2) return;
			const fin = (buffered[0] & 0x80) !== 0;
			const op = buffered[0] & 0x0f;
			const masked = (buffered[1] & 0x80) !== 0;
			let count = buffered[1] & 0x7f;
			let at = 2;
			let length = 7;
			if (count === 126) {
				if (buffered.length < 4) return;
				count = buffered.readUInt16BE(2);
				[at, length] = [4, 16];
			} else if (count === 127) {
				if (buffered.length < 10) return;
				count = Number(buffered.readBigUInt64BE(2));
				[at, length] = [10, 64];
			}
			const mask = masked ? Buffer.from(buffered.subarray(at, at + 4)) : null;
			if (masked) at += 4;
			if (buffered.length < at + count) return;
			const payload = Buffer.from(buffered.subarray(at, at + count));
			if (mask) for (let i = 0; i < count; i++) payload[i] ^= mask[i % 4];
			buffered = buffered.subarray(at + count);
			each({ fin, op, payload, mask, length });
		}
	});
}

/** The WebSocket server: what it was asked (`upgrades`), every frame the app sent (`frames`), and
 * each close frame's code and reason (`closes`), each with its path. */
async function feed() {
	const seen = { upgrades: [], frames: [], closes: [] };
	const server = createServer((_request, response) => response.writeHead(426).end());
	const sockets = new Set();
	server.on("upgrade", (request, socket) => {
		sockets.add(socket);
		socket.on("close", () => sockets.delete(socket));
		socket.on("error", () => {});
		const path = new URL(request.url, "http://feed.example.com").pathname;
		seen.upgrades.push({ path, url: request.url, headers: request.headers });
		if (request.headers.authorization !== `Bearer ${TOKEN}`) {
			socket.end("HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n");
			return;
		}
		if (path === "/refuse") {
			socket.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n");
			return;
		}
		const key = request.headers["sec-websocket-key"];
		const accept = path === "/bad-accept" ? acceptOf("AAAAAAAAAAAAAAAAAAAAAA==") : acceptOf(key);
		socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`);
		const send = (op, payload, options) => socket.write(frame(op, payload, options));
		let closed = false;
		readFrames(socket, (got) => {
			seen.frames.push({ path, ...got });
			if (got.op === CLOSE) {
				seen.closes.push({ path, code: got.payload.length >= 2 ? got.payload.readUInt16BE(0) : 1005, reason: got.payload.subarray(2).toString() });
				if (!closed) send(CLOSE, got.payload);
				closed = true;
				socket.end();
			} else if (got.op === PING) {
				send(PONG, got.payload);
			} else if (path === "/ping" && got.op === PONG) {
				send(TEXT, `pong: ${got.payload}`);
			} else if (path === "/listen" && got.op === TEXT) {
				const beat = JSON.parse(got.payload.toString());
				if (beat.op === 1) send(TEXT, JSON.stringify({ op: 11, d: beat.d }));
			} else if (got.op === TEXT || got.op === BINARY) {
				send(got.op, got.payload);
			}
		});
		// What each path does as it opens.
		if (path === "/fragments") {
			// "Hello, world" in three parts with a ping between them, then three bytes in two.
			send(TEXT, "Hel", { fin: false });
			send(PING, "mid");
			send(CONTINUATION, "lo, ", { fin: false });
			send(CONTINUATION, "world");
			send(BINARY, [1, 2], { fin: false });
			send(CONTINUATION, [3]);
		} else if (path === "/large") {
			// 100,000 bytes of text (a 64-bit length), written a few KiB at a time, then 70,000 bytes.
			const text = frame(TEXT, "abcdefghij".repeat(10000));
			let at = 0;
			const next = () => {
				if (socket.destroyed) return;
				if (at >= text.length) return send(BINARY, counted(70000));
				socket.write(text.subarray(at, at + 7000));
				at += 7000;
				setTimeout(next, 2);
			};
			next();
		} else if (path === "/ping") {
			send(PING, "are you there?");
		} else if (path === "/close") {
			closed = true;
			send(CLOSE, Buffer.concat([Buffer.from([0x0f, 0xa1]), Buffer.from("going away")]));
		} else if (path === "/drop") {
			setTimeout(() => socket.destroy(), 50);
		} else if (path === "/huge") {
			// A frame that says it is 17 MiB long, and a few of its bytes.
			const header = Buffer.from([0x82, 127, 0, 0, 0, 0, 0, 0, 0, 0]);
			header.writeBigUInt64BE(BigInt(17 * 1024 * 1024), 2);
			socket.write(Buffer.concat([header, Buffer.alloc(100)]));
		} else if (path === "/masked") {
			send(TEXT, "hidden", { mask: Buffer.from([1, 2, 3, 4]) });
		} else if (path === "/listen") {
			send(TEXT, JSON.stringify({ op: 10, d: { heartbeat_interval: 150 } }));
		}
	});
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	return {
		seen,
		url: `ws://127.0.0.1:${server.address().port}`,
		close: () => {
			for (const socket of sockets) socket.destroy();
			return new Promise((resolve) => server.close(resolve));
		},
	};
}

let built;
let ws;
let app;
// The example names no database, so it is a SQLite one (D-105): a file of the tests' own.
const db = testSqlite({ prefix: "rocx-websocket-" });

before(async () => {
	built = await buildForTests(dir, { client: false, opt: process.env.ROCX_TEST_OPT ?? "dev" });
	ws = await feed();
	app = await startServer(built.server, { database: db.url, env: { FEED_URL: ws.url, FEED_TOKEN: TOKEN } });
});

after(async () => {
	await app?.stop();
	await ws?.close();
	await db.drop();
});

/** A session on `path`: each line the app answers. */
async function session(path, steps, token = TOKEN) {
	const answer = await app.client().json("/session", { path, token, steps });
	assert.equal(answer.status, 200, answer.text);
	return answer.json();
}

const framesOn = (path) => ws.seen.frames.filter((each) => each.path === path);
const closesOn = (path) => ws.seen.closes.filter((each) => each.path === path);

test("connects with the caller's header, the handshake's own as RFC 6455 has them; text both ways; its close, answered", async () => {
	assert.deepEqual(await session("/echo?room=1", ["send hello, Acme", "receive 2000", "send é ✓", "receive 2000", "close 1000 done"]), ["open", "text hello, Acme", "text é ✓", "closed it"]);
	const upgrade = ws.seen.upgrades.find((each) => each.url === "/echo?room=1");
	assert.equal(upgrade.headers.authorization, `Bearer ${TOKEN}`, "the caller's header");
	assert.equal(upgrade.headers.host, ws.url.replace("ws://", ""));
	assert.equal(upgrade.headers.upgrade, "websocket");
	assert.equal(upgrade.headers.connection, "Upgrade");
	assert.equal(upgrade.headers["sec-websocket-version"], "13");
	assert.equal(Buffer.from(upgrade.headers["sec-websocket-key"], "base64").length, 16, "16 random bytes");
	assert.deepEqual(closesOn("/echo"), [{ path: "/echo", code: 1000, reason: "done" }], "the app's close frame");
	const frames = framesOn("/echo");
	assert.ok(frames.every((each) => each.mask), "every frame the client sends is masked");
	assert.equal(new Set(frames.map((each) => each.mask.toString("hex"))).size, frames.length, "each with a key of its own");
});

test("a token the server refuses: the upgrade's status is the error", async () => {
	const [line] = await session("/echo", [], "wrong");
	assert.match(line, /^error ws:\/\/127\.0\.0\.1:\d+\/echo: the server answered 401 Unauthorized, not 101 Switching Protocols$/);
	const [refused] = await session("/refuse", []);
	assert.match(refused, /answered 403 Forbidden/);
});

test("an accept key that isn't the one for the key sent: refused", async () => {
	const [line] = await session("/bad-accept", ["send never"]);
	assert.match(line, /^error .*the server's Sec-WebSocket-Accept isn't the one for the key sent$/);
	assert.equal(framesOn("/bad-accept").length, 0, "nothing was sent");
});

test("a message in parts, with a ping between them: joined, the ping answered on the way", async () => {
	assert.deepEqual(await session("/fragments", ["receive 2000", "receive 2000"]), ["open", "text Hello, world", "binary 3 bytes, sum 6"]);
	const pongs = framesOn("/fragments").filter((each) => each.op === PONG);
	assert.deepEqual(pongs.map((each) => each.payload.toString()), ["mid"], "the ping's payload, back");
});

test("large messages: 100,000 bytes coming in pieces, and 100,000 sent, both with a 64-bit length", async () => {
	const text = Buffer.from("abcdefghij".repeat(10000));
	assert.deepEqual(await session("/large", ["receive 5000", "receive 5000"]), ["open", `text 100000 bytes, sum ${sum(text)}`, `binary 70000 bytes, sum ${sum(counted(70000))}`]);
	assert.deepEqual(await session("/echo", ["binary 100000", "receive 5000", "binary 300", "receive 5000"]), ["open", `binary 100000 bytes, sum ${sum(counted(100000))}`, `binary 300 bytes, sum ${sum(counted(300))}`]);
	const sent = framesOn("/echo").filter((each) => each.op === BINARY);
	assert.deepEqual(
		sent.map((each) => [each.payload.length, each.length]),
		[
			[100000, 64],
			[300, 16],
		],
	);
	assert.ok(sent[0].payload.equals(counted(100000)), "every byte, unmasked as sent");
});

test("a ping from the server: answered with its payload, and the server's next message read", async () => {
	assert.deepEqual(await session("/ping", ["receive 2000"]), ["open", "text pong: are you there?"]);
	assert.deepEqual(await session("/echo", ["ping hi", "send after", "receive 2000"]), ["open", "text after"], "a pong to the app's own ping is passed over");
});

test("a quiet socket: Quiet within the time given, and the socket still works after", async () => {
	const lines = await session("/echo", ["receive 300", "send still here", "receive 2000", "receive 0"]);
	assert.equal(lines.length, 4, lines.join("\n"));
	const quiet = Number(/^quiet after (\d+) ms$/.exec(lines[1])?.[1]);
	assert.ok(quiet >= 300 && quiet < 2000, lines[1]);
	assert.equal(lines[2], "text still here");
	assert.match(lines[3], /^quiet after \d+ ms$/, "nothing waiting: quiet at once");
});

test("the server closes with a code and a reason: Closed, its code answered", async () => {
	assert.deepEqual(await session("/close", ["receive 2000", "send gone"]), ["open", "closed 4001 going away", "error the socket is closed"]);
	assert.deepEqual(
		closesOn("/close").map((each) => each.code),
		[4001],
		"the app's answer echoes the code",
	);
	assert.deepEqual(await session("/drop", ["receive 2000"]), ["open", "closed 1006 the connection ended without a close frame"]);
});

test("a server that breaks the protocol: a frame past 16 MiB refused before its bytes come (1009); a masked frame (1002)", async () => {
	const [, huge] = await session("/huge", ["receive 2000"]);
	assert.equal(huge, "error a message of 17825792 bytes, past the limit of 16777216");
	assert.deepEqual(
		closesOn("/huge").map((each) => each.code),
		[1009],
	);
	const [, masked] = await session("/masked", ["receive 2000"]);
	assert.equal(masked, "error the server masked a frame");
	assert.deepEqual(
		closesOn("/masked").map((each) => each.code),
		[1002],
	);
});

test("a heartbeat loop (Feed.listen!): heartbeats sent on time while the feed is quiet, each acknowledged", async () => {
	const answer = await app.client().json("/listen", { ms: 800, beat_ms: 150 });
	assert.equal(answer.status, 200, answer.text);
	const { heard, beats } = answer.json();
	assert.equal(heard[0], JSON.stringify({ op: 10, d: { heartbeat_interval: 150 } }));
	assert.ok(beats >= 3 && beats <= 5, `${beats} heartbeats in 800 ms, one every 150 ms`);
	const acks = heard.slice(1).map((text) => JSON.parse(text));
	assert.deepEqual(
		acks.map((ack) => ack.op),
		acks.map(() => 11),
	);
	assert.ok(acks.length >= beats - 1, "each acknowledged (the last may come after the close)");
	const sent = framesOn("/listen").filter((each) => each.op === TEXT).map((each) => JSON.parse(each.payload.toString()));
	assert.deepEqual(
		sent.map((beat) => beat.d),
		Array.from({ length: beats }, (_, at) => at + 1),
	);
	assert.deepEqual(closesOn("/listen").at(-1)?.code, 1000, "closed when done");
});

test("without FEED_URL (or with it empty) the server doesn't start, saying so: the example has nothing to follow", async () => {
	const own = testSqlite({ prefix: "rocx-websocket-unset-" });
	try {
		await assert.rejects(startServer(built.server, { database: own.url, dev: true, env: { FEED_URL: " ", FEED_TOKEN: TOKEN } }), /FEED_URL isn't set: the feed's address/);
	} finally {
		await own.drop();
	}
});
