import time.Date
import charts.Format

## Plate's rules: what a food and a diary entry are, what an amount of a food has, a day's
## totals against its target, and the targets a profile asks for. How each is said, in the reader's
## language, is `I18n`'s.
## Plain Roc on no platform, so the server and the browser run the same functions: the food page
## shows what an amount has as it is typed, and the server logs the very same numbers.
Plate := [].{

	## What 100 g of a food has, or what an entry had: energy in kcal, and protein, carbohydrate
	## and fat in grams.
	Nutrients : { kcal : Dec, protein : Dec, carbs : Dec, fat : Dec }

	## A nutrient that not every food's data gives, and how much of it there is (in its unit,
	## `nutrient_unit`): only the ones a food's data has are listed, so "not known" never shows as 0.
	Extra : { nutrient : Plate.Nutrient, amount : Dec }

	## The nutrients a food's data may give besides energy, protein, carbohydrate and fat.
	Nutrient : [Fibre, Sugars, SatFat, Sodium]

	## What an amount of a nutrient is counted in.
	Unit : [Grams, Milligrams]

	## A measure of a food and what it weighs: "1 cup, chopped", 76 g.
	Portion : { label : Str, grams : Dec }

	## Where a food came from: FoodData Central, Open Food Facts (by its barcode), made in the app,
	## or one of your recipes. The database says it as `source_key` does (`usda`).
	Source : [Usda, Off, Mine, Recipe]

	## A food, as its page shows it: where it came from (`source`), and its id there (`source_id`,
	## an FDC id, a barcode); a recipe's page is `recipe`'s, 0 for any other food. Ids are numbers,
	## as the database has them and the pages' paths take them. `name` is the food's in the
	## reader's language; `english`, as its source has it.
	Food : {
		id : I64,
		name : Str,
		english : Str,
		brand : Str,
		group : Str,
		source : Plate.Source,
		source_id : Str,
		per100 : Plate.Nutrients,
		extras : List(Plate.Extra),
		portions : List(Plate.Portion),
		recipe : I64,
	}

	## A food in a search's results: its energy per 100 g, and its first portion ("" when it has
	## none), to say what a usual amount is.
	Hit : { id : I64, name : Str, brand : Str, source : Plate.Source, kcal : Dec, portion : Str }

	## A meal of the day.
	Meal : [Breakfast, Lunch, Dinner, Snacks]

	## An entry in the diary: what was eaten, how much (`amount`, as it was said, and `grams`), and
	## what that had, worked out when it was logged. Kept as it was, so a food changed later
	## doesn't change what a past day says. `food` is the food's id, 0 once that food is gone.
	Entry : {
		id : Str,
		meal : Plate.Meal,
		food : I64,
		name : Str,
		amount : Str,
		grams : Dec,
		kcal : Dec,
		protein : Dec,
		carbs : Dec,
		fat : Dec,
	}

	## A day of the diary (`GET /api/days/:day`): its entries, the days either side of it, today (in
	## the profile's time zone), and the target.
	Day : { day : Str, today : Str, previous : Str, next : Str, entries : List(Plate.Entry), target : Plate.Nutrients }

	## A thing on a photo of a meal, as Claude estimates it: what it is, how much there is, and what
	## that much has.
	Guess : { name : Str, grams : Dec, kcal : Dec, protein : Dec, carbs : Dec, fat : Dec }

	## A photo's estimate (`POST /api/photo`): what is on it, and what Claude says about it ("" for
	## nothing to add).
	Estimate : { items : List(Plate.Guess), comment : Str }

	## A food someone said (`POST /api/voice`), and how much of it: the database's (`food`), or one it
	## hasn't got (0), with a portion and the page its numbers are from, if any.
	Spoken : { food : I64, brand : Str, portion : Str, portion_grams : Dec, source : Str, thing : Plate.Guess }

	## What someone said, as foods, and what had to be assumed ("" for nothing).
	Heard : { items : List(Plate.Spoken), comment : Str }

	## The voice page (`GET /api/voice`): as `Camera`, and the name of the recipe it is for, "" for none.
	Microphone : { on : Bool, today : Str, meal : Plate.Meal, recipe : Str }

	## Whether a food said can be added: its amount can be eaten, and the rest of it fits a food's form.
	sayable : Plate.Spoken -> Bool
	sayable = |{ food, brand, portion, portion_grams, thing, .. }|
		Plate.plausible(thing) and food >= 0 and brand.count_utf8_bytes() <= 160 and portion.count_utf8_bytes() <= 120 and portion_grams >= 0.0 and portion_grams <= 5000.0

	## The photo page (`GET /api/photo`): whether the server can ask Claude, today, and the meal the
	## time of day suggests.
	Camera : { on : Bool, today : Str, meal : Plate.Meal }

	## The same thing at another weight: what it has follows.
	regrammed : Plate.Guess, Dec -> Plate.Guess
	regrammed = |guess, grams|
		if guess.grams <= 0.0 {
			{ ..guess, grams }
		} else {
			per = grams / guess.grams
			{ ..guess, grams, kcal: guess.kcal * per, protein: guess.protein * per, carbs: guess.carbs * per, fat: guess.fat * per }
		}

	## What an estimate's thing has.
	of_guess : Plate.Guess -> Plate.Nutrients
	of_guess = |guess| { kcal: guess.kcal, protein: guess.protein, carbs: guess.carbs, fat: guess.fat }

	## Whether an estimate's thing can be in a diary: named, and with amounts a plate can hold. What
	## comes back from a page is checked with it, and so is what Claude says.
	plausible : Plate.Guess -> Bool
	plausible = |{ name, grams, kcal, protein, carbs, fat }| {
		within = |x, most| x >= 0.0 and x <= most
		!name.trim().is_empty() and name.count_utf8_bytes() <= 400 and grams > 0.0 and grams <= 5000.0 and within(kcal, 9000.0 * grams / 1000.0 + 50.0) and within(protein, grams) and within(carbs, grams) and within(fat, grams)
	}

	## Who the targets are for: what the energy a day needs is worked out from. `kcal_target` is
	## one you set yourself, or 0 to have it worked out.
	Profile : {
		sex : Plate.Sex,
		birth_year : I64,
		height_cm : Dec,
		weight_kg : Dec,
		activity : Plate.Activity,
		goal : Plate.Goal,
		kcal_target : Dec,
		timezone : Str,
	}

	## Who the energy at rest is worked out for (`resting`).
	Sex : [Female, Male, Unsaid]

	## How active a day is (`activities`).
	Activity : [Sedentary, Light, Moderate, VeryActive, ExtraActive]

	## What you're aiming for (`goals`).
	Goal : [Lose, LoseSlowly, Keep, Gain]

	## A day's totals, for the trends.
	Totals : { day : Str, kcal : Dec, protein : Dec, carbs : Dec, fat : Dec }

	## A weight, on a day.
	Weight : { day : Str, kg : Dec }

	## The add page (`GET /api/add`): what was searched for, where it goes (a day and a meal), and
	## what was found; before a search, the foods logged lately.
	Search : { query : Str, day : Str, today : Str, meal : Plate.Meal, hits : List(Plate.Hit), recent : List(Plate.Hit) }

	## A food's page (`GET /api/foods/:id`): the food, today, and the meal the time of day suggests.
	Pick : { food : Plate.Food, today : Str, meal : Plate.Meal }

	## What goes into a recipe: a food, how many grams, and what that has.
	Ingredient : { id : Str, food : I64, name : Str, grams : Dec, nutrients : Plate.Nutrients }

	## A recipe: its ingredients, how many servings they make, and the food that logs a serving.
	Recipe : { id : I64, food : I64, name : Str, servings : I64, notes : Str, ingredients : List(Plate.Ingredient) }

	## A recipe's page (`GET /api/recipes/:id`): the recipe, and the foods a search for an
	## ingredient found (`?q=`).
	Kitchen : { recipe : Plate.Recipe, query : Str, hits : List(Plate.Hit) }

	## A recipe in the list: what a serving has.
	Card : { id : I64, food : I64, name : Str, servings : I64, kcal : Dec, ingredients : I64 }

	## The goals page (`GET /api/goals`): the profile, this year (for its age), and the
	## address you signed in with ("" in a diary with no sign-in, which has no way to sign out).
	Goals : { profile : Plate.Profile, year : I64, email : Str }

	## The trends page (`GET /api/trends?days=30`): each of the last `range` days' totals, the
	## targets, and the weights in that time.
	Trends : { range : U64, today : Str, totals : List(Plate.Totals), target : Plate.Nutrients, weights : List(Plate.Weight) }

	## How far back the trends look, in days.
	ranges : List(U64)
	ranges = [7, 30, 90]

	## The range a query asks for (`days=30`): one of `ranges`, or a week.
	range_of : Str -> U64
	range_of = |asked|
		match U64.from_str(asked) {
			Ok(days) if Plate.ranges.contains(days) => days
			_ => 7
		}

	## The days that have something logged.
	logged : List(Plate.Totals) -> List(Plate.Totals)
	logged = |days| days.keep_if(|day| day.kcal > 0.0)

	## What a day with something logged had, on average; nothing when none has.
	average : List(Plate.Totals) -> Plate.Nutrients
	average = |days| {
		counted = Plate.logged(days)
		if counted.is_empty() {
			Plate.none
		} else {
			all = Plate.sum(counted.map(|day| { kcal: day.kcal, protein: day.protein, carbs: day.carbs, fat: day.fat }))
			Plate.scaled(all, 100.0 / counted.len().to_dec())
		}
	}

	## The days in weeks, seven each from the first; the last may have fewer.
	weeks : List(Plate.Totals) -> List(List(Plate.Totals))
	weeks = |days|
		days.fold_with_index(
			[],
			|found, day, index|
				if index % 7 == 0 {
					found.append([day])
				} else {
					match found.last() {
						Ok(week) => found.drop_last(1).append(week.append(day))
						Err(ListWasEmpty) => [[day]]
					}
				},
		)

	## What one of `servings` servings of a whole has.
	per_serving : Plate.Nutrients, I64 -> Plate.Nutrients
	per_serving = |all, servings| if (servings <= 0) all else Plate.scaled(all, 100.0 / servings.to_dec())

	meals : List(Plate.Meal)
	meals = [Breakfast, Lunch, Dinner, Snacks]

	## A meal as its URL and the database say it: `breakfast`.
	meal_id : Plate.Meal -> Str
	meal_id = |meal|
		match meal {
			Breakfast => "breakfast"
			Lunch => "lunch"
			Dinner => "dinner"
			Snacks => "snacks"
		}

	## The meal `id` names (`lunch`), as a URL, a form or the database says it.
	meal_from : Str -> Try(Plate.Meal, [Unknown])
	meal_from = |id| Plate.meals.find_first(|meal| Plate.meal_id(meal) == id).map_err(|_| Unknown)

	## The meal `id` names; anything else is a snack.
	meal_of : Str -> Plate.Meal
	meal_of = |id| Plate.meal_from(id) ?? Snacks

	## The meal a time of day suggests (hours 0 to 23): breakfast until 11, lunch until 16, dinner
	## until 22, and a snack after.
	meal_at : U64 -> Plate.Meal
	meal_at = |hour|
		if hour >= 4 and hour < 11 {
			Breakfast
		} else if hour >= 11 and hour < 16 {
			Lunch
		} else if hour >= 16 and hour < 22 {
			Dinner
		} else {
			Snacks
		}

	none : Plate.Nutrients
	none = { kcal: 0.0, protein: 0.0, carbs: 0.0, fat: 0.0 }

	## What `grams` of a food has, from what 100 g of it has.
	scaled : Plate.Nutrients, Dec -> Plate.Nutrients
	scaled = |per100, grams| {
		factor = grams / 100.0
		{ kcal: per100.kcal * factor, protein: per100.protein * factor, carbs: per100.carbs * factor, fat: per100.fat * factor }
	}

	## Two amounts' nutrients together.
	plus : Plate.Nutrients, Plate.Nutrients -> Plate.Nutrients
	plus = |a, b| { kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat }

	## All of them together.
	sum : List(Plate.Nutrients) -> Plate.Nutrients
	sum = |all| all.fold(Plate.none, Plate.plus)

	## What an entry had.
	of_entry : Plate.Entry -> Plate.Nutrients
	of_entry = |entry| { kcal: entry.kcal, protein: entry.protein, carbs: entry.carbs, fat: entry.fat }

	## What the entries had, together.
	total : List(Plate.Entry) -> Plate.Nutrients
	total = |entries| Plate.sum(entries.map(Plate.of_entry))

	## A meal's entries, in the order they were logged.
	in_meal : List(Plate.Entry), Plate.Meal -> List(Plate.Entry)
	in_meal = |entries, meal| entries.keep_if(|entry| entry.meal == meal)

	## What 100 g of a mix has, from its parts (each a food's per-100 g and its grams): a recipe.
	## A mix of nothing has nothing.
	mixed : List({ per100 : Plate.Nutrients, grams : Dec }) -> Plate.Nutrients
	mixed = |parts| {
		weight = parts.fold(0.0, |grams, part| grams + part.grams)
		if weight <= 0.0 {
			Plate.none
		} else {
			Plate.scaled(Plate.sum(parts.map(|part| Plate.scaled(part.per100, part.grams))), 10000.0 / weight)
		}
	}

	# ---- How much ----

	## How many grams an amount is: `count` of a portion, or grams when `unit` is `g` (or a portion
	## the food doesn't have).
	grams_of : Dec, Str, List(Plate.Portion) -> Dec
	grams_of = |count, unit, portions|
		match Plate.portion_at(portions, unit) {
			Ok(portion) => count * portion.grams
			Err(Grams) => count
		}

	## The portion a unit names: its place among the food's portions (`0` for the first); `Grams`
	## for `g`, or anything else.
	portion_at : List(Plate.Portion), Str -> Try(Plate.Portion, [Grams])
	portion_at = |portions, unit|
		match U64.from_str(unit) {
			Ok(index) => portions.get(index).map_err(|_| Grams)
			Err(_) => Err(Grams)
		}

	# ---- Targets ----

	## How active a day can be, in the order the goals page offers them.
	activities : List(Plate.Activity)
	activities = [Sedentary, Light, Moderate, VeryActive, ExtraActive]

	## How active a day is, as the profile's form and the database say it: `light`.
	activity_key : Plate.Activity -> Str
	activity_key = |activity|
		match activity {
			Sedentary => "sedentary"
			Light => "light"
			Moderate => "moderate"
			VeryActive => "very"
			ExtraActive => "extra"
		}

	## The activity `key` names; anything else is mostly sitting.
	activity_of : Str -> Plate.Activity
	activity_of = |key| Plate.activities.find_first(|each| Plate.activity_key(each) == key) ?? Sedentary

	## What the energy the body uses at rest is multiplied by for how active a day is (the usual
	## factors for the Mifflin–St Jeor equation).
	activity_factor : Plate.Activity -> Dec
	activity_factor = |activity|
		match activity {
			Sedentary => 1.2
			Light => 1.375
			Moderate => 1.55
			VeryActive => 1.725
			ExtraActive => 1.9
		}

	## The goals, in the order the goals page offers them.
	goals : List(Plate.Goal)
	goals = [Lose, LoseSlowly, Keep, Gain]

	## A goal as the profile's form and the database say it: `lose-slowly`.
	goal_key : Plate.Goal -> Str
	goal_key = |goal|
		match goal {
			Lose => "lose"
			LoseSlowly => "lose-slowly"
			Keep => "keep"
			Gain => "gain"
		}

	## The goal `key` names; anything else is keeping your weight.
	goal_of : Str -> Plate.Goal
	goal_of = |key| Plate.goals.find_first(|each| Plate.goal_key(each) == key) ?? Keep

	## What a goal changes the energy a day by, in kcal.
	goal_change : Plate.Goal -> Dec
	goal_change = |goal|
		match goal {
			Lose => -500.0
			LoseSlowly => -250.0
			Keep => 0.0
			Gain => 250.0
		}

	sexes : List(Plate.Sex)
	sexes = [Female, Male, Unsaid]

	## A sex as the profile's form and the database say it: `female`.
	sex_key : Plate.Sex -> Str
	sex_key = |sex|
		match sex {
			Female => "female"
			Male => "male"
			Unsaid => "unsaid"
		}

	## The sex `key` names; anything else is not said.
	sex_of : Str -> Plate.Sex
	sex_of = |key| Plate.sexes.find_first(|each| Plate.sex_key(each) == key) ?? Unsaid

	## The fewest kcal a worked-out target goes down to.
	floor_kcal : Dec
	floor_kcal = 1200.0

	## The energy the body uses at rest, in kcal a day (Mifflin–St Jeor, 1990): 10 × weight in kg
	## + 6.25 × height in cm − 5 × age, + 5 for a man, − 161 for a woman (− 78, between them, for
	## "rather not say").
	resting : Plate.Profile, I64 -> Dec
	resting = |profile, year| {
		age = I64.max(0, year - profile.birth_year).to_dec()
		base = 10.0 * profile.weight_kg + 6.25 * profile.height_cm - 5.0 * age
		match profile.sex {
			Male => base + 5.0
			Female => base - 161.0
			Unsaid => base - 78.0
		}
	}

	## The energy a day the profile aims for: your own target if you set one; or else the energy
	## at rest times how active you are, changed by your goal, rounded to 10 kcal, and never under
	## 1,200.
	kcal_for : Plate.Profile, I64 -> Dec
	kcal_for = |profile, year|
		if profile.kcal_target > 0.0 {
			profile.kcal_target
		} else {
			worked_out = Dec.round_to(Plate.resting(profile, year) * Plate.activity_factor(profile.activity) + Plate.goal_change(profile.goal), { step: 10.0, ties: AwayFromZero })
			Dec.max(worked_out, Plate.floor_kcal)
		}

	## A day's target: the energy, and its grams of protein, carbohydrate and fat, as 25%, 45% and
	## 30% of it (4, 4 and 9 kcal a gram), each rounded to a gram.
	aim : Plate.Profile, I64 -> Plate.Nutrients
	aim = |profile, year| {
		kcal = Plate.kcal_for(profile, year)
		to_gram = |x| Dec.round_to(x, { step: 1.0, ties: AwayFromZero })
		{ kcal, protein: to_gram(kcal * 0.25 / 4.0), carbs: to_gram(kcal * 0.45 / 4.0), fat: to_gram(kcal * 0.30 / 9.0) }
	}

	# ---- For the pages ----

	## A number as a form field starts with it: "62", "62.5".
	number : Dec -> Str
	number = |x| Format.num(x, 2)

	## How much of a target is reached, as a width for a bar: "40%", at most "100%".
	share : Dec, Dec -> Str
	share = |part, all|
		if all <= 0.0 {
			"0%"
		} else {
			"${Format.num(Dec.min(100.0, Dec.max(0.0, part * 100.0 / all)), 1)}%"
		}

	## Weights as a line chart's points: across by their day, to scale (days since 1970,
	## `Date.to_days_since_epoch`), up by kg. One whose day isn't a date is left out.
	weight_points : List(Plate.Weight) -> List({ x : Dec, y : Dec })
	weight_points = |weights| weights.keep_oks(|weight| Date.from_iso_str(weight.day).map_ok(|date| { x: Date.to_days_since_epoch(date).to_dec(), y: weight.kg }))

	sources : List(Plate.Source)
	sources = [Usda, Off, Mine, Recipe]

	## A source as the database says it: `usda`.
	source_key : Plate.Source -> Str
	source_key = |source|
		match source {
			Usda => "usda"
			Off => "off"
			Mine => "mine"
			Recipe => "recipe"
		}

	## The source the database's `key` names; anything else is a food you made.
	source_of : Str -> Plate.Source
	source_of = |key| Plate.sources.find_first(|each| Plate.source_key(each) == key) ?? Mine

	## Where a source's foods come from, as a food's page credits it: nowhere else, for your own.
	source_name : Plate.Source -> Str
	source_name = |source|
		match source {
			Usda => "USDA FoodData Central"
			Off => "Open Food Facts"
			Recipe | Mine => ""
		}

	## Where a food's data can be seen where it came from: its page on FoodData Central, or its
	## product on Open Food Facts.
	source_url : Plate.Food -> Try(Str, [None])
	source_url = |food|
		match food.source {
			Usda => Ok("https://fdc.nal.usda.gov/food-details/${food.source_id}/nutrients")
			Off => Ok("https://world.openfoodfacts.org/product/${food.source_id}")
			Mine | Recipe => Err(None)
		}

	## What a nutrient is counted in: sodium in milligrams, the rest in grams.
	nutrient_unit : Plate.Nutrient -> Plate.Unit
	nutrient_unit = |nutrient|
		match nutrient {
			Fibre | Sugars | SatFat => Grams
			Sodium => Milligrams
		}

	## A food's name with its brand, if it has one: "Granola · Acme Mills".
	full_name : Str, Str -> Str
	full_name = |name, brand| if (brand.is_empty()) name else "${name} · ${brand}"
}

