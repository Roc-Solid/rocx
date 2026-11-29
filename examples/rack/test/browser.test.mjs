// Rack in a real browser (Gecko when there is one, as the maintainer browses; else Chromium), the
// page hydrating strictly: players added with Enter, words laid on the board and scored as typed
// (the words across them too, a blank, one that can't go there), a move undone, the game kept
// through a reload, finished with what was left on each rack, and replayed move by move with the
// games played; the players remembered. And the board by keyboard: the arrow keys move along it,
// Enter starts a word there. Nothing is asked of the server but the page: the data is in
// localStorage. Skipped where there is no browser.
//
//   node --test 'examples/rack/test/*.test.mjs'
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { findGecko, launchBrowser } from "../../../packages/testing/index.mjs";
import { started } from "./app.mjs";

let app;
let browser;
before(async () => {
	browser = await launchBrowser({ engine: (await findGecko()) ? "gecko" : "chromium" });
	if (browser) app = await started();
});
after(async () => {
	await browser?.close();
	await app?.stop();
});

/** The field the typing goes to, named for where the word starts: no one sees it, the board shows
 * the letters. */
const WORD = /^The word from /;
const button = (tab, name) => tab.findByRole("button", { name });
const scores = (tab) => tab.page.eval(`[...document.querySelectorAll(".players li")].map((li) => [li.querySelector(".name").textContent, li.querySelector(".score").textContent])`);
const focused = (tab) => tab.page.eval(`document.activeElement?.getAttribute("aria-label") ?? document.activeElement?.id ?? ""`);

/** Players added by name, each with Enter, then the game started. */
async function newGame(tab, names) {
	await tab.findByText("New game");
	for (const name of names) {
		const field = await tab.findByLabelText("A new player's name");
		await field.fill(name);
		await field.press("Enter");
		await button(tab, `Take ${name} out of the game`);
	}
	await (await button(tab, "Start the game")).click();
}

/** A word typed from a square (its name as the board says it): tapped once for across, twice for
 * down, then typed, each letter landing on the board. */
async function lay(tab, square, word, { down = false } = {}) {
	const at = new RegExp(`^${square},`);
	await (await tab.findByRole("button", { name: at })).click();
	if (down) await (await tab.findByRole("button", { name: at })).click();
	await (await tab.findByLabelText(WORD)).type(word);
}

test("a game on the board: words laid and scored as typed, a blank, one that can't go there, a move undone; kept through a reload; finished with the racks' letters and replayed; the players remembered", async (t) => {
	if (!browser) return t.skip("no browser");
	const tab = await browser.open(`${app.url}/`);
	try {
		await tab.findByText("New game");
		assert.equal((await button(tab, "Polski")).attr("aria-pressed"), "true", "Polish tiles unless picked otherwise");
		await newGame(tab, ["Ada", "Bo"]);
		await tab.findByText("Ada's move");

		// KOT across from G8, over the centre's double word: (2 + 1 + 2) × 2, each letter on the board
		// as it is typed, the next square marked. Enter plays it.
		await (await tab.findByRole("button", { name: /^G8,/ })).click();
		await tab.findByText("From G8, across: type the word. Tap G8 again to go down.");
		await (await tab.findByLabelText("The word from G8, across")).type("ko");
		await tab.findByRole("button", { name: "H8, O, 1 point, being laid" });
		await tab.findByRole("button", { name: "I8, empty, the next letter goes here" });
		await (await tab.findByLabelText(WORD)).type("t");
		await tab.findByText("KOT 10");
		await (await tab.findByLabelText(WORD)).press("Enter");
		await tab.findByText("Bo's move");
		assert.deepEqual(await scores(tab), [["Ada", "10"], ["Bo", "0"]]);

		// ON from H9, its N on I9's double letter, makes OO and TN down too: 3 + 2 + 4.
		await lay(tab, "H9", "on");
		await tab.findByText("ON 3 · OO 2 · TN 4");
		await (await button(tab, "Play for 9")).click();
		await tab.findByText("Ada's move");
		assert.deepEqual(await scores(tab), [["Ada", "10"], ["Bo", "9"]]);

		// A word that touches nothing can't be played; Bo's move undone.
		await lay(tab, "A1", "kot");
		await tab.findByText("The word doesn't touch the tiles on the board.");
		assert.equal((await button(tab, "Play")).attr("disabled"), "", "nothing to play");
		await (await button(tab, "Undo the last move")).click();
		await tab.findByText("Bo's move");
		assert.deepEqual(await scores(tab), [["Ada", "10"], ["Bo", "0"]]);

		// ON again, its O a blank: ON 0 + 2, OO 1 + 0, TN 4.
		await lay(tab, "H9", "on");
		await (await button(tab, "O on H9, a blank")).click();
		await tab.findByText("ON 2 · OO 1 · TN 4");
		await (await button(tab, "Play for 7")).click();
		await tab.findByText("Ada's move");
		assert.match(await tab.page.eval(`localStorage.getItem("rack.table")`), /Playing/, "the game, kept as it changes");

		// A reload finds the game where it was, and the letters not seen yet.
		await tab.goto(`${app.url}/`);
		await tab.findByText("Ada's move");
		assert.deepEqual(await scores(tab), [["Ada", "10"], ["Bo", "7"]]);
		await tab.findByText("Letters not seen yet: 95");

		// The end: Ada went out; Bo had Ź and A left (10). Ada 10 + 10, Bo 7 − 10.
		await (await button(tab, "End the game")).click();
		await tab.findByText("The end");
		await (await tab.findByLabelText("Bo")).fill("źa");
		await tab.findByText("Ada 20 · Bo -3");
		await (await button(tab, "Finish the game")).click();
		await tab.findByText("Ada won with 20");
		assert.match(await tab.page.eval("location.search"), /^\?game=\d+$/);
		await tab.findByText("Ada (went out)");
		await tab.findByText("ŹA, −10");

		// The replay: the last move first, then back, then before the first.
		await tab.findByText("Move 2 of 2: Bo, ON 7 (and OO, TN)");
		await (await button(tab, "Back")).click();
		await tab.findByText("Move 1 of 2: Ada, KOT 10");
		await (await button(tab, "First")).click();
		await tab.findByText("Before the first move");
		const games = JSON.parse(await tab.page.eval(`localStorage.getItem("rack.games")`));
		assert.equal(games.length, 1);
		assert.deepEqual(games[0].players, ["Ada", "Bo"]);

		// The game page offers the players again.
		await (await tab.findByRole("link", { name: "Game" })).click();
		await tab.findByText("New game");
		await button(tab, "Forget Ada");
		await (await tab.findByRole("button", { name: "Bo" })).click();
		await (await tab.findByRole("button", { name: "Ada" })).click();
		await (await button(tab, "Start the game")).click();
		await tab.findByText("Bo's move");
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console.filter((entry) => entry.type === "error"), []);
	} finally {
		tab.close();
	}
});

