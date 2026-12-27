// Rack in a real browser, in each engine (Chromium, and Gecko: Zen or Firefox), the page hydrating
// strictly: players added with Enter, words laid on the board and scored as typed
// (the words across them too, a blank, one that can't go there, said only when it is played), a
// move undone, the game kept through a reload, finished with what was left on each rack, and
// replayed move by move with the games played; the players remembered. A past move changed (a word
// mistyped), refused where a later move wouldn't fit. The first round's order,
// picked on the board; the board by keyboard: the arrow keys move along it, Enter starts a word
// there. A path nothing answers, whose way back to the game goes there in place. And Polish: the
// device's language (`Browser.languages!`, D-164) when none was picked, with no word shown before
// it settles, else the one picked, kept on the device; the tiles and the plurals its own. Each
// other test starts in English, whatever the browser's language (`fresh`). Nothing is asked of the
// server but the page: the data is in localStorage, the browser's own, so
// the engines share the server and run side by side. An engine whose browser isn't there is skipped.
//
//   node --test 'examples/rack/test/*.test.mjs'
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { eachEngine, launchBrowser } from "../../../packages/testing/index.mjs";
import { started } from "./app.mjs";

let app;
before(async () => {
	app = await started();
});
after(async () => {
	await app?.stop();
});

/** The field the typing goes to, named for where the word starts: no one sees it, the board shows
 * the letters. */
const WORD = /^The word from /;
const button = (tab, name) => tab.findByRole("button", { name });
const scores = (tab) => tab.page.eval(`[...document.querySelectorAll(".players li")].map((li) => [li.querySelector(".name").textContent, li.querySelector(".score").textContent])`);
/** One of the game's actions, from its menu (⋯). */
async function fromMenu(tab, name) {
	await (await button(tab, "Game options")).click();
	await (await button(tab, name)).click();
}
const focused = (tab) => tab.page.eval(`document.activeElement?.getAttribute("aria-label") ?? document.activeElement?.id ?? ""`);

/** Nothing kept on the device but the language Rack is in (`rack.language`), and the page again. */
async function fresh(tab, language = "en") {
	await tab.page.eval(`localStorage.clear(); localStorage.setItem("rack.language", ${JSON.stringify(JSON.stringify(language))})`);
	await tab.goto(`${app.url}/`);
}

