import time.Date
import intl.Catalog
import intl.Intl
import intl.Locale
import intl.Locales
import intl.Validation
import forms.Issues
import charts.Format
import Plate

## Plate's two languages, English and Polish (packages/intl), and how everything the app shows is
## said in each: its words (`catalog`, at the end), and its amounts, days, meals and nutrients. A
## page is in the language picked on Goals (kept in the `locale` cookie), else the browser's or the
## phone's own, else English (`of_request`). Plain Roc on no platform, as `Plate` is.
##
## The foods' own names and portions are the database's (`Store`), which has them in Polish for the
## USDA's common ones (`data/polish.txt`).
I18n := [].{

	## A language the app is written in: which of a food's names the database gives.
	Language : [English, Polish]

	## The languages' data, the default first. Only these are compiled in.
	supported : List(Locales.Data)
	supported = [Locales.en, Locales.pl]

	## The language with the tag `wanted` ("pl"), with the app's words; any other is English.
	of_tag : Str -> Intl
	of_tag = |wanted| Intl.for_tag(I18n.supported, wanted).with_catalog(I18n.catalog)

	## The language a request is answered in: its `locale` cookie's (what was picked), else the
	## closest its `Accept-Language` asks for, else English.
	of_request : { headers : List({ name : Str, value : Str }), ..others } -> Intl
	of_request = |request| Intl.choose(I18n.supported, Locale.wanted(request, "locale")).with_catalog(I18n.catalog)

	## The app in English, and in Polish: for the stories and the expects.
	english : Intl
	english = I18n.of_tag("en")

	polish : Intl
	polish = I18n.of_tag("pl")

	## Which language an `Intl` is.
	language : Intl -> I18n.Language
	language = |intl| if (intl.tag() == "pl") Polish else English

	## A language's tag, as the database's queries take it.
	tag : I18n.Language -> Str
	tag = |spoken|
		match spoken {
			English => "en"
			Polish => "pl"
		}

	# ---- Amounts ----

	## A whole number: "2,150", "2150".
	whole : Intl, Dec -> Str
	whole = |intl, x| intl.number(Dec.round_to(x, { step: 1.0, ties: AwayFromZero }))

	## A number to at most `places` decimals (0 to 2): "1.5", "1,5".
	decimal : Intl, Dec, U64 -> Str
	decimal = |intl, x, places| intl.number(Dec.from_str(Format.num(x, places)) ?? x)

	## Energy: "860 kcal".
	kcal : Intl, Dec -> Str
	kcal = |intl, x| "${I18n.whole(intl, x)} kcal"

	## Grams, to a tenth below 10 g and to a gram above: "0.4 g", "12 g".
	grams : Intl, Dec -> Str
	grams = |intl, x| if (Dec.abs(x) < 10.0) "${I18n.decimal(intl, x, 1)} g" else "${I18n.whole(intl, x)} g"

	## An amount of a food as the diary says it: "150 g", "1 cup, chopped", "2 × 1 slice".
	amount : Intl, Dec, Str, List(Plate.Portion) -> Str
	amount = |intl, count, unit, portions|
		match Plate.portion_at(portions, unit) {
			Ok(portion) => if (count == 1.0) portion.label else "${I18n.decimal(intl, count, 2)} × ${portion.label}"
			Err(Grams) => "${I18n.decimal(intl, count, 1)} g"
		}

	## What's left of a target: "860 kcal left", "120 kcal over", "Right on target".
	left : Intl, Dec, Dec -> Str
	left = |intl, eaten, target| {
		gap = Dec.round_to(target - eaten, { step: 1.0, ties: AwayFromZero })
		if gap > 0.0 {
			intl.t("day.left", [{ name: "kcal", value: Text(I18n.kcal(intl, gap)) }])
		} else if gap < 0.0 {
			intl.t("day.over", [{ name: "kcal", value: Text(I18n.kcal(intl, -gap)) }])
		} else {
			intl.t("day.right", [])
		}
	}

	## "1 serving", "4 servings".
	servings : Intl, I64 -> Str
	servings = |intl, count| intl.t("servings", [{ name: "count", value: Int(count) }])

	# ---- Days ----

	## A day as the diary's heading says it, seen from `today` (both as `2026-11-22`): "Today",
	## "Yesterday", "Tomorrow", "Fri, Nov 20", or "Mar 3, 2025" in another year.
	day : Intl, Str, Str -> Str
	day = |intl, asked, today|
		match (Date.from_iso_str(asked), Date.from_iso_str(today)) {
			(Ok(found), Ok(now)) => {
				days = Date.days_between(now, found)
				if days == 0 {
					intl.t("day.today", [])
				} else if days == -1 {
					intl.t("day.yesterday", [])
				} else if days == 1 {
					intl.t("day.tomorrow", [])
				} else if found.year == now.year {
					"${weekday(intl, found)}, ${I18n.short_day(intl, asked)}"
				} else {
					I18n.date(intl, asked)
				}
			}
			_ => asked
		}

	## A day with its year: "Nov 22, 2026", "22 lis 2026".
	date : Intl, Str -> Str
	date = |intl, asked| Date.from_iso_str(asked).map_ok(|found| intl.day(found, Medium)) ?? asked

	## A day without its year: "Nov 22", "22 lis".
	short_day : Intl, Str -> Str
	short_day = |intl, asked|
		match Date.from_iso_str(asked) {
			Ok(found) => intl.t("day.short", [{ name: "month", value: Text(intl.month_short(found.month)) }, { name: "day", value: Text(found.day.to_str()) }])
			Err(InvalidDateFormat) => asked
		}

	## A line chart's day (days since 1970, as `Plate.weight_points` puts it) as its axis says it:
	## "Nov 22".
	day_at : Intl, Dec -> Str
	day_at = |intl, x| I18n.short_day(intl, Date.from_days_since_epoch(Dec.round(x).to_i64_try() ?? 0).to_iso_str())

	## The trends' bars of energy: a day each for a week ("Mon") or a month (the day of the month,
	## "22"); for longer, a week each ("Nov 16", its first day), the average of its days that have
	## something logged.
	bars : Intl, List(Plate.Totals), U64 -> List({ label : Str, value : Dec })
	bars = |intl, days, range|
		if range <= 7 {
			days.map(|each| { label: Date.from_iso_str(each.day).map_ok(|found| weekday(intl, found)) ?? each.day, value: each.kcal })
		} else if range <= 31 {
			days.map(|each| { label: Date.from_iso_str(each.day).map_ok(|found| found.day.to_str()) ?? each.day, value: each.kcal })
		} else {
			Plate.weeks(days).map(|week| { label: week.first().map_ok(|each| I18n.short_day(intl, each.day)) ?? "", value: Plate.average(week).kcal })
		}

	## How the trends' charts say their amounts and days, in one language: bare numbers, for the axis has no
	## room for a unit on a phone. The charts' headings say it.
	kcal_in : Intl -> (Dec -> Str)
	kcal_in = |intl| |x| I18n.whole(intl, x)

	kg_in : Intl -> (Dec -> Str)
	kg_in = |intl| |x| I18n.decimal(intl, x, 1)

	day_in : Intl -> (Dec -> Str)
	day_in = |intl| |x| I18n.day_at(intl, x)

	# ---- What the app's cases are called ----

	## A meal: "Breakfast".
	meal : Intl, Plate.Meal -> Str
	meal = |intl, each| intl.t("meal.${Plate.meal_id(each)}", [])

	## What adds to a meal: "Add to Breakfast", "Dodaj do śniadania".
	add_to : Intl, Plate.Meal -> Str
	add_to = |intl, each| intl.t("add.${Plate.meal_id(each)}", [])

	## The goals page's choices: each case as its form says it, and in words.
	activities : Intl -> List((Str, Str))
	activities = |intl| Plate.activities.map(|each| (Plate.activity_key(each), I18n.activity(intl, each)))

	goals : Intl -> List((Str, Str))
	goals = |intl| Plate.goals.map(|each| (Plate.goal_key(each), I18n.goal(intl, each)))

	sexes : Intl -> List((Str, Str))
	sexes = |intl| Plate.sexes.map(|each| (Plate.sex_key(each), I18n.sex(intl, each)))

	## How active a day is, as the goals page says it.
	activity : Intl, Plate.Activity -> Str
	activity = |intl, each| intl.t("activity.${Plate.activity_key(each)}", [])

	goal : Intl, Plate.Goal -> Str
	goal = |intl, each| intl.t("goal.${Plate.goal_key(each)}", [])

	sex : Intl, Plate.Sex -> Str
	sex = |intl, each| intl.t("sex.${Plate.sex_key(each)}", [])

	## A nutrient as a food's facts name it: "Saturated fat".
	nutrient : Intl, Plate.Nutrient -> Str
	nutrient = |intl, each|
		intl.t(
			match each {
				Fibre => "nutrient.fibre"
				Sugars => "nutrient.sugars"
				SatFat => "nutrient.sat_fat"
				Sodium => "nutrient.sodium"
			},
			[],
		)

	## A group of the USDA's foods ("Baked Products"), as the database has it, in the language; one
	## with no Polish here is as it is.
	group : Intl, Str -> Str
	group = |intl, name|
		match I18n.language(intl) {
			English => name
			Polish => groups_pl.find_first(|(theirs, _)| theirs == name).map_ok(|(_, ours)| ours) ?? name
		}

	# ---- What went wrong ----

	## A form's issue: intl's words for what packages/forms checks, the app's own (`Custom`) under
	## `issue.<key>`.
	issue : Intl, Issues.Issue -> Str
	issue = |intl, { code, message, .. }|
		match code {
			Custom(key, _) => if (intl.translated("issue.${key}")) intl.t("issue.${key}", []) else message
			_ => intl.issue(Issues.key(code), Issues.params(code))
		}

	## An endpoint's refusal of the field `field`, for one of the app's own reasons (`issue.<key>`).
	## The page says it in its language; its English goes with it, for whoever isn't a page.
	refused : Str, Str -> [Json(U16, Str)]
	refused = |field, key| {
		said = I18n.english.t("issue.${key}", [])
		Issues.refusal([{ field, code: Custom(key, said), message: said }])
	}

	## The same as an issue's code, for a form's own check (`Form.check`).
	custom : Str -> Issues.Code
	custom = |key| Custom(key, I18n.english.t("issue.${key}", []))

	## Why something couldn't be read or sent, when it is no field's.
	problem : Intl, [HttpErr(Str), Refused(U16, Str), BadAnswer(Str)] -> Str
	problem = |intl, why|
		match why {
			HttpErr(_) => intl.t("problem.unreachable", [])
			Refused(404, _) => intl.t("problem.gone", [])
			Refused(413, _) => intl.t("problem.too_large", [])
			# In English what the limit says, which is when to try again.
			Refused(429, said) => if (I18n.language(intl) == English) said else intl.t("problem.too_many", [])
			Refused(code, said) if code < 500 => said
			Refused(_, _) | BadAnswer(_) => intl.t("problem.server", [])
		}

	## The app's words in both languages, with intl's for a form's issues.
	catalog : Catalog
	catalog =
		Validation.catalog.merge(
			Catalog.new(
				"en",
				[
					{ locale: "en", messages: in_english },
					{ locale: "pl", messages: in_polish },
				],
			),
		)
}

