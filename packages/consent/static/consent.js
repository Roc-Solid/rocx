// The consent plugin's script (packages/consent): every page loads it before start.js, so what it
// answers is there before the page wakes. `<ConsentScript>` calls it (`Browser.call!`):
//
// - `consent.load` `{ src }`: the script at `src`, added to the page once someone granted its
//   purpose. Never twice on one page.
// - `consent.forget` `{ src, prefixes, reload }`: what a purpose's scripts kept, removed once it
//   isn't granted: the cookies, `localStorage` and `sessionStorage` keys whose names begin with one
//   of `prefixes` (`ph_`, `_ga`). A script that already ran on this page can't be taken back, so
//   then the page loads again, without it: once `reload` says the answer has reached the server
//   (the page asks again when it has).
(() => {
	const loaded = new Set();

	function load({ src }) {
		if (!src || loaded.has(src)) return;
		loaded.add(src);
		const script = document.createElement("script");
		script.src = src;
		script.async = true;
		script.dataset.consent = "";
		document.head.appendChild(script);
	}

	// A cookie is removed with the path and domain it was set with: the site's path, this host and
	// each domain above it (`app.example.com`, `example.com`).
	function dropCookie(name) {
		const parts = location.hostname.split(".");
		const domains = [""];
		for (let i = 0; i < parts.length - 1; i++) domains.push(`; domain=.${parts.slice(i).join(".")}`);
		for (const domain of domains) document.cookie = `${name}=; max-age=0; path=/${domain}`;
	}

	function forget({ src, prefixes, reload }) {
		const kept = (name) => prefixes.some((prefix) => name.startsWith(prefix));
		if (prefixes.length > 0) {
			for (const pair of document.cookie.split(";")) {
				const name = pair.split("=")[0].trim();
				if (name && kept(name)) dropCookie(name);
			}
			for (const store of [localStorage, sessionStorage]) {
				try {
					for (const name of Object.keys(store)) if (kept(name)) store.removeItem(name);
				} catch {
					// Storage turned off: nothing was kept there.
				}
			}
		}
		if (reload && loaded.has(src)) location.reload();
	}

	window.rocxEffects = { ...window.rocxEffects, "consent.load": load, "consent.forget": forget };
})();
