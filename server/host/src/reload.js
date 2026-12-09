// Under --dev, every page's (http.rs's RELOAD_JS): it reloads when the server is back after a
// rebuild, and when rocx dev says the app's static/ changed (`reload`); it shows a failed build's
// reports over the page (`failed`, D-240). A page in a frame leaves all that to the page around it.
// The stream ends when the server stops (a rebuild); then the page asks every 300 ms until a server
// answers, and reloads. Not the stream's own reconnecting: browsers do it each their own way (5 s
// in Firefox, which in a restart's moment sometimes gave up).
if (window.top === window) {
	const at = new EventSource("/__reload");
	at.onerror = () => {
		at.close();
		const ask = () =>
			fetch("/__reload.js", { cache: "no-store" }).then(
				(answer) => (answer.ok ? location.reload() : setTimeout(ask, 300)),
				() => setTimeout(ask, 300),
			);
		setTimeout(ask, 300);
	};
	at.addEventListener("reload", () => location.reload());
	at.addEventListener("failed", (event) => {
		document.querySelector("rocx-dev-overlay")?.remove();
		const host = document.createElement("rocx-dev-overlay");
		host.setAttribute("data-rocx", "");
		const root = host.attachShadow({ mode: "open" });
		const sheet = new CSSStyleSheet();
		sheet.replaceSync(`
			.back { position: fixed; inset: 0; z-index: 2147483647; background: rgb(0 0 0 / 0.66); display: flex; align-items: flex-start; justify-content: center; padding: 6vh 2vw; overflow: auto; }
			.panel { box-sizing: border-box; width: min(960px, 100%); background: #181818; color: #d8d8d8; border-top: 6px solid #ff5555; border-radius: 6px; box-shadow: 0 16px 40px rgb(0 0 0 / 0.5); font: 13px/1.5 ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
			header { display: flex; align-items: center; justify-content: space-between; padding: 14px 18px 0; }
			h2 { margin: 0; font-size: 15px; color: #ff6b6b; }
			button { font: inherit; font-size: 18px; line-height: 1; background: none; color: #aaa; border: 0; cursor: pointer; padding: 4px 8px; }
			button:hover, button:focus-visible { color: #fff; }
			pre { margin: 0; padding: 12px 18px; white-space: pre-wrap; overflow-wrap: anywhere; }
			p { margin: 0; padding: 0 18px 14px; color: #888; }
		`);
		root.adoptedStyleSheets = [sheet];
		const element = (tag, attributes, ...children) => {
			const made = document.createElement(tag);
			for (const [name, value] of Object.entries(attributes)) made.setAttribute(name, value);
			made.append(...children);
			return made;
		};
		const close = element("button", { type: "button", "aria-label": "Close" }, "×");
		// The reports as rocx dev wrote them, without its terminal's colours.
		const reports = element("pre", {}, event.data.replace(/\x1b\[[0-9;]*m/g, ""));
		const panel = element("div", { class: "panel", role: "alertdialog", "aria-modal": "true", "aria-labelledby": "rocx-failed" }, element("header", {}, element("h2", { id: "rocx-failed" }, "The build failed"), close), reports, element("p", {}, "The page is the last build's. Fix it and save: the page reloads with the new build. Esc closes this."));
		const back = element("div", { class: "back" }, panel);
		root.append(back);
		const key = (pressed) => {
			if (pressed.key === "Escape") shut();
		};
		const shut = () => {
			host.remove();
			removeEventListener("keydown", key, true);
		};
		close.onclick = shut;
		back.onclick = (clicked) => {
			if (clicked.target === back) shut();
		};
		addEventListener("keydown", key, true);
		document.documentElement.append(host);
		close.focus();
	});
}