# The expects: `roc test main.roc` runs them.

oats : Plate.Nutrients
oats = { kcal: 379.0, protein: 13.15, carbs: 67.7, fat: 6.52 }

milk : Plate.Nutrients
milk = { kcal: 50.0, protein: 3.3, carbs: 4.8, fat: 2.0 }

expect Plate.scaled(oats, 40.0) == { kcal: 151.6, protein: 5.26, carbs: 27.08, fat: 2.608 }
expect Plate.scaled(oats, 0.0) == Plate.none
expect Plate.sum([oats, milk]).kcal == 429.0
# 40 g of oats and 200 g of milk: 251.6 kcal in 240 g, so 104.83… in 100 g.
expect Dec.round_to(Plate.mixed([{ per100: oats, grams: 40.0 }, { per100: milk, grams: 200.0 }]).kcal, { step: 0.01, ties: AwayFromZero }) == 104.83
expect Plate.mixed([]) == Plate.none

broccoli : List(Plate.Portion)
broccoli = [{ label: "1 cup, chopped", grams: 76.0 }, { label: "1 stalk", grams: 151.0 }]

expect Plate.grams_of(1.5, "0", broccoli) == 114.0
expect Plate.grams_of(150.0, "g", broccoli) == 150.0
expect Plate.grams_of(2.0, "7", broccoli) == 2.0

