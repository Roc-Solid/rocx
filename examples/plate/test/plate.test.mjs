// Plate, tested as people use it: over HTTP (pages, plain forms, the runtime's posts, the
// endpoints as JSON, the database), then in a real browser, in each engine (Chromium, and Gecko:
// Zen or Firefox). The app is built once (rocx build, the browser's wasm, the server), and started
// against a SQLite file of the tests' own, which its migrations make and fill with the USDA's foods;
// each engine's browser tests have a server and a file of their own (a diary each). Open Food Facts
// and Anthropic's API are stand-ins on local ports (`OFF_URL`, `ANTHROPIC_BASE_URL`), so no test leaves
// the machine. No database server is needed.
//
//   node --test 'examples/plate/test/*.test.mjs'
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer, request } from "node:http";
import { join } from "node:path";
import { KEY, standIn } from "../../../packages/ai/example/test/stand-in.mjs";
import { buildForTests, eachEngine, startServer, testSqlite, launchBrowser, until, repo, within } from "../../../packages/testing/index.mjs";

let db;
let app;
let built;
/** The stand-in for Open Food Facts, and the barcodes it was asked for. */
let off;
const asked = [];

// What Open Food Facts answers for a product it has (its API v2, the fields the app asks for).
const granola = {
	code: "5000000000017",
	product: {
		brands: "Acme Mills, Acme",
		nutriments: { "energy-kcal_100g": 412, carbohydrates_100g: 64, fat_100g: 14.5, fiber_100g: "6.1", proteins_100g: 9.8, "saturated-fat_100g": 2.4, sodium_100g: 0.12 },
		product_name: "Honey granola",
		serving_quantity: "45",
		serving_size: "1 bowl (45 g)",
	},
	status: 1,
	status_verbose: "product found",
};

before(async () => {
	off = createServer((request, response) => {
		const code = /^\/api\/v2\/product\/(\d+)/.exec(request.url)?.[1];
		asked.push({ code, agent: request.headers["user-agent"] });
		response.setHeader("content-type", "application/json");
		if (code === granola.code) return response.end(JSON.stringify(granola));
		response.statusCode = 404;
		response.end(JSON.stringify({ code, status: 0, status_verbose: "product not found" }));
	});
	await new Promise((resolve) => off.listen(0, "127.0.0.1", resolve));
	built = await buildForTests(join(repo, "examples", "plate"));
	db = testSqlite();
	app = await startServer(built.server, { statics: built.statics, database: db.url, env: { OFF_URL: `http://127.0.0.1:${off.address().port}` } });
});

after(async () => {
	await app?.stop();
	await db?.drop();
	off?.close();
});

/** A server whose people sign in: Google's client. Under `--dev`, by address alone. */
const google = { GOOGLE_CLIENT_ID: "test-client", GOOGLE_CLIENT_SECRET: "test-secret" };

/** Someone at a browser, signed in to `server` (started with `google`, under `--dev`) as `email`. */
async function signedIn(server, email) {
	const person = server.client();
	await person.get("/sign-in");
	assert.equal((await person.post("/auth/dev", { email, then: "/" })).location, "/");
	return person;
}

/** The first food a search finds: its id. */
async function found(person, words) {
	const search = await person.read(`/api/add?q=${encodeURIComponent(words)}`);
	assert.ok(search.hits.length > 0, `something for "${words}"`);
	return search.hits[0];
}

/** Today, as the diary has it (the profile's time zone). */
async function today(person) {
	return (await person.read("/api")).today;
}

/** A day that is `days` from `day` (both `2026-11-22`). */
function shifted(day, days) {
	const date = new Date(`${day}T12:00:00Z`);
	date.setUTCDate(date.getUTCDate() + days);
	return date.toISOString().slice(0, 10);
}

test("the USDA's foods are there, and a search finds each word's start", async () => {
	const person = app.client();
	const [{ count }] = await db.sql`select count(*) as count from foods where source = 'usda'`;
	assert.ok(count > 7000, `${count} foods`);
	const banana = await found(person, "bananas raw");
	assert.equal(banana.name, "Bananas, raw");
	assert.equal(banana.kcal, 89);
	// Words in any order, each a word's start: "chick brea" is chicken breast.
	const chicken = await person.read("/api/add?q=brea+chick");
	assert.ok(chicken.hits.every((hit) => /chick/i.test(hit.name) && /brea/i.test(hit.name)));
	// What a text search would read as its own syntax is only a space here.
	assert.equal((await person.read("/api/add?q=%27%3A*%26%21%28")).hits.length, 0);
	// The page, without JavaScript: the results are links to each food's page, for the meal asked.
	const page = await person.get("/add?q=bananas+raw&meal=lunch&day=2026-11-20");
	assert.equal(page.status, 200);
	page.dom.getByRole("heading", { level: 1, name: "Add to Lunch" });
	const link = page.dom.getByRole("link", { name: /^Bananas, raw 89 kcal \/ 100 g/ });
	assert.equal(link.attr("href"), `/foods/${banana.id}?day=2026-11-20&meal=lunch`);
});

test("a food's page: its portions, its facts, and where its data came from", async () => {
	const person = app.client();
	const broccoli = await found(person, "broccoli raw");
	const pick = await person.read(`/api/foods/${broccoli.id}`);
	assert.equal(pick.food.name, "Broccoli, raw");
	assert.equal(pick.food.source, "Usda");
	assert.ok(pick.food.portions.some((portion) => portion.label === "1 cup, chopped" && portion.grams > 0));
	assert.ok(pick.food.extras.some((extra) => extra.nutrient === "Fibre"));
	const page = await person.get(`/foods/${broccoli.id}?meal=dinner`);
	assert.equal(page.dom.getByLabelText("Amount").attr("value"), "1");
	assert.equal(page.dom.getAllByRole("option")[0].attr("selected"), "");
	assert.equal(page.dom.getByRole("option", { name: "Dinner" }).attr("selected"), "");
	page.dom.getByRole("table", { name: "Nutrition facts" });
	assert.match(page.dom.getByRole("link", { name: "USDA FoodData Central" }).attr("href"), /^https:\/\/fdc\.nal\.usda\.gov\/food-details\/\d+\/nutrients$/);
	assert.equal((await person.get("/foods/999999")).status, 404);
	assert.equal((await person.get("/foods/nope")).status, 404);
});

test("logging without JavaScript: a plain form, a 303 to the day, and the entry keeps what it had", async () => {
	const person = app.client();
	const day = shifted(await today(person), -3);
	const banana = await found(person, "bananas raw");
	const pick = await person.read(`/api/foods/${banana.id}`);
	const medium = pick.food.portions.findIndex((portion) => portion.label.startsWith("1 medium"));
	assert.ok(medium >= 0);
	await person.get(`/foods/${banana.id}`);
	const logged = await person.post(`/api/foods/${banana.id}`, { amount: "2", unit: String(medium), meal: "breakfast", day });
	assert.equal(logged.status, 303);
	assert.equal(logged.location, `/days/${day}`);
	const [row] = await db.sql`select meal, name, amount, grams, kcal from entries where day = ${day}`;
	const grams = 2 * pick.food.portions[medium].grams;
	assert.deepEqual(row, { meal: "breakfast", name: "Bananas, raw", amount: `2 × ${pick.food.portions[medium].label}`, grams, kcal: Math.round(89 * grams) / 100 });
	const page = await logged.follow();
	const breakfast = page.dom.getByRole("region", { name: "Breakfast" });
	assert.ok(breakfast.text.includes("Bananas, raw"));
	assert.ok(breakfast.text.includes(`${Math.round(row.kcal)}`));
	// A food changed later doesn't change the day: the entry kept its numbers.
	await db.sql`update foods set kcal = 1000 where id = ${Number(banana.id)}`;
	assert.equal((await person.read(`/api/days/${day}`)).entries[0].kcal, row.kcal);
	await db.sql`update foods set kcal = 89 where id = ${Number(banana.id)}`;
	// Grams, as typed.
	await person.get(`/foods/${banana.id}`);
	await person.post(`/api/foods/${banana.id}`, { amount: "37.5", unit: "g", meal: "snacks", day });
	const [snack] = await db.sql`select amount, grams from entries where day = ${day} and meal = 'snacks'`;
	assert.deepEqual(snack, { amount: "37.5 g", grams: 37.5 });
});

test("an amount the form refuses comes back with why, and nothing is logged", async () => {
	const person = app.client();
	const banana = await found(person, "bananas raw");
	const day = shifted(await today(person), -40);
	await person.get(`/foods/${banana.id}`);
	const refused = await person.post(`/api/foods/${banana.id}`, { amount: "0", unit: "g", meal: "brunch", day });
	assert.equal(refused.status, 303);
	assert.equal(person.flash.status, 422);
	const page = await refused.follow();
	assert.equal(page.dom.getByLabelText("Amount").attr("aria-invalid"), "true");
	// As the runtime sends it: 422, each field's issue.
	const runtime = await person.submit(`/api/foods/${banana.id}`, { amount: "lots", unit: "g", meal: "lunch", day: "2026-02-30" });
	assert.equal(runtime.status, 422);
	assert.deepEqual(await db.sql`select id from entries where day = ${day}`, []);
});

