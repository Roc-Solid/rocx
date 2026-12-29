import pf.Db
import pf.Time
import time.Date
import intl.Intl
import I18n
import Plate

## Plate's data in SQLite, a file beside the server (the tables are `migrations/0001_tables.sql`).
## Only the endpoints (`routes/**/+server.roc`) use it: it imports `pf.Db`, which only the server
## has.
##
## Everything is someone's (`migrations/0007_owners.sql`), so each function takes whose diary it is
## first: a user's id, or `Accounts.me` in a diary with no sign-in. What is another's isn't there
## (`NotFound`). The foods are everyone's, but those someone made and their recipes'.
##
## SQLite keeps amounts as `real`: a `Dec` parameter goes to it as one, and reads back as the same
## `Dec` (D-207). A day is text (`2026-11-22`); SQLite's `date()` works days out, from the time in
## the profile's time zone (`Time.offset!`), as SQLite knows no zones.
##
## What names foods takes the reader's language (`I18n.of_request`): in Polish, a food that has a
## Polish name and a portion that has a Polish label are given by them, any other by its English.
Store := [].{

	# ---- Days ----

	## Now, in the profile's time zone: seconds since the epoch as its clocks read them (a zone
	## the zone database doesn't have is UTC). SQLite's `date($1, 'unixepoch')` is today there.
	local_now! : Str => Try(I64, [DbErr(Str), BadRow(Str)])
	local_now! = |owner| {
		profile : [Found({ timezone : Str }), Missing]
		profile = Db.maybe!("select timezone from profiles where owner = $1", [Text(owner)])?
		zone =
			match profile {
				Found(row) => row.timezone
				Missing => "UTC"
			}
		now = Time.now_millis!()
		Ok(now // 1000 + (Time.offset!(zone, now) ?? 0))
	}

	## The profile's time zone, when it has none yet: the zone of the device asking (its `zone` cookie:
	## static/zone.js, android/PlateZone.kt), if it is one the zone database has. Goals changes it.
	settle_zone! : Str, Str => Try({}, [DbErr(Str), BadRow(Str)])
	settle_zone! = |owner, zone|
		if Time.offset!(zone, Time.now_millis!()).is_ok() {
			_ = Db.run!("update profiles set timezone = $2 where owner = $1 and timezone = ''", [Text(owner), Text(zone)])?
			Ok({})
		} else {
			Ok({})
		}

	## Today, in the profile's time zone (`2026-11-22`).
	today! : Str => Try(Str, Db.Problem)
	today! = |owner| {
		row : { today : Str }
		row = Db.one!("select date($1, 'unixepoch') as today", [Int(Store.local_now!(owner)?)])?
		Ok(row.today)
	}

	## The hour it is now, in the profile's time zone (0 to 23): which meal the time suggests.
	hour! : Str => Try(U64, [DbErr(Str), BadRow(Str)])
	hour! = |owner| {
		local = Store.local_now!(owner)?
		Ok(((local % 86_400 + 86_400) % 86_400 // 3_600).to_u64_wrap())
	}

	## The meal the time of day suggests.
	meal_now! : Str => Try(Plate.Meal, [DbErr(Str), BadRow(Str)])
	meal_now! = |owner| Ok(Plate.meal_at(Store.hour!(owner)?))

	## The diary's day `day` (`2026-11-22`): its entries, in the order they were logged, the days
	## either side, today, and the target. Not a day: `NotFound`.
	day! : Str, Str => Try(Plate.Day, Db.Problem)
	day! = |owner, day| {
		_ = Date.from_iso_str(day).map_err(|_| NotFound)?
		sides : { previous : Str, next : Str }
		sides = Db.one!("select date($1, '-1 day') as previous, date($1, '+1 day') as next", [Text(day)])?
		rows : List({ id : Str, meal : Str, food : I64, name : Str, amount : Str, grams : Dec, kcal : Dec, protein : Dec, carbs : Dec, fat : Dec })
		rows = Db.all!(
			"select cast(id as text) as id, meal, coalesce(food_id, 0) as food, name, amount, grams, kcal, protein, carbs, fat from entries where owner = $2 and day = $1 order by id",
			[Text(day), Text(owner)],
		)?
		entries = rows.map(|row| { id: row.id, meal: Plate.meal_of(row.meal), food: row.food, name: row.name, amount: row.amount, grams: row.grams, kcal: row.kcal, protein: row.protein, carbs: row.carbs, fat: row.fat })
		today = Store.today!(owner)?
		target = Store.aim!(owner)?
		Ok({ day, today, previous: sides.previous, next: sides.next, entries, target })
	}

	## The food `food` logged on `day` at `meal`: `count` of its portion `unit` (or grams, `g`).
	## What that amount has is worked out here, from the food as it is now, and kept with the entry.
	## Its name and amount are kept in the language it was logged in.
	log! : Str, Intl, { food : I64, day : Str, meal : Plate.Meal, count : Dec, unit : Str } => Try(Str, Db.Problem)
	log! = |owner, intl, { food, day, meal, count, unit }| {
		found = Store.food!(owner, I18n.language(intl), food)?
		grams = Plate.grams_of(count, unit, found.portions)
		eaten = Plate.scaled(found.per100, grams)
		row : { id : I64 }
		row = Db.one!(
			"insert into entries (day, meal, food_id, name, amount, grams, kcal, protein, carbs, fat, owner) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) returning id",
			[
				Text(day),
				Text(Plate.meal_id(meal)),
				Int(food),
				Text(Plate.full_name(found.name, found.brand)),
				Text(I18n.amount(intl, count, unit, found.portions)),
				Dec(grams),
				Dec(eaten.kcal),
				Dec(eaten.protein),
				Dec(eaten.carbs),
				Dec(eaten.fat),
				Text(owner),
			],
		)?
		Ok(row.id.to_str())
	}

	## What a photo's estimate came to, logged on `day` at `meal`: an entry for each thing on it,
	## which no food of the database stands behind (`food_id` null), so its name is only text.
	log_estimate! : Str, Intl, { day : Str, meal : Plate.Meal, items : List(Plate.Guess) } => Try({}, Db.Problem)
	log_estimate! = |owner, intl, { day, meal, items }|
		Db.transaction!(
			|| {
				for item in items {
					_ = Db.run!(
						"insert into entries (day, meal, food_id, name, amount, grams, kcal, protein, carbs, fat, owner) values ($1, $2, null, $3, $4, $5, $6, $7, $8, $9, $10)",
						[Text(day), Text(Plate.meal_id(meal)), Text(item.name), Text(I18n.amount(intl, item.grams, "g", [])), Dec(item.grams), Dec(item.kcal), Dec(item.protein), Dec(item.carbs), Dec(item.fat), Text(owner)],
					)?
				}
				Ok({})
			},
		)

	## The foods someone said, into a meal of a day or a recipe, all of them or none. One the database
	## hasn't got is made first: a food of the person's own, with its portion, which searches find from
	## then on.
	add_spoken! : Str, Intl, [Meal({ day : Str, meal : Plate.Meal }), Recipe(I64)], List(Plate.Spoken) => Try({}, Db.Problem)
	add_spoken! = |owner, intl, to, items|
		Db.transaction!(
			|| {
				for { food, brand, portion, portion_grams, thing, .. } in items {
					id =
						if food > 0 {
							food
						} else {
							Store.add_food!(
								owner,
								{
									source: Mine,
									name: thing.name.trim(),
									name_pl: "",
									brand: brand.trim(),
									barcode: "",
									per100: Plate.scaled(Plate.of_guess(thing), 10000.0 / thing.grams),
									extras: [],
									portion: if (portion.is_empty() or portion_grams <= 0.0) Err(Missing) else Ok({ label: portion, grams: portion_grams }),
								},
							)?
						}
					match to {
						Meal({ day, meal }) => {
							_ = Store.log!(owner, intl, { food: id, day, meal, count: thing.grams, unit: "g" })?
							{}
						}
						Recipe(recipe) => Store.add_ingredient!(owner, recipe, { food: id.to_str(), grams: thing.grams })?
					}
				}
				Ok({})
			},
		)

	## The entry `id` gone, and the day it was on (to go back to). Gone already is no problem: a
	## delete sent twice deletes once.
	unlog! : Str, Str => Try(Str, Db.Problem)
	unlog! = |owner, id| {
		gone : [Found({ day : Str }), Missing]
		gone = Db.maybe!("delete from entries where id = $1 and owner = $2 returning day", [Int(number(id)?), Text(owner)])?
		match gone {
			Found(entry) => Ok(entry.day)
			Missing => Ok("")
		}
	}

	# ---- Foods ----

	## The food `id`: what 100 g of it has, the extras its data gives, and its portions.
	food! : Str, I18n.Language, I64 => Try(Plate.Food, Db.Problem)
	food! = |owner, language, id| {
		row : { id : I64, name : Str, english : Str, brand : Str, food_group : Str, source : Str, source_id : Str, kcal : Dec, protein : Dec, carbs : Dec, fat : Dec, fiber : Db.Nullable(Dec), sugars : Db.Nullable(Dec), sat_fat : Db.Nullable(Dec), sodium : Db.Nullable(Dec), recipe : I64 }
		row = Db.one!(
			"select f.id, case when $2 = 'pl' and f.name_pl <> '' then f.name_pl else f.name end as name, f.name as english, f.brand, f.food_group, f.source, f.source_id, f.kcal, f.protein, f.carbs, f.fat, f.fiber, f.sugars, f.sat_fat, f.sodium, coalesce(r.id, 0) as recipe from foods f left join recipes r on r.food_id = f.id where f.id = $1 and f.owner in ('', $3)",
			[Int(id), Text(I18n.tag(language)), Text(owner)],
		)?
		portions : List(Plate.Portion)
		portions = Db.all!("select case when $2 = 'pl' and label_pl <> '' then label_pl else label end as label, grams from portions where food_id = $1 order by position, id", [Int(id), Text(I18n.tag(language))])?
		extras = [(Fibre, row.fiber), (Sugars, row.sugars), (SatFat, row.sat_fat), (Sodium, row.sodium)]
			.keep_oks(
				|(nutrient, amount)|
					match amount {
						Some(known) => Ok({ nutrient, amount: known })
						Null => Err(Unknown)
					},
			)
		Ok({
			id: row.id,
			name: row.name,
			english: row.english,
			brand: row.brand,
			group: row.food_group,
			source: Plate.source_of(row.source),
			source_id: row.source_id,
			per100: { kcal: row.kcal, protein: row.protein, carbs: row.carbs, fat: row.fat },
			extras,
			portions,
			recipe: row.recipe,
		})
	}

	## Foods whose name or brand has words starting with each of `query`'s ("chick brea" finds
	## chicken breast): those logged most first, then your recipes and foods, then the shortest
	## names (the plainest: "Bananas, raw" before "Bananas, dehydrated, or banana powder"). `except`
	## leaves a recipe's food out, and those of the recipes made with it (a recipe searching for its
	## own ingredients; 0 leaves none out).
	##
	## In Polish the words are looked for in the Polish names too, and those come before foods with
	## none, the ones that begin with a word asked for first ("ser" finds "Ser brie" before "Pesto",
	## whose English is a sauce that is ready to serve). In English a Polish name finds nothing.
	search! : Str, I18n.Language, Str, { limit : U64, except : I64 } => Try(List(Plate.Hit), [DbErr(Str), BadRow(Str)])
	search! = |owner, language, query, { limit, except }| {
		asked = Store.words(query)
		if asked.is_empty() {
			Ok([])
		} else {
			Db.all!(
				"select f.id, case when $4 = 'pl' and f.name_pl <> '' then f.name_pl else f.name end as name, f.brand, f.source, f.kcal, coalesce((select case when $4 = 'pl' and label_pl <> '' then label_pl else label end from portions p where p.food_id = f.id order by position, id limit 1), '') as portion from food_words join foods f on f.id = food_words.rowid left join (select food_id, count(*) as used from entries where owner = $6 and food_id is not null group by food_id) u on u.food_id = f.id where food_words match $1 and f.id not in (${made_with("$3")}) and f.owner in ('', $6) order by coalesce(u.used, 0) desc, case f.source when 'recipe' then 0 when 'mine' then 1 when 'off' then 2 else 3 end, case when $4 <> 'pl' then 0 when f.name_pl = '' then 2 when f.id in (select rowid from food_words where food_words match $5) then 0 else 1 end, length(case when $4 = 'pl' and f.name_pl <> '' then f.name_pl else f.name end), f.name limit $2",
				[Text("${Store.columns(language)} : (${Str.join_with(asked.map(|word| "\"${word}\"*"), " ")})"), Int(limit.to_i64_wrap()), Int(except), Text(I18n.tag(language)), Text("name_pl : (${Str.join_with(asked.map(|word| "^\"${word}\"*"), " OR ")})"), Text(owner)],
			)
				.map_ok(hits)
		}
	}

	## The columns of the index a search in a language looks in.
	columns : I18n.Language -> Str
	columns = |language|
		match language {
			English => "{name brand}"
			Polish => "{name brand name_pl}"
		}

	## The words a search looks for: letters and digits (any script), lower case; the rest, which
	## a full-text query would read as its own syntax (`*`, `:`, `^`, quotes), splits words. Each is
	## asked for as a word's start (`"chick"*`), all of them at once. Polish's ł is an l, as the index
	## has it (`0004_polish_names.sql`).
	words : Str -> List(Str)
	words = |query| {
		bytes = query.replace_each("ł", "l").replace_each("Ł", "l").to_utf8()
		kept = bytes.map(|byte| if (byte >= 128 or (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z')) byte else ' ')
		(Str.from_utf8(kept) ?? "").split_on(" ").keep_if(|word| !word.is_empty()).map(|word| word.with_ascii_lowercased()).take_first(8)
	}

	## The foods logged lately, the latest first, each once.
	recent! : Str, I18n.Language, U64 => Try(List(Plate.Hit), [DbErr(Str), BadRow(Str)])
	recent! = |owner, language, limit|
		Db.all!(
			"select f.id, case when $2 = 'pl' and f.name_pl <> '' then f.name_pl else f.name end as name, f.brand, f.source, f.kcal, coalesce((select case when $2 = 'pl' and label_pl <> '' then label_pl else label end from portions p where p.food_id = f.id order by position, id limit 1), '') as portion from foods f join (select food_id, max(id) as last from entries where owner = $3 and food_id is not null group by food_id) r on r.food_id = f.id order by r.last desc limit $1",
			[Int(limit.to_i64_wrap()), Text(I18n.tag(language)), Text(owner)],
		)
			.map_ok(hits)

	## The food with the barcode `code`, if there is one: the person's own before everyone's.
	by_barcode! : Str, Str => Try([Found({ id : I64 }), Missing], [DbErr(Str), BadRow(Str)])
	by_barcode! = |owner, code| Db.maybe!("select id from foods where barcode = $1 and owner in ('', $2) order by owner desc limit 1", [Text(code), Text(owner)])

	## A new food: from Open Food Facts (`Off`, by its barcode) or made in the app (`Mine`), with
	## what 100 g of it has and maybe a portion. `name_pl` is its Polish name, "" for one with none of
	## its own. A packet's is everyone's, one made in the app its maker's. Its id.
	add_food! : Str, { source : Plate.Source, name : Str, name_pl : Str, brand : Str, barcode : Str, per100 : Plate.Nutrients, extras : List(Plate.Extra), portion : Try(Plate.Portion, [Missing]) } => Try(I64, Db.Problem)
	add_food! = |owner, food|
		Db.transaction!(
			|| {
				extra = |nutrient| food.extras.find_first(|each| each.nutrient == nutrient).map_ok(|each| Dec(each.amount)) ?? Null
				row : { id : I64 }
				row = Db.one!(
					"insert into foods (source, source_id, name, brand, barcode, kcal, protein, carbs, fat, fiber, sugars, sat_fat, sodium, name_pl, owner) values ($1, $2, $3, $4, nullif($2, ''), $5, $6, $7, $8, $9, $10, $11, $12, $13, $14) returning id",
					[
						Text(Plate.source_key(food.source)),
						Text(food.barcode),
						Text(food.name),
						Text(food.brand),
						Dec(food.per100.kcal),
						Dec(food.per100.protein),
						Dec(food.per100.carbs),
						Dec(food.per100.fat),
						extra(Fibre),
						extra(Sugars),
						extra(SatFat),
						extra(Sodium),
						Text(food.name_pl),
						Text(if (food.source == Mine) owner else ""),
					],
				)?
				match food.portion {
					Ok(portion) => {
						_ = Db.run!("insert into portions (food_id, label, label_pl, grams) values ($1, $2, $3, $4)", [Int(row.id), Text(portion.label), Text(serving_pl(portion.label)), Dec(portion.grams)])?
						{}
					}
					Err(Missing) => {}
				}
				Ok(row.id)
			},
		)

	# ---- Recipes ----

	## The person's recipes, by name: what a serving has.
	recipes! : Str => Try(List(Plate.Card), [DbErr(Str), BadRow(Str)])
	recipes! = |owner| {
		rows : List(Plate.Card)
		rows = Db.all!(
			"select r.id, r.food_id as food, r.name, r.servings, round(coalesce((select sum(i.grams * f.kcal / 100) from ingredients i join foods f on f.id = i.food_id where i.recipe_id = r.id), 0) * 1.0 / r.servings, 2) as kcal, (select count(*) from ingredients i where i.recipe_id = r.id) as ingredients from recipes r where r.owner = $1 order by lower(r.name), r.id",
			[Text(owner)],
		)?
		Ok(rows)
	}

	## The recipe `id`: its ingredients, each with what its amount has.
	recipe! : Str, I18n.Language, I64 => Try(Plate.Recipe, Db.Problem)
	recipe! = |owner, language, id| {
		recipe : { food : I64, name : Str, servings : I64, notes : Str }
		recipe = Db.one!("select food_id as food, name, servings, notes from recipes where id = $1 and owner = $2", [Int(id), Text(owner)])?
		parts : List({ id : Str, food : I64, name : Str, brand : Str, grams : Dec, kcal : Dec, protein : Dec, carbs : Dec, fat : Dec })
		parts = Db.all!(
			"select cast(i.id as text) as id, f.id as food, case when $2 = 'pl' and f.name_pl <> '' then f.name_pl else f.name end as name, f.brand, i.grams, f.kcal, f.protein, f.carbs, f.fat from ingredients i join foods f on f.id = i.food_id where i.recipe_id = $1 order by i.position, i.id",
			[Int(id), Text(I18n.tag(language))],
		)?
		ingredients = parts.map(|part| { id: part.id, food: part.food, name: Plate.full_name(part.name, part.brand), grams: part.grams, nutrients: Plate.scaled({ kcal: part.kcal, protein: part.protein, carbs: part.carbs, fat: part.fat }, part.grams) })
		Ok({ id, food: recipe.food, name: recipe.name, servings: recipe.servings, notes: recipe.notes, ingredients })
	}

	## A new recipe, of no ingredients yet: its id.
	add_recipe! : Str, { name : Str, servings : I64 } => Try(I64, Db.Problem)
	add_recipe! = |owner, { name, servings }|
		Db.transaction!(
			|| {
				food : { id : I64 }
				food = Db.one!("insert into foods (source, name, kcal, protein, carbs, fat, owner) values ('recipe', $1, 0, 0, 0, 0, $2) returning id", [Text(name), Text(owner)])?
				recipe : { id : I64 }
				recipe = Db.one!("insert into recipes (food_id, name, servings, owner) values ($1, $2, $3, $4) returning id", [Int(food.id), Text(name), Int(servings), Text(owner)])?
				_ = Db.run!("update foods set source_id = $2 where id = $1", [Int(food.id), Text(recipe.id.to_str())])?
				Ok(recipe.id)
			},
		)

	## The recipe `id` renamed, its servings and notes changed.
	save_recipe! : Str, I64, { name : Str, servings : I64, notes : Str } => Try({}, Db.Problem)
	save_recipe! = |owner, id, { name, servings, notes }|
		Db.transaction!(
			|| {
				changed = Db.run!("update recipes set name = $2, servings = $3, notes = $4 where id = $1 and owner = $5", [Int(id), Text(name), Int(servings), Text(notes), Text(owner)])?
				if changed == 0 {
					Err(NotFound)
				} else {
					_ = Db.run!("update foods set name = $2 where id = (select food_id from recipes where id = $1)", [Int(id), Text(name)])?
					Store.mix!(id)
				}
			},
		)

	## The recipe `id` gone, with its ingredients and the food that logged it. What was eaten of it stays
	## in the diary, as each entry keeps what it had. One that another recipe is made with stays (`Used`,
	## with that recipe's name): it would go from there unseen. Gone already is no problem.
	remove_recipe! : Str, I64 => Try([Removed, Used(Str)], Db.Problem)
	remove_recipe! = |owner, id|
		Db.transaction!(
			|| {
				found : [Found({ food : I64 }), Missing]
				found = Db.maybe!("select food_id as food from recipes where id = $1 and owner = $2", [Int(id), Text(owner)])?
				match found {
					Missing => Ok(Removed)
					Found({ food }) => {
						user : [Found({ name : Str }), Missing]
						user = Db.maybe!("select r.name from ingredients i join recipes r on r.id = i.recipe_id where i.food_id = $1 order by r.name limit 1", [Int(food)])?
						match user {
							Found({ name }) => Ok(Used(name))
							Missing => {
								_ = Db.run!("delete from recipes where id = $1", [Int(id)])?
								_ = Db.run!("delete from foods where id = $1", [Int(food)])?
								Ok(Removed)
							}
						}
					}
				}
			},
		)

	## `grams` of the food `food` added to the recipe `id`, last. The food can be a recipe's own, so one
	## can be made with another; not with itself, nor with one that is made with it, however deep
	## (`NotFound`: its search doesn't offer them).
	add_ingredient! : Str, I64, { food : Str, grams : Dec } => Try({}, Db.Problem)
	add_ingredient! = |owner, id, { food, grams }|
		Db.transaction!(
			|| {
				changed = Db.run!(
					"insert into ingredients (recipe_id, food_id, grams, position) select r.id, f.id, $3, (select coalesce(max(position) + 1, 0) from ingredients where recipe_id = r.id) from recipes r join foods f on f.id = $2 and f.id not in (${made_with("$1")}) and f.owner in ('', $4) where r.id = $1 and r.owner = $4",
					[Int(id), Int(number(food)?), Dec(grams), Text(owner)],
				)?
				if (changed == 0) Err(NotFound) else Store.mix!(id)
			},
		)

	## The ingredient `id` taken out of its recipe, and the recipe (to go back to).
	remove_ingredient! : Str, Str => Try(Str, Db.Problem)
	remove_ingredient! = |owner, id|
		Db.transaction!(
			|| {
				gone : [Found({ recipe : I64 }), Missing]
				gone = Db.maybe!("delete from ingredients where id = $1 and recipe_id in (select id from recipes where owner = $2) returning recipe_id as recipe", [Int(number(id)?), Text(owner)])?
				match gone {
					Found(row) => {
						Store.mix!(row.recipe)?
						Ok(row.recipe.to_str())
					}
					Missing => Ok("")
				}
			},
		)

	## The recipe's food (its owner checked by who calls this) made to match its ingredients: what 100 g of the mix has (`Plate.mixed`),
	## and its one portion, a serving, the whole mix's weight shared by the servings. The recipes made
	## with it follow, and those made with them: none is made with itself (`add_ingredient!`).
	mix! : I64 => Try({}, Db.Problem)
	mix! = |recipe| {
		found : { food : I64, servings : I64 }
		found = Db.one!("select food_id as food, servings from recipes where id = $1", [Int(recipe)])?
		parts : List({ grams : Dec, kcal : Dec, protein : Dec, carbs : Dec, fat : Dec })
		parts = Db.all!(
			"select i.grams, f.kcal, f.protein, f.carbs, f.fat from ingredients i join foods f on f.id = i.food_id where i.recipe_id = $1",
			[Int(recipe)],
		)?
		per100 = Plate.mixed(parts.map(|part| { per100: { kcal: part.kcal, protein: part.protein, carbs: part.carbs, fat: part.fat }, grams: part.grams }))
		weight = parts.fold(0.0, |sum, part| sum + part.grams)
		_ = Db.run!(
			"update foods set kcal = $2, protein = $3, carbs = $4, fat = $5 where id = $1",
			[Int(found.food), Dec(per100.kcal), Dec(per100.protein), Dec(per100.carbs), Dec(per100.fat)],
		)?
		_ = Db.run!("delete from portions where food_id = $1", [Int(found.food)])?
		if weight > 0.0 {
			serving = weight / found.servings.to_dec()
			_ = Db.run!("insert into portions (food_id, label, label_pl, grams) values ($1, '1 serving', '1 porcja', $2)", [Int(found.food), Dec(serving)])?
			{}
		}
		users : List({ id : I64 })
		users = Db.all!("select distinct recipe_id as id from ingredients where food_id = $1", [Int(found.food)])?
		for user in users {
			Store.mix!(user.id)?
		}
		Ok({})
	}

	# ---- Targets and trends ----

	## Someone's diary begun, if it isn't: their profile, as everyone's starts. Asked at each sign-in.
	welcome! : Str => Try({}, [DbErr(Str)])
	welcome! = |owner| {
		_ = Db.run!("insert into profiles (owner) values ($1) on conflict do nothing", [Text(owner)])?
		Ok({})
	}

	## The profile the targets are worked out from.
	profile! : Str => Try(Plate.Profile, Db.Problem)
	profile! = |owner| {
		row : { sex : Str, birth_year : I64, height_cm : Dec, weight_kg : Dec, activity : Str, goal : Str, kcal_target : Dec, timezone : Str }
		row = Db.one!("select sex, birth_year, height_cm, weight_kg, activity, goal, kcal_target, timezone from profiles where owner = $1", [Text(owner)])?
		Ok({ sex: Plate.sex_of(row.sex), birth_year: row.birth_year, height_cm: row.height_cm, weight_kg: row.weight_kg, activity: Plate.activity_of(row.activity), goal: Plate.goal_of(row.goal), kcal_target: row.kcal_target, timezone: if (row.timezone.is_empty()) "UTC" else row.timezone })
	}

	## The profile, changed. A time zone the zone database doesn't have (`Time.offset!`) is
	## `BadZone`.
	save_profile! : Str, Plate.Profile => Try({}, [BadZone, NotFound, DbErr(Str), BadRow(Str)])
	save_profile! = |owner, profile| {
		known = Time.offset!(profile.timezone, Time.now_millis!()).is_ok()
		if known {
			_ = Db.run!(
				"update profiles set sex = $1, birth_year = $2, height_cm = $3, weight_kg = $4, activity = $5, goal = $6, kcal_target = $7, timezone = $8 where owner = $9",
				[Text(Plate.sex_key(profile.sex)), Int(profile.birth_year), Dec(profile.height_cm), Dec(profile.weight_kg), Text(Plate.activity_key(profile.activity)), Text(Plate.goal_key(profile.goal)), Dec(profile.kcal_target), Text(profile.timezone), Text(owner)],
			)?
			Ok({})
		} else {
			Err(BadZone)
		}
	}

	## Today's target, from the profile, in this year (for its age).
	aim! : Str => Try(Plate.Nutrients, Db.Problem)
	aim! = |owner| {
		profile = Store.profile!(owner)?
		today = Store.today!(owner)?
		year = Date.from_iso_str(today).map_ok(|date| date.year) ?? 2026
		Ok(Plate.aim(profile, year))
	}

	## Each of the last `days` days to today, oldest first, with what its entries had (nothing, on a
	## day with none).
	totals! : Str, U64 => Try(List(Plate.Totals), [DbErr(Str), BadRow(Str)])
	totals! = |owner, days| {
		local = Store.local_now!(owner)?
		Db.all!(
			"with recursive d (day) as (select date($2, 'unixepoch', '-' || ($1 - 1) || ' days') union all select date(day, '+1 day') from d where day < date($2, 'unixepoch')) select d.day as day, round(coalesce(sum(e.kcal), 0), 2) as kcal, round(coalesce(sum(e.protein), 0), 2) as protein, round(coalesce(sum(e.carbs), 0), 2) as carbs, round(coalesce(sum(e.fat), 0), 2) as fat from d left join entries e on e.day = d.day and e.owner = $3 group by d.day order by d.day",
			[Int(days.to_i64_wrap()), Int(local), Text(owner)],
		)
	}

	## The weights of the last `days` days, oldest first.
	weights! : Str, U64 => Try(List(Plate.Weight), [DbErr(Str), BadRow(Str)])
	weights! = |owner, days| {
		local = Store.local_now!(owner)?
		Db.all!(
			"select day, kg from weights where owner = $3 and day > date($2, 'unixepoch', '-' || $1 || ' days') order by day",
			[Int(days.to_i64_wrap()), Int(local), Text(owner)],
		)
	}

	## A weight for `day`, in place of one it had; the profile's too, when it is the latest.
	weigh! : Str, Str, Dec => Try({}, Db.Problem)
	weigh! = |owner, day, kg| {
		_ = Date.from_iso_str(day).map_err(|_| NotFound)?
		Db.transaction!(
			|| {
				_ = Db.run!("insert into weights (owner, day, kg) values ($3, $1, $2) on conflict (owner, day) do update set kg = excluded.kg", [Text(day), Dec(kg), Text(owner)])?
				_ = Db.run!("update profiles set weight_kg = $2 where owner = $3 and not exists (select 1 from weights where owner = $3 and day > $1)", [Text(day), Dec(kg), Text(owner)])?
				Ok({})
			},
		)
	}
}

## The foods of the recipe whose id is the parameter `recipe`, and of every recipe made with it, however deep: what can't go into it.
made_with : Str -> Str
made_with = |recipe| "with recursive up (id, food) as (select id, food_id from recipes where id = ${recipe} union select r.id, r.food_id from up join ingredients i on i.food_id = up.food join recipes r on r.id = i.recipe_id) select food from up"

## Found foods as the database gives them, their source decoded.
hits : List({ id : I64, name : Str, brand : Str, source : Str, kcal : Dec, portion : Str }) -> List(Plate.Hit)
hits = |rows| rows.map(|row| { id: row.id, name: row.name, brand: row.brand, source: Plate.source_of(row.source), kcal: row.kcal, portion: row.portion })

## A serving's label in Polish: the one a food gets when nothing says its own ("1 serving", or with its
## weight after it). One that was typed or printed stays as it is, "" here.
serving_pl : Str -> Str
serving_pl = |label| if (label.starts_with("1 serving")) "1 porcja${label.drop_prefix("1 serving")}" else ""

## An id from a form's field (an entry's, an ingredient's, a food picked): a number, or nothing there.
## A path's ids are typed by their routes (`params : { id : I64 }`, D-092) and come as numbers.
number : Str -> Try(I64, [NotFound])
number = |text| I64.from_str(text.trim()).map_err(|_| NotFound)

expect Store.words("Chicken  breast, roasted!") == ["chicken", "breast", "roasted"]
expect Store.words("a:* & b | !c") == ["a", "b", "c"]
expect Store.words("żurek") == ["żurek"]
expect Store.words("Łosoś, masło") == ["losoś", "maslo"]
expect serving_pl("1 serving (30 g)") == "1 porcja (30 g)" and serving_pl("1 bar") == ""
expect Store.words("  ") == []