/** The start screen's way to a new game (`/new`), taken: its form there. */
async function toNewGame(tab, link = /^New game/) {
	await (await tab.findByRole("link", { name: link })).click();
	await tab.findByRole("textbox", { name: /^(A new player's name|Imię nowego gracza)$/ });
}

/** Players added by name, each with Enter, then the game started (from the start screen, or the
 * new game's form already open). */
async function newGame(tab, names) {
	if (!(await tab.queryByRole("textbox", { name: "A new player's name" }))) await toNewGame(tab);
	for (const name of names) {
		const field = await tab.findByLabelText("A new player's name");
		await field.fill(name);
		await field.press("Enter");
		await button(tab, `Take ${name} out of the game`);
	}
	await (await button(tab, "Start the game")).click();
}

/** A game started while the page is in Polish, so with Polish tiles, then the page in English again:
 * the game keeps the tiles it started with. */
async function polishGame(tab, names) {
	await (await button(tab, "Language: English. Change to Polish")).click();
	await toNewGame(tab, /^Nowa gra/);
	for (const name of names) {
		const field = await tab.findByLabelText("Imię nowego gracza");
		await field.fill(name);
		await field.press("Enter");
		await button(tab, `Usuń gracza ${name} z gry`);
	}
	await (await button(tab, "Zacznij grę")).click();
	await tab.findByText(`Ruch: ${names[0]}`);
	await (await button(tab, "Język: polski. Zmień na angielski")).click();
}

/** A word typed from a square (its name as the board says it): tapped once for across, twice for
 * down, then typed, each letter landing on the board. */
async function lay(tab, square, word, { down = false } = {}) {
	const at = new RegExp(`^${square},`);
	await (await tab.findByRole("button", { name: at })).click();
	if (down) await (await tab.findByRole("button", { name: at })).click();
	await (await tab.findByLabelText(WORD)).type(word);
}

eachEngine("Rack in a browser", { parallel: true }, (engine) => {
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
	});
	after(async () => {
		await browser?.close();
	});

	test("a game on the board: words laid and scored as typed, a blank, one that can't go there (said when it is played), a move undone; kept through a reload; finished with the racks' letters and replayed; the players remembered", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await polishGame(tab, ["Ada", "Bo"]);
			await tab.findByText("Ada's move");
			await tab.findByText("Who goes first? Tap their name.");
			// The game took the form's place: Back is the start, with the game in it, not a form that can
			// start no other.
			await tab.page.eval("history.back()");
			await tab.findByText("Ada's move");
			assert.equal(await tab.page.eval("location.pathname"), "/");
			assert.equal(await tab.queryByText(/^A game is in progress/), null);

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
			assert.equal(await tab.queryByText("Who's next? Tap their name."), null, "two players: the second has no choice");

			// ON from H9, its N on I9's double letter, makes OO and TN down too: 3 + 2 + 4.
			await lay(tab, "H9", "on");
			await tab.findByText("ON 3 · OO 2 · TN 4");
			await (await button(tab, "Play for 9")).click();
			await tab.findByText("Ada's move");
			assert.deepEqual(await scores(tab), [["Ada", "10"], ["Bo", "9"]]);

			// A word that touches nothing: its letters on the board as typed, and why it can't go there
			// said only once it is played; a letter more, and it is the word's way again. Bo's move undone.
			await lay(tab, "A1", "kot");
			await tab.findByRole("button", { name: "C1, T, 2 points, being laid" });
			assert.equal(await tab.queryByText("The word doesn't touch the tiles on the board."), null, "nothing said while it is typed");
			await (await tab.findByLabelText(WORD)).press("Enter");
			await tab.findByText("The word doesn't touch the tiles on the board.");
			assert.equal(await tab.page.eval(`document.querySelector(".said").classList.contains("problem")`), true);
			await (await tab.findByLabelText(WORD)).type("y");
			await tab.findByRole("button", { name: "D1, Y, 2 points, being laid" });
			assert.equal(await tab.queryByText("The word doesn't touch the tiles on the board."), null, "typed on: said again only when played");
			await (await tab.findByLabelText(WORD)).press("Escape");
			await fromMenu(tab, "Undo the last move");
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
			// Folded till they are asked for: unseen by a screen reader too, then in sight, then folded again.
			const letters = () => tab.page.eval(`(() => { const fold = document.querySelector("#unseen-letters"); return { height: Math.round(fold.getBoundingClientRect().height), seen: getComputedStyle(fold).visibility }; })()`);
			assert.deepEqual(await letters(), { height: 0, seen: "hidden" });
			const unfold = await button(tab, "Letters not seen yet: 95");
			await unfold.click();
			await tab.waitFor(async () => (await letters()).height > 40 && (await letters()).seen === "visible");
			assert.equal((await button(tab, "Letters not seen yet: 95")).attr("aria-expanded"), "true");
			await unfold.click();
			await tab.waitFor(async () => (await letters()).height === 0 && (await letters()).seen === "hidden");

			// The end: Ada went out; Bo had Ź and A left (10). Ada 10 + 10, Bo 7 − 10.
			await fromMenu(tab, "End the game");
			await tab.findByText("The end");
			await (await tab.findByLabelText("Bo")).fill("źa");
			await tab.findByText("Ada 20 · Bo -3");
			await (await button(tab, "Finish the game")).click();
			await tab.waitFor(async () => /^\?game=\d+$/.test(await tab.page.eval("location.search")));
			// The winner's row marked (and said: "won"), no line of its own.
			await tab.waitFor(async () => (await tab.page.eval(`document.querySelector(".sheet tr.winner th")?.textContent ?? ""`)).replace(/\s+/g, " ").trim() === "Ada (went out), won");
			assert.equal(await tab.page.eval(`document.querySelectorAll(".sheet tr.winner").length`), 1);
			assert.equal(await tab.queryByText("Ada won with 20"), null);
			assert.match(await tab.page.eval("location.search"), /^\?game=\d+$/);
			await tab.findByText("Ada (went out)");
			await tab.findByText("ŹA, −10");

			// The replay: the last move first, then back, then before the first.
			await tab.findByText("Move 2 of 2: Bo, ON 7 (and OO, TN)");
			await (await button(tab, "Back")).click();
			await tab.findByText("Move 1 of 2: Ada, KOT 10");
			await (await button(tab, "First")).click();
			await tab.findByText("Before the first move");
			const games = await tab.page.eval(`Object.keys(localStorage).filter((key) => key.startsWith("rocx.list:rack.games/"))`);
			assert.equal(games.length, 1);
			assert.match(await tab.page.eval(`localStorage.getItem(${JSON.stringify(games[0])})`), /^1 .*"players":\["Ada","Bo"\]/, "its place in the list, and the game");

			// The game page offers the players again.
			await (await tab.findByRole("link", { name: "Game" })).click();
			await tab.findByText(/^Last game/);
			await toNewGame(tab);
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

	test("the games a Rack from before the list kept, one value, are moved to it, and shown a page at a time; one it can't read stays", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			// 60 games, the newest first, as that Rack kept them.
			await tab.page.eval(`localStorage.setItem("rack.games", JSON.stringify(Array.from({ length: 60 }, (_, i) => ({ started: 1795910400000 - i * 86400000, ended: 1795914000000 - i * 86400000, language: "English", players: ["Ada" + (60 - i), "Bo"], moves: [], racks: ["", ""] }))))`);
			await tab.goto(`${app.url}/`);
			await tab.findByText("60 games");
			assert.equal(await tab.page.eval(`localStorage.getItem("rack.games")`), null, "moved");
			assert.equal(await tab.page.eval(`document.querySelector(".last").getAttribute("href").split("=")[1]`), "1795910400000", "the newest is the last game");

			// One of another shape, put last.
			await tab.page.eval(`localStorage.setItem("rocx.list:rack.games/x", '61 {"score":1}')`);
			await tab.goto(`${app.url}/games`);
			const lines = () => tab.page.eval(`[...document.querySelectorAll(".list a")].map((a) => a.getAttribute("href").split("=")[1])`);
			await tab.waitFor(async () => (await lines()).length === 49);
			await (await button(tab, "Older games")).click();
			await tab.waitFor(async () => (await lines()).length === 60);
			assert.deepEqual(await lines(), Array.from({ length: 60 }, (_, i) => String(1795910400000 - i * 86400000)));
			assert.equal(await tab.queryByRole("button", { name: "Older games" }), null);

			// One opened by its address, on a page of the list not shown yet, and forgotten.
			await tab.goto(`${app.url}/games?game=${1795910400000 - 59 * 86400000}`);
			await (await button(tab, "Forget this game")).click();
			await tab.waitFor(async () => (await lines()).length === 49);
			assert.equal(await tab.page.eval(`Object.keys(localStorage).filter((key) => key.startsWith("rocx.list:rack.games/")).length`), 60, "59 games and the one it can't read");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console.filter((entry) => entry.type === "error"), []);
		} finally {
			tab.close();
		}
	});

	test("the board by keyboard: the arrow keys move along it, Enter starts a word there and takes the typing, Escape lets it go, Enter plays it", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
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
			assert.equal(await focused(tab), "G8, K, 5 points, the last move", "back on the board, where the word started (English tiles: K is 5)");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("a new game asks for two to four players, each once; one is taken out of the game", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await toNewGame(tab);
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
			// A player taken out (a name mistyped, say): there is room for another.
			await (await button(tab, "Take Dee out of the game")).click();
			assert.equal(await tab.queryByRole("button", { name: "Take Dee out of the game" }), null);
			const field = await tab.findByLabelText("A new player's name");
			await field.fill("Eve");
			await field.press("Enter");
			await button(tab, "Take Eve out of the game");
			assert.deepEqual(await tab.page.eval(`[...document.querySelectorAll(".order li:not([inert])")].map((li) => li.textContent.replace("×", "").trim())`), ["Ada", "Bo", "Cy", "Eve"]);
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("the first round's order, picked on the board: who goes first, then who's next among those who haven't played; the last has no choice", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await newGame(tab, ["Ada", "Bo", "Cy"]);
			await tab.findByText("Who goes first? Tap their name.");
			await tab.findByText("Ada's move");
			const player = (name) => tab.findByRole("button", { name: new RegExp(`^${name}`) });
			assert.equal((await player("Ada")).attr("aria-pressed"), "true", "the first added, unless another is tapped");
			await (await player("Cy")).click();
			await tab.findByText("Cy's move");
			assert.deepEqual((await scores(tab)).map(([name]) => name), ["Cy", "Ada", "Bo"], "Cy first, the others in their order");

			// The first word, typed short of the centre: its letters on the board, and nothing said till
			// it is played; typed on over H8, it can go there.
			await lay(tab, "F8", "ko");
			await tab.findByRole("button", { name: "F8, K, 5 points, being laid, the word starts here, across" });
			assert.equal(await tab.queryByText("The first word goes over the centre square, H8."), null);
			await (await button(tab, "Play")).click();
			await tab.findByText("The first word goes over the centre square, H8.");
			await (await tab.findByLabelText(WORD)).type("t");
			await tab.findByText("KOT 14");
			await (await tab.findByLabelText(WORD)).press("Enter");

			// Who's next: Ada or Bo. Cy has played, so is no choice.
			await tab.findByText("Who's next? Tap their name.");
			assert.equal(await tab.queryByRole("button", { name: /^Cy/ }), null);
			await (await player("Bo")).click();
			await tab.findByText("Bo's move");
			await (await button(tab, "Pass")).click();

			// Ada, the last, plays next with no choice; and the order holds after the first round.
			await tab.findByText("Ada's move");
			assert.equal(await tab.queryByText("Who's next? Tap their name."), null);
			assert.equal(await tab.queryByRole("button", { name: /^Ada/ }), null);
			assert.deepEqual(await scores(tab), [["Cy", "14"], ["Bo", "0"], ["Ada", "0"]]);
			await (await button(tab, "Pass")).click();
			await tab.findByText("Cy's move");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("in Polish: picked, the page in it at once; kept on the device through a reload; its tiles and its plurals", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await toNewGame(tab);
			// The header's flag: the language the page is in, and a tap changes to the other.
			await (await button(tab, "Language: English. Change to Polish")).click();
			await tab.findByText("Nowa gra");
			await (await button(tab, "Język: polski. Zmień na angielski")).click();
			await (await button(tab, "Language: English. Change to Polish")).click();
			await tab.findByText("Nowa gra");
			assert.equal(await tab.page.eval("document.documentElement.lang"), "pl");
			assert.equal(await tab.page.eval(`localStorage.getItem("rack.language")`), JSON.stringify("pl"));

			// A reload: rendered in English, as the static copy's HTML is, then in Polish once drawn.
			await tab.goto(`${app.url}/`);
			await toNewGame(tab, /^Nowa gra/);
			for (const name of ["Ada", "Bo"]) {
				const field = await tab.findByLabelText("Imię nowego gracza");
				await field.fill(name);
				await field.press("Enter");
			}
			await (await button(tab, "Zacznij grę")).click();
			await tab.findByText("Ruch: Ada");
			await tab.findByText("Kto zaczyna? Stuknij imię.");
			// KOT from G8: K 2 punkty, O 1 punkt; Ź 9 punktów (Polish's three plurals).
			await (await tab.findByRole("button", { name: /^G8,/ })).click();
			await (await tab.findByLabelText("Słowo od G8, poziomo")).type("koź");
			await tab.findByRole("button", { name: "G8, K, 2 punkty, układana, tu zaczyna się słowo, poziomo" });
			await tab.findByRole("button", { name: "H8, O, 1 punkt, układana" });
			await tab.findByRole("button", { name: "I8, Ź, 9 punktów, układana" });
			await tab.findByText("KOŹ 24");
			await (await tab.findByLabelText(/^Słowo od /)).press("Enter");
			await tab.findByText("Ruch: Bo");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console.filter((entry) => entry.type === "error"), []);
		} finally {
			tab.close();
		}
	});

	test("the device's language (Browser.languages!): Polish on a device in Polish, with no word shown before it settles (the start, a new game, the games played, a path nothing answers); English on one in neither; kept only once it is picked", async () => {
		// navigator.languages as a device in Polish has it, before the page's scripts run; and each text
		// the page's body shows, from the HTML's first node on, with the page's language as it was then
		// (`shown`, its `<html lang>`), but what scripts, styles and the picker's options (each
		// language's own name) hold, at any depth. The tab's title is the head's: the static copy's is
		// the default's, for a link's preview, until the page settles.
		const device = (languages) => `Object.defineProperty(Navigator.prototype, "languages", { get: () => ${JSON.stringify(languages)}, configurable: true });
			window.shown = [];
			const texts = (node) => {
				if (node.nodeType === Node.TEXT_NODE) return [node];
				if (node.nodeType !== Node.ELEMENT_NODE) return [];
				const found = [];
				const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
				while (walker.nextNode()) found.push(walker.currentNode);
				return found;
			};
			const shows = (text) => Boolean(text.parentElement?.closest("body")) && !text.parentElement.closest("script, style, select") && text.data.trim() !== "";
			new MutationObserver((records) => {
				const lang = document.documentElement?.lang ?? "";
				for (const record of records) {
					for (const node of record.type === "characterData" ? [record.target] : record.addedNodes) {
						for (const text of texts(node)) if (shows(text)) window.shown.push({ lang, text: text.data.trim() });
					}
				}
			}).observe(document, { childList: true, subtree: true, characterData: true });`;
		/** What the page showed while it said it was in English (`lang="en"`): each text with a word in
		 * it, of two letters or more (Rack's tiles are single letters and digits, in no language). */
		const beforeSettling = async (tab) => {
			const shown = await tab.page.eval("window.shown");
			assert.ok(shown.some((each) => each.lang === "en"), "the HTML is seen, in the default, before the page settles");
			assert.ok(shown.some((each) => each.lang === "pl"), "and the page in Polish after");
			return shown.filter((each) => each.lang === "en" && /\p{L}{2,}/u.test(each.text)).map((each) => each.text);
		};
		const polish = await browser.open(`${app.url}/`, { script: device(["pl-PL", "en-US"]) });
		try {
			await polish.page.eval("localStorage.clear()");
			// Each rendered in English with no words (the static copy's HTML is), then in Polish once
			// drawn, the header's places and picker with it.
			await polish.goto(`${app.url}/`);
			await polish.findByText("Nowa gra");
			await polish.findByRole("link", { name: "Rozegrane gry" });
			assert.equal(await polish.page.eval("document.documentElement.lang"), "pl");
			assert.deepEqual(await beforeSettling(polish), [], "no word before the start settles");
			await polish.goto(`${app.url}/new`);
			await polish.findByRole("textbox", { name: "Imię nowego gracza" });
			assert.deepEqual(await beforeSettling(polish), [], "no word before a new game settles");
			await polish.goto(`${app.url}/games`);
			await polish.findByText("Jeszcze żadnej: gra pojawi się tu, gdy się skończy.");
			assert.deepEqual(await beforeSettling(polish), [], "no word before the games played settle");
			await polish.goto(`${app.url}/nowhere`);
			await polish.findByText("Nic tu nie ma");
			assert.deepEqual(await beforeSettling(polish), [], "no word before a path nothing answers settles");
			await polish.goto(`${app.url}/`);
			await toNewGame(polish, /^Nowa gra/);
			assert.equal(await polish.page.eval(`localStorage.getItem("rack.language")`), null, "the device's language isn't kept: it follows the device");
			assert.deepEqual(polish.errors, []);
		} finally {
			polish.close();
		}
		const german = await browser.open(`${app.url}/`, { script: device(["de-DE", "fr-FR"]) });
		try {
			await german.page.eval("localStorage.clear()");
			await german.goto(`${app.url}/`);
			await german.findByText("New game");
			// The flag shows once the language is settled.
			await german.findByRole("button", { name: "Language: English. Change to Polish" });
			assert.equal(await german.page.eval("document.documentElement.lang"), "en");
			assert.deepEqual(german.errors, []);
		} finally {
			german.close();
		}
	});

	test("a past move changed: a word mistyped, retyped on the board as it was before it, the later moves rescored; refused where a later move wouldn't fit", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await polishGame(tab, ["Ada", "Bo"]);
			// KOR, mistyped for KOT: 4 × 2; then ON from H9, across R's square's neighbour: ON 3 · OO 2 · RN 3.
			await lay(tab, "G8", "kor");
			await (await tab.findByLabelText(WORD)).press("Enter");
			await tab.findByText("Bo's move");
			await lay(tab, "H9", "on");
			await tab.findByText("ON 3 · OO 2 · RN 3");
			await (await tab.findByLabelText(WORD)).press("Enter");
			await tab.findByText("Ada's move");
			assert.deepEqual(await scores(tab), [["Ada", "8"], ["Bo", "8"]]);

			// Changed: the board as it was before move 1, KOR laid again to retype; KOT kept with Enter.
			await (await button(tab, "Change move 1: Ada, KOR")).click();
			await tab.findByText("Changing move 1, Ada's");
			await tab.findByRole("button", { name: "I8, R, 1 point, being laid" });
			assert.equal(await tab.queryByRole("button", { name: /^H9, O/ }), null, "the later move isn't on the board being changed");
			assert.equal(await tab.page.eval("document.activeElement?.id"), "word", "the field takes the retyping");
			await (await tab.findByLabelText(WORD)).fill("kot");
			await tab.findByText("KOT 10");
			await (await tab.findByLabelText(WORD)).press("Enter");
			await tab.findByText("Ada's move");
			assert.deepEqual(await scores(tab), [["Ada", "10"], ["Bo", "9"]], "Bo's crossword is TN now");
			await tab.findByText("KOT");

			// Refused: KOT down from H7 would take H9, where Bo's O is; left as it was.
			await (await button(tab, "Change move 1: Ada, KOT")).click();
			await tab.findByText("Changing move 1, Ada's");
			await (await tab.findByRole("button", { name: /^H7,/ })).click();
			await (await tab.findByRole("button", { name: /^H7,/ })).click();
			await tab.findByRole("button", { name: "H9, T, 2 points, being laid" });
			await (await button(tab, "Keep the change: 10")).click();
			await tab.findByText("Then move 2, Bo's, would have a tile on H9, which this word takes.");
			await (await button(tab, "Leave it as it was")).click();
			await tab.findByText("Ada's move");
			assert.deepEqual(await scores(tab), [["Ada", "10"], ["Bo", "9"]]);
			await tab.findByRole("button", { name: /^H9, O, 1 point/ });
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console.filter((entry) => entry.type === "error"), []);
		} finally {
			tab.close();
		}
	});

	test("a blank stays its letter's: when the word starts elsewhere, or turns, and when letters around it are typed again; another letter typed in its place isn't one", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await polishGame(tab, ["Ada", "Bo"]);
			// KOT from G8, its O (on H8) a blank: (2 + 0 + 2) × 2.
			await lay(tab, "G8", "kot");
			await (await button(tab, "O on H8, a blank")).click();
			await tab.findByText("KOT 8");
			// From H8, K is on the square the O was on: the O is the blank still.
			await (await tab.findByRole("button", { name: /^H8,/ })).click();
			await tab.findByRole("button", { name: /^H8, K, 2 points/ });
			assert.equal((await button(tab, "O on I8, a blank")).attr("aria-pressed"), "true");
			assert.equal((await button(tab, "K on H8, a blank")).attr("aria-pressed"), "false");
			await tab.findByText("KOT 8");
			// Down from there, and a letter more.
			await (await tab.findByRole("button", { name: /^H8,/ })).click();
			await (await tab.findByLabelText(WORD)).type("y");
			assert.equal((await button(tab, "O on H9, a blank")).attr("aria-pressed"), "true");
			// Another letter in the O's place is a tile of its own.
			await (await tab.findByLabelText(WORD)).fill("katy");
			assert.equal((await button(tab, "A on H9, a blank")).attr("aria-pressed"), "false");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("a move lays seven tiles at most: the eighth letter isn't typed, and the board marks no square after the seventh", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await polishGame(tab, ["Ada", "Bo"]);
			await lay(tab, "F8", "dawidekx");
			assert.equal(await (await tab.findByLabelText(WORD)).value(), "DAWIDEK", "the field reaches seven empty squares (its letters as the set writes them)");
			await tab.findByRole("button", { name: "L8, K, 2 points, being laid" });
			await tab.findByRole("button", { name: "M8, empty" });
			// All seven: 50 more (K on L8, a double letter: 12 × 2 for H8).
			await tab.findByText("DAWIDEK 24 · all seven 50");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("the move's panel above the scores and the board; a letter the set hasn't isn't typed; a word starting on a tile shows its way there; the moves spelled with each letter's points", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await polishGame(tab, ["Ada", "Bo"]);
			await tab.findByText("Ada's move");
			await tab.findByRole("heading", { name: "Game" });
			assert.deepEqual(await tab.page.eval(`[...document.querySelector(".game-board").children].map((child) => child.className.split(" ")[0])`).then((names) => names.slice(0, 4)), ["title", "players", "now", "grid"], "the page's heading (unseen), the scores, whose move it is, then the board");

			// Q isn't a Polish letter, nor 1 nor -: dropped as they are typed, from the field too.
			await lay(tab, "G8", "qk1o-t");
			assert.equal(await (await tab.findByLabelText(WORD)).value(), "KOT");
			await tab.findByText("KOT 10");
			await (await tab.findByLabelText(WORD)).press("Enter");
			await tab.findByText("Bo's move");

			// The moves: KOT as tiles with their points, the word read out, its score.
			assert.deepEqual(await tab.page.eval(`[...document.querySelectorAll(".moves .tiles .tile")].map((tile) => tile.textContent.trim())`), ["K2", "O1", "T2"]);
			assert.equal(await tab.page.eval(`document.querySelector(".moves .spelled").textContent.replace(/\\s+/g, "")`), "KOTK2O1T210");

			// A word from G8, where K is: its way in the tile's corner, across, then down.
			await (await tab.findByRole("button", { name: /^G8, K/ })).click();
			assert.equal(await tab.page.eval(`document.querySelector("#square-G8 .arrow")?.textContent`), "→");
			await (await tab.findByRole("button", { name: /^G8, K/ })).click();
			assert.equal(await tab.page.eval(`document.querySelector("#square-G8 .arrow")?.textContent`), "↓");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("the moves keep one height and scroll, the newest at the top", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await newGame(tab, ["Ada", "Bo"]);
			await tab.findByText("Ada's move");
			const height = () => tab.page.eval(`document.querySelector(".moves-box").getBoundingClientRect().height`);
			const empty = await height();
			for (let move = 0; move < 12; move += 1) await (await button(tab, "Pass")).click();
			await tab.waitFor(async () => (await tab.page.eval(`document.querySelectorAll(".moves li").length`)) === 12);
			assert.equal(await height(), empty, "the same height with twelve moves as with none");
			assert.ok(await tab.page.eval(`(() => { const box = document.querySelector(".moves-box"); return box.scrollHeight > box.clientHeight; })()`), "more than it shows: it scrolls");
			assert.equal(await tab.page.eval(`document.querySelector(".moves li .number").textContent`), "12", "the newest first");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("on a desktop the board is beside the rest: the panel, the scores and the moves in a column on its right, the moves' box down to the board's foot, the header as wide as the two, the board 42rem at most; a game played's replay beside its sheet, its rounds under the two and no wider than the page, scrolling in their own box on a phone; at 800 wide, one column", async () => {
		const tab = await browser.open(`${app.url}/`, { viewport: { width: 1280, height: 800 } });
		try {
			const boxes = (selectors) => tab.page.eval(`Object.fromEntries(Object.entries(${JSON.stringify(selectors)}).map(([name, selector]) => { const box = document.querySelector(selector).getBoundingClientRect(); return [name, { left: box.left, right: box.right, top: box.top, bottom: box.bottom }]; }))`);
			const near = (a, b, what) => assert.ok(Math.abs(a - b) < 1, `${what}: ${a} and ${b}`);
			const game = { board: ".game-board > .grid", panel: ".game-board > .now", buttons: ".game-board > .enter", players: ".players", moves: ".moves-box", header: ".top" };
			await fresh(tab);
			await newGame(tab, ["Ada", "Bo"]);
			await tab.findByText("Ada's move");
			await lay(tab, "G8", "kot");
			await (await tab.findByLabelText(WORD)).press("Enter");
			await tab.findByText("Bo's move");
			const wide = await boxes(game);
			assert.ok(wide.board.right < wide.panel.left, "the panel right of the board");
			near(wide.panel.top, wide.board.top, "the panel level with the board's top");
			near(wide.buttons.top, wide.panel.bottom, "its two parts one panel");
			near(wide.players.left, wide.panel.left, "the scores under the panel");
			near(wide.moves.left, wide.panel.left, "the moves under the panel");
			near(wide.moves.bottom, wide.board.bottom, "the moves' box down to the board's foot");
			assert.ok(wide.board.bottom <= 800, "the whole board in the window");
			// The header's content (inside its 1rem of padding) from the board's left to the column's right.
			near(wide.header.left + 16, wide.board.left, "the header from the board's left");
			near(wide.header.right - 16, wide.panel.right, "the header to the column's right");

			// On a big screen the board stops at 42rem (672 pixels), the header still from its left.
			await tab.page.setViewport({ width: 1920, height: 1200 });
			await tab.waitFor(async () => Math.abs((await boxes(game)).board.right - (await boxes(game)).board.left - 672) < 1);
			const big = await boxes(game);
			near(big.header.left + 16, big.board.left, "the header from the board's left, on a big screen");

			// At 800 wide, one column: whose move it is above the board, as wide as it, the buttons under it.
			await tab.page.setViewport({ width: 800, height: 600 });
			await tab.waitFor(async () => (await boxes(game)).panel.bottom < (await boxes(game)).board.top);
			const narrow = await boxes(game);
			near(narrow.panel.left, narrow.board.left, "the panel over the board");
			near(narrow.panel.right, narrow.board.right, "as wide as the board");

			// A game played: its replay on the left, its sheet beside it, its rounds under the two, across
			// the page, which nothing makes wider than the window.
			await tab.page.setViewport({ width: 1280, height: 800 });
			await fromMenu(tab, "End the game");
			await (await button(tab, "Finish the game")).click();
			await tab.findByText(/^Move 1 of 1: Ada, KOT/);
			const played = await boxes({ replay: ".replay", board: ".replay .grid", sheet: ".sheet", rounds: ".rounds", header: ".top" });
			assert.ok(played.replay.right < played.sheet.left, "the sheet right of the replay");
			assert.ok(played.rounds.top >= played.replay.bottom, "the rounds under the replay");
			near(played.rounds.left, played.replay.left, "the rounds from the replay's left");
			near(played.rounds.right, played.sheet.right, "the rounds to the column's right");
			assert.equal(await tab.page.eval("document.documentElement.scrollWidth <= document.documentElement.clientWidth"), true, "nothing wider than the window");
			assert.ok(played.replay.bottom <= 800, "the board and its buttons in the window");
			near(played.header.left + 16, played.replay.left, "the header from the replay's left");
			near(played.header.right - 16, played.sheet.right, "the header to the column's right");

			// On a phone's width the rounds scroll in their own box: the page stays as wide as the window.
			await tab.page.setViewport({ width: 320, height: 640 });
			await tab.waitFor(async () => (await boxes({ sheet: ".sheet", replay: ".replay" })).sheet.bottom <= (await boxes({ sheet: ".sheet", replay: ".replay" })).replay.top);
			assert.equal(await tab.page.eval("document.documentElement.scrollWidth <= document.documentElement.clientWidth"), true, "nothing wider than a phone's window");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("on a phone: the header one row with the R alone; the board nearly as wide as the screen, above a keyboard, under the scores and what the word scores, the buttons under it; nothing wider than the screen, seven letters played too", async () => {
		const tab = await browser.open(`${app.url}/`, { viewport: { width: 360, height: 740 } });
		try {
			const box = (selector) => tab.page.eval(`(({ left, right, top, bottom, width, height }) => ({ left, right, top, bottom, width, height }))(document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect())`);
			const fits = async (what) => assert.equal(await tab.page.eval("document.documentElement.scrollWidth"), 360, what);
			await fresh(tab);
			await tab.findByText("Lay the words. Rack counts the points.");
			await tab.findByRole("button", { name: "Language: English. Change to Polish" });
			assert.equal(await tab.page.eval(`[...document.querySelectorAll(".brand .tile")].filter((tile) => tile.getClientRects().length > 0).map((tile) => tile.textContent).join(" ")`), "R1");
			assert.ok((await box(".top")).height < 64, "the header is one row");
			await fits("the start");
			await newGame(tab, ["Ada", "Bo", "Cy", "Dee"]);
			await tab.findByText("Ada's move");
			await lay(tab, "F8", "horning");
			await tab.findByText(/^HORNING 26/);
			const [scores, said, board, buttons] = [await box(".players"), await box("#said"), await box(".game-board > .grid"), await box(".actions")];
			assert.ok(board.width >= 340, `the board is ${board.width} wide`);
			assert.ok(scores.bottom <= said.top && said.bottom <= board.top && board.bottom <= buttons.top, "the scores, what the word scores, the board, the buttons");
			// A keyboard takes 45% of the screen or so (Gboard's): the word, on the middle row, is over it.
			assert.ok((await box("#square-F8")).bottom < 740 * 0.55, "the middle row over a keyboard");
			await fits("a word being typed");
			await (await tab.findByLabelText(WORD)).press("Enter");
			await tab.findByText("Bo's move");
			const [words, line] = [await box(".moves .spelled"), await box(".moves-box")];
			assert.ok(words.left >= line.left && words.right <= line.right, "the seven tiles inside the moves");
			assert.ok((await box(".moves .made")).bottom <= words.top + 1, "the points on the line above them");
			await fits("a move made");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("the game's menu beside whose move it is: closed till ⋯ opens it, Escape closes it, each action closes it; throwing the game away asks first", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await newGame(tab, ["Ada", "Bo"]);
			await tab.findByText("Ada's move");
			const more = await button(tab, "Game options");
			assert.equal(more.attr("aria-expanded"), "false");
			assert.equal(await tab.queryByRole("button", { name: "End the game" }), null, "closed at first");
			assert.equal(await tab.page.eval(`document.querySelector(".now .heading #game-more") !== null`), true, "beside whose move it is");
			await more.click();
			assert.equal((await button(tab, "Game options")).attr("aria-expanded"), "true");
			assert.equal((await button(tab, "Undo the last move")).attr("disabled"), "", "nothing to undo yet");
			await (await button(tab, "End the game")).press("Escape");
			await tab.waitFor(async () => (await tab.queryByRole("button", { name: "End the game" })) === null);
			assert.equal(await focused(tab), "Game options", "the focus back on ⋯");
			await fromMenu(tab, "Throw it away");
			await tab.findByText("Throw this game away? It won't be kept with the games played.");
			await (await button(tab, "Keep playing")).click();
			await tab.findByText("Ada's move");
			assert.equal(await tab.queryByRole("button", { name: "Throw it away" }), null, "the menu closed after its action");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("the start screen: a new game and the games played, the last game's result; the new game's form at /new, its players; a game in progress isn't replaced from there", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await tab.findByText("None yet");
			assert.match(await tab.page.eval(`document.querySelector('link[rel="icon"]')?.getAttribute("href") ?? ""`), /^data:image\/svg\+xml,.*%3ER%3C/, "the tab's icon: the R tile, in the page");
			await toNewGame(tab);
			assert.equal(await tab.page.eval("location.pathname"), "/new");
			await tab.findByRole("heading", { name: "Players" });
			assert.equal(await tab.queryByRole("button", { name: "Polski" }), null, "no tiles to pick: the page's language's");
			await newGame(tab, ["Ada", "Bo"]);
			await tab.findByText("Ada's move");
			assert.equal(await tab.page.eval("location.pathname"), "/", "the board, at the start");
			// /new with a game in progress: the way back to it, not a form.
			await tab.goto(`${app.url}/new`);
			await tab.findByText(/^A game is in progress/);
			assert.equal(await tab.queryByRole("textbox", { name: "A new player's name" }), null);
			await (await tab.findByRole("link", { name: "Back to the game" })).click();
			await tab.findByText("Ada's move");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("on a phone's screen, what is at its bottom: the start's last lines with the app's code, and the button that starts a game, in sight however many names there are", async () => {
		const tab = await browser.open(`${app.url}/`, { viewport: { width: 393, height: 852 } });
		try {
			await fresh(tab);
			const under = (selector) => tab.page.eval(`Math.round(innerHeight - document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect().bottom)`);
			await tab.findByText("Everything stays on this device.");
			await tab.findByRole("img", { name: "Code of the Android app's address" });
			await tab.waitFor(async () => (await under(".foot")) === 16);
			assert.equal(await tab.page.eval("document.documentElement.scrollHeight"), 852, "all of it in one screen");
			await tab.page.eval(`localStorage.setItem("rack.players", JSON.stringify(Array.from({ length: 60 }, (_, i) => "Player " + i)))`);
			await tab.goto(`${app.url}/new`);
			await button(tab, "Forget Player 59");
			assert.ok(await tab.page.eval("document.documentElement.scrollHeight > innerHeight"), "names past the screen");
			await tab.waitFor(async () => (await under(".start")) === 16);
			await tab.page.eval(`localStorage.setItem("rack.players", "[]")`);
			await tab.goto(`${app.url}/new`);
			await tab.findByText("Add the players.");
			// With no names too.
			await tab.waitFor(async () => (await under(".start")) === 16);
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("a path nothing answers: the error page, whose way back to the game goes to the start in place, the start's part of the wasm loaded on the way (D-253)", async () => {
		const tab = await browser.open(`${app.url}/`);
		try {
			await fresh(tab);
			await tab.goto(`${app.url}/nowhere`);
			await tab.findByText("Nothing here");
			await tab.page.eval("window.mark = 'kept'");
			await (await tab.findByRole("link", { name: "To the game" })).click();
			await tab.findByRole("link", { name: /^New game/ });
			assert.equal(await tab.page.eval("location.pathname"), "/");
			assert.equal(await tab.page.eval("window.mark"), "kept", "in place: the page wasn't loaded");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});
});