test("a checked body sent as JSON is read as the form's fields (D-093): their names and the choices' texts, not the record's own JSON; the form's fields as a typed send! writes them are what a form posts (D-249)", async () => {
	const person = app.client();
	const banana = await found(person, "bananas raw");
	const day = shifted(await today(person), -41);
	// The form's fields as a JSON object: `amount`, and the meal's option text, `lunch`.
	const fields = await person.json(`/api/foods/${banana.id}`, { amount: 1.5, unit: "g", meal: "lunch", day });
	assert.equal(fields.status, 303, fields.text);
	assert.deepEqual(await db.sql`select meal, grams from entries where day = ${day}`, [{ meal: "lunch", grams: 1.5 }]);
	// The arg's own JSON (`PlateForm.Amount` as Json writes it: the meal's tag, `Lunch`), from a
	// script, isn't the form's: refused at the meal.
	const typed = await person.json(`/api/foods/${banana.id}`, { amount: 2, unit: "g", meal: "Lunch", day });
	assert.equal(typed.status, 422);
	assert.deepEqual(JSON.parse(typed.text).map((issue) => issue.field), ["meal"]);
	// A typed send! of the arg writes it as the form's fields (`PlateForm.amount.write`, whose
	// expects in PlateForm.roc say what it writes), sent as a form is, and read by the same rules.
	const written = await person.submit(`/api/foods/${banana.id}`, { amount: "2.0", unit: "g", meal: "lunch", day });
	assert.equal(written.status, 200, written.text);
	assert.deepEqual(await db.sql`select meal, grams from entries where day = ${day} order by id`, [{ meal: "lunch", grams: 1.5 }, { meal: "lunch", grams: 2 }]);
});

test("a day: its meals and totals, the days either side, and an entry taken off", async () => {
	const person = app.client();
	const day = shifted(await today(person), -5);
	const rice = await found(person, "rice white long grain regular enriched cooked");
	const egg = await found(person, "egg whole raw fresh");
	await person.submit(`/api/foods/${rice.id}`, { amount: "200", unit: "g", meal: "lunch", day });
	await person.submit(`/api/foods/${egg.id}`, { amount: "100", unit: "g", meal: "dinner", day });
	const sheet = await person.read(`/api/days/${day}`);
	assert.equal(sheet.previous, shifted(day, -1));
	assert.equal(sheet.next, shifted(day, 1));
	assert.deepEqual(sheet.entries.map((entry) => [entry.meal, entry.grams]), [["Lunch", 200], ["Dinner", 100]]);
	const page = await person.get(`/days/${day}`);
	const kcal = Math.round(sheet.entries.reduce((sum, entry) => sum + entry.kcal, 0));
	page.dom.getByRole("img", { name: `${kcal.toLocaleString("en-US")} of ${sheet.target.kcal.toLocaleString("en-US")} kcal` });
	assert.equal(page.dom.getByRole("link", { name: "The day before" }).attr("href"), `/days/${shifted(day, -1)}`);
	// Taken off, without JavaScript: back to the day; sent twice, still fine.
	const [lunch] = sheet.entries;
	await person.get(`/days/${day}`);
	assert.equal((await person.post("/api/entries/delete", { id: lunch.id })).status, 303);
	assert.equal((await person.submit("/api/entries/delete", { id: lunch.id })).status, 200);
	assert.deepEqual((await person.read(`/api/days/${day}`)).entries.map((entry) => entry.meal), ["Dinner"]);
	// Not a day: a 404.
	assert.equal((await person.get("/days/2026-02-30")).status, 404);
	assert.equal((await person.get("/days/yesterday")).status, 404);
	// Today is `/`, with "Today" over it.
	const home = await person.get("/");
	home.dom.getByRole("heading", { level: 1, name: "Today" });
});

test("a food of your own: as its label says it, kept per 100 g, found first", async () => {
	const person = app.client();
	await person.get("/foods/new");
	const fields = { name: "Oat bar", brand: "Acme Mills", per: "40", kcal: "180", protein: "4", carbs: "24", fat: "7", fiber: "3", sugars: "", sat_fat: "", sodium: "", serving: "1 bar", serving_grams: "40", barcode: "0012345678905", then_day: "2026-11-20", then_meal: "snacks" };
	const made = await person.post("/api/foods/new", fields);
	assert.equal(made.status, 303);
	const id = /^\/foods\/(\d+)\?day=2026-11-20&meal=snacks$/.exec(made.location)?.[1];
	assert.ok(id, made.location);
	const [food] = await db.sql`select source, name, brand, barcode, kcal, protein, fiber, sugars from foods where id = ${Number(id)}`;
	assert.deepEqual(food, { source: "mine", name: "Oat bar", brand: "Acme Mills", barcode: "0012345678905", kcal: 450, protein: 10, fiber: 7.5, sugars: null });
	const pick = await person.read(`/api/foods/${id}`);
	assert.deepEqual(pick.food.portions, [{ label: "1 bar", grams: 40 }]);
	assert.deepEqual(pick.food.extras.map((extra) => extra.nutrient), ["Fibre"]);
	// Yours come before the USDA's.
	assert.equal((await person.read("/api/add?q=oat+bar")).hits[0].id, Number(id));
	// Another with its barcode, or with more macronutrients than weight, is refused.
	assert.equal((await person.submit("/api/foods/new", fields)).status, 422);
	const heavy = await person.submit("/api/foods/new", { ...fields, barcode: "", fat: "70" });
	assert.equal(heavy.status, 422);
	assert.match(heavy.text, /weigh more than the amount/);
});