in_english : List({ name : Str, value : Str })
in_english = words.map(|(name, value, _)| { name, value })

in_polish : List({ name : Str, value : Str })
in_polish = words.map(|(name, _, value)| { name, value })

## A day of the week's short name: "Fri", "pt.".
weekday : Intl, Date -> Str
weekday = |intl, found| intl.weekday_short(Date.weekday(found))

## The USDA's food groups in Polish.
groups_pl : List((Str, Str))
groups_pl = [
	("Baked Products", "Pieczywo i wypieki"),
	("Beef Products", "Wołowina"),
	("Beverages", "Napoje"),
	("Breakfast Cereals", "Płatki śniadaniowe"),
	("Cereal Grains and Pasta", "Zboża i makarony"),
	("Dairy and Egg Products", "Nabiał i jaja"),
	("Fast Foods", "Fast food"),
	("Fats and Oils", "Tłuszcze i oleje"),
	("Finfish and Shellfish Products", "Ryby i owoce morza"),
	("Fruits and Fruit Juices", "Owoce i soki"),
	("Lamb, Veal, and Game Products", "Jagnięcina, cielęcina i dziczyzna"),
	("Legumes and Legume Products", "Rośliny strączkowe"),
	("Meals, Entrees, and Side Dishes", "Dania i dodatki"),
	("Nut and Seed Products", "Orzechy i nasiona"),
	("Pork Products", "Wieprzowina"),
	("Poultry Products", "Drób"),
	("Restaurant Foods", "Dania z restauracji"),
	("Sausages and Luncheon Meats", "Wędliny i kiełbasy"),
	("Snacks", "Przekąski"),
	("Soups, Sauces, and Gravies", "Zupy i sosy"),
	("Spices and Herbs", "Przyprawy i zioła"),
	("Sweets", "Słodycze"),
	("Vegetables and Vegetable Products", "Warzywa"),
]

