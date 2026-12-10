// packages/oauth (D-257), through its example app: an app as its own OAuth authorization server for
// the agents that act for its people. Discovery (the server's metadata and the resource's, and the
// 401 that points to them); an agent registering (RFC 7591), and refused; the consent page (signed
// in, never framed, a problem shown, a refusal sent back to the agent, a decline) and an approval
// for one of the person's spaces; the token endpoint (a code once, PKCE, the client and redirect URI
// it was issued to, refresh tokens rotated, one used twice revoking its grant); the agents' API with
// an access token; an agent known by its metadata document (served by the test, on this machine,
// which `--dev` lets it be); the person's agents listed and revoked; a tenant's grants listed,
// revoked and forgotten; a person whose account is gone refused tokens (`allowed!`); and an issuer
// that isn't one stopping the server. The example is built for SQLite (always) and for Postgres
// (when DATABASE_URL is set), each in build/<database>/app with one route more (/test/store), and
// served under `--dev` (the dev sign-in signs people in).
//
//   node --test 'packages/oauth/example/test/*.test.mjs'
import { describe, test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer, testDatabase, testSqlite } from "../../../testing/index.mjs";

const example = join(dirname(fileURLToPath(import.meta.url)), "..");

/** The route the tests add: what packages/oauth keeps for a tenant or a person, and an account gone. */
const storeRoute = `import pf.Server
import pf.Endpoint
import auth.Auth
import oauth.OAuth

## POST /test/store: as the body's \`op\` says, a tenant's grants' ids (\`list\`), one of them revoked
## (\`revoke\`), or all forgotten (\`forget-tenant\`); everything packages/oauth keeps for a person
## forgotten (\`forget-person\`); or a person's account gone (\`drop-account\`, packages/auth's
## \`Auth.forget!\`), their grants kept. Written by packages/oauth's tests into the app they build; the
## example has none.
post! : { request : Server.Request, params : {}, context : c, body : { op : Str, tenant : Str, grant : Str, user : Str } } => Try(Str, Endpoint.Refusal)
post! = |{ body, .. }|
	match body.op {
		"list" => {
			grants = OAuth.grants!(Tenant(body.tenant))?
			Ok(Str.join_with(grants.map(|grant| grant.id), " "))
		}
		"revoke" =>
			match OAuth.revoke!({ grant: body.grant, of: Tenant(body.tenant) })? {
				Revoked => Ok("revoked")
				Missing => Ok("missing")
			}
		"forget-tenant" => {
			OAuth.forget!(Tenant(body.tenant))?
			Ok("forgotten")
		}
		"forget-person" => {
			OAuth.forget!(User(body.user))?
			Ok("forgotten")
		}
		"drop-account" => {
			Auth.forget!(body.user)?
			Ok("dropped")
		}
		_ => Err(BadRequest("no such op: \${body.op}"))
	}
`;

/** The example, copied to build/<database>/app for `database`, with the test's route. */
function app(database) {
	const dir = join(example, "build", database, "app");
	rmSync(dir, { recursive: true, force: true });
	mkdirSync(dir, { recursive: true });
	for (const each of ["routes", "Accounts.roc", "Consent.roc", "Middlewares.roc"]) cpSync(join(example, each), join(dir, each), { recursive: true });
	const main = readFileSync(join(example, "main.roc"), "utf8")
		.replaceAll('"../', '"../../../../')
		.replace('database: Sqlite("data/oauth.db")', `database: ${database === "sqlite" ? 'Sqlite("data/oauth.db")' : "Postgres"}`);
	assert.match(main, database === "sqlite" ? /Sqlite\("data\/oauth.db"\)/ : /database: Postgres/, "the database written");
	writeFileSync(join(dir, "main.roc"), main);
	mkdirSync(join(dir, "routes", "test", "store"), { recursive: true });
	writeFileSync(join(dir, "routes", "test", "store", "+server.roc"), storeRoute);
	return dir;
}