test("a barcode: Open Food Facts is asked once, and the product kept as a food", async () => {
	const person = app.client();
	await person.get("/barcode");
	const looked = await person.post("/api/barcode", { barcode: ` ${granola.code} `, then_day: "", then_meal: "breakfast" });
	assert.equal(looked.status, 303);
	const id = /^\/foods\/(\d+)\?meal=breakfast$/.exec(looked.location)?.[1];
	assert.ok(id, looked.location);
	const pick = await person.read(`/api/foods/${id}`);
	assert.equal(pick.food.name, "Honey granola");
	assert.equal(pick.food.brand, "Acme Mills");
	assert.equal(pick.food.source, "Off");
	assert.deepEqual(pick.food.per100, { kcal: 412, protein: 9.8, carbs: 64, fat: 14.5 });
	assert.deepEqual(pick.food.portions, [{ label: "1 bowl (45 g)", grams: 45 }]);
	assert.ok(pick.food.extras.some((extra) => extra.nutrient === "Sodium" && extra.amount === 120));
	assert.equal(asked.filter((each) => each.code === granola.code).length, 1);
	assert.match(asked[0].agent, /^Plate\//);
	// The second time it is the diary's: Open Food Facts isn't asked again.
	const again = await person.submit("/api/barcode", { barcode: granola.code });
	assert.equal(asked.filter((each) => each.code === granola.code).length, 1);
	assert.ok([200, 303].includes(again.status));
	// The page credits Open Food Facts, and links to the product there.
	const page = await person.get(`/foods/${id}`);
	assert.equal(page.dom.getByRole("link", { name: "Open Food Facts" }).attr("href"), `https://world.openfoodfacts.org/product/${granola.code}`);
	// One it doesn't know: refused under the field, and the way to make it yourself.
	const unknown = await person.submit("/api/barcode", { barcode: "4006381333931" });
	assert.equal(unknown.status, 422);
	assert.match(unknown.text, /doesn't know this barcode/);
	await person.get("/barcode");
	await person.post("/api/barcode", { barcode: "4006381333931" });
	const back = await person.get("/barcode");
	assert.equal(back.dom.getByRole("link", { name: "Make the food yourself" }).attr("href"), "/foods/new?barcode=4006381333931");
	// Not a barcode: refused before anyone is asked.
	assert.equal((await person.submit("/api/barcode", { barcode: "123" })).status, 422);
	assert.ok(!asked.some((each) => each.code === "123"));
});

test("a recipe: its ingredients make a food, and a serving is logged like one", async () => {
	const person = app.client();
	await person.get("/recipes");
	const made = await person.post("/api/recipes", { name: "Overnight oats", servings: "2" });
	assert.equal(made.status, 303);
	const id = /^\/recipes\/(\d+)$/.exec(made.location)?.[1];
	assert.ok(id, made.location);
	const oats = await found(person, "cereals oats regular quick not fortified dry");
	const milk = await found(person, "milk reduced fat fluid 2% milkfat vitamin");
	await person.get(`/recipes/${id}`);
	assert.equal((await person.post(`/api/recipes/${id}/ingredients`, { food: oats.id, grams: "80" })).status, 303);
	assert.equal((await person.submit(`/api/recipes/${id}/ingredients`, { food: milk.id, grams: "300" })).status, 200);
	// Grams the form doesn't take are refused (422), and the page says why under the food they
	// were for: here as a plain form's, back to the page with its search.
	assert.equal((await person.submit(`/api/recipes/${id}/ingredients`, { food: milk.id, grams: "0" })).status, 422);
	const searched = await person.get(`/recipes/${id}?q=${encodeURIComponent("milk reduced fat fluid 2% milkfat vitamin")}`);
	searched.dom.getByRole("textbox", { name: `Grams of ${milk.name}` });
	const tooMuch = await person.post(`/api/recipes/${id}/ingredients`, { food: milk.id, grams: "99999" });
	assert.equal(tooMuch.status, 303);
	const told = await tooMuch.follow();
	assert.match(told.dom.getByRole("alert").text, /^Enter 20,000 or less$/);
	assert.equal(told.dom.getByRole("textbox", { name: `Grams of ${milk.name}` }).attr("aria-invalid"), "true");
	const kitchen = await person.read(`/api/recipes/${id}`);
	assert.deepEqual(kitchen.recipe.ingredients.map((each) => each.grams), [80, 300]);
	// Its food: what 100 g of the mix has, and a serving of half its weight.
	const pick = await person.read(`/api/foods/${kitchen.recipe.food}`);
	assert.equal(pick.food.source, "Recipe");
	assert.equal(pick.food.recipe, Number(id));
	assert.deepEqual(pick.food.portions, [{ label: "1 serving", grams: 190 }]);
	const whole = kitchen.recipe.ingredients.reduce((sum, each) => sum + each.nutrients.kcal, 0);
	assert.ok(Math.abs(pick.food.per100.kcal - (whole * 100) / 380) < 0.01);
	// Searches find it first, by its name.
	assert.equal((await person.read("/api/add?q=overnight")).hits[0].id, kitchen.recipe.food);
	// A search for an ingredient leaves the recipe itself out.
	assert.ok(!(await person.read(`/api/recipes/${id}?q=overnight`)).hits.some((hit) => hit.id === kitchen.recipe.food));
	// A serving, logged.
	const day = shifted(await today(person), -7);
	await person.submit(`/api/foods/${kitchen.recipe.food}`, { amount: "1", unit: "0", meal: "breakfast", day });
	const [entry] = (await person.read(`/api/days/${day}`)).entries;
	assert.equal(entry.name, "Overnight oats");
	assert.ok(Math.abs(entry.kcal - whole / 2) < 0.05);
	// An ingredient out, and the food follows; renamed, it follows too.
	await person.submit("/api/ingredients/delete", { id: kitchen.recipe.ingredients[1].id });
	assert.deepEqual((await person.read(`/api/foods/${kitchen.recipe.food}`)).food.portions, [{ label: "1 serving", grams: 40 }]);
	assert.equal((await person.submit(`/api/recipes/${id}`, { name: "Oats, soaked", servings: "1", notes: "Overnight, in the fridge." })).status, 200);
	assert.equal((await person.read(`/api/foods/${kitchen.recipe.food}`)).food.name, "Oats, soaked");
	// The list says what a serving has.
	const page = await person.get("/recipes");
	page.dom.getByRole("link", { name: /^Oats, soaked \d+ kcal a serving · 1 serving$/ });
	// The runtime marks the section's tab (`aria-current`): the page itself, or one under it.
	assert.equal(page.dom.getByRole("link", { name: "Recipes" }).attr("aria-current"), "page");
	assert.equal((await person.get(`/recipes/${id}`)).dom.getByRole("link", { name: "Recipes" }).attr("aria-current"), "true");
	assert.equal((await person.get("/recipes/999999")).status, 404);
	// A recipe's id is a number (D-092): anything else is no page at all.
	assert.equal((await person.get("/recipes/nope")).status, 404);
});

test("a day, a food or a recipe that can't be read says so: the database's failure is a 500, not a 404", async () => {
	const person = app.client();
	const banana = await found(person, "bananas raw");
	const made = await person.submit("/api/recipes", { name: "Toast", servings: "1" });
	assert.equal(made.status, 200);
	const [recipe] = await db.sql`select id from recipes where name = 'Toast'`;
	const day = shifted(await today(person), -9);
	const failed = async (path) => {
		const page = await person.get(path);
		assert.equal(page.status, 500, path);
		page.dom.getByRole("heading", { level: 1, name: "This can't be shown just now" });
		assert.equal(page.dom.getByRole("alert").text, "The server couldn't do that. Try again in a moment.");
	};
	// The tables each reads, out of reach for a moment.
	await db.sql`alter table portions rename to portions_away`;
	try {
		await failed(`/foods/${banana.id}`);
	} finally {
		await db.sql`alter table portions_away rename to portions`;
	}
	await db.sql`alter table entries rename to entries_away`;
	try {
		await failed(`/days/${day}`);
	} finally {
		await db.sql`alter table entries_away rename to entries`;
	}
	await db.sql`alter table ingredients rename to ingredients_away`;
	try {
		await failed(`/recipes/${recipe.id}`);
	} finally {
		await db.sql`alter table ingredients_away rename to ingredients`;
	}
	assert.equal((await person.get(`/foods/${banana.id}`)).status, 200);
});

test("a removal that's refused says why: an entry's on the diary, an ingredient's on its recipe", async () => {
	const person = app.client();
	await person.submit("/api/recipes", { name: "Porridge", servings: "1" });
	const [recipe] = await db.sql`select id from recipes where name = 'Porridge'`;
	for (const [page, endpoint] of [["/", "/api/entries/delete"], [`/recipes/${recipe.id}`, "/api/ingredients/delete"]]) {
		await person.get(page);
		// An id that is no number is no row's: a 404.
		const refused = await person.post(endpoint, { id: "nope" });
		assert.equal(refused.status, 303);
		assert.match((await refused.follow()).dom.getByRole("alert").text, /^That wasn't removed: /);
	}
});

test("goals: the targets follow the profile, and a time zone it doesn't know is refused", async () => {
	const person = app.client();
	const year = Number((await today(person)).slice(0, 4));
	await person.get("/goals");
	const saved = await person.post("/api/goals", { sex: "female", birth_year: String(year - 36), height_cm: "165", weight_kg: "62", activity: "light", goal: "keep", kcal_target: "", timezone: "Europe/Berlin" });
	assert.equal(saved.status, 303);
	// 10 × 62 + 6.25 × 165 − 5 × 36 − 161 = 1310.25 at rest, × 1.375 = 1801.6, so 1,800 kcal.
	assert.deepEqual((await person.read("/api")).target, { kcal: 1800, protein: 113, carbs: 203, fat: 60 });
	const page = await person.get("/goals");
	page.dom.getByText("1,800");
	assert.equal(page.dom.getByLabelText("Time zone").attr("value"), "Europe/Berlin");
	// A target of your own wins.
	await person.submit("/api/goals", { sex: "female", birth_year: String(year - 36), height_cm: "165", weight_kg: "62", activity: "light", goal: "keep", kcal_target: "2222", timezone: "Europe/Berlin" });
	assert.equal((await person.read("/api")).target.kcal, 2222);
	const zone = await person.submit("/api/goals", { sex: "female", birth_year: "1990", height_cm: "165", weight_kg: "62", activity: "light", goal: "keep", kcal_target: "", timezone: "Mars/Olympus" });
	assert.equal(zone.status, 422);
	assert.match(zone.text, /Not a time zone/);
	// Back to the start, for the other tests.
	await person.submit("/api/goals", { sex: "unsaid", birth_year: "1990", height_cm: "170", weight_kg: "70", activity: "light", goal: "keep", kcal_target: "", timezone: "UTC" });
});

test("trends: each day of the range, an average day, and weights", async () => {
	const person = app.client();
	const now = await today(person);
	assert.equal((await person.submit("/api/weights", { day: shifted(now, -6), kg: "72.4" })).status, 200);
	await person.submit("/api/weights", { day: shifted(now, -5), kg: "72.1" });
	await person.submit("/api/weights", { day: now, kg: "71.8" });
	const week = await person.read("/api/trends");
	assert.equal(week.range, 7);
	assert.equal(week.totals.length, 7);
	assert.equal(week.totals.at(-1).day, now);
	assert.deepEqual(week.weights, [{ day: shifted(now, -6), kg: 72.4 }, { day: shifted(now, -5), kg: 72.1 }, { day: now, kg: 71.8 }]);
	// The latest weight is the profile's, which the targets are worked out from.
	assert.equal((await person.read("/api/goals")).profile.weight_kg, 71.8);
	assert.equal((await person.read("/api/trends?days=30")).totals.length, 30);
	assert.equal((await person.read("/api/trends?days=12")).range, 7);
	const page = await person.get("/trends?days=30");
	assert.equal(page.dom.getByRole("link", { name: "Month" }).attr("aria-current"), "page");
	page.dom.getByRole("group", { name: "Energy eaten each day, in kcal" });
	const short = (day) => new Date(`${day}T12:00:00Z`).toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
	page.dom.getByText("Down 0.6 kg since " + short(shifted(now, -6)));
	// Weight on its days, to scale: the day after the first is a sixth of the way across (48 to 620
	// of the chart's 640), not half, and the axis along the bottom names the days.
	const weight = page.dom.getByRole("img", { name: "Weight on the days it was logged, in kg" });
	const line = (function find(node) {
		return node.tag === "path" && node.hasClass("line") ? node : node.elements.map(find).find(Boolean);
	})(weight);
	assert.match(line.attr("d"), /^M48,[\d.]+C.* 143\.33,[\d.]+C.* 620,[\d.]+$/);
	assert.ok(weight.text.includes(short(shifted(now, -6))) && weight.text.includes(short(now)), weight.text);
	await person.submit("/api/weights", { day: now, kg: "70" });
});

/** What a Polish browser asks with. */
const polish = { "accept-language": "pl-PL,pl;q=0.9,en;q=0.5" };

test("in Polish: the pages, the foods' names and portions, and a search with or without Polish letters", async () => {
	const person = app.client({ headers: polish });
	const page = await person.get("/add?q=banan&meal=lunch");
	assert.match(page.text, /<html[^>]* lang="pl">/);
	page.dom.getByRole("heading", { level: 1, name: "Dodaj do obiadu" });
	const bananas = await found(person, "banany surowo");
	assert.equal(bananas.name, "Banany, na surowo");
	// The same food as in English, whose reader finds it by its own name only.
	assert.equal(bananas.id, (await found(app.client(), "bananas raw")).id);
	assert.equal((await app.client().read("/api/add?q=banany")).hits.length, 0);
	for (const asked of ["masło", "maslo", "MASŁO"]) assert.match((await found(person, asked)).name, /^Masło/, asked);
	// What begins with the word comes before what only has it; a food with no Polish name is found still.
	assert.match((await found(person, "ser")).name, /^Ser /);
	assert.ok((await person.read("/api/add?q=lifeway")).hits.length > 0);
	const food = await person.get(`/foods/${bananas.id}`);
	food.dom.getByRole("table", { name: "Wartości odżywcze" });
	assert.ok(food.dom.getByRole("link", { name: "USDA FoodData Central" }).parent.text.includes("Bananas, raw"), "the name its source has");
	const pick = await person.read(`/api/foods/${bananas.id}`);
	const day = shifted(await today(person), -30);
	await person.get(`/foods/${bananas.id}`);
	const logged = await person.post(`/api/foods/${bananas.id}`, { amount: "1.5", unit: "0", meal: "lunch", day });
	const [row] = await db.sql`select name, amount from entries where day = ${day}`;
	assert.deepEqual(row, { name: "Banany, na surowo", amount: `1,5 × ${pick.food.portions[0].label}` });
	assert.ok((await logged.follow()).dom.getByRole("region", { name: "Obiad" }).text.includes("Banany, na surowo"));
	// A form's issues, and an endpoint's own refusal.
	await person.get("/barcode");
	const short = await person.post("/api/barcode", { barcode: "123" });
	assert.ok((await short.follow()).text.includes("Kod kreskowy ma od 8 do 14 cyfr"));
	await person.get("/barcode");
	assert.ok((await (await person.post("/api/barcode", { barcode: "4006381333931" })).follow()).text.includes("Open Food Facts nie zna tego kodu"));
});

test("the language picked is kept, over the browser's own", async () => {
	const person = app.client({ headers: polish });
	assert.equal(await person.read("/api/locale"), "pl");
	const picked = await person.json("/api/locale", { tag: "en" });
	assert.equal(picked.status, 204);
	assert.equal(person.cookies.get("locale"), "en");
	(await person.get("/")).dom.getByRole("heading", { level: 1, name: "Today" });
	assert.equal((await person.json("/api/locale", { tag: "no such tag" })).status, 400);
});

/** A one-pixel PNG. */
const pixel = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==", "base64");

/** What Claude says of a photo, in these tests: two things, and one that can't be. */
const plateful = {
	items: [
		{ name: "Ryż, ugotowany", grams: 200, kcal: 260, protein: 5.4, carbs: 56, fat: 0.6 },
		{ name: "Kurczak, smażony", grams: 150, kcal: 330, protein: 40, carbs: 5, fat: 16 },
		{ name: "Sos", grams: 20, kcal: 90000, protein: 0, carbs: 0, fat: 0 },
	],
	comment: "Nie widać, ile jest tłuszczu.",
};

/** A photo sent as the page sends one. */
function sendPhoto(person, bytes, note = "") {
	const form = new FormData();
	form.set("photo", new File([bytes], "photo.png", { type: "image/png" }));
	form.set("note", note);
	return person.request("/api/photo", { method: "POST", headers: { accept: "application/json", "x-rocx-submission": "1" }, body: form });
}

test("a photo: Claude's estimate, checked, then logged as it was left", async () => {
	const api = await standIn();
	const file = testSqlite();
	const server = await startServer(built.server, { statics: built.statics, database: file.url, env: { ANTHROPIC_API_KEY: KEY, ANTHROPIC_BASE_URL: api.url } });
	try {
		const person = server.client({ headers: polish });
		(await person.get("/photo?meal=dinner")).dom.getByText("Zrób zdjęcie");
		api.turn({ blocks: [{ type: "text", text: JSON.stringify(plateful) }] });
		const estimated = await sendPhoto(person, pixel, "smażone na maśle");
		assert.equal(estimated.status, 200);
		const estimate = JSON.parse(estimated.text);
		assert.deepEqual(estimate.items.map((item) => item.name), ["Ryż, ugotowany", "Kurczak, smażony"], "what no plate can hold is left out");
		// What Claude was sent: the photo, what it is by its bytes, the note, and the language to answer in.
		const [{ body }] = api.requests;
		const [image, question] = body.messages[0].content;
		assert.equal(image.source.media_type, "image/png");
		assert.equal(image.source.data, pixel.toString("base64"));
		assert.match(question.text, /smażone na maśle/);
		assert.match(JSON.stringify(body.system), /in Polish/);
		// Nothing is logged until it is added.
		const day = await today(person);
		assert.equal((await person.read("/api")).entries.length, 0);
		await person.get("/photo");
		const added = await person.post("/api/estimate", { day, meal: "dinner", items: JSON.stringify(estimate.items) });
		assert.equal(added.status, 303);
		assert.equal(added.location, "/");
		const page = await added.follow();
		assert.ok(page.dom.getByRole("region", { name: "Kolacja" }).text.includes("Kurczak, smażony"));
		assert.deepEqual(await file.sql`select food_id, amount, kcal from entries order by id`, [
			{ food_id: null, amount: "200 g", kcal: 260 },
			{ food_id: null, amount: "150 g", kcal: 330 },
		]);
		// Numbers no plate can hold, from a page or from anyone, log nothing.
		assert.equal((await person.submit("/api/estimate", { day, meal: "dinner", items: JSON.stringify(plateful.items) })).status, 422);
		assert.equal((await person.submit("/api/estimate", { day, meal: "dinner", items: "soup" })).status, 422);
		// What isn't a photo is never sent on; a failure at Claude's says so, and not why.
		assert.match((await sendPhoto(person, Buffer.from("<svg/>"))).text, /photo-kind/);
		assert.match((await sendPhoto(person, Buffer.concat([pixel, Buffer.alloc(3_750_000)]))).text, /photo-large/);
		assert.equal(api.requests.length, 1);
		api.fail(400, "invalid_request_error", "a reason for the log");
		const failed = await sendPhoto(person, pixel);
		assert.equal(failed.status, 422);
		assert.match(failed.text, /photo-failed/);
		assert.doesNotMatch(failed.text, /a reason for the log/);
		// Each costs money: past twenty at once, no more for a while (five are counted above).
		let last;
		for (let sent = 0; sent < 17; sent += 1) last = await sendPhoto(person, Buffer.from("<svg/>"));
		assert.equal(last.status, 429);
	} finally {
		await server.stop();
		await file.drop();
		api.close();
	}
});

/** What Claude makes of "zestaw big mac i banan", in these tests: a food of the database, one that isn't, and one that can't be. */
const ordered = (banana) => ({
	items: [
		{ food: banana, grams: 120, name: "", brand: "", portion: "", portion_grams: 0, kcal: 0, protein: 0, carbs: 0, fat: 0, source: "" },
		{ food: 0, grams: 215, name: "Drwal zz", brand: "McDonald's", portion: "1 kanapka", portion_grams: 215, kcal: 503, protein: 26, carbs: 42, fat: 25, source: "https://example.com/big-mac" },
		{ food: 99999999, grams: 100, name: "", brand: "", portion: "", portion_grams: 0, kcal: 0, protein: 0, carbs: 0, fat: 0, source: "" },
	],
	comment: "",
});

/** Claude's turns for it: a search of the database, then the answer. */
function hears(api, banana) {
	api.turn({ stop: "tool_use", blocks: [{ type: "tool_use", id: "toolu_1", name: "search_foods", input: { query: "banan" } }] });
	api.turn({ blocks: [{ type: "text", text: JSON.stringify(ordered(banana)) }] });
}

test("foods said aloud: looked for in the database, then on the web, checked, and added to a meal or a recipe", async () => {
	const api = await standIn();
	const file = testSqlite();
	const server = await startServer(built.server, { statics: built.statics, database: file.url, env: { ANTHROPIC_API_KEY: KEY, ANTHROPIC_BASE_URL: api.url } });
	try {
		const person = server.client({ headers: polish });
		const banana = await found(person, "banany surowo");
		(await person.get("/voice?meal=lunch")).dom.getByRole("button", { name: "Mów" });
		hears(api, banana.id);
		const heard = await person.submit("/api/voice", { said: "mac donald zestaw big mac i banan" });
		assert.equal(heard.status, 200);
		const { items } = JSON.parse(heard.text);
		assert.deepEqual(items.map((item) => [item.food, item.thing.name, item.thing.grams]), [[banana.id, "Banany, na surowo", 120], [0, "Drwal zz", 215]], "a food there isn't is left out");
		assert.ok(Math.abs(items[0].thing.kcal - banana.kcal * 1.2) < 0.01, "the database's numbers, not Claude's");
		// What Claude was given: the search, the web, and what the search found.
		const [first, second] = api.requests.map((each) => each.body);
		assert.deepEqual(first.tools.map((tool) => tool.name), ["search_foods", "web_search"]);
		assert.equal(first.output_config.format.type, "json_schema");
		assert.match(JSON.stringify(second.messages.at(-1)), /Banany, na surowo/);
		// Nothing is made or logged until it is added.
		assert.equal((await person.read("/api/add?q=drwal%20zz")).hits.length, 0);
		const day = await today(person);
		await person.get("/voice");
		const added = await person.post("/api/spoken", { day, meal: "lunch", recipe: "", items: JSON.stringify(items) });
		assert.equal(added.location, "/");
		assert.ok((await added.follow()).dom.getByRole("region", { name: "Obiad" }).text.includes("Drwal zz"));
		// From then on it is in the database, with its portion.
		const { hits } = await person.read("/api/add?q=drwal%20zz");
		assert.deepEqual(hits.map((hit) => [hit.name, hit.brand, hit.portion]), [["Drwal zz", "McDonald's", "1 kanapka"]]);
		assert.ok(Math.abs(hits[0].kcal - 503 / 2.15) < 0.01);
		assert.deepEqual(await file.sql`select food_id, grams, round(kcal) as kcal from entries order by id desc limit 1`, [{ food_id: hits[0].id, grams: 215, kcal: 503 }]);
		// Into a recipe.
		await person.get("/recipes");
		const recipe = (await person.post("/api/recipes", { name: "Deser", servings: "1" })).location;
		const id = recipe.split("/").at(-1);
		assert.match((await person.get(`/voice?recipe=${id}`)).text, /„Deser”/);
		assert.equal((await person.post("/api/spoken", { day, meal: "lunch", recipe: id, items: JSON.stringify(items.slice(0, 1)) })).location, recipe);
		assert.deepEqual((await person.read(`/api/recipes/${id}`)).recipe.ingredients.map((each) => [each.name, each.grams]), [["Banany, na surowo", 120]]);
		// What can't be is refused, and none of it added.
		const before = await file.sql`select count(*) as n from entries`;
		const bad = [items[0], { ...items[1], thing: { ...items[1].thing, kcal: 90000 } }];
		assert.equal((await person.submit("/api/spoken", { day, meal: "lunch", recipe: "", items: JSON.stringify(bad) })).status, 422);
		assert.equal((await person.submit("/api/spoken", { day, meal: "lunch", recipe: "", items: JSON.stringify([items[1], { ...items[0], food: 99999999 }]) })).status, 404);
		assert.deepEqual(await file.sql`select count(*) as n from entries`, before);
		assert.equal((await person.read("/api/add?q=drwal%20zz")).hits.length, 1);
		assert.match((await person.submit("/api/voice", { said: " " })).text, /voice-none/);
		assert.match((await person.submit("/api/voice", { said: "a".repeat(1001) })).text, /voice-long/);
		api.fail(400, "invalid_request_error", "a reason for the log");
		const failed = await person.submit("/api/voice", { said: "kawa" });
		assert.match(failed.text, /voice-failed/);
		assert.doesNotMatch(failed.text, /a reason for the log/);
	} finally {
		await server.stop();
		await file.drop();
		api.close();
	}
});

test("a recipe goes for good, and what was eaten of it stays; one in another recipe is kept", async () => {
	const file = testSqlite();
	const server = await startServer(built.server, { statics: built.statics, database: file.url });
	try {
		const person = server.client();
		const make = async (name) => {
			await person.get("/recipes");
			return (await person.post("/api/recipes", { name, servings: "1" })).location.split("/").at(-1);
		};
		const put = (recipe, food, grams) => person.submit(`/api/recipes/${recipe}/ingredients`, { food: String(food), grams: String(grams) });
		const kitchen = async (id, query = "") => person.read(`/api/recipes/${id}?q=${query}`);
		const [sauce, pasta, feast] = [await make("Sauce zz"), await make("Pasta zz"), await make("Feast zz")];
		const milk = await found(person, "milk whole");
		await put(sauce, milk.id, 100);
		const food = async (id) => (await kitchen(id)).recipe.food;
		await put(pasta, await food(sauce), 100);
		await put(feast, await food(pasta), 100);
		const kcal = async (id) => (await kitchen(id)).recipe.ingredients.reduce((sum, each) => sum + each.nutrients.kcal, 0);
		assert.ok(Math.abs((await kcal(feast)) - milk.kcal) < 0.01);
		// A recipe changed is changed in those made with it, however deep.
		const oil = await found(person, "olive oil");
		await put(sauce, oil.id, 100);
		assert.ok(Math.abs((await kcal(feast)) - (milk.kcal + oil.kcal) / 2) < 0.01, String(await kcal(feast)));
		// None is made with itself, by way of another either, and its search doesn't offer it.
		assert.equal((await put(sauce, await food(feast), 10)).status, 404);
		assert.equal((await put(sauce, await food(sauce), 10)).status, 404);
		assert.deepEqual((await kitchen(sauce, "zz")).hits.map((hit) => hit.name), []);
		assert.deepEqual((await kitchen(feast, "zz")).hits.map((hit) => hit.name).sort(), ["Pasta zz", "Sauce zz"]);
		// Deleting.
		const day = await today(person);
		const eaten = await food(feast);
		await person.get(`/foods/${eaten}`);
		await person.post(`/api/foods/${eaten}`, { amount: "100", unit: "g", meal: "lunch", day });
		assert.match((await person.submit(`/api/recipes/${sauce}/delete`, {})).text, /recipe-used/);
		(await person.get(`/recipes/${feast}`)).dom.getByText("Delete this recipe");
		assert.equal((await person.post(`/api/recipes/${feast}/delete`, {})).location, "/recipes");
		assert.equal((await person.get(`/recipes/${feast}`)).status, 404);
		assert.equal((await person.read("/api/add?q=feast%20zz")).hits.length, 0);
		assert.deepEqual((await person.read("/api")).entries.map((entry) => entry.name), ["Feast zz"]);
		assert.equal((await person.submit(`/api/recipes/${pasta}/delete`, {})).status < 400, true);
		assert.equal((await person.submit(`/api/recipes/${sauce}/delete`, {})).status < 400, true);
		assert.deepEqual(await person.read("/api/recipes"), []);
	} finally {
		await server.stop();
		await file.drop();
	}
});

test("without a key for Claude the server runs, and the photo page says photos are off", async () => {
	const person = app.client();
	const page = await person.get("/photo");
	page.dom.getByText(/^Photos aren't set up on this server/);
	assert.ok(!page.dom.queryByText("Take a photo"));
	assert.match((await sendPhoto(person, pixel)).text, /photo-off/);
});

test("the phone app's page: a code for its address when the server has the app, for anyone", async () => {
	const none = app.client();
	(await none.get("/phone")).dom.getByText("This server has no Android app beside it yet.");
	assert.equal((await none.get("/phone/android")).status, 404);
	const server = await startServer(built.server, { statics: built.statics, database: db.url, env: { PLATE_RELEASE: "abc123", PUBLIC_URL: "https://plate.example.com", ...google } });
	try {
		const person = server.client();
		const page = await person.get("/phone");
		assert.equal(page.status, 200, "outside the sign-in");
		page.dom.getByRole("img", { name: "The address of Plate's Android app, as a QR code" });
		assert.equal(page.dom.getByRole("link", { name: "Download for Android" }).attr("href"), "https://plate.example.com/phone/android");
		const sent = await person.get("/phone/android");
		assert.equal(sent.status, 302);
		assert.equal(sent.location, "/android/plate.apk?v=abc123");
		assert.deepEqual(await person.read("/api/health"), { database: true });
		// The app itself has nothing to download.
		const inside = await server.client({ headers: { "user-agent": "rocx-native" } }).get("/phone");
		inside.dom.getByText("You're in it.");
		assert.ok(!inside.dom.queryByRole("link", { name: "Download for Android" }));
	} finally {
		await server.stop();
	}
});

/** What Chrome on an Android phone says it is. */
const android = { "user-agent": "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36" };

test("the Android app is offered in a browser on Android, once signed in, until it is put away", async () => {
	const file = testSqlite();
	const server = await startServer(built.server, { statics: built.statics, database: file.url, dev: true, env: { ...google, PLATE_RELEASE: "abc123" } });
	try {
		const offer = (page) => page.dom.queryByRole("complementary", { name: "Plate for Android" });
		const person = server.client({ headers: android });
		assert.ok(!offer(await person.get("/sign-in")), "not before signing in");
		await person.post("/auth/dev", { email: "ada@example.com", then: "/" });
		assert.equal(within(offer(await person.get("/"))).getByRole("link", { name: "Install" }).attr("href"), "/phone");
		assert.ok(offer(await person.get("/recipes")));
		assert.ok(!offer(await person.get("/phone")), "not on the page that installs it");
		// The same session on a computer, on an iPhone and in the app itself.
		for (const agent of ["Mozilla/5.0 (X11; Linux x86_64) Chrome/143.0.0.0 Safari/537.36", "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Safari/604.1", "rocx-native (Android)"]) {
			const other = server.client({ headers: { "user-agent": agent } });
			other.cookies.set("plate_session", person.cookies.get("plate_session"));
			assert.ok(!offer(await other.get("/")), agent);
		}
		await person.get("/");
		const later = await person.submit("/api/app-offer", {});
		assert.equal(later.status, 204);
		assert.match(later.headers.getSetCookie().find((cookie) => cookie.startsWith("app_offer=")), /Max-Age=2592000/);
		assert.ok(!offer(await person.get("/")), "put away");
	} finally {
		await server.stop();
		await file.drop();
	}
	// A server with no app has none to offer.
	assert.ok(!(await app.client({ headers: android }).get("/")).text.includes("Plate has an Android app"));
});

test("with Google set up, each person signs in to a diary: signing in, the session, signing out", async () => {
	const file = testSqlite();
	const start = (env = {}, dev = true) => startServer(built.server, { statics: built.statics, database: file.url, dev, env: { ...google, ...env } });
	let server = await start();
	try {
		const person = server.client();
		const sent = await person.get("/trends?days=30");
		assert.equal(sent.status, 303);
		assert.equal(sent.location, "/sign-in?then=%2Ftrends%3Fdays%3D30");
		assert.equal((await person.read("/api").catch((error) => error.status)), 401);
		const page = await person.get(sent.location);
		assert.equal(page.dom.getByRole("link", { name: "Continue with Google" }).attr("href"), "/auth/google?then=%2Ftrends%3Fdays%3D30");
		// Off to Google, to come back to the address registered with it.
		const away = new URL((await person.get("/auth/google?then=%2F")).location);
		assert.equal(away.origin, "https://accounts.google.com");
		assert.equal(away.searchParams.get("client_id"), "test-client");
		assert.equal(away.searchParams.get("redirect_uri"), `${server.url}/auth/google/callback`);
		// A sign-in that failed says why, in the reader's language.
		const refused = await server.client({ headers: polish }).get("/sign-in?error=refused&reason=unverified&then=%2F");
		assert.match(refused.dom.getByRole("alert").text, /^To konto nie ma potwierdzonego adresu/);
		// Signed in, on to where they were going, for 90 days.
		const signed = await person.post("/auth/dev", { email: "Ada@Example.com", then: "/trends?days=30" });
		assert.equal(signed.status, 303);
		assert.equal(signed.location, "/trends?days=30");
		assert.equal((await person.get("/trends?days=30")).status, 200);
		assert.match(signed.headers.getSetCookie().find((cookie) => cookie.startsWith("plate_session=")), /Max-Age=7776000.*HttpOnly.*SameSite=Lax/);
		const token = person.cookies.get("plate_session");
		// The session outlives a restart; without --dev there is no dev sign-in.
		await server.stop();
		server = await start({}, false);
		const back = server.client();
		back.cookies.set("plate_session", token);
		const goals = await back.get("/goals");
		goals.dom.getByText("Signed in as ada@example.com");
		assert.ok(!(await server.client().get("/sign-in")).dom.queryByRole("button", { name: "Sign in at once" }));
		assert.equal((await server.client().submit("/auth/dev", { email: "ada@example.com", then: "/" })).status, 404);
		// Signed out: back to signing in, and the cookie signs nobody in.
		const out = await back.post("/auth/sign-out", { then: "/sign-in" });
		assert.equal(out.location, "/sign-in");
		assert.ok(!back.cookies.has("plate_session"), "the cookie cleared");
		const stale = server.client();
		stale.cookies.set("plate_session", token);
		assert.equal((await stale.get("/")).status, 303);
		// A session whose user is gone is ended.
		await server.stop();
		server = await start();
		const bob = await signedIn(server, "bob@example.com");
		assert.equal((await bob.get("/")).status, 200);
		await file.sql`delete from auth_users where email = 'bob@example.com'`;
		assert.equal((await bob.get("/")).status, 303);
		assert.deepEqual(await file.sql`select id from auth_sessions`, []);
	} finally {
		await server.stop();
		await file.drop();
	}
});

test("two people: each has a diary, foods, recipes, goals and weights of their own, and can't reach the other's", async () => {
	const file = testSqlite();
	const api = await standIn();
	const server = await startServer(built.server, { statics: built.statics, database: file.url, dev: true, env: { ...google, OFF_URL: `http://127.0.0.1:${off.address().port}`, ANTHROPIC_API_KEY: KEY, ANTHROPIC_BASE_URL: api.url } });
	try {
		const ada = await signedIn(server, "ada@example.com");
		const bob = await signedIn(server, "bob@example.com");
		const day = await today(ada);
		const banana = await found(ada, "bananas raw");
		// Entries: Ada's day is empty to Bob, and what he deletes of hers stays.
		assert.equal((await ada.submit(`/api/foods/${banana.id}`, { amount: "100", unit: "g", meal: "lunch", day })).status, 200);
		assert.equal((await bob.read(`/api/days/${day}`)).entries.length, 0);
		assert.equal((await bob.read("/api/add")).recent.length, 0);
		assert.equal((await bob.read("/api/trends")).totals.at(-1).kcal, 0);
		const [entry] = (await ada.read(`/api/days/${day}`)).entries;
		await bob.submit("/api/entries/delete", { id: entry.id });
		assert.equal((await ada.read(`/api/days/${day}`)).entries.length, 1);
		// A food of Ada's own: not found by Bob, nor logged, though he knows its id; its barcode is his to use too.
		const bar = { name: "Oat bar", brand: "", per: "100", kcal: "450", protein: "10", carbs: "60", fat: "17", fiber: "", sugars: "", sat_fat: "", sodium: "", serving: "", serving_grams: "", barcode: "0012345678905", then_day: "", then_meal: "" };
		assert.equal((await ada.submit("/api/foods/new", bar)).status, 200);
		const [{ id: food }] = await file.sql`select id from foods where source = 'mine'`;
		assert.equal((await ada.read("/api/add?q=oat+bar")).hits[0].id, food);
		assert.ok(!(await bob.read("/api/add?q=oat+bar")).hits.some((hit) => hit.id === food));
		assert.equal((await bob.get(`/foods/${food}`)).status, 404);
		assert.equal((await bob.submit(`/api/foods/${food}`, { amount: "100", unit: "g", meal: "lunch", day })).status, 404);
		assert.equal((await bob.submit("/api/foods/new", bar)).status, 200);
		assert.equal((await ada.submit("/api/foods/new", bar)).status, 422, "taken among her own");
		// A packet looked up is everyone's, asked for once.
		const before = asked.length;
		await ada.submit("/api/barcode", { barcode: granola.code });
		await bob.submit("/api/barcode", { barcode: granola.code });
		assert.equal(asked.length, before + 1);
		assert.equal((await found(bob, "honey granola")).name, "Honey granola");
		// A recipe: listed, read, changed and added to by its own cook alone.
		await ada.submit("/api/recipes", { name: "Porridge", servings: "2" });
		const [recipe] = await ada.read("/api/recipes");
		await ada.submit(`/api/recipes/${recipe.id}/ingredients`, { food: banana.id, grams: "100" });
		const [part] = (await ada.read(`/api/recipes/${recipe.id}`)).recipe.ingredients;
		assert.deepEqual(await bob.read("/api/recipes"), []);
		assert.equal((await bob.get(`/recipes/${recipe.id}`)).status, 404);
		assert.equal((await bob.get(`/foods/${recipe.food}`)).status, 404);
		assert.equal((await bob.submit(`/api/recipes/${recipe.id}`, { name: "Bob's", servings: "1", notes: "" })).status, 404);
		assert.equal((await bob.submit(`/api/recipes/${recipe.id}/ingredients`, { food: banana.id, grams: "5" })).status, 404);
		await bob.submit("/api/ingredients/delete", { id: part.id });
		assert.deepEqual((await ada.read(`/api/recipes/${recipe.id}`)).recipe.ingredients.map((each) => each.grams), [100]);
		await bob.submit("/api/recipes", { name: "Toast", servings: "1" });
		const [toast] = await bob.read("/api/recipes");
		assert.equal((await bob.submit(`/api/recipes/${toast.id}/ingredients`, { food, grams: "5" })).status, 404, "nor Ada's food in a recipe of his");
		// Goals and weights.
		const goals = { sex: "female", birth_year: "1990", height_cm: "165", weight_kg: "62", activity: "light", goal: "keep", kcal_target: "2222", timezone: "Europe/Berlin" };
		assert.equal((await ada.submit("/api/goals", goals)).status, 200);
		assert.equal((await ada.submit("/api/weights", { day, kg: "61" })).status, 200);
		const his = (await bob.read("/api/goals")).profile;
		assert.deepEqual([his.kcal_target, his.weight_kg, his.timezone], [0, 70, "UTC"]);
		assert.deepEqual((await bob.read("/api/trends")).weights, []);
		assert.equal((await bob.submit("/api/weights", { day, kg: "80" })).status, 200, "the same day, each their own");
		assert.deepEqual((await ada.read("/api/trends")).weights, [{ day, kg: 61 }]);
		// Photos are counted for each: Ada out of hers leaves Bob his.
		let last;
		for (let sent = 0; sent < 21; sent += 1) last = await sendPhoto(ada, Buffer.from("<svg/>"));
		assert.equal(last.status, 429);
		assert.equal((await sendPhoto(bob, Buffer.from("<svg/>"))).status, 422);
	} finally {
		await server.stop();
		await file.drop();
		api.close();
	}
});

// ---- In a browser ----

/** Waits for the tab to have gone to `path` (a link followed, a form's redirect) and hydrated there. */
async function landed(tab, path) {
	let at = "nowhere yet";
	try {
		return await until(
			async () => {
				try {
					at = await tab.page.eval("location.pathname + location.search");
					return at.startsWith(path) && (await tab.page.eval("Boolean(window.__rocxReady)"));
				} catch {
					return false;
				}
			},
			{ what: `the page at ${path}` },
		);
	} catch (error) {
		throw new Error(`${error.message} (the tab is at ${at})`);
	}
}

eachEngine("in a browser", { parallel: true }, (engine) => {
	/** A diary of this engine's own: a server on a file of its own. */
	let db;
	let app;
	let browser;
	before(async () => {
		db = testSqlite();
		app = await startServer(built.server, { statics: built.statics, database: db.url, env: { OFF_URL: `http://127.0.0.1:${off.address().port}` } });
		browser = await launchBrowser({ engine });
	});
	after(async () => {
		await browser?.close();
		await app?.stop();
		await db?.drop();
	});

	test("a search follows the typing, and a food is logged with its preview", async () => {
		const bananas = await found(app.client(), "bananas raw");
		const portion = (await app.client().read(`/api/foods/${bananas.id}`)).food.portions[0];
		const tab = await browser.open(`${app.url}/add?meal=snacks`);
		const search = await tab.getByLabelText("Search foods");
		await search.fill("bananas raw");
		// The results follow the typing: the food the endpoint finds first is among them. In the list of
		// what was found, not the foods added lately, which the page shows until the search's answer is
		// in: a link found there is gone, or another, by the click. Nor in what fewer letters found (Gecko
		// types them one at a time), which shows, stale, until the last letter's answer takes its place.
		const to = (link) => link.attr("href").startsWith(`/foods/${bananas.id}?`);
		const answered = (dom) => dom.queryByRole("list", { name: "Foods found" })?.parent.hasClass("stale") === false;
		await tab.waitFor((dom) => answered(dom) && dom.queryAllByRole("link", { name: /^Bananas, raw/ }).some(to));
		const link = (await tab.getAllByRole("link", { name: /^Bananas, raw/ })).find(to);
		assert.match(link.attr("href"), new RegExp(`^/foods/${bananas.id}\\?day=\\d{4}-\\d\\d-\\d\\d&meal=snacks$`));
		await link.click();
		await landed(tab, `/foods/${bananas.id}`);
		await tab.findByRole("heading", { level: 1, name: /^Bananas, raw/ });
		const amount = await tab.getByLabelText("Amount");
		await amount.fill("2");
		// The preview follows the amount, worked out in the browser.
		const grams = Math.round(2 * portion.grams);
		await tab.findByText(new RegExp(`^in ${grams.toLocaleString("en-US")} g · protein`));
		await (await tab.getByRole("button", { name: "Add to Snacks" })).click();
		await landed(tab, "/");
		await tab.findByRole("heading", { level: 1, name: "Today" });
		await tab.findByRole("link", { name: /^Bananas, raw/ });
		const rows = await db.sql`select amount from entries where name = 'Bananas, raw' and meal = 'snacks' and day = ${await today(app.client())}`;
		assert.equal(rows.length, 1);
		assert.match(rows[0].amount, /^2 × /);
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("a range on the trends page changes the query alone: the page stays, and reads the trends again", async () => {
		const tab = await browser.open(`${app.url}/trends`);
		await tab.findByText(/ of 7 days logged$/);
		assert.equal((await tab.getByRole("link", { name: "Trends" })).attr("aria-current"), "page");
		// Resting on the link first fetches nothing ahead either: the query alone changes, in place.
		const month = await tab.getByRole("link", { name: "Month" });
		await restOn(tab, month);
		await month.click();
		await until(async () => (await tab.page.eval("location.search")) === "?days=30", { what: "the address's range" });
		await tab.findByText(/ of 30 days logged$/);
		assert.equal((await tab.getByRole("link", { name: "Month" })).attr("aria-current"), "page");
		assert.equal((await tab.getByRole("link", { name: "Trends" })).attr("aria-current"), "page");
		// Only the trends were asked for again: no page was fetched for the new address.
		const requested = await tab.requested();
		assert.ok(requested.includes("/api/trends"), requested.join(" "));
		assert.ok(!requested.includes("/trends"), requested.join(" "));
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("a language picked on Goals changes the page where it is, and the foods' names", async () => {
		const tab = await browser.open(`${app.url}/goals`);
		await tab.findByRole("heading", { level: 1, name: "Goals" });
		await tab.page.eval("const pick = document.querySelector('#language'); pick.value = 'pl'; pick.dispatchEvent(new Event('input', { bubbles: true })); pick.dispatchEvent(new Event('change', { bubbles: true })); 0");
		await tab.findByRole("heading", { level: 1, name: "Cele" });
		assert.equal(await tab.page.eval("document.documentElement.lang"), "pl");
		await tab.goto(`${app.url}/add`);
		await (await tab.findByLabelText("Szukaj produktów")).fill("banany surowo");
		// The search's own list, not the foods logged lately. The USDA's two sets have a banana each.
		await tab.waitFor((dom) => within(dom.getByRole("list", { name: "Znalezione produkty" })).queryAllByRole("link", { name: /^Banany, na surowo/ }).length === 2);
		await tab.goto(`${app.url}/goals`);
		await tab.findByRole("heading", { level: 1, name: "Cele" });
		await tab.page.eval("const back = document.querySelector('#language'); back.value = 'en'; back.dispatchEvent(new Event('change', { bubbles: true })); 0");
		await tab.findByRole("heading", { level: 1, name: "Goals" });
	});

	test("a photo is made small, estimated, changed and added", async () => {
		const api = await standIn();
		const file = testSqlite();
		const server = await startServer(built.server, { statics: built.statics, database: file.url, env: { ANTHROPIC_API_KEY: KEY, ANTHROPIC_BASE_URL: api.url } });
		try {
			const tab = await browser.open(`${server.url}/photo?meal=lunch`);
			await tab.findByRole("heading", { level: 1, name: "A photo of your meal" });
			await until(() => tab.page.eval("Boolean(window.__rocxReady)"), { what: "the page to be ready" });
			api.turn({ blocks: [{ type: "text", text: JSON.stringify({ ...plateful, items: plateful.items.slice(0, 2) }) }] });
			// A big picture chosen from the gallery's input.
			await tab.page.eval(`(async () => {
				const canvas = document.createElement("canvas");
				canvas.width = 4000; canvas.height = 3000;
				const pen = canvas.getContext("2d");
				pen.fillStyle = "tomato"; pen.fillRect(0, 0, 4000, 3000);
				const blob = await new Promise((done) => canvas.toBlob(done, "image/png"));
				const files = new DataTransfer();
				files.items.add(new File([blob], "IMG_1.png", { type: "image/png" }));
				const input = document.querySelectorAll("plate-photo input")[1];
				input.files = files.files;
				input.dispatchEvent(new Event("change", { bubbles: true }));
				return 0;
			})()`);
			await tab.findByRole("img", { name: "Your photo" });
			// It shows: the picked file's own picture, drawn.
			await until(async () => (await tab.page.eval(`document.querySelector("img.shot").naturalWidth`)) > 0, { what: "the photo to show" });
			await (await tab.getByRole("button", { name: "Estimate it" })).click();
			const rice = await tab.findByLabelText("Grams of Ryż, ugotowany");
			await tab.findByText("590 kcal");
			const sent = Buffer.from(api.requests[0].body.messages[0].content[0].source.data, "base64");
			assert.equal(api.requests[0].body.messages[0].content[0].source.media_type, "image/jpeg");
			// A JPEG's size, from its frame header: 1,568 on the longer side.
			let at = 2;
			while (sent[at + 1] < 0xc0 || sent[at + 1] > 0xc2) at += 2 + sent.readUInt16BE(at + 2);
			assert.deepEqual([sent.readUInt16BE(at + 7), sent.readUInt16BE(at + 5)], [1568, 1176]);
			// Half the rice, and no chicken.
			await rice.fill("100");
			await (await tab.getByRole("button", { name: "Leave out Kurczak, smażony" })).click();
			await tab.waitFor((dom) => dom.queryAllByText("130 kcal").length === 2);
			await (await tab.getByRole("button", { name: "Add to Lunch" })).click();
			await landed(tab, "/");
			await tab.findByRole("heading", { level: 1, name: "Today" });
			assert.deepEqual(await file.sql`select meal, name, grams, kcal from entries`, [{ meal: "lunch", name: "Ryż, ugotowany", grams: 100, kcal: 130 }]);
			await tab.close();
		} finally {
			await server.stop();
			await file.drop();
			api.close();
		}
	});

	test("foods said to the microphone are found, changed and added", async () => {
		const api = await standIn();
		const file = testSqlite();
		const server = await startServer(built.server, { statics: built.statics, database: file.url, env: { ANTHROPIC_API_KEY: KEY, ANTHROPIC_BASE_URL: api.url } });
		try {
			const banana = await found(server.client(), "bananas raw");
			const tab = await browser.open(`${server.url}/voice?meal=lunch`);
			await until(() => tab.page.eval("Boolean(window.__rocxReady)"), { what: "the page to be ready" });
			// The browser's speech recognition, as far as the page can tell: first silence, then words.
			await tab.page.eval(`window.said = ["", "a big mac and a banana"]; window.SpeechRecognition = class {
				start() { const words = window.said.shift(); window.lang = this.lang; setTimeout(() => { if (words) this.onresult({ results: [[{ transcript: words }]] }); this.onend(); }, 50); }
				stop() {}
			}; 0`);
			await (await tab.getByRole("button", { name: "Speak" })).click();
			await tab.findByText("Nothing was heard. Try again.");
			hears(api, banana.id);
			await (await tab.getByRole("button", { name: "Speak" })).click();
			const mac = await tab.findByLabelText("Grams of Drwal zz");
			assert.equal(await tab.page.eval("window.lang"), "en-US");
			assert.equal(await tab.page.eval("document.querySelector('#said').value"), "a big mac and a banana");
			await tab.findByRole("link", { name: "source" });
			await mac.fill("430");
			await (await tab.getByRole("button", { name: "Leave out Bananas, raw" })).click();
			await tab.waitFor((dom) => dom.queryAllByText(/^1,006 kcal$/).length === 2);
			await (await tab.getByRole("button", { name: "Add to Lunch" })).click();
			await landed(tab, "/");
			await tab.findByRole("heading", { level: 1, name: "Today" });
			assert.deepEqual(await file.sql`select meal, name, grams, round(kcal) as kcal from entries`, [{ meal: "lunch", name: "Drwal zz · McDonald's", grams: 430, kcal: 1006 }]);
			await tab.close();
		} finally {
			await server.stop();
			await file.drop();
			api.close();
		}
	});

	test("the app's offer over the tabs goes as Not now is pressed, and stays gone", async () => {
		const file = testSqlite();
		const server = await startServer(built.server, { statics: built.statics, database: file.url, env: { PLATE_RELEASE: "abc123" } });
		// A phone's browser, as far as the server can tell: each request passed on with its name.
		const phone = createServer((incoming, answer) => {
			const passed = request(server.url + incoming.url, { method: incoming.method, headers: { ...incoming.headers, ...android } }, (reply) => {
				answer.writeHead(reply.statusCode, reply.rawHeaders);
				reply.pipe(answer);
			});
			passed.on("error", () => answer.destroy());
			incoming.pipe(passed);
		});
		await new Promise((resolve) => phone.listen(0, "127.0.0.1", resolve));
		try {
			const at = `http://127.0.0.1:${phone.address().port}`;
			const tab = await browser.open(`${at}/recipes`, { viewport: { width: 390, height: 800 } });
			await until(() => tab.page.eval("Boolean(window.__rocxReady)"), { what: "the page to be ready" });
			const [bar, tabs] = await tab.page.eval("['aside.offer', 'nav.tabs'].map((each) => { const { top, bottom, left, right } = document.querySelector(each).getBoundingClientRect(); return { top, bottom, left, right }; })");
			assert.ok(bar.bottom <= tabs.top && bar.left >= 0 && bar.right <= 390, JSON.stringify({ bar, tabs }));
			await (await tab.getByRole("button", { name: "Not now" })).click();
			await tab.waitFor((dom) => !dom.queryByRole("button", { name: "Not now" }));
			assert.equal(await tab.page.eval("location.pathname"), "/recipes", "the page stays");
			await tab.goto(`${at}/`);
			await tab.findByRole("heading", { level: 1, name: "Today" });
			assert.ok(!(await tab.page.eval("Boolean(document.querySelector('aside.offer'))")));
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			phone.closeAllConnections();
			phone.close();
			await server.stop();
			await file.drop();
		}
	});

	test("an entry taken off goes at once, and from the database", async () => {
		const person = app.client();
		const now = await today(person);
		const pear = await found(person, "pears raw");
		await person.submit(`/api/foods/${pear.id}`, { amount: "1", unit: "0", meal: "dinner", day: now });
		const tab = await browser.open(`${app.url}/`);
		const remove = await tab.findByRole("button", { name: /^Remove Pears, raw/ });
		await remove.click();
		await tab.waitFor((dom) => !dom.queryByRole("button", { name: /^Remove Pears, raw/ }));
		await until(async () => (await db.sql`select id from entries where name like 'Pears, raw%' and day = ${now}`).length === 0, { what: "the entry gone from the database" });
		// Its form sent by the runtime with fetch: the page didn't load again.
		await until(async () => (await tab.requested()).includes("/api/entries/delete"), { what: "the form's post" });
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});
});

/**
 * The pointer brought to rest on `link` (an element the tab found) for longer than the engine's rest
 * after which a link's page is fetched ahead (`Engine.REST`, 65 ms; web/README.md, "Prefetch"), as a
 * hand that hesitates does before it clicks.
 */
async function restOn(tab, link) {
	const href = link.attr("href");
	const at = await tab.page.eval(`(() => {
		const link = document.querySelector(${JSON.stringify(`a[href="${href}"]`)});
		link.scrollIntoView({ block: "center", behavior: "instant" });
		const box = link.getBoundingClientRect();
		return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
	})()`);
	await tab.page.moveTo(at.x, at.y);
	await new Promise((resolve) => setTimeout(resolve, 300));
}