## Each of the app's words: its key, its English, its Polish.
words : List((Str, Str, Str))
words = [
	# The frame.
	("nav.skip", "Skip to the page", "Przejdź do treści"),
	("nav.sections", "Sections", "Działy"),
	("nav.diary", "Diary", "Dziennik"),
	("nav.recipes", "Recipes", "Przepisy"),
	("nav.trends", "Trends", "Trendy"),
	("nav.goals", "Goals", "Cele"),
	("servings", "{count, plural, one {# serving} other {# servings}}", "{count, plural, one {# porcja} few {# porcje} many {# porcji} other {# porcji}}"),
	("save", "Save", "Zapisz"),
	("saving", "Saving…", "Zapisuję…"),
	("saved", "Saved.", "Zapisano."),
	("search", "Search", "Szukaj"),
	("search.foods", "Search foods", "Szukaj produktów"),
	("search.found", "Foods found", "Znalezione produkty"),
	("search.per100", "{kcal} / 100 g", "{kcal} / 100 g"),
	("back.search", "Back to the search", "Wróć do wyszukiwania"),
	("back.diary", "Back to the diary", "Wróć do dziennika"),
	("back.recipes", "Back to the recipes", "Wróć do przepisów"),
	("field.day", "Day", "Dzień"),
	("field.meal", "Meal", "Posiłek"),
	("field.name", "Name", "Nazwa"),
	("protein", "Protein", "Białko"),
	("carbs", "Carbs", "Węglowodany"),
	("fat", "Fat", "Tłuszcz"),
	("macros.line", "Protein {protein} · carbs {carbs} · fat {fat}", "Białko {protein} · węglowodany {carbs} · tłuszcz {fat}"),
	# Pages' titles (their `meta`).
	("title.today", "Today", "Dziś"),
	("title.day", "A day", "Dzień"),
	("title.add", "Add food", "Dodaj jedzenie"),
	("title.barcode", "Barcode", "Kod kreskowy"),
	("title.new_food", "Make a food", "Własny produkt"),
	("title.food", "A food", "Produkt"),
	("title.voice", "By voice", "Głosowo"),
	("title.photo", "From a photo", "Ze zdjęcia"),
	("title.recipes", "Recipes", "Przepisy"),
	("title.recipe", "A recipe", "Przepis"),
	("title.trends", "Trends", "Trendy"),
	("title.goals", "Goals", "Cele"),
	("title.sign_in", "Sign in", "Logowanie"),
	("title.phone", "Plate on your phone", "Plate na telefonie"),
	("title.lost", "Not here", "Nie ma tu nic"),
	# The diary.
	("day.today", "Today", "Dziś"),
	("day.yesterday", "Yesterday", "Wczoraj"),
	("day.tomorrow", "Tomorrow", "Jutro"),
	("day.short", "{month} {day}", "{day} {month}"),
	("day.nav", "Days", "Dni"),
	("day.before", "The day before", "Poprzedni dzień"),
	("day.after", "The day after", "Następny dzień"),
	("day.left", "{kcal} left", "Zostało {kcal}"),
	("day.over", "{kcal} over", "{kcal} ponad cel"),
	("day.right", "Right on target", "Dokładnie w celu"),
	("day.of", "of {kcal}", "z {kcal}"),
	("day.ring", "{eaten} of {target}", "{eaten} z {target}"),
	("day.macros", "Macronutrients", "Makroskładniki"),
	("day.not_removed", "That wasn't removed: {why}", "Nie udało się usunąć: {why}"),
	("day.none.title", "No such day", "Nie ma takiego dnia"),
	("day.none", "That isn't a day", "To nie jest dzień"),
	("day.none.go", "Go to today", "Przejdź do dzisiaj"),
	("meal.breakfast", "Breakfast", "Śniadanie"),
	("meal.lunch", "Lunch", "Obiad"),
	("meal.dinner", "Dinner", "Kolacja"),
	("meal.snacks", "Snacks", "Przekąski"),
	("add.breakfast", "Add to Breakfast", "Dodaj do śniadania"),
	("add.lunch", "Add to Lunch", "Dodaj do obiadu"),
	("add.dinner", "Add to Dinner", "Dodaj do kolacji"),
	("add.snacks", "Add to Snacks", "Dodaj do przekąsek"),
	("entry.remove", "Remove {name}", "Usuń: {name}"),
	# Adding.
	("add.placeholder", "Search: oats, banana…", "Płatki, banan, schab…"),
	("add.barcode", "Barcode", "Kod kreskowy"),
	("add.make", "Make a food", "Własny produkt"),
	("add.voice", "Say it", "Powiedz"),
	("add.photo", "Photo", "Zdjęcie"),
	("add.lately", "Lately", "Ostatnio"),
	("add.lately.list", "Foods added lately", "Ostatnio dodane produkty"),
	("add.lately.none", "Foods you add show up here, to add again in a tap.", "Tu pojawią się produkty, które dodajesz, żeby dodać je znów jednym dotknięciem."),
	("add.none", "Nothing matches “{query}”", "Nic nie pasuje do „{query}”"),
	("add.count", "{count, plural, one {# food} other {# foods}}", "{count, plural, one {# produkt} few {# produkty} many {# produktów} other {# produktu}}"),
	("add.first", "The first {count} foods", "Pierwsze {count} produktów"),
	("tag.recipe", "Recipe", "Przepis"),
	("tag.mine", "Yours", "Twoje"),
	("tag.packet", "Packet", "Z opakowania"),
	# A barcode.
	("barcode.heading", "A packet's barcode", "Kod kreskowy z opakowania"),
	("barcode.about", "The digits under its lines. Packets come from", "Cyfry pod kreskami. Opakowania pochodzą z"),
	("barcode.about.after", ", the open database anyone can add to.", ", otwartej bazy, do której każdy może coś dodać."),
	("barcode.field", "Barcode", "Kod kreskowy"),
	("barcode.hint", "8 to 14 digits, as EAN-13: 5000159484695.", "Od 8 do 14 cyfr, np. EAN-13: 5000159484695."),
	("barcode.look", "Look it up", "Sprawdź"),
	("barcode.looking", "Looking it up…", "Sprawdzam…"),
	("barcode.make", "Make the food yourself", "Dodaj produkt samodzielnie"),
	# A food of your own.
	("new.about", "As its label says it. It's yours: searches find it first.", "Tak, jak podaje etykieta. Będzie twój: wyszukiwanie pokaże go na początku."),
	("new.food", "The food", "Produkt"),
	("new.brand", "Brand", "Marka"),
	("new.brand.hint", "If it has one.", "Jeśli jakąś ma."),
	("new.has", "What it has", "Wartości odżywcze"),
	("new.per", "Per (g)", "Na ile gramów"),
	("new.per.hint", "100, or a serving's weight.", "100 albo waga porcji."),
	("new.kcal", "Energy (kcal)", "Energia (kcal)"),
	("new.protein", "Protein (g)", "Białko (g)"),
	("new.carbs", "Carbohydrate (g)", "Węglowodany (g)"),
	("new.fat", "Fat (g)", "Tłuszcz (g)"),
	("new.fiber", "Fibre (g)", "Błonnik (g)"),
	("new.sugars", "Sugars (g)", "Cukry (g)"),
	("new.sat_fat", "Saturated fat (g)", "Tłuszcze nasycone (g)"),
	("new.sodium", "Sodium (mg)", "Sód (mg)"),
	("new.if_said", "If the label says.", "Jeśli jest na etykiecie."),
	("new.serving.group", "A serving, and its barcode", "Porcja i kod kreskowy"),
	("new.serving", "Serving", "Porcja"),
	("new.serving.hint", "“1 bar”, “1 cup”.", "„1 baton”, „1 szklanka”."),
	("new.serving.grams", "It weighs (g)", "Waży (g)"),
	("new.barcode.hint", "The digits under its lines.", "Cyfry pod kreskami."),
	("new.save", "Save the food", "Zapisz produkt"),
	# A food.
	("food.amount", "Amount", "Ilość"),
	("food.of", "Of", "Czego"),
	("food.grams", "grams", "gramy"),
	("food.in", "in {grams} · protein {protein} · carbs {carbs} · fat {fat}", "w {grams} · białko {protein} · węglowodany {carbs} · tłuszcz {fat}"),
	("food.adding", "Adding…", "Dodaję…"),
	("food.recipe", "Your recipe: see what goes into it", "Twój przepis: zobacz, co w nim jest"),
	("food.data", "Data from", "Dane:"),
	("food.public", " (public domain).", " (domena publiczna)."),
	("food.odbl", ", under the Open Database License.", ", na licencji Open Database License."),
	("food.mine", "A food you made.", "Produkt dodany przez ciebie."),
	("food.none.title", "No such food", "Nie ma takiego produktu"),
	("food.none", "There's no such food", "Nie ma takiego produktu"),
	("food.none.go", "Search for another", "Poszukaj innego"),
	("facts.caption", "Nutrition facts", "Wartości odżywcze"),
	("facts.nutrient", "Nutrient", "Składnik"),
	("facts.energy", "Energy", "Energia"),
	("facts.carbs", "Carbohydrate", "Węglowodany"),
	("nutrient.fibre", "Fibre", "Błonnik"),
	("nutrient.sugars", "Sugars", "Cukry"),
	("nutrient.sat_fat", "Saturated fat", "Tłuszcze nasycone"),
	("nutrient.sodium", "Sodium", "Sód"),
	# Foods said aloud.
	("voice.heading", "Say what you had", "Powiedz, co było"),
	("voice.about", "Claude finds the foods in your database, or on the web when they aren't there. You check them before anything is added.", "Claude znajdzie produkty w bazie, a jeśli ich tam nie ma, w internecie. Zanim cokolwiek dodasz, możesz to sprawdzić."),
	("voice.about.recipe", "Say what goes into “{name}”, and how much. You check it before anything is added.", "Powiedz, co i ile idzie do przepisu „{name}”. Zanim cokolwiek dodasz, możesz to sprawdzić."),
	("voice.back.recipe", "Back to the recipe", "Wróć do przepisu"),
	("voice.speak", "Speak", "Mów"),
	("voice.stop", "Listening… press when done", "Słucham… naciśnij, gdy skończysz"),
	("voice.said", "What you said, or type it", "Co powiedziano (możesz też wpisać)"),
	("voice.said.hint", "“McDonald's Big Mac meal”, “two eggs and toast”…", "„McDonald's zestaw Big Mac”, „dwa jajka i tost”…"),
	("voice.find", "Find the foods", "Znajdź produkty"),
	("voice.finding", "Looking…", "Szukam…"),
	("voice.wait", "This may take a moment, longer when it has to look on the web.", "To może chwilę potrwać, dłużej, gdy trzeba szukać w internecie."),
	("voice.privacy", "The words go to Anthropic, which makes Claude. Your phone or browser turns the speech into text.", "Słowa trafiają do firmy Anthropic, twórcy Claude. Mowę na tekst zamienia telefon albo przeglądarka."),
	("voice.off", "Voice isn't set up on this server: it has no key for Claude (ANTHROPIC_API_KEY).", "Tryb głosowy nie jest tu włączony: serwer nie ma klucza do Claude (ANTHROPIC_API_KEY)."),
	("voice.unheard.none", "Speech isn't recognised here. Use the microphone on your keyboard, or type.", "Tu nie da się rozpoznać mowy. Użyj mikrofonu na klawiaturze albo wpisz tekst."),
	("voice.unheard.denied", "The microphone is blocked: allow it for this site, or type.", "Mikrofon jest zablokowany: zezwól na niego tej stronie albo wpisz tekst."),
	("voice.unheard.silence", "Nothing was heard. Try again.", "Nic nie było słychać. Spróbuj jeszcze raz."),
	("voice.unheard.failed", "The speech couldn't be turned into text. Try again, or type.", "Nie udało się zamienić mowy na tekst. Spróbuj jeszcze raz albo wpisz tekst."),
	("voice.nothing", "No food found in that. Say it another way, or search for it.", "Nie ma w tym żadnego jedzenia. Powiedz to inaczej albo wyszukaj produkt."),
	("voice.found", "What was found", "Co się znalazło"),
	("voice.new", "New", "Nowy produkt"),
	("voice.source", "source", "źródło"),
	("voice.new.about", "New foods are added to yours, so next time they're in the database.", "Nowe produkty trafią do Twoich, więc następnym razem będą już w bazie."),
	("voice.add.recipe", "Add to the recipe", "Dodaj do przepisu"),
	# A photo.
	("photo.heading", "A photo of your meal", "Zdjęcie posiłku"),
	("photo.about", "Claude looks at it and estimates what's there: how much, and what it has. You check it before anything is added.", "Claude ogląda zdjęcie i szacuje, co na nim jest: ile czego i jakie ma wartości. Zanim cokolwiek dodasz, możesz to sprawdzić."),
	("photo.take", "Take a photo", "Zrób zdjęcie"),
	("photo.pick", "Choose a photo", "Wybierz zdjęcie"),
	("photo.yours", "Your photo", "Twoje zdjęcie"),
	("photo.note", "Anything it can't see?", "Czego na nim nie widać?"),
	("photo.note.hint", "“Fried in butter”, “half is left”…", "„Smażone na maśle”, „została połowa”…"),
	("photo.estimate", "Estimate it", "Oszacuj"),
	("photo.estimating", "Looking at it…", "Oglądam zdjęcie…"),
	("photo.wait", "This may take a moment.", "To może chwilę potrwać."),
	("photo.privacy", "The photo goes to Anthropic, which makes Claude, for the estimate. Plate doesn't keep it.", "Zdjęcie trafia do firmy Anthropic, twórcy Claude, tylko po to, by je oszacować. Plate go nie przechowuje."),
	("photo.off", "Photos aren't set up on this server: it has no key for Claude (ANTHROPIC_API_KEY).", "Zdjęcia nie są tu włączone: serwer nie ma klucza do Claude (ANTHROPIC_API_KEY)."),
	("photo.found", "What's on it", "Co na nim jest"),
	("photo.nothing", "No food seen on this photo. Try another, or search for the food.", "Na tym zdjęciu nie widać jedzenia. Spróbuj innego albo wyszukaj produkt."),
	("photo.grams", "Grams of {name}", "Gramy: {name}"),
	("photo.leave", "Leave out {name}", "Pomiń: {name}"),
	("photo.total", "Together", "Razem"),
	("photo.guess", "It's an estimate from a picture: a scale knows better.", "To szacunek ze zdjęcia: waga wie lepiej."),
	("photo.all_out", "Everything is left out.", "Wszystko pominięto."),
	# Recipes.
	("recipes.none", "No recipes yet. Make one below: name it, then add what goes into it.", "Nie ma jeszcze przepisów. Dodaj pierwszy poniżej: nazwij go, a potem dodaj składniki."),
	("recipes.new", "A new recipe", "Nowy przepis"),
	("recipes.servings", "Servings", "Porcje"),
	("recipes.servings.hint", "How many it makes.", "Ile ich wychodzi."),
	("recipes.make", "Make it", "Utwórz"),
	("recipes.empty", "No ingredients yet", "Bez składników"),
	("recipes.card", "{kcal} a serving · {servings}", "{kcal} w porcji · {servings}"),
	("recipe.in_all", "{servings} · {grams} in all", "{servings} · razem {grams}"),
	("recipe.serving", "A serving", "Porcja"),
	("recipe.a_serving", "a serving", "w porcji"),
	("recipe.log", "Add a serving to the diary", "Dodaj porcję do dziennika"),
	("recipe.ingredients", "Ingredients", "Składniki"),
	("recipe.take_out", "Take out {name}", "Usuń: {name}"),
	("recipe.nothing", "Nothing in it yet: search below for what goes in.", "Jeszcze nic w nim nie ma: poszukaj składników poniżej."),
	("recipe.add", "Add an ingredient", "Dodaj składnik"),
	("recipe.placeholder", "Search: oats, milk, honey…", "Szukaj: płatki, mleko, miód…"),
	("recipe.voice", "Say the ingredients", "Powiedz składniki"),
	("recipe.grams", "Grams of {name}", "Gramy: {name}"),
	("recipe.add.button", "Add", "Dodaj"),
	("recipe.about", "About it", "O przepisie"),
	("recipe.notes", "Notes", "Notatki"),
	("recipe.notes.hint", "How it's made, or where it's from.", "Jak się go robi albo skąd pochodzi."),
	("recipe.delete", "Delete this recipe", "Usuń przepis"),
	("recipe.delete.about", "It goes for good. What you've logged of it stays in the diary.", "Zniknie na stałe. To, co już jest w dzienniku, zostanie."),
	("recipe.delete.sure", "Yes, delete it", "Tak, usuń"),
	("recipe.none.title", "No such recipe", "Nie ma takiego przepisu"),
	("recipe.none", "There's no such recipe", "Nie ma takiego przepisu"),
	("recipe.none.go", "See your recipes", "Zobacz swoje przepisy"),
	# Trends.
	("trends.ranges", "How far back", "Jaki okres"),
	("trends.week", "Week", "Tydzień"),
	("trends.month", "Month", "Miesiąc"),
	("trends.months", "3 months", "3 miesiące"),
	("trends.energy", "Energy each day", "Energia każdego dnia"),
	("trends.target", "Target {kcal} a day · {count} of {range} days logged", "Cel {kcal} dziennie · zapisane dni: {count} z {range}"),
	("trends.chart", "Energy eaten each day, in kcal", "Energia zjedzona każdego dnia, w kcal"),
	("trends.average", "An average day", "Przeciętny dzień"),
	("trends.nothing", "Nothing logged in this time yet.", "W tym czasie nic jeszcze nie zapisano."),
	("trends.of", "of {amount}", "z {amount}"),
	("trends.weight", "Weight", "Waga"),
	("trends.weight.chart", "Weight on the days it was logged, in kg", "Waga w dniach, w których ją zapisano, w kg"),
	("trends.weight.none", "Log your weight a few days, and how it goes shows here.", "Zapisz wagę przez kilka dni, a zobaczysz tu, jak się zmienia."),
	("trends.weight.field", "Weight (kg)", "Waga (kg)"),
	("trends.weigh", "Log it", "Zapisz"),
	("trends.down", "Down {kg} kg since {day}", "{kg} kg mniej od {day}"),
	("trends.up", "Up {kg} kg since {day}", "{kg} kg więcej od {day}"),
	("trends.same", "No change since {day}", "Bez zmian od {day}"),
	# Goals.
	("goals.targets", "Your targets", "Twoje cele"),
	("goals.a_day", "kcal a day", "kcal dziennie"),
	("goals.protein", "protein", "białka"),
	("goals.carbs", "carbs", "węglowodanów"),
	("goals.fat", "fat", "tłuszczu"),
	("goals.sex", "Sex", "Płeć"),
	("goals.born", "Born in", "Rok urodzenia"),
	("goals.born.hint", "The year.", "Cztery cyfry."),
	("goals.height", "Height (cm)", "Wzrost (cm)"),
	("goals.weight", "Weight (kg)", "Waga (kg)"),
	("goals.weight.hint", "Logging a weight on Trends changes it.", "Zmienia ją też waga zapisana w Trendach."),
	("goals.active", "How active you are", "Aktywność"),
	("goals.goal", "Your goal", "Twój cel"),
	("goals.own", "Your own energy target (kcal)", "Własny cel energii (kcal)"),
	("goals.own.hint", "Leave it empty to have it worked out.", "Zostaw puste, a cel się obliczy."),
	("goals.zone", "Time zone", "Strefa czasowa"),
	("goals.zone.hint", "As Europe/Berlin or America/New_York: when your day starts.", "Na przykład Europe/Warsaw: od niej zależy, kiedy zaczyna się dzień."),
	("goals.how", "The energy a day is the Mifflin–St Jeor estimate of the energy you use at rest, times a factor for how active you are, then less or more for your goal; never under 1,200 kcal. Protein, carbs and fat are 25%, 45% and 30% of it. It's an estimate: your weight over a few weeks says how right it is.", "Dzienna energia to oszacowana wzorem Mifflina–St Jeora energia zużywana w spoczynku, pomnożona przez współczynnik aktywności, a potem zmniejszona lub zwiększona zależnie od celu; nigdy mniej niż 1200 kcal. Białko, węglowodany i tłuszcz to 25%, 45% i 30% z niej. To szacunek: czy trafny, powie waga po kilku tygodniach."),
	("goals.language", "Language", "Język"),
	("goals.phone", "Plate on your phone", "Plate na telefonie"),
	("goals.signed_in", "Signed in as {email}", "Zalogowano jako {email}"),
	("goals.sign_out", "Sign out", "Wyloguj się"),
	("sex.female", "Female", "Kobieta"),
	("sex.male", "Male", "Mężczyzna"),
	("sex.unsaid", "Rather not say", "Wolę nie podawać"),
	("activity.sedentary", "Mostly sitting", "Głównie siedzę"),
	("activity.light", "Lightly active (exercise 1–3 days a week)", "Lekka (ćwiczenia 1–3 dni w tygodniu)"),
	("activity.moderate", "Moderately active (3–5 days)", "Umiarkowana (3–5 dni)"),
	("activity.very", "Very active (6–7 days)", "Duża (6–7 dni)"),
	("activity.extra", "Hard training or a physical job", "Ciężkie treningi lub praca fizyczna"),
	("goal.lose", "Lose weight (about 0.5 kg a week)", "Schudnąć (około 0,5 kg tygodniowo)"),
	("goal.lose-slowly", "Lose weight slowly (about 0.25 kg a week)", "Schudnąć powoli (około 0,25 kg tygodniowo)"),
	("goal.keep", "Keep my weight", "Utrzymać wagę"),
	("goal.gain", "Gain weight slowly", "Powoli przytyć"),
	# Signing in.
	("sign_in.about", "Sign in to your food diary.", "Zaloguj się do swojego dziennika jedzenia."),
	("sign_in.with", "Continue with {provider}", "Kontynuuj z {provider}"),
	("sign_in.dev", "Any address (--dev)", "Dowolny adres (--dev)"),
	("sign_in.dev.go", "Sign in at once", "Zaloguj od razu"),
	("sign_in.unverified", "That account has no verified email address. Sign in with another.", "To konto nie ma potwierdzonego adresu e-mail. Użyj innego."),
	("sign_in.late", "That sign-in took too long. Try again.", "Logowanie trwało zbyt długo. Spróbuj ponownie."),
	("sign_in.failed", "Signing in didn't work just now. Try again in a moment.", "Logowanie się nie udało. Spróbuj ponownie za chwilę."),
	# The phone's app.
	("phone.about", "Plate for Android: the same diary, with your phone's own screens and its camera.", "Plate na Androida: ten sam dziennik, na natywnych ekranach telefonu i z jego aparatem."),
	("phone.scan", "Point your phone's camera at the code:", "Skieruj aparat telefonu na kod:"),
	("phone.code", "The address of Plate's Android app, as a QR code", "Adres aplikacji Plate na Androida jako kod QR"),
	("phone.download", "Download for Android", "Pobierz na Androida"),
	("phone.step.open", "Open the downloaded file.", "Otwórz pobrany plik."),
	("phone.step.allow", "Android asks whether your browser may install apps: allow it.", "Android zapyta, czy przeglądarka może instalować aplikacje: zezwól."),
	("phone.step.go", "Press Install, then open Plate.", "Naciśnij Zainstaluj i otwórz Plate."),
	("phone.none", "This server has no Android app beside it yet.", "Na tym serwerze nie ma jeszcze aplikacji na Androida."),
	("phone.this", "You're in it.", "Właśnie z niej korzystasz."),
	("phone.version", "Version {version}", "Wersja {version}"),
	("phone.updates", "It updates itself: a new version comes over the air.", "Aktualizuje się sama: nowa wersja przychodzi przez internet."),
	("phone.check", "Check for a newer version", "Sprawdź, czy jest nowsza wersja"),
	("offer.label", "Plate for Android", "Plate na Androida"),
	("offer.about", "Plate has an Android app", "Plate ma aplikację na Androida"),
	("offer.install", "Install", "Zainstaluj"),
	("offer.later", "Not now", "Nie teraz"),
	("phone.ready", "A newer version is here.", "Jest nowsza wersja."),
	("phone.restart", "Restart", "Uruchom ponownie"),
	("phone.install", "A newer version has to be installed.", "Nowszą wersję trzeba zainstalować."),
	("phone.get", "Download", "Pobierz"),
	# What went wrong.
	("unread.title", "Not just now", "Nie w tej chwili"),
	("unread.heading", "This can't be shown just now", "Nie można tego teraz pokazać"),
	("unread.again", "Try again", "Spróbuj ponownie"),
	("lost.heading", "There's nothing here", "Nic tu nie ma"),
	("lost.about", "No page has this address. It may have been a food or a recipe that's been deleted.", "Pod tym adresem nie ma strony. Być może był tu usunięty produkt lub przepis."),
	("lost.wrong", "Something went wrong", "Coś poszło nie tak"),
	("lost.again", "Check the connection, and try again in a moment.", "Sprawdź połączenie i spróbuj ponownie za chwilę."),
	("lost.back", "Back to today's diary", "Wróć do dzisiejszego dziennika"),
	("problem.unreachable", "The server can't be reached. Check your connection and try again.", "Nie można połączyć się z serwerem. Sprawdź internet i spróbuj ponownie."),
	("problem.gone", "It isn't there any more.", "Już tego nie ma."),
	("problem.too_large", "That's too large to send.", "To jest za duże, żeby je wysłać."),
	("problem.too_many", "Too many tries. Wait a moment, then try again.", "Za dużo prób. Poczekaj chwilę i spróbuj ponownie."),
	("problem.server", "The server couldn't do that. Try again in a moment.", "Serwer nie mógł tego zrobić. Spróbuj ponownie za chwilę."),
	("issue.barcode", "A barcode is 8 to 14 digits", "Kod kreskowy ma od 8 do 14 cyfr"),
	("issue.barcode-unknown", "Open Food Facts doesn't know this barcode. You can make the food yourself.", "Open Food Facts nie zna tego kodu. Możesz dodać produkt samodzielnie."),
	("issue.barcode-unreadable", "Open Food Facts doesn't say enough about it. You can make the food yourself.", "Open Food Facts wie o nim za mało. Możesz dodać produkt samodzielnie."),
	("issue.barcode-unreachable", "Open Food Facts couldn't be asked just now. Try again, or make the food yourself.", "Nie udało się teraz zapytać Open Food Facts. Spróbuj ponownie albo dodaj produkt samodzielnie."),
	("issue.barcode-taken", "Another food has this barcode", "Inny produkt ma już ten kod"),
	("issue.too-much", "Protein, carbohydrate and fat weigh more than the amount they're for", "Białko, węglowodany i tłuszcz ważą razem więcej niż podana ilość"),
	("issue.serving-weight", "Say what the serving weighs", "Podaj, ile waży porcja"),
	("issue.zone", "Not a time zone this server knows: try one like Europe/Berlin", "Serwer nie zna takiej strefy: spróbuj np. Europe/Warsaw"),
	("issue.recipe-used", "Another recipe is made with this one: take it out of there first", "Ten przepis jest składnikiem innego: najpierw go stamtąd usuń"),
	("issue.voice-off", "Voice isn't set up on this server", "Tryb głosowy nie jest włączony na tym serwerze"),
	("issue.voice-none", "Say or type something first", "Najpierw coś powiedz albo wpisz"),
	("issue.voice-long", "That's too much at once: say it in parts", "To za dużo naraz: podziel to na części"),
	("issue.voice-failed", "Claude couldn't work it out just now. Try again in a moment.", "Claude nie mógł teraz tego rozpoznać. Spróbuj ponownie za chwilę."),
	("issue.voice-items", "These can't be added: say it again", "Tego nie można dodać: powiedz to jeszcze raz"),
	("issue.photo-none", "Take a photo first, or choose one", "Najpierw zrób zdjęcie albo je wybierz"),
	("issue.photo-kind", "That isn't a photo it can read: a JPEG, PNG, WebP or GIF", "Tego zdjęcia nie da się odczytać: wyślij JPEG, PNG, WebP lub GIF"),
	("issue.photo-large", "That photo is too large: 5 MB at most", "To zdjęcie jest za duże: najwyżej 5 MB"),
	("issue.photo-off", "Photos aren't set up on this server", "Zdjęcia nie są włączone na tym serwerze"),
	("issue.photo-failed", "Claude couldn't estimate it just now. Try again in a moment.", "Claude nie mógł teraz oszacować zdjęcia. Spróbuj ponownie za chwilę."),
	("issue.photo-items", "This estimate can't be added: make another", "Tego oszacowania nie można dodać: zrób nowe"),
]