rice : Plate.Guess
rice = { name: "Rice, cooked", grams: 200.0, kcal: 260.0, protein: 5.4, carbs: 56.0, fat: 0.6 }

expect Plate.regrammed(rice, 100.0) == { name: "Rice, cooked", grams: 100.0, kcal: 130.0, protein: 2.7, carbs: 28.0, fat: 0.3 }
expect Plate.plausible(rice)
expect !Plate.plausible({ ..rice, name: " " })
expect !Plate.plausible({ ..rice, grams: 0.0 })
expect !Plate.plausible({ ..rice, kcal: 9000.0 })
expect !Plate.plausible({ ..rice, fat: 201.0 })

expect Plate.meal_of("dinner") == Dinner
expect Plate.meal_of("elevenses") == Snacks
expect Plate.meal_from("") == Err(Unknown)
expect Plate.meals.map(|meal| Plate.meal_from(Plate.meal_id(meal)) ?? Snacks) == Plate.meals
expect Plate.sexes.map(|sex| Plate.sex_of(Plate.sex_key(sex))) == Plate.sexes
expect Plate.sex_of("") == Unsaid
expect Plate.activities.map(|activity| Plate.activity_of(Plate.activity_key(activity))) == Plate.activities
expect Plate.activity_of("lazy") == Sedentary
expect Plate.goals.map(|goal| Plate.goal_of(Plate.goal_key(goal))) == Plate.goals
expect Plate.goal_of("") == Keep
expect Plate.sources.map(|source| Plate.source_of(Plate.source_key(source))) == Plate.sources
expect Plate.source_of("elsewhere") == Mine
expect Plate.meal_at(7) == Breakfast
expect Plate.meal_at(13) == Lunch
expect Plate.meal_at(19) == Dinner
expect Plate.meal_at(23) == Snacks
expect Plate.meal_at(2) == Snacks

