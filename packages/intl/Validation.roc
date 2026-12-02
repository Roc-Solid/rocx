import Catalog
import Intl
import Locales

## Words for what can be wrong with a form's fields, in every starter locale, keyed
## `validation.<key>` by packages/forms' keys (`Issues.key(code)`), in its voice: short, second
## person ("Use at least 3 characters"). `intl.issue(key, params)` says one, given forms'
## `Issues.params(code)`; `intl.error({ code, args })` takes the arguments as `Message.Arg`s. Merge
## the app's own catalog over it to change any of them, or add keys of its own:
##
##     catalog = Catalog.merge(Validation.catalog, Words.catalog)
##     intl.issue(Issues.key(code), Issues.params(code))       # "Wpisz co najmniej 3 znaki"
##
## | Key | Arguments |
## |---|---|
## | `required`, `unchecked` | |
## | `too_short`, `too_long` | `min`, `max`: a count of characters |
## | `no_match`, `not_email`, `not_url`, `not_date`, `not_one_of`, `not_integer`, `not_number` | |
## | `too_small`, `too_large` | `min`, `max`: a number |
## | `not_step` | `below`, `above`: the nearest numbers allowed |
## | `too_early`, `too_late` | `min`, `max`: a day (`2026-01-31`), written as the locale writes dates |
## | `too_few`, `too_many` | `min`, `max`: a count of items |
## | `not_same` | |
Validation := [].{

	catalog : Catalog
	catalog = Catalog.new(
		"en",
		[
			{
				locale: "en",
				messages: [
					{ name: "validation.required", value: "Fill this in" },
					{ name: "validation.unchecked", value: "Tick this box to go on" },
					{ name: "validation.too_short", value: "Use at least {min, plural, one {# character} other {# characters}}" },
					{ name: "validation.too_long", value: "Use {max, plural, one {# character} other {# characters}} or fewer" },
					{ name: "validation.no_match", value: "Use the format asked for" },
					{ name: "validation.not_email", value: "Enter an email address, like name@example.com" },
					{ name: "validation.not_url", value: "Enter a web address, like https://example.com" },
					{ name: "validation.not_date", value: "Enter a date, like 2026-01-31" },
					{ name: "validation.not_one_of", value: "Choose one of the options" },
					{ name: "validation.not_integer", value: "Enter a whole number" },
					{ name: "validation.not_number", value: "Enter a number" },
					{ name: "validation.too_small", value: "Enter {min, number} or more" },
					{ name: "validation.too_large", value: "Enter {max, number} or less" },
					{ name: "validation.not_step", value: "Enter {below, number} or {above, number}, the nearest allowed" },
					{ name: "validation.too_early", value: "Enter {min, date, medium} or later" },
					{ name: "validation.too_late", value: "Enter {max, date, medium} or earlier" },
					{ name: "validation.too_few", value: "Choose at least {min, number}" },
					{ name: "validation.too_many", value: "Choose {max, number} or fewer" },
					{ name: "validation.not_same", value: "These don't match" },
				],
			},
			{
				locale: "de",
				messages: [
					{ name: "validation.required", value: "Bitte ausfüllen" },
					{ name: "validation.unchecked", value: "Kreuzen Sie dieses Feld an, um fortzufahren" },
					{ name: "validation.too_short", value: "Verwenden Sie mindestens {min, plural, one {# Zeichen} other {# Zeichen}}" },
					{ name: "validation.too_long", value: "Verwenden Sie höchstens {max, plural, one {# Zeichen} other {# Zeichen}}" },
					{ name: "validation.no_match", value: "Verwenden Sie das verlangte Format" },
					{ name: "validation.not_email", value: "Geben Sie eine E-Mail-Adresse ein, z. B. name@example.com" },
					{ name: "validation.not_url", value: "Geben Sie eine Webadresse ein, z. B. https://example.com" },
					{ name: "validation.not_date", value: "Geben Sie ein Datum ein, z. B. 2026-01-31" },
					{ name: "validation.not_one_of", value: "Wählen Sie eine der Optionen" },
					{ name: "validation.not_integer", value: "Geben Sie eine ganze Zahl ein" },
					{ name: "validation.not_number", value: "Geben Sie eine Zahl ein" },
					{ name: "validation.too_small", value: "Geben Sie {min, number} oder mehr ein" },
					{ name: "validation.too_large", value: "Geben Sie {max, number} oder weniger ein" },
					{ name: "validation.not_step", value: "Geben Sie {below, number} oder {above, number} ein, die nächsten erlaubten Werte" },
					{ name: "validation.too_early", value: "Geben Sie {min, date, medium} oder später ein" },
					{ name: "validation.too_late", value: "Geben Sie {max, date, medium} oder früher ein" },
					{ name: "validation.too_few", value: "Wählen Sie mindestens {min, number}" },
					{ name: "validation.too_many", value: "Wählen Sie höchstens {max, number}" },
					{ name: "validation.not_same", value: "Die Eingaben stimmen nicht überein" },
				],
			},
			{
				locale: "fr",
				messages: [
					{ name: "validation.required", value: "Remplissez ce champ" },
					{ name: "validation.unchecked", value: "Cochez cette case pour continuer" },
					{ name: "validation.too_short", value: "Utilisez au moins {min, plural, one {# caractère} other {# caractères}}" },
					{ name: "validation.too_long", value: "Utilisez au plus {max, plural, one {# caractère} other {# caractères}}" },
					{ name: "validation.no_match", value: "Utilisez le format demandé" },
					{ name: "validation.not_email", value: "Saisissez une adresse e-mail, par exemple name@example.com" },
					{ name: "validation.not_url", value: "Saisissez une adresse web, par exemple https://example.com" },
					{ name: "validation.not_date", value: "Saisissez une date, par exemple 2026-01-31" },
					{ name: "validation.not_one_of", value: "Choisissez l'une des options" },
					{ name: "validation.not_integer", value: "Saisissez un nombre entier" },
					{ name: "validation.not_number", value: "Saisissez un nombre" },
					{ name: "validation.too_small", value: "Saisissez {min, number} ou plus" },
					{ name: "validation.too_large", value: "Saisissez {max, number} ou moins" },
					{ name: "validation.not_step", value: "Saisissez {below, number} ou {above, number}, les valeurs autorisées les plus proches" },
					{ name: "validation.too_early", value: "Saisissez le {min, date, medium} ou une date ultérieure" },
					{ name: "validation.too_late", value: "Saisissez le {max, date, medium} ou une date antérieure" },
					{ name: "validation.too_few", value: "Choisissez-en au moins {min, number}" },
					{ name: "validation.too_many", value: "Choisissez-en {max, number} au plus" },
					{ name: "validation.not_same", value: "Les valeurs ne correspondent pas" },
				],
			},
			{
				locale: "es",
				messages: [
					{ name: "validation.required", value: "Rellena este campo" },
					{ name: "validation.unchecked", value: "Marca esta casilla para continuar" },
					{ name: "validation.too_short", value: "Usa al menos {min, plural, one {# carácter} other {# caracteres}}" },
					{ name: "validation.too_long", value: "Usa como máximo {max, plural, one {# carácter} other {# caracteres}}" },
					{ name: "validation.no_match", value: "Usa el formato indicado" },
					{ name: "validation.not_email", value: "Introduce una dirección de correo, como name@example.com" },
					{ name: "validation.not_url", value: "Introduce una dirección web, como https://example.com" },
					{ name: "validation.not_date", value: "Introduce una fecha, como 2026-01-31" },
					{ name: "validation.not_one_of", value: "Elige una de las opciones" },
					{ name: "validation.not_integer", value: "Introduce un número entero" },
					{ name: "validation.not_number", value: "Introduce un número" },
					{ name: "validation.too_small", value: "Introduce {min, number} o más" },
					{ name: "validation.too_large", value: "Introduce {max, number} o menos" },
					{ name: "validation.not_step", value: "Introduce {below, number} o {above, number}, los valores permitidos más cercanos" },
					{ name: "validation.too_early", value: "Introduce el {min, date, medium} o una fecha posterior" },
					{ name: "validation.too_late", value: "Introduce el {max, date, medium} o una fecha anterior" },
					{ name: "validation.too_few", value: "Elige al menos {min, number}" },
					{ name: "validation.too_many", value: "Elige como máximo {max, number}" },
					{ name: "validation.not_same", value: "Los valores no coinciden" },
				],
			},
			{
				locale: "pl",
				messages: [
					{ name: "validation.required", value: "Wypełnij to pole" },
					{ name: "validation.unchecked", value: "Zaznacz to pole, aby przejść dalej" },
					{ name: "validation.too_short", value: "Wpisz co najmniej {min, plural, one {# znak} few {# znaki} many {# znaków} other {# znaku}}" },
					{ name: "validation.too_long", value: "Wpisz najwyżej {max, plural, one {# znak} few {# znaki} many {# znaków} other {# znaku}}" },
					{ name: "validation.no_match", value: "Użyj wymaganego formatu" },
					{ name: "validation.not_email", value: "Wpisz adres e-mail, np. name@example.com" },
					{ name: "validation.not_url", value: "Wpisz adres strony, np. https://example.com" },
					{ name: "validation.not_date", value: "Wpisz datę, np. 2026-01-31" },
					{ name: "validation.not_one_of", value: "Wybierz jedną z opcji" },
					{ name: "validation.not_integer", value: "Wpisz liczbę całkowitą" },
					{ name: "validation.not_number", value: "Wpisz liczbę" },
					{ name: "validation.too_small", value: "Wpisz {min, number} lub więcej" },
					{ name: "validation.too_large", value: "Wpisz {max, number} lub mniej" },
					{ name: "validation.not_step", value: "Wpisz {below, number} lub {above, number}, najbliższe dozwolone wartości" },
					{ name: "validation.too_early", value: "Wpisz {min, date, medium} lub późniejszą datę" },
					{ name: "validation.too_late", value: "Wpisz {max, date, medium} lub wcześniejszą datę" },
					{ name: "validation.too_few", value: "Wybierz co najmniej {min, number}" },
					{ name: "validation.too_many", value: "Wybierz najwyżej {max, number}" },
					{ name: "validation.not_same", value: "Wartości się nie zgadzają" },
				],
			},
			{
				locale: "cs",
				messages: [
					{ name: "validation.required", value: "Vyplňte toto pole" },
					{ name: "validation.unchecked", value: "Zaškrtněte toto políčko, abyste mohli pokračovat" },
					{ name: "validation.too_short", value: "Zadejte alespoň {min, plural, one {# znak} few {# znaky} many {# znaku} other {# znaků}}" },
					{ name: "validation.too_long", value: "Zadejte nejvýše {max, plural, one {# znak} few {# znaky} many {# znaku} other {# znaků}}" },
					{ name: "validation.no_match", value: "Použijte požadovaný formát" },
					{ name: "validation.not_email", value: "Zadejte e-mailovou adresu, např. name@example.com" },
					{ name: "validation.not_url", value: "Zadejte webovou adresu, např. https://example.com" },
					{ name: "validation.not_date", value: "Zadejte datum, např. 2026-01-31" },
					{ name: "validation.not_one_of", value: "Vyberte jednu z možností" },
					{ name: "validation.not_integer", value: "Zadejte celé číslo" },
					{ name: "validation.not_number", value: "Zadejte číslo" },
					{ name: "validation.too_small", value: "Zadejte {min, number} nebo více" },
					{ name: "validation.too_large", value: "Zadejte {max, number} nebo méně" },
					{ name: "validation.not_step", value: "Zadejte {below, number} nebo {above, number}, nejbližší povolené hodnoty" },
					{ name: "validation.too_early", value: "Zadejte {min, date, medium} nebo pozdější datum" },
					{ name: "validation.too_late", value: "Zadejte {max, date, medium} nebo dřívější datum" },
					{ name: "validation.too_few", value: "Vyberte alespoň {min, number}" },
					{ name: "validation.too_many", value: "Vyberte nejvýše {max, number}" },
					{ name: "validation.not_same", value: "Hodnoty se neshodují" },
				],
			},
			{
				locale: "ru",
				messages: [
					{ name: "validation.required", value: "Заполните это поле" },
					{ name: "validation.unchecked", value: "Отметьте этот флажок, чтобы продолжить" },
					{ name: "validation.too_short", value: "Введите не менее {min, plural, one {# символа} few {# символов} many {# символов} other {# символа}}" },
					{ name: "validation.too_long", value: "Введите не более {max, plural, one {# символа} few {# символов} many {# символов} other {# символа}}" },
					{ name: "validation.no_match", value: "Используйте требуемый формат" },
					{ name: "validation.not_email", value: "Введите адрес электронной почты, например name@example.com" },
					{ name: "validation.not_url", value: "Введите веб-адрес, например https://example.com" },
					{ name: "validation.not_date", value: "Введите дату, например 2026-01-31" },
					{ name: "validation.not_one_of", value: "Выберите один из вариантов" },
					{ name: "validation.not_integer", value: "Введите целое число" },
					{ name: "validation.not_number", value: "Введите число" },
					{ name: "validation.too_small", value: "Введите {min, number} или больше" },
					{ name: "validation.too_large", value: "Введите {max, number} или меньше" },
					{ name: "validation.not_step", value: "Введите {below, number} или {above, number} — ближайшие допустимые значения" },
					{ name: "validation.too_early", value: "Введите {min, date, medium} или более позднюю дату" },
					{ name: "validation.too_late", value: "Введите {max, date, medium} или более раннюю дату" },
					{ name: "validation.too_few", value: "Выберите не менее {min, number}" },
					{ name: "validation.too_many", value: "Выберите не более {max, number}" },
					{ name: "validation.not_same", value: "Значения не совпадают" },
				],
			},
			{
				locale: "ar",
				messages: [
					{ name: "validation.required", value: "املأ هذا الحقل" },
					{ name: "validation.unchecked", value: "حدد هذا المربع للمتابعة" },
					{ name: "validation.too_short", value: "استخدم {min, plural, zero {# حرف} one {حرفًا واحدًا} two {حرفين} few {# أحرف} many {# حرفًا} other {# حرف}} على الأقل" },
					{ name: "validation.too_long", value: "استخدم {max, plural, zero {# حرف} one {حرفًا واحدًا} two {حرفين} few {# أحرف} many {# حرفًا} other {# حرف}} على الأكثر" },
					{ name: "validation.no_match", value: "استخدم التنسيق المطلوب" },
					{ name: "validation.not_email", value: "أدخل عنوان بريد إلكتروني، مثل name@example.com" },
					{ name: "validation.not_url", value: "أدخل عنوان ويب، مثل https://example.com" },
					{ name: "validation.not_date", value: "أدخل تاريخًا، مثل 2026-01-31" },
					{ name: "validation.not_one_of", value: "اختر أحد الخيارات" },
					{ name: "validation.not_integer", value: "أدخل عددًا صحيحًا" },
					{ name: "validation.not_number", value: "أدخل رقمًا" },
					{ name: "validation.too_small", value: "أدخل {min, number} أو أكثر" },
					{ name: "validation.too_large", value: "أدخل {max, number} أو أقل" },
					{ name: "validation.not_step", value: "أدخل {below, number} أو {above, number}، وهما أقرب قيمتين مسموح بهما" },
					{ name: "validation.too_early", value: "أدخل {min, date, medium} أو تاريخًا لاحقًا" },
					{ name: "validation.too_late", value: "أدخل {max, date, medium} أو تاريخًا سابقًا" },
					{ name: "validation.too_few", value: "اختر {min, number} على الأقل" },
					{ name: "validation.too_many", value: "اختر {max, number} على الأكثر" },
					{ name: "validation.not_same", value: "القيمتان غير متطابقتين" },
				],
			},
			{
				locale: "ja",
				messages: [
					{ name: "validation.required", value: "入力してください" },
					{ name: "validation.unchecked", value: "続行するにはこのボックスをオンにしてください" },
					{ name: "validation.too_short", value: "{min}文字以上で入力してください" },
					{ name: "validation.too_long", value: "{max}文字以内で入力してください" },
					{ name: "validation.no_match", value: "指定された形式で入力してください" },
					{ name: "validation.not_email", value: "メールアドレスを入力してください（例：name@example.com）" },
					{ name: "validation.not_url", value: "ウェブアドレスを入力してください（例：https://example.com）" },
					{ name: "validation.not_date", value: "日付を入力してください（例：2026-01-31）" },
					{ name: "validation.not_one_of", value: "選択肢から選んでください" },
					{ name: "validation.not_integer", value: "整数を入力してください" },
					{ name: "validation.not_number", value: "数値を入力してください" },
					{ name: "validation.too_small", value: "{min, number}以上の値を入力してください" },
					{ name: "validation.too_large", value: "{max, number}以下の値を入力してください" },
					{ name: "validation.not_step", value: "{below, number}または{above, number}（最も近い許容値）を入力してください" },
					{ name: "validation.too_early", value: "{min, date, medium}以降の日付を入力してください" },
					{ name: "validation.too_late", value: "{max, date, medium}以前の日付を入力してください" },
					{ name: "validation.too_few", value: "{min, number}個以上選んでください" },
					{ name: "validation.too_many", value: "{max, number}個以下で選んでください" },
					{ name: "validation.not_same", value: "入力内容が一致しません" },
				],
			},
		],
	)
}