# Every key in both languages, every message readable, no key twice.
expect Catalog.new("en", [{ locale: "en", messages: in_english }, { locale: "pl", messages: in_polish }]).problems() == []
expect words.all(|(key, _, _)| words.count_if(|(other, _, _)| other == key) == 1)

broccoli : List(Plate.Portion)
broccoli = [{ label: "1 cup, chopped", grams: 76.0 }, { label: "1 stalk", grams: 151.0 }]

expect I18n.amount(I18n.english, 1.0, "0", broccoli) == "1 cup, chopped"
expect I18n.amount(I18n.english, 2.0, "1", broccoli) == "2 × 1 stalk"
expect I18n.amount(I18n.english, 0.5, "1", broccoli) == "0.5 × 1 stalk"
expect I18n.amount(I18n.polish, 0.5, "1", broccoli) == "0,5 × 1 stalk"
expect I18n.amount(I18n.english, 150.0, "g", broccoli) == "150 g"
expect I18n.amount(I18n.english, 12.5, "g", broccoli) == "12.5 g"
expect I18n.amount(I18n.polish, 12.5, "g", broccoli) == "12,5 g"

expect I18n.whole(I18n.english, 2150.4) == "2,150"
expect I18n.whole(I18n.english, 999.5) == "1,000"
expect I18n.whole(I18n.english, 1234567.0) == "1,234,567"
expect I18n.whole(I18n.english, -1500.0) == "-1,500"
expect I18n.whole(I18n.english, 0.0) == "0"
expect I18n.whole(I18n.polish, 2150.4) == "2150"
expect I18n.grams(I18n.english, 0.44) == "0.4 g"
expect I18n.grams(I18n.polish, 0.44) == "0,4 g"
expect I18n.grams(I18n.english, 12.6) == "13 g"
expect I18n.left(I18n.english, 1240.0, 2100.0) == "860 kcal left"
expect I18n.left(I18n.english, 2220.0, 2100.0) == "120 kcal over"
expect I18n.left(I18n.english, 2100.2, 2100.0) == "Right on target"
expect I18n.left(I18n.polish, 1240.0, 2100.0) == "Zostało 860 kcal"