# A 36-year-old woman, 165 cm and 62 kg, lightly active, keeping her weight: at rest 10 × 62 +
# 6.25 × 165 − 5 × 36 − 161 = 1310.25 kcal, times 1.375 is 1801.6…, so 1,800.
someone : Plate.Profile
someone = { sex: Female, birth_year: 1990, height_cm: 165.0, weight_kg: 62.0, activity: Light, goal: Keep, kcal_target: 0.0, timezone: "UTC" }

expect Plate.resting(someone, 2026) == 1310.25
expect Plate.kcal_for(someone, 2026) == 1800.0
expect Plate.kcal_for({ ..someone, goal: Lose }, 2026) == 1300.0
expect Plate.kcal_for({ ..someone, goal: Lose, activity: Sedentary }, 2026) == 1200.0
expect Plate.kcal_for({ ..someone, kcal_target: 2222.0 }, 2026) == 2222.0
expect Plate.aim(someone, 2026) == { kcal: 1800.0, protein: 113.0, carbs: 203.0, fat: 60.0 }

expect Plate.share(50.0, 200.0) == "25%"
expect Plate.share(300.0, 200.0) == "100%"
expect Plate.share(1.0, 0.0) == "0%"

expect Plate.weight_points([{ day: "2026-11-20", kg: 72.4 }, { day: "2026-11-21", kg: 72.1 }, { day: "2026-11-26", kg: 71.8 }]).map(|point| point.x) == [20777.0, 20778.0, 20783.0]
expect Plate.weight_points([{ day: "someday", kg: 70.0 }]) == []
expect Plate.full_name("Granola", "Acme Mills") == "Granola · Acme Mills"
expect Plate.full_name("Granola", "") == "Granola"
