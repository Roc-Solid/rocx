import time.Date
import intl.Intl
import intl.Locales
import intl.Catalog

## The journal's two languages, and its words in each. A page's language is the first part of its
## path (`/en/…`, `/pl/…`). `I18n.intl(lang)` writes dates, numbers, plurals and the interface's
## words in it, with packages/intl. It is plain Roc, so the server's pages and the browser's
## islands (the search, the reactions) write the same text.
I18n := [].{

	## The languages the journal is written in. Paths, file names, `<html lang>` and the JSON API
	## write each as its tag (`I18n.tag`), and `I18n.from_tag` reads one back where it arrives.
	Lang : [En, Pl]

	## The languages' rules, the default first. Only these are compiled in.
	supported : List(Locales.Data)
	supported = [Locales.en, Locales.pl]

	## Every language, the default first.
	langs : List(I18n.Lang)
	langs = [En, Pl]

	## Where a reader goes whose browser asks for neither language.
	default : I18n.Lang
	default = En

	## A language's tag, as paths, file names and `hreflang` write it.
	tag : I18n.Lang -> Str
	tag = |lang|
		match lang {
			En => "en"
			Pl => "pl"
		}

	## The language a tag names (a path's first part, `?lang=`), or `Unknown` for one the journal
	## isn't written in.
	from_tag : Str -> Try(I18n.Lang, [Unknown])
	from_tag = |text|
		match text {
			"en" => Ok(En)
			"pl" => Ok(Pl)
			_ => Err(Unknown)
		}

	## The language a tag names, or the default for one the journal isn't written in.
	of_tag : Str -> I18n.Lang
	of_tag = |text| I18n.from_tag(text) ?? I18n.default

	## The language a path is in: its first part, when that is one of the journal's, else the
	## default. The layout and the error page read it from the address.
	of_path : Str -> I18n.Lang
	of_path = |path| I18n.of_tag(path.drop_prefix("/").split_on("/").first() ?? "")

	## A language's name in itself, as the switcher shows it.
	name : I18n.Lang -> Str
	name = |lang|
		match lang {
			En => "English"
			Pl => "Polski"
		}

	## The journal's other languages than `lang`.
	others : I18n.Lang -> List(I18n.Lang)
	others = |lang| I18n.langs.drop_if(|other| other == lang)

	## How `lang` writes things, with the journal's words.
	intl : I18n.Lang -> Intl
	intl = |lang| Intl.for_tag(I18n.supported, I18n.tag(lang)).with_catalog(I18n.catalog)

	## A day written `2026-02-08`, as `lang` writes it: "February 8, 2026", "8 lutego 2026".
	day : I18n.Lang, Str -> Str
	day = |lang, iso|
		match Date.from_iso_str(iso) {
			Ok(date) => I18n.intl(lang).day(date, Long)
			Err(_) => iso
		}

	## How long a post takes to read: "5 min read", "5 minut czytania".
	reading : I18n.Lang, U64 -> Str
	reading = |lang, minutes| I18n.intl(lang).t("post.minutes", [("count", Int(minutes.to_i64_wrap()))])

	## `key`'s words in `lang`, with no arguments.
	t : I18n.Lang, Str -> Str
	t = |lang, key| I18n.intl(lang).t(key, [])

	## The interface's words: one set for each language, the default's first. A key missing from
	## Polish would show the English (`Catalog.problems` says which; an expect below keeps it
	## empty). Plurals follow each language's rules: Polish has one, few and many.
	catalog : Catalog
	catalog = Catalog.new(
		"en",
		[
			(
				"en",
				[
					("site.tagline", "Notes on making things slowly"),
					("site.description", "A small journal about bread, bicycles, notebooks, tides and other slow things, in English and Polish."),
					("nav.label", "Main"),
					("nav.latest", "Latest"),
					("nav.tags", "Tags"),
					("nav.search", "Search"),
					("nav.search_label", "Search the journal"),
					("nav.language", "Language"),
					("skip", "Skip to the content"),
					("index.title", "Latest writing"),
					("index.page", "Page {page} of {pages}"),
					("index.numbered", "Page {page}"),
					("pager.label", "Pages"),
					("pager.newer", "Newer posts"),
					("pager.older", "Older posts"),
					("post.minutes", "{count, plural, one {# min read} other {# min read}}"),
					("post.words", "{count, plural, one {# word} other {# words}}"),
					("post.contents", "Contents"),
					("post.notes", "Notes"),
					("post.back", "Back to the text"),
					("post.newer", "Newer"),
					("post.older", "Older"),
					("post.around", "More from the journal"),
					("post.tags", "Tags"),
					("post.read_here", "Read it in English"),
					("posts.count", "{count, plural, one {# post} other {# posts}}"),
					("tags.title", "Tags"),
					("tags.lead", "Every subject the journal has written about, with how often."),
					("tag.title", "Posts tagged “{tag}”"),
					("author.title", "Writing by {name}"),
					("search.title", "Search"),
					("search.label", "Search titles and tags"),
					("search.button", "Search"),
					("search.all", "{count, plural, one {# post in the journal} other {All # posts in the journal}}"),
					("search.found", "{count, plural, =0 {Nothing matches “{query}”.} one {# post matches “{query}”.} other {# posts match “{query}”.}}"),
					("react.label", "Reactions"),
					("react.lead", "Did this one land?"),
					("react.clap", "Applause"),
					("react.heart", "Love it"),
					("react.idea", "Made me think"),
					("react.smile", "Made me smile"),
					("react.slow", "Easy there: try again in a minute."),
					("react.failed", "That didn't go through: {why}"),
					("react.dismiss", "Dismiss"),
					("notfound.title", "Nothing here"),
					("notfound.text", "There is no page at this address. It may have moved, or it was never written."),
					("notfound.home", "Back to the latest writing"),
					("failed.title", "Something went wrong"),
					("failed.text", "This page couldn't be shown. Try again in a moment."),
					("footer.about", "A small publication about making things slowly, written in English and Polish."),
					("footer.feed", "Atom feed"),
					("footer.api", "JSON API"),
					("footer.made", "Made with Roc Solid"),
				],
			),
			(
				"pl",
				[
					("site.tagline", "Notatki o robieniu rzeczy powoli"),
					("site.description", "Mały dziennik o chlebie, rowerach, notesach, pływach i innych powolnych sprawach, po angielsku i po polsku."),
					("nav.label", "Główna"),
					("nav.latest", "Najnowsze"),
					("nav.tags", "Tagi"),
					("nav.search", "Szukaj"),
					("nav.search_label", "Szukaj w dzienniku"),
					("nav.language", "Język"),
					("skip", "Przejdź do treści"),
					("index.title", "Najnowsze teksty"),
					("index.page", "Strona {page} z {pages}"),
					("index.numbered", "Strona {page}"),
					("pager.label", "Strony"),
					("pager.newer", "Nowsze wpisy"),
					("pager.older", "Starsze wpisy"),
					("post.minutes", "{count, plural, one {# minuta czytania} few {# minuty czytania} many {# minut czytania} other {# minuty czytania}}"),
					("post.words", "{count, plural, one {# słowo} few {# słowa} many {# słów} other {# słowa}}"),
					("post.contents", "Spis treści"),
					("post.notes", "Przypisy"),
					("post.back", "Wróć do tekstu"),
					("post.newer", "Nowszy"),
					("post.older", "Starszy"),
					("post.around", "Więcej z dziennika"),
					("post.tags", "Tagi"),
					("post.read_here", "Czytaj po polsku"),
					("posts.count", "{count, plural, one {# wpis} few {# wpisy} many {# wpisów} other {# wpisu}}"),
					("tags.title", "Tagi"),
					("tags.lead", "Wszystkie tematy, o których pisaliśmy, i jak często."),
					("tag.title", "Wpisy z tagiem „{tag}”"),
					("author.title", "Teksty: {name}"),
					("search.title", "Szukaj"),
					("search.label", "Szukaj w tytułach i tagach"),
					("search.button", "Szukaj"),
					("search.all", "{count, plural, one {# wpis w dzienniku} few {Wszystkie # wpisy w dzienniku} many {Wszystkie # wpisów w dzienniku} other {Wszystkie # wpisu w dzienniku}}"),
					("search.found", "{count, plural, =0 {Nic nie pasuje do „{query}”.} one {# wpis pasuje do „{query}”.} few {# wpisy pasują do „{query}”.} many {# wpisów pasuje do „{query}”.} other {# wpisu pasuje do „{query}”.}}"),
					("react.label", "Reakcje"),
					("react.lead", "Jak się czytało?"),
					("react.clap", "Brawa"),
					("react.heart", "Uwielbiam"),
					("react.idea", "Daje do myślenia"),
					("react.smile", "Rozbawiło mnie"),
					("react.slow", "Spokojnie: spróbuj za minutę."),
					("react.failed", "Nie udało się: {why}"),
					("react.dismiss", "Zamknij"),
					("notfound.title", "Nic tu nie ma"),
					("notfound.text", "Pod tym adresem nie ma strony. Może się przeniosła, a może nigdy jej nie napisano."),
					("notfound.home", "Wróć do najnowszych tekstów"),
					("failed.title", "Coś poszło nie tak"),
					("failed.text", "Nie udało się pokazać tej strony. Spróbuj za chwilę."),
					("footer.about", "Mały dziennik o robieniu rzeczy powoli, pisany po angielsku i po polsku."),
					("footer.feed", "Kanał Atom"),
					("footer.api", "API JSON"),
					("footer.made", "Zrobione w Roc Solid"),
				],
			),
		],
	)
}