expect I18n.day(I18n.english, "2026-11-22", "2026-11-22") == "Today"
expect I18n.day(I18n.english, "2026-11-21", "2026-11-22") == "Yesterday"
expect I18n.day(I18n.english, "2026-11-23", "2026-11-22") == "Tomorrow"
expect I18n.day(I18n.english, "2026-11-20", "2026-11-22") == "Fri, Nov 20"
expect I18n.day(I18n.english, "2025-03-03", "2026-11-22") == "Mar 3, 2025"
expect I18n.day(I18n.polish, "2026-11-22", "2026-11-22") == "Dziś"
expect I18n.short_day(I18n.polish, "2026-11-20") == "20 lis"
expect I18n.day_at(I18n.english, 20777.0) == "Nov 20"

expect I18n.servings(I18n.polish, 1) == "1 porcja" and I18n.servings(I18n.polish, 3) == "3 porcje" and I18n.servings(I18n.polish, 12) == "12 porcji"
expect I18n.issue(I18n.polish, { field: "name", code: Required, message: "Fill this in" }) == "Wypełnij to pole"
expect I18n.issue(I18n.polish, { field: "barcode", code: I18n.custom("barcode"), message: "" }) == "Kod kreskowy ma od 8 do 14 cyfr"
expect I18n.of_request({ headers: [{ name: "accept-language", value: "pl-PL,pl;q=0.9,en;q=0.5" }] }).tag() == "pl"
expect I18n.of_request({ headers: [{ name: "accept-language", value: "pl" }, { name: "cookie", value: "locale=en" }] }).tag() == "en"
expect I18n.of_request({ headers: [] }).tag() == "en"
