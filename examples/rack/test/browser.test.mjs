// Rack in a real browser (Gecko when there is one, as the maintainer browses; else Chromium), the
// page hydrating strictly: a game started with two new players, moves entered (one with all seven
// tiles), one fixed and one undone, the game kept through a reload, then finished (one player went
// out, the other had tiles left) and shown with the games played; the players are remembered for
// the next game. Nothing is asked of the server but the page: the data is in localStorage.
// Skipped where there is no browser.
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

const button = (tab, name) => tab.findByRole("button", { name });
const scores = (tab) => tab.page.eval(`[...document.querySelectorAll(".players li")].map((li) => [li.querySelector(".name").textContent, li.querySelector(".score").textContent, li.classList.contains("turn")])`);
const kept = (tab, key) => tab.page.eval(`JSON.parse(localStorage.getItem(${JSON.stringify(key)}) ?? "null")`);

test("a game: two players, moves entered, fixed and undone; kept through a reload; finished and shown with the games played; the players remembered", async (t) => {
	if (!browser) return t.skip("no browser");
	const tab = await browser.open(`${app.url}/`);
	try {
		await tab.findByText("New game");
		// Two new players, in the order they play.
		for (const name of ["Ada", "Bo"]) {
			await (await tab.findByLabelText("A new player's name")).fill(name);
			await (await button(tab, "Add")).click();
		}
		await (await button(tab, "Start the game")).click();
		await tab.findByText("Ada's move");
		assert.deepEqual(await scores(tab), [["Ada", "0", true], ["Bo", "0", false]]);
		// Ada makes 12; Bo makes 30 with all seven tiles (80).
		await (await tab.findByLabelText("Ada's move")).fill("12");
		await (await button(tab, "Add the move")).click();
		await (await tab.findByLabelText("Bo's move")).fill("30");
		await (await button(tab, "All 7 · +50")).click();
		await (await button(tab, "Add the move")).click();
		await tab.findByText("+80 (all 7)");
		assert.deepEqual(await scores(tab), [["Ada", "12", true], ["Bo", "80", false]]);
		// Ada's 12 was 14: fixed.
		await (await button(tab, "Fix move 1")).click();
		await (await tab.findByLabelText("Fixing move 1")).fill("14");
		await (await button(tab, "Save the fix")).click();
		await tab.findByText("+14");
		// A pass, then undone.
		await (await button(tab, "Pass")).click();
		await tab.findByText("pass");
		await (await button(tab, "Undo the last move")).click();
		await tab.findByText("Ada's move");
		assert.deepEqual(await scores(tab), [["Ada", "14", true], ["Bo", "80", false]]);
		assert.match(await tab.page.eval(`localStorage.getItem("rack.table")`), /Playing/, "the game in progress, kept as it changes");

		// A reload finds the game where it was: the page reads what the device keeps once hydrated.
		await tab.goto(`${app.url}/`);
		await tab.findByText("Ada's move");
		assert.deepEqual(await scores(tab), [["Ada", "14", true], ["Bo", "80", false]]);

		// The end: Ada went out; Bo had 6 points left. Ada 14 + 6 = 20, Bo 80 - 6 = 74.
		await (await button(tab, "End the game")).click();
		await tab.findByText("The end");
		await (await tab.findByLabelText("Bo")).fill("6");
		const outs = await tab.findAllByRole("button", { name: "Went out" });
		await outs[0].click();
		await tab.findByText("Bo 74 · Ada 20");
		await (await button(tab, "Finish the game")).click();
		await tab.findByText("Bo won with 74");
		assert.match(await tab.page.eval("location.search"), /^\?game=\d+$/);
		await tab.findByText("Ada (went out)");
		const games = await kept(tab, "rack.games");
		assert.equal(games.length, 1);
		assert.deepEqual(games[0].players, ["Ada", "Bo"]);

		// The games played: one, with its winner; the game page offers the players again.
		await (await tab.findByRole("link", { name: "All games played" })).click();
		await tab.findByText("Bo 74 · Ada 20");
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

test("a new game asks for two to four players, each once", async (t) => {
	if (!browser) return t.skip("no browser");
	const tab = await browser.open(`${app.url}/`);
	try {
		await tab.page.eval("localStorage.clear()");
		await tab.goto(`${app.url}/`);
		await tab.findByText("New game");
		const start = await button(tab, "Start the game");
		assert.equal(start.attr("disabled"), "", "no players: it can't start");
		await (await button(tab, "Add")).click();
		await tab.findByText("Type the new player's name first.");
		for (const name of ["Ada", "Ada"]) {
			await (await tab.findByLabelText("A new player's name")).fill(name);
			await (await button(tab, "Add")).click();
		}
		await tab.findByText("That name is in the game already.");
		for (const name of ["Bo", "Cy", "Dee", "Eve"]) {
			await (await tab.findByLabelText("A new player's name")).fill(name);
			await (await button(tab, "Add")).click();
		}
		await tab.findByText("A game has at most 4 players.");
		assert.deepEqual(tab.errors, []);
	} finally {
		tab.close();
	}
});