expect Catalog.problems(Validation.catalog) == []
expect Catalog.locales(Validation.catalog).map(|locale| locale.tag()) == ["en", "de", "fr", "es", "pl", "cs", "ru", "ar", "ja"]
expect Catalog.keys(Validation.catalog, "en").len() == 19

say : Locales.Data, Str, List({ name : Str, value : Str }) -> Str
say = |data, key, params| Intl.new(data).with_catalog(Validation.catalog).issue(key, params)

expect say(Locales.en, "too_short", [{ name: "min", value: "1" }]) == "Use at least 1 character"
expect say(Locales.en, "too_long", [{ name: "max", value: "280" }]) == "Use 280 characters or fewer"
expect say(Locales.en, "too_small", [{ name: "min", value: "1500.5" }]) == "Enter 1,500.5 or more"
expect say(Locales.en, "not_same", []) == "These don't match"
expect say(Locales.en_gb, "required", []) == "Fill this in"
expect say(Locales.en, "too_early", [{ name: "min", value: "2026-01-01" }]) == "Enter Jan 1, 2026 or later"
expect say(Locales.pl, "too_short", [{ name: "min", value: "3" }]) == "Wpisz co najmniej 3 znaki"
expect say(Locales.pl, "too_short", [{ name: "min", value: "5" }]) == "Wpisz co najmniej 5 znaków"
expect say(Locales.pl, "too_short", [{ name: "min", value: "22" }]) == "Wpisz co najmniej 22 znaki"
expect say(Locales.pl, "too_late", [{ name: "max", value: "2026-12-31" }]) == "Wpisz 31 gru 2026 lub wcześniejszą datę"
expect say(Locales.ru, "too_short", [{ name: "min", value: "21" }]) == "Введите не менее 21 символа"
expect say(Locales.ru, "too_short", [{ name: "min", value: "8" }]) == "Введите не менее 8 символов"
expect say(Locales.cs, "too_long", [{ name: "max", value: "4" }]) == "Zadejte nejvýše 4 znaky"
expect say(Locales.ar, "too_short", [{ name: "min", value: "2" }]) == "استخدم حرفين على الأقل"
expect say(Locales.ar, "too_short", [{ name: "min", value: "11" }]) == "استخدم 11 حرفًا على الأقل"
expect say(Locales.de, "not_step", [{ name: "below", value: "1000" }, { name: "above", value: "1500" }]) == "Geben Sie 1.000 oder 1.500 ein, die nächsten erlaubten Werte"
expect say(Locales.fr, "too_many", [{ name: "max", value: "3" }]) == "Choisissez-en 3 au plus"
expect say(Locales.ja, "too_short", [{ name: "min", value: "8" }]) == "8文字以上で入力してください"
expect say(Locales.ja, "too_early", [{ name: "min", value: "2026-01-05" }]) == "2026/01/05以降の日付を入力してください"
expect Intl.new(Locales.de).with_catalog(Validation.catalog).error({ code: "too_large", args: [{ name: "max", value: Num(1500.5) }] }) == "Geben Sie 1.500,5 oder weniger ein"
expect {
	own = Catalog.new("en", [{ locale: "en", messages: [{ name: "validation.required", value: "Please fill this in" }, { name: "validation.not_postcode", value: "Enter a postcode" }] }])
	intl = Intl.new(Locales.en).with_catalog(Catalog.merge(Validation.catalog, own))
	intl.issue("required", []) == "Please fill this in" and intl.issue("not_postcode", []) == "Enter a postcode" and intl.issue("not_url", []) == "Enter a web address, like https://example.com"
}
