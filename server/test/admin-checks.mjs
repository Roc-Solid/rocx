// packages/admin's tables admin, asked over HTTP the same way on Postgres (server.test.mjs) and on
// SQLite (sqlite.test.mjs): each test app answers its tree's endpoints at /admin/db/api with
// `Tables`'s handlers (D-167), over admin_authors and admin_books (a foreign key, a check that is a
// choice, a boolean, a number, JSON), open to all. The pages themselves are examples/uptime's tests'.
import assert from "node:assert/strict";

/** The admin's endpoints at `url`: its frame, a new row's form (the check's values and the authors
 * as choices, the boolean a checkbox), a row created, read back, found by a search and a filter,
 * changed, and deleted, each form answered with a redirect to the page that says so. */
export async function adminWorks(url) {
	const api = `${url}/admin/db/api`;
	const read = async (path) => {
		const answer = await fetch(`${api}${path}`);
		assert.equal(answer.status, 200, `${path}: ${answer.status}`);
		return answer.json();
	};
	const frame = await read("");
	const names = frame.items.map((item) => item.name);
	assert.ok(names.includes("admin_books") && names.includes("admin_authors"), names.join(", "));
	assert.ok(!names.some((name) => name.startsWith("__turso_internal")), "Turso's own tables (its MVCC's) aren't the app's");
	assert.match(frame.note, /^Tables, in (Postgres|SQLite)$/, "the database it reads, as it is");
	assert.equal(frame.edit, true);
	assert.equal(frame.items.find((item) => item.name === "admin_books").href, "/admin/db/admin_books");

	const field = (row, name) => row.fields.find((each) => each.name === `v.${name}`);
	const blank = await read("/admin_books/new");
	assert.equal(blank.creating, true);
	assert.deepEqual([field(blank, "state").kind, field(blank, "state").options.map(([value]) => value)], ["Select", ["draft", "sold"]], "the check's values, a choice (a field's kind is a tag)");
	const ada = field(blank, "author_id").options.find(([, title]) => title === "Ada");
	assert.ok(ada, "the authors, a choice by name");
	assert.equal(field(blank, "done").kind, "Checkbox", "the boolean, a checkbox");

	const post = (path, fields) => fetch(`${api}${path}`, { method: "POST", redirect: "manual", headers: { "content-type": "application/x-www-form-urlencoded" }, body: new URLSearchParams(fields) });
	const created = await post("/admin_books/new", { "v.title": "Dune", "v.author_id": ada[0], "v.state": "sold", "v.done": "true", "v.price": "9.5", "v.meta": '{"tags":["sf"]}' });
	assert.equal(created.status, 303, await created.text());
	const location = created.headers.get("location");
	assert.match(location, /^\/admin\/db\/admin_books\/row\?k\.id=\d+&done=created$/, "on to the new row's page, saying so");
	const id = /k\.id=(\d+)/.exec(location)[1];
	const row = await read(`/admin_books/row?k.id=${id}&done=created`);
	assert.equal(row.notice, "Added.");
	assert.equal(field(row, "title").value, "Dune");
	assert.equal(field(row, "done").value, "true", "written as the database keeps a boolean, read back as one");
	assert.equal(field(row, "state").value, "sold");
	assert.match(field(row, "meta").value, /sf/);

	const titles = async (query) => (await read(`/admin_books?${query}`)).rows.map((each) => each.cells[1].text);
	assert.ok((await titles("q=dun")).includes("Dune"), "a search, in any case");
	assert.ok((await titles("f.state=sold")).includes("Dune"), "a filter");
	assert.ok(!(await titles("q=nothing+like+it")).includes("Dune"));

	const changed = await post("/admin_books/row", { "k.id": id, "v.title": "Dune Messiah", "v.done": "false" });
	assert.equal(changed.status, 303, await changed.text());
	assert.equal(changed.headers.get("location"), `/admin/db/admin_books/row?k.id=${id}&done=saved`);
	const after = await read(`/admin_books/row?k.id=${id}`);
	assert.equal(field(after, "title").value, "Dune Messiah");
	assert.equal(field(after, "done").value, "false");

	const refused = await post("/admin_books/row", { "k.id": id, "v.state": "lost" });
	assert.equal(refused.status, 422, "what the database refuses, said");

	const deleted = await post("/admin_books/delete", { "k.id": id });
	assert.equal(deleted.status, 303, await deleted.text());
	assert.equal(deleted.headers.get("location"), "/admin/db/admin_books?done=deleted");
	assert.equal((await fetch(`${api}/admin_books/row?k.id=${id}`)).status, 404);
}
