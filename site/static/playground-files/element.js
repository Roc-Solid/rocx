// <roc-playground roc="…" css="…">: the docs' playground's preview (site/routes/playground). The page
// transpiles App.rocx in the site's own wasm and hands this element what that made: the Roc (`roc`)
// and its scoped styles' CSS (`css`). The element compiles the Roc in a worker (worker.js: the Roc
// compiler built as wasm, with web/platform's sources) and runs the app it makes in a frame of its
// own (frame.html: web/engine.js mounting it from nothing), so the app's engine never meets the
// page's: its history, its links and its listeners stay in the frame. A frame is made anew for each
// build. What the compiler said shows under the frame, in the element's shadow root.
//
// Everything is beside this file (site/static/playground-files, which `rocx site prepare` fills), so
// the docs work from a static copy too. A build of the docs whose pin has no compiler built as wasm
// has no sources.json, and the element says so.
const here = new URL(".", import.meta.url);

/** How long typing has to rest before a build, in ms. */
const REST = 300;

const STYLE = `
	:host { display: grid; gap: 0.5rem; }
	iframe { width: 100%; min-height: 20rem; border: 1px solid var(--rule); border-radius: 0.5rem; background: #fff; }
	.status { font: 0.8rem/1.4 var(--mono); opacity: 0.8; margin: 0; }
	pre { margin: 0; max-height: 18rem; overflow: auto; white-space: pre-wrap; font: 0.78rem/1.45 var(--mono);
		padding: 0.75rem; border-radius: 0.5rem; background: var(--bg-code); color: var(--bad); }
	pre:empty { display: none; }
	.loading { display: grid; gap: 0.35rem; }
	.loading[hidden] { display: none; }
	progress { width: 100%; height: 0.5rem; appearance: none; border: 0; border-radius: 999px; overflow: hidden; background: var(--bg-sunken); }
	progress::-webkit-progress-bar { background: var(--bg-sunken); }
	progress::-webkit-progress-value { background: var(--gradient); border-radius: 999px; }
	progress::-moz-progress-bar { background: var(--gradient); border-radius: 999px; }
`;

class RocPlayground extends HTMLElement {
	static observedAttributes = ["roc", "css"];

	#worker = null;
	#timer = 0;
	#asked = 0;
	#frame = null;
	#wasm = null;
	#css = "";
	#status;
	#log;
	#frameHolder;
	#loading;
	#bar;
	/** The compiler's download as last told (`{ loaded, total }`, bytes), for a reader or a test. */
	downloaded = null;

	constructor() {
		super();
		const root = this.attachShadow({ mode: "open" });
		root.innerHTML = `<style>${STYLE}</style><div class="loading" hidden><progress max="1" value="0" aria-label="Downloading the compiler"></progress></div><div class="frame"></div><p class="status" role="status"></p><pre aria-live="polite"></pre>`;
		this.#frameHolder = root.querySelector(".frame");
		this.#status = root.querySelector(".status");
		this.#log = root.querySelector("pre");
		this.#loading = root.querySelector(".loading");
		this.#bar = root.querySelector("progress");
	}

	/** The current frame's messages: ready for the app, or the app stopped. */
	#heardFrame = ({ source, data }) => {
		if (!this.#frame || source !== this.#frame.contentWindow) return;
		if (data?.type === "ready") this.#frame.contentWindow.postMessage({ type: "run", wasm: this.#wasm, css: this.#css }, location.origin);
		if (data?.type === "error") this.#log.textContent = `The app stopped: ${data.message}`;
	};

	connectedCallback() {
		window.addEventListener("message", this.#heardFrame);
		this.#schedule(0);
	}

	disconnectedCallback() {
		window.removeEventListener("message", this.#heardFrame);
		clearTimeout(this.#timer);
		this.#worker?.terminate();
		this.#worker = null;
	}

	attributeChangedCallback() {
		if (this.isConnected) this.#schedule(REST);
	}

	#schedule(ms) {
		clearTimeout(this.#timer);
		this.#timer = setTimeout(() => this.#build(), ms);
	}

	#say(text) {
		this.#status.textContent = text;
	}

	#build() {
		const roc = this.getAttribute("roc") ?? "";
		if (!roc) {
			this.#say("Fix App.rocx to build it.");
			return;
		}
		if (!this.#worker) {
			this.#worker = new Worker(new URL("worker.js", here), { type: "module" });
			this.#worker.onmessage = ({ data }) => this.#heard(data);
			this.#say("Loading the compiler…");
		} else {
			this.#say("Building…");
		}
		this.#asked += 1;
		this.#worker.postMessage({ type: "build", id: this.#asked, roc });
	}

	#heard(data) {
		if (data.type === "progress") return this.#progress(data);
		// A build overtaken by a newer one is dropped: only the newest is shown.
		if (data.id !== this.#asked) return;
		this.#loading.hidden = true;
		if (data.type === "missing") {
			this.#say("This copy of the docs has no compiler for the playground.");
			return;
		}
		this.#log.textContent = data.type === "failed" ? data.log : "";
		if (data.type === "failed") {
			this.#say(data.trapped ? "The compiler stopped." : "App.rocx doesn't compile.");
			return;
		}
		this.#say(`Built in ${Math.round(data.ms)} ms.`);
		this.#run(data.wasm, this.getAttribute("css") ?? "");
		this.dispatchEvent(new CustomEvent("built", { detail: { ms: data.ms, bytes: data.wasm.byteLength } }));
	}

	/** The compiler's download, as the worker counts it: a bar, and how much of how much. A copy the
	 * browser keeps comes at once, and the bar is gone before it is seen. */
	#progress({ loaded, total }) {
		this.downloaded = { loaded, total };
		const mb = (bytes) => (bytes / 1e6).toFixed(1);
		this.#loading.hidden = loaded >= total;
		this.#bar.max = total || 1;
		this.#bar.value = loaded;
		this.#say(loaded >= total ? "Starting the compiler…" : `Downloading the compiler: ${mb(loaded)} of ${mb(total)} MB`);
	}

	/** A frame of its own for each build: the app in it is the only engine its document has. It
	 * says when it's ready (#heardFrame), and is sent the app then. */
	#run(wasm, css) {
		this.#wasm = wasm;
		this.#css = css;
		const frame = document.createElement("iframe");
		frame.title = "The app App.rocx makes";
		frame.src = new URL("frame.html", here).href;
		this.#frame = frame;
		this.#frameHolder.replaceChildren(frame);
	}
}

if (!customElements.get("roc-playground")) customElements.define("roc-playground", RocPlayground);