read_in : I18n.Lang, U64 -> Str
read_in = |lang, count| I18n.reading(lang, count)

expect Catalog.problems(I18n.catalog) == []
expect I18n.of_path("/pl/posts/slow-bread") == Pl
expect I18n.of_path("/de/posts/slow-bread") == En
expect I18n.of_path("/") == En
expect I18n.langs.all(|lang| I18n.from_tag(I18n.tag(lang)) == Ok(lang))
expect I18n.from_tag("de") == Err(Unknown) and I18n.from_tag("EN") == Err(Unknown)

# "5 min read" and its translation: Polish says 1 minuta, 2 minuty, 5 minut, 22 minuty.
expect read_in(En, 1) == "1 min read"
expect read_in(En, 5) == "5 min read"
expect read_in(Pl, 1) == "1 minuta czytania"
expect read_in(Pl, 3) == "3 minuty czytania"
expect read_in(Pl, 5) == "5 minut czytania"
expect read_in(Pl, 22) == "22 minuty czytania"
expect I18n.day(En, "2026-02-08") == "February 8, 2026"
expect I18n.day(Pl, "2026-02-08") == "8 lutego 2026"
expect I18n.intl(Pl).t("posts.count", [("count", Int(12))]) == "12 wpisów"
expect I18n.intl(En).t("search.found", [("count", Int(0)), ("query", Text("kite"))]) == "Nothing matches “kite”."