/** A PKCE pair (RFC 7636, S256). */
function pkce() {
	const verifier = randomBytes(32).toString("base64url");
	return { verifier, challenge: createHash("sha256").update(verifier).digest("base64url") };
}

/** The agent's redirect URI on this computer, as an app's (RFC 8252): its port is any. */
const REDIRECT = "http://127.0.0.1/auth/callback";
const AT_PORT = "http://127.0.0.1:53682/auth/callback";

const databases = ["sqlite", ...(process.env.DATABASE_URL ? ["postgres"] : [])];

for (const database of databases) {
	describe(`on ${database === "sqlite" ? "SQLite" : "Postgres"}`, () => {
		let built;
		let db;
		let server;
		let issuer;
		let resource;
		let documents;

		before(async () => {
			built = await buildForTests(app(database), { client: false, opt: process.env.ROCX_TEST_OPT ?? "dev" });
			db = database === "sqlite" ? testSqlite() : await testDatabase();
			server = await startServer(built.server, { database: db.url, dev: true });
			const metadata = await (await fetch(`${server.url}/.well-known/oauth-authorization-server`)).json();
			issuer = metadata.issuer;
			resource = `${issuer}/agent`;
			// Client ID Metadata Documents, served on this machine: each path's JSON.
			const served = new Map();
			documents = createServer((request, response) => {
				const body = served.get(request.url);
				if (body === undefined) return response.writeHead(404).end();
				response.writeHead(200, { "content-type": "application/json" }).end(body);
			});
			await new Promise((resolve) => documents.listen(0, "127.0.0.1", resolve));
			documents.serve = (path, value) => {
				served.set(path, JSON.stringify(value));
				return `http://127.0.0.1:${documents.address().port}${path}`;
			};
		});

		after(async () => {
			await server?.stop();
			documents?.close();
			await db?.drop();
		});

		/** Posts to the token endpoint as an agent does: from its own process, no Origin, no cookie. */
		const token = (fields) =>
			fetch(`${server.url}/oauth/token`, { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded" }, body: new URLSearchParams(fields).toString() });

		/** Registers an agent (RFC 7591). */
		const register = (metadata, headers = { "content-type": "application/json" }) =>
			fetch(`${server.url}/oauth/register`, { method: "POST", headers, body: typeof metadata === "string" ? metadata : JSON.stringify(metadata) });

		/** An agent that registered: its client_id. */
		async function registered(name = "Agent") {
			const answer = await register({ client_name: name, redirect_uris: [REDIRECT], grant_types: ["authorization_code", "refresh_token"], response_types: ["code"], token_endpoint_auth_method: "none" });
			assert.equal(answer.status, 201);
			return (await answer.json()).client_id;
		}

		/** The query of an authorization request. */
		const query = (fields) => new URLSearchParams({ response_type: "code", redirect_uri: AT_PORT, state: "state-1", code_challenge_method: "S256", resource, ...fields }).toString();

		/** Someone signed in (the dev sign-in): their client, and their id. */
		async function person(email) {
			const client = server.client();
			const signed = await client.post("/auth/dev", { email, then: "/" });
			assert.equal(signed.location, "/");
			return client;
		}

		/** A person's approval of an agent's request, for a space: where it sends them back to. */
		async function approve(client, asked, space = "Team") {
			const page = await client.get(`/oauth/authorize?${asked}`);
			assert.equal(page.status, 200, page.text);
			const answer = await client.post("/api/oauth/authorize", { params: asked, space, choice: "approve" });
			assert.equal(answer.status, 303, answer.text);
			return new URL(answer.location);
		}

		/** Everything an agent does to connect: registered, approved, the code traded for tokens. */
		async function connected(client, { space = "Team", name = "Agent" } = {}) {
			const client_id = await registered(name);
			const { verifier, challenge } = pkce();
			const back = await approve(client, query({ client_id, code_challenge: challenge }), space);
			const answer = await token({ grant_type: "authorization_code", code: back.searchParams.get("code"), code_verifier: verifier, client_id, redirect_uri: AT_PORT, resource });
			assert.equal(answer.status, 200);
			return { client_id, ...(await answer.json()) };
		}

		/** The agents' API, with an access token. */
		const agent = (access) => fetch(`${server.url}/agent`, { headers: access ? { authorization: `Bearer ${access}` } : {} });

		/** One of the test's operations on the server. */
		async function store(op, { tenant = "", grant = "", user = "" } = {}) {
			const answer = await server.client().json("/test/store", { op, tenant, grant, user });
			assert.equal(answer.status, 200, answer.text);
			return answer.json();
		}

		/** The id of the user signed in with `email`. */
		const userOf = async (email) => (await db.sql`select id from auth_users where email = ${email}`)[0].id;

		test("discovery: the server's metadata, the resource's, and the 401 that points to them", async () => {
			const answer = await fetch(`${server.url}/.well-known/oauth-authorization-server`);
			assert.equal(answer.headers.get("access-control-allow-origin"), "*");
			const metadata = await answer.json();
			assert.equal(metadata.authorization_endpoint, `${issuer}/oauth/authorize`);
			assert.equal(metadata.token_endpoint, `${issuer}/oauth/token`);
			assert.equal(metadata.registration_endpoint, `${issuer}/oauth/register`);
			assert.deepEqual(metadata.code_challenge_methods_supported, ["S256"]);
			assert.deepEqual(metadata.token_endpoint_auth_methods_supported, ["none"]);
			assert.equal(metadata.client_id_metadata_document_supported, true);
			assert.equal((await fetch(`${server.url}/.well-known/oauth-authorization-server`, { method: "POST" })).status, 405);
			const none = await agent();
			assert.equal(none.status, 401);
			assert.equal(none.headers.get("www-authenticate"), `Bearer resource_metadata="${issuer}/.well-known/oauth-protected-resource/agent"`);
			const described = await (await fetch(`${server.url}/.well-known/oauth-protected-resource/agent`)).json();
			assert.equal(described.resource, resource);
			assert.deepEqual(described.authorization_servers, [issuer]);
			assert.equal((await agent("not-a-token")).status, 401);
		});

		test("an agent registers: a client_id of its own, a public client whatever it asks; what it can't register as is refused", async () => {
			const answer = await register({ client_name: " Agent ", redirect_uris: [REDIRECT, "https://agent.example/cb"], token_endpoint_auth_method: "client_secret_basic" });
			assert.equal(answer.status, 201);
			assert.equal(answer.headers.get("cache-control"), "no-store");
			const client = await answer.json();
			assert.match(client.client_id, /^[\w-]{43}$/);
			assert.equal(client.client_name, "Agent");
			assert.deepEqual(client.redirect_uris, [REDIRECT, "https://agent.example/cb"]);
			assert.equal(client.token_endpoint_auth_method, "none");
			assert.equal(client.client_secret, undefined);
			assert.ok(Math.abs(client.client_id_issued_at - Date.now() / 1000) < 60);
			const [row] = await db.sql`select name, redirect_uris from oauth_clients where id = ${client.client_id}`;
			assert.deepEqual({ ...row }, { name: "Agent", redirect_uris: `${REDIRECT}\nhttps://agent.example/cb` });
			const refused = async (body, error, headers) => {
				const said = await register(body, headers);
				assert.equal(said.status, 400, JSON.stringify(body));
				assert.equal((await said.json()).error, error);
			};
			await refused({ client_name: "Agent" }, "invalid_redirect_uri");
			await refused({ client_name: "Agent", redirect_uris: ["http://agent.example/cb"] }, "invalid_redirect_uri");
			await refused({ client_name: "Agent", redirect_uris: ["agent://cb"] }, "invalid_redirect_uri");
			await refused({ redirect_uris: [REDIRECT] }, "invalid_client_metadata");
			await refused({ client_name: "Agent", redirect_uris: [REDIRECT], grant_types: ["client_credentials"] }, "invalid_client_metadata");
			await refused("not json", "invalid_client_metadata");
			await refused(JSON.stringify({ client_name: "Agent", redirect_uris: [REDIRECT] }), "invalid_client_metadata", { "content-type": "text/plain" });
			await refused({ client_name: "x".repeat(6000), redirect_uris: [REDIRECT] }, "invalid_client_metadata");
			assert.equal((await fetch(`${server.url}/oauth/register`)).status, 405);
		});

		test("a person approves a registered agent for a space: the code once, for its PKCE verifier, traded for tokens; the API acts as them, there", async () => {
			const ada = await person("ada@example.com");
			const client_id = await registered("Ada's agent");
			const { verifier, challenge } = pkce();
			const asked = query({ client_id, code_challenge: challenge });
			const page = await ada.get(`/oauth/authorize?${asked}`);
			assert.equal(page.headers.get("x-frame-options"), "DENY");
			assert.match(page.headers.get("content-security-policy"), /frame-ancestors 'none'/);
			const data = await ada.read(`/api/oauth/authorize?${asked}`);
			assert.deepEqual(data.agent, { name: "Ada's agent", known: "Registered" });
			assert.equal(data.email, "ada@example.com");
			assert.equal(data.redirect_host, "127.0.0.1");
			assert.equal(data.loopback, true);
			assert.deepEqual(data.spaces, ["Personal", "Team"]);
			const back = await approve(ada, asked, "Team");
			assert.equal(`${back.origin}${back.pathname}`, AT_PORT);
			assert.equal(back.searchParams.get("state"), "state-1");
			assert.equal(back.searchParams.get("iss"), issuer);
			const code = back.searchParams.get("code");
			const fields = { grant_type: "authorization_code", code, code_verifier: verifier, client_id, redirect_uri: AT_PORT, resource };
			const answer = await token(fields);
			assert.equal(answer.status, 200);
			assert.equal(answer.headers.get("cache-control"), "no-store");
			const tokens = await answer.json();
			assert.equal(tokens.token_type, "Bearer");
			assert.equal(tokens.expires_in, 3600);
			const again = await token(fields);
			assert.equal(again.status, 400);
			assert.equal((await again.json()).error, "invalid_grant", "a code works once");
			const acting = await agent(tokens.access_token);
			assert.equal(acting.status, 200);
			assert.deepEqual(await acting.json(), { user: await userOf("ada@example.com"), space: "Team", agent: "Ada's agent" });
			const kept = await db.sql`select id from oauth_tokens`;
			assert.ok(kept.every((row) => row.id !== tokens.access_token && row.id !== tokens.refresh_token), "tokens are kept as their hashes");
		});

		test("the token endpoint refuses a wrong verifier, another client or redirect URI, another resource, no form, another grant type", async () => {
			const bea = await person("bea@example.com");
			const client_id = await registered();
			const tried = async (changes, error, status = 400) => {
				const { verifier, challenge } = pkce();
				const back = await approve(bea, query({ client_id, code_challenge: challenge }));
				const said = await token({ grant_type: "authorization_code", code: back.searchParams.get("code"), code_verifier: verifier, client_id, redirect_uri: AT_PORT, ...changes });
				assert.equal(said.status, status, JSON.stringify(changes));
				assert.equal((await said.json()).error, error, JSON.stringify(changes));
			};
			await tried({ code_verifier: pkce().verifier }, "invalid_grant");
			await tried({ client_id: await registered() }, "invalid_grant");
			await tried({ redirect_uri: "http://127.0.0.1:1/auth/callback" }, "invalid_grant");
			await tried({ resource: "https://elsewhere.example/agent" }, "invalid_target");
			await tried({ code_verifier: "" }, "invalid_request");
			const json = await fetch(`${server.url}/oauth/token`, { method: "POST", headers: { "content-type": "application/json" }, body: "{}" });
			assert.equal(json.status, 400);
			assert.equal((await json.json()).error, "invalid_request");
			const other = await token({ grant_type: "client_credentials" });
			assert.equal((await other.json()).error, "unsupported_grant_type");
			assert.equal((await fetch(`${server.url}/oauth/token`)).status, 405);
		});

		test("refresh tokens rotate; one used twice revokes the grant, and its access tokens stop working", async () => {
			const cy = await person("cy@example.com");
			const first = await connected(cy);
			const refreshed = await token({ grant_type: "refresh_token", refresh_token: first.refresh_token, client_id: first.client_id, resource });
			assert.equal(refreshed.status, 200);
			const second = await refreshed.json();
			assert.notEqual(second.refresh_token, first.refresh_token);
			assert.equal((await agent(second.access_token)).status, 200);
			const elsewhere = await token({ grant_type: "refresh_token", refresh_token: second.refresh_token, client_id: await registered() });
			assert.equal((await elsewhere.json()).error, "invalid_grant", "another client's refresh is refused");
			const reused = await token({ grant_type: "refresh_token", refresh_token: first.refresh_token, client_id: first.client_id });
			assert.equal(reused.status, 400);
			assert.match((await reused.json()).error_description, /already used/);
			assert.equal((await agent(second.access_token)).status, 401, "the grant is revoked");
			const after = await token({ grant_type: "refresh_token", refresh_token: second.refresh_token, client_id: first.client_id });
			assert.equal((await after.json()).error, "invalid_grant");
		});

		test("an agent known by its metadata document: fetched as it asks, its host on the consent page; refused when the document is wrong", async () => {
			const dee = await person("dee@example.com");
			const client_id = documents.serve("/agent.json", { client_id: "placeholder" });
			documents.serve("/agent.json", { client_id, client_name: "Documented", redirect_uris: [REDIRECT], token_endpoint_auth_method: "none" });
			const { verifier, challenge } = pkce();
			const asked = query({ client_id, code_challenge: challenge });
			const data = await dee.read(`/api/oauth/authorize?${asked}`);
			assert.deepEqual(data.agent, { name: "Documented", known: { Document: "127.0.0.1" } });
			const back = await approve(dee, asked, "Personal");
			const answer = await token({ grant_type: "authorization_code", code: back.searchParams.get("code"), code_verifier: verifier, client_id, redirect_uri: AT_PORT });
			assert.equal(answer.status, 200);
			assert.deepEqual(await (await agent((await answer.json()).access_token)).json(), { user: await userOf("dee@example.com"), space: "Personal", agent: "Documented" });
			assert.equal(Number((await db.sql`select count(*) as n from oauth_clients where id = ${client_id}`)[0].n), 0, "nothing is kept of it but its grant");
			const wrong = documents.serve("/wrong.json", { client_id: "https://elsewhere.example/c", client_name: "Wrong", redirect_uris: [REDIRECT] });
			const shown = await dee.read(`/api/oauth/authorize?${query({ client_id: wrong, code_challenge: challenge })}`);
			assert.equal(shown.problem, "The client's metadata names a different client_id.");
			const missing = `http://127.0.0.1:${documents.address().port}/missing.json`;
			assert.equal((await dee.read(`/api/oauth/authorize?${query({ client_id: missing, code_challenge: challenge })}`)).problem, "The client's metadata answered 404.");
		});

		test("the consent page: a problem shown to the person, a refusal sent back to the agent, a decline", async () => {
			const eve = await person("eve@example.com");
			const client_id = await registered();
			const { challenge } = pkce();
			const unknown = await eve.read(`/api/oauth/authorize?${query({ client_id: "no-such-client", code_challenge: challenge })}`);
			assert.equal(unknown.problem, "The client_id is unknown: the app may register again.");
			const elsewhere = await eve.read(`/api/oauth/authorize?${query({ client_id, code_challenge: challenge, redirect_uri: "https://elsewhere.example/cb" })}`);
			assert.equal(elsewhere.problem, "The redirect_uri is not one Agent lists.");
			const plain = await eve.get(`/oauth/authorize?${query({ client_id, code_challenge: challenge, code_challenge_method: "plain" })}`);
			assert.equal(plain.status, 303, "sent back before the page shows");
			const refusal = new URL(plain.location);
			assert.equal(refusal.searchParams.get("error"), "invalid_request");
			assert.equal(refusal.searchParams.get("state"), "state-1");
			const asked = query({ client_id, code_challenge: challenge });
			const declined = await eve.post("/api/oauth/authorize", { params: asked, space: "", choice: "decline" });
			assert.equal(declined.status, 303);
			assert.equal(new URL(declined.location).searchParams.get("error"), "access_denied");
			const nowhere = await eve.submit("/api/oauth/authorize", { params: asked, space: "Elsewhere", choice: "approve" });
			assert.equal(nowhere.status, 400, "not one of their spaces");
			const signedOut = await server.client().get(`/oauth/authorize?${asked}`);
			assert.equal(signedOut.status, 303);
			assert.match(signedOut.location, /^\/sign-in\?then=/);
		});

		test("a person's agents, listed and revoked; a tenant's, listed, revoked and forgotten; a person's, forgotten", async () => {
			const fay = await person("fay@example.com");
			const team = await connected(fay, { space: "Team", name: "Team agent" });
			const own = await connected(fay, { space: "Personal", name: "Own agent" });
			const mine = await fay.read("/api");
			assert.deepEqual(mine.agents.map((each) => [each.name, each.space]).sort(), [["Own agent", "Personal"], ["Team agent", "Team"]]);
			const ownGrant = mine.agents.find((each) => each.name === "Own agent").id;
			const gus = await person("gus@example.com");
			assert.equal((await gus.submit("/api/revoke", { grant: ownGrant })).status, 404, "another's agent isn't theirs to revoke");
			assert.equal((await fay.submit("/api/revoke", { grant: ownGrant })).status, 200);
			assert.equal((await agent(own.access_token)).status, 401);
			assert.deepEqual((await fay.read("/api")).agents.map((each) => each.name), ["Team agent"]);
			const teamGrants = (await store("list", { tenant: "Team" })).split(" ");
			const teamGrant = (await fay.read("/api")).agents[0].id;
			assert.ok(teamGrants.includes(teamGrant));
			assert.equal(await store("revoke", { tenant: "Personal", grant: teamGrant }), "missing", "not that tenant's");
			const other = await connected(gus, { space: "Team", name: "Gus's agent" });
			assert.equal(await store("revoke", { tenant: "Team", grant: teamGrant }), "revoked");
			assert.equal((await agent(team.access_token)).status, 401);
			assert.equal(await store("forget-tenant", { tenant: "Team" }), "forgotten");
			assert.equal((await agent(other.access_token)).status, 401);
			assert.equal(await store("list", { tenant: "Team" }), "");
			const kept = await connected(gus, { space: "Personal" });
			assert.equal(await store("forget-person", { user: await userOf("gus@example.com") }), "forgotten");
			assert.equal((await agent(kept.access_token)).status, 401);
		});

		test("a person whose account is gone: the agent is refused at once, and gets no more tokens (`allowed!`)", async () => {
			const hal = await person("hal@example.com");
			const tokens = await connected(hal);
			assert.equal((await agent(tokens.access_token)).status, 200);
			assert.equal(await store("drop-account", { user: await userOf("hal@example.com") }), "dropped");
			assert.equal((await agent(tokens.access_token)).status, 401);
			const refreshed = await token({ grant_type: "refresh_token", refresh_token: tokens.refresh_token, client_id: tokens.client_id });
			assert.equal(refreshed.status, 400);
			assert.deepEqual(await refreshed.json(), { error: "invalid_grant", error_description: "The person's account is gone." });
		});

		test("an issuer that isn't an https origin stops the server, but under --dev", async () => {
			const own = database === "sqlite" ? testSqlite() : await testDatabase();
			try {
				await assert.rejects(startServer(built.server, { database: own.url, env: { PUBLIC_URL: "http://app.example.com" } }), /oauth: the issuer .* must be https/);
				await assert.rejects(startServer(built.server, { database: own.url, env: { PUBLIC_URL: "https://app.example.com/base" } }), /oauth: the issuer .* give the origin alone/);
			} finally {
				await own.drop();
			}
		});
	});
}