test("the board by keyboard: the arrow keys move along it, Enter starts a word there and takes the typing, Escape lets it go, Enter plays it", async (t) => {
	if (!browser) return t.skip("no browser");
	const tab = await browser.open(`${app.url}/`);
	try {
		await tab.page.eval("localStorage.clear()");
		await tab.goto(`${app.url}/`);
		await newGame(tab, ["Ada", "Bo"]);
		await tab.findByText("Ada's move");
		const centre = await tab.findByRole("button", { name: "H8, centre, double word" });
		assert.equal(centre.attr("tabindex"), "0", "the board's one square in the Tab order");
		await centre.press("ArrowLeft");
		assert.equal(await focused(tab), "G8, empty");
		await (await tab.findByRole("button", { name: "G8, empty" })).press("Enter");
		await tab.waitFor(async () => (await tab.page.eval("document.activeElement?.id")) === "word");
		// Escape lets the word go: the board's square has the focus again.
		await (await tab.findByLabelText(WORD)).type("ko");
		await (await tab.findByLabelText(WORD)).press("Escape");
		await tab.findByText("Tap the square the word starts on, then type the word, the board's letters too.");
		assert.equal(await focused(tab), "G8, empty");
		await (await tab.findByRole("button", { name: "G8, empty" })).press("Enter");
		await tab.waitFor(async () => (await tab.page.eval("document.activeElement?.id")) === "word");
		await tab.findByText("From G8, across: type the word. Tap G8 again to go down.");
		await (await tab.findByLabelText(WORD)).type("kot");
		await (await tab.findByLabelText(WORD)).press("Enter");
		await tab.findByText("Bo's move");
		assert.equal(await focused(tab), "G8, K, 2 points, the last move", "back on the board, where the word started");
		assert.deepEqual(tab.errors, []);
	} finally {
		tab.close();
	}
});

test("a new game asks for two to four players, each once; one is taken out of the order", async (t) => {
	if (!browser) return t.skip("no browser");
	const tab = await browser.open(`${app.url}/`);
	try {
		await tab.page.eval("localStorage.clear()");
		await tab.goto(`${app.url}/`);
		await tab.findByText("New game");
		const start = await button(tab, "Start the game");
		assert.equal(start.attr("disabled"), "", "no players: it can't start");
		await (await tab.findByLabelText("A new player's name")).press("Enter");
		await tab.findByText("Type the new player's name first.");
		for (const name of ["Ada", "Ada"]) {
			const field = await tab.findByLabelText("A new player's name");
			await field.fill(name);
			await field.press("Enter");
		}
		await tab.findByText("That name is in the game already.");
		for (const name of ["Bo", "Cy", "Dee", "Eve"]) {
			const field = await tab.findByLabelText("A new player's name");
			await field.fill(name);
			await field.press("Enter");
		}
		await tab.findByText("A game has at most 4 players.");
		// A player taken out of the order (a name mistyped, say): there is room for another.
		await (await button(tab, "Take Dee out of the game")).click();
		assert.equal(await tab.queryByRole("button", { name: "Take Dee out of the game" }), null);
		const field = await tab.findByLabelText("A new player's name");
		await field.fill("Eve");
		await field.press("Enter");
		await button(tab, "Take Eve out of the game");
		assert.deepEqual(await tab.page.eval(`[...document.querySelectorAll(".order li")].map((li) => li.textContent.replace("×", "").trim())`), ["1 Ada", "2 Bo", "3 Cy", "4 Eve"]);
		assert.deepEqual(tab.errors, []);
	} finally {
		tab.close();
	}
});
