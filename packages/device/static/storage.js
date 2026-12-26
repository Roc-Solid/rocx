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

function remove({ key }) {
	try {
		localStorage.removeItem(key);
		return true;
	} catch {
		return false;
	}
}

window.rocxAsks = { ...window.rocxAsks, "storage.get": get, "storage.set": set, "storage.remove": remove };
