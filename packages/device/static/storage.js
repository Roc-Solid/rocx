// The storage plugin's script (packages/device): every page loads it before start.js, so what it
// answers is there before the page wakes. `Storage` asks it at once (`Browser.ask!`, D-159):
//
// - `storage.get` `{ key }`: the text kept under `key` in `localStorage`, or "" when there is none.
// - `storage.set` `{ key, value }`: `value` (a text: the value's JSON) kept under `key`; whether it
//   was. A browser that keeps nothing for the page (storage turned off, or full) answers false, and
//   the value lives as long as the page does.
// - `storage.remove` `{ key }`: nothing kept under `key` any more; whether the browser let it.
function get({ key }) {
	try {
		return localStorage.getItem(key) ?? "";
	} catch {
		return "";
	}
}

function set({ key, value }) {
	try {
		localStorage.setItem(key, value);
		return true;
	} catch {
		return false;
	}
}

// Its lists (`Storage.list`, D-271): `storage.list.*`, each item a key of its own, so a change writes
// one item and not the list. `rocx.list:<list>/<id>` holds its place in the list, a space and its
// value; `rocx.list:<list>` the last place given.
//
// - `put` `{ list, id, value }`: kept, at the end, or where it was when it is put again.
// - `remove` `{ list, id }`; `get` `{ list, id }`: the text kept, or ""; `count` `{ list }`.
// - `latest` `{ list, limit, before }`: `[{ id, at, value }]`, the last put first, before the place
//   `before` (0: from the newest).
const listed = (list) => `rocx.list:${encodeURIComponent(list)}`;
const item = (text) => {
	const space = text.indexOf(" ");
	return { at: Number(text.slice(0, space)), value: text.slice(space + 1) };
};
const orElse = (nothing, answer) => {
	try {
		return answer();
	} catch {
		return nothing;
	}
};
const lists = {
	put: ({ list, id, value }) =>
		orElse(false, () => {
			const key = `${listed(list)}/${id}`;
			const was = localStorage.getItem(key);
			const at = was === null ? Number(localStorage.getItem(listed(list)) ?? 0) + 1 : item(was).at;
			localStorage.setItem(key, `${at} ${value}`);
			if (was === null) localStorage.setItem(listed(list), at);
			return true;
		}),
	remove: ({ list, id }) =>
		orElse(false, () => {
			localStorage.removeItem(`${listed(list)}/${id}`);
			return true;
		}),
	get: ({ list, id }) =>
		orElse("", () => {
			const kept = localStorage.getItem(`${listed(list)}/${id}`);
			return kept === null ? "" : item(kept).value;
		}),
	count: ({ list }) => orElse(0, () => ids(list).length),
	latest: ({ list, limit, before }) =>
		orElse([], () =>
			ids(list)
				.map((id) => ({ id, ...item(localStorage.getItem(`${listed(list)}/${id}`)) }))
				.filter(({ at }) => before === 0 || at < before)
				.sort((a, b) => b.at - a.at)
				.slice(0, limit),
		),
};

function ids(list) {
	const start = `${listed(list)}/`;
	const found = [];
	for (let i = 0; i < localStorage.length; i++) {
		const key = localStorage.key(i);
		if (key.startsWith(start)) found.push(key.slice(start.length));
	}
	return found;
}

function remove({ key }) {
	try {
		localStorage.removeItem(key);
		return true;
	} catch {
		return false;
	}
}

window.rocxAsks = { ...window.rocxAsks, "storage.get": get, "storage.set": set, "storage.remove": remove };
for (const [name, answer] of Object.entries(lists)) window.rocxAsks[`storage.list.${name}`] = answer;
