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
	reading = |lang, minutes| I18n.intl(lang).t("post.minutes", [{ name: "count", value: Int(minutes.to_i64_wrap()) }])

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
			{
				locale: "en",
				messages: [
					{ name: "site.tagline", value: "Notes on making things slowly" },
					{ name: "site.description", value: "A small journal about bread, bicycles, notebooks, tides and other slow things, in English and Polish." },
					{ name: "nav.label", value: "Main" },
					{ name: "nav.latest", value: "Latest" },
					{ name: "nav.tags", value: "Tags" },
					{ name: "nav.search", value: "Search" },
					{ name: "nav.search_label", value: "Search the journal" },
					{ name: "nav.language", value: "Language" },
					{ name: "skip", value: "Skip to the content" },
					{ name: "index.title", value: "Latest writing" },
					{ name: "index.page", value: "Page {page} of {pages}" },
					{ name: "index.numbered", value: "Page {page}" },
					{ name: "pager.label", value: "Pages" },
					{ name: "pager.newer", value: "Newer posts" },
					{ name: "pager.older", value: "Older posts" },
					{ name: "post.minutes", value: "{count, plural, one {# min read} other {# min read}}" },
					{ name: "post.words", value: "{count, plural, one {# word} other {# words}}" },
					{ name: "post.contents", value: "Contents" },
					{ name: "post.notes", value: "Notes" },
					{ name: "post.back", value: "Back to the text" },
					{ name: "post.newer", value: "Newer" },
					{ name: "post.older", value: "Older" },
					{ name: "post.around", value: "More from the journal" },
					{ name: "post.tags", value: "Tags" },
					{ name: "post.read_here", value: "Read it in English" },
					{ name: "posts.count", value: "{count, plural, one {# post} other {# posts}}" },
					{ name: "tags.title", value: "Tags" },
					{ name: "tags.lead", value: "Every subject the journal has written about, with how often." },
					{ name: "tag.title", value: "Posts tagged “{tag}”" },
					{ name: "author.title", value: "Writing by {name}" },
					{ name: "search.title", value: "Search" },
					{ name: "search.label", value: "Search titles and tags" },
					{ name: "search.button", value: "Search" },
					{ name: "search.all", value: "{count, plural, one {# post in the journal} other {All # posts in the journal}}" },
					{ name: "search.found", value: "{count, plural, =0 {Nothing matches “{query}”.} one {# post matches “{query}”.} other {# posts match “{query}”.}}" },
					{ name: "react.label", value: "Reactions" },
					{ name: "react.lead", value: "Did this one land?" },
					{ name: "react.clap", value: "Applause" },
					{ name: "react.heart", value: "Love it" },
					{ name: "react.idea", value: "Made me think" },
					{ name: "react.smile", value: "Made me smile" },
					{ name: "react.slow", value: "Easy there: try again in a minute." },
					{ name: "react.failed", value: "That didn't go through: {why}" },
					{ name: "react.dismiss", value: "Dismiss" },
					{ name: "notfound.title", value: "Nothing here" },
					{ name: "notfound.text", value: "There is no page at this address. It may have moved, or it was never written." },
					{ name: "notfound.home", value: "Back to the latest writing" },
					{ name: "failed.title", value: "Something went wrong" },
					{ name: "failed.text", value: "This page couldn't be shown. Try again in a moment." },
					{ name: "footer.about", value: "A small publication about making things slowly, written in English and Polish." },
					{ name: "footer.feed", value: "Atom feed" },
					{ name: "footer.api", value: "JSON API" },
					{ name: "footer.made", value: "Made with Roc Solid" },
				],
			},
			{
				locale: "pl",
				messages: [
					{ name: "site.tagline", value: "Notatki o robieniu rzeczy powoli" },
					{ name: "site.description", value: "Mały dziennik o chlebie, rowerach, notesach, pływach i innych powolnych sprawach, po angielsku i po polsku." },
					{ name: "nav.label", value: "Główna" },
					{ name: "nav.latest", value: "Najnowsze" },
					{ name: "nav.tags", value: "Tagi" },
					{ name: "nav.search", value: "Szukaj" },
					{ name: "nav.search_label", value: "Szukaj w dzienniku" },
					{ name: "nav.language", value: "Język" },
					{ name: "skip", value: "Przejdź do treści" },
					{ name: "index.title", value: "Najnowsze teksty" },
					{ name: "index.page", value: "Strona {page} z {pages}" },
					{ name: "index.numbered", value: "Strona {page}" },
					{ name: "pager.label", value: "Strony" },
					{ name: "pager.newer", value: "Nowsze wpisy" },
					{ name: "pager.older", value: "Starsze wpisy" },
					{ name: "post.minutes", value: "{count, plural, one {# minuta czytania} few {# minuty czytania} many {# minut czytania} other {# minuty czytania}}" },
					{ name: "post.words", value: "{count, plural, one {# słowo} few {# słowa} many {# słów} other {# słowa}}" },
					{ name: "post.contents", value: "Spis treści" },
					{ name: "post.notes", value: "Przypisy" },
					{ name: "post.back", value: "Wróć do tekstu" },
					{ name: "post.newer", value: "Nowszy" },
					{ name: "post.older", value: "Starszy" },
					{ name: "post.around", value: "Więcej z dziennika" },
					{ name: "post.tags", value: "Tagi" },
					{ name: "post.read_here", value: "Czytaj po polsku" },
					{ name: "posts.count", value: "{count, plural, one {# wpis} few {# wpisy} many {# wpisów} other {# wpisu}}" },
					{ name: "tags.title", value: "Tagi" },
					{ name: "tags.lead", value: "Wszystkie tematy, o których pisaliśmy, i jak często." },
					{ name: "tag.title", value: "Wpisy z tagiem „{tag}”" },
					{ name: "author.title", value: "Teksty: {name}" },
					{ name: "search.title", value: "Szukaj" },
					{ name: "search.label", value: "Szukaj w tytułach i tagach" },
					{ name: "search.button", value: "Szukaj" },
					{ name: "search.all", value: "{count, plural, one {# wpis w dzienniku} few {Wszystkie # wpisy w dzienniku} many {Wszystkie # wpisów w dzienniku} other {Wszystkie # wpisu w dzienniku}}" },
					{ name: "search.found", value: "{count, plural, =0 {Nic nie pasuje do „{query}”.} one {# wpis pasuje do „{query}”.} few {# wpisy pasują do „{query}”.} many {# wpisów pasuje do „{query}”.} other {# wpisu pasuje do „{query}”.}}" },
					{ name: "react.label", value: "Reakcje" },
					{ name: "react.lead", value: "Jak się czytało?" },
					{ name: "react.clap", value: "Brawa" },
					{ name: "react.heart", value: "Uwielbiam" },
					{ name: "react.idea", value: "Daje do myślenia" },
					{ name: "react.smile", value: "Rozbawiło mnie" },
					{ name: "react.slow", value: "Spokojnie: spróbuj za minutę." },
					{ name: "react.failed", value: "Nie udało się: {why}" },
					{ name: "react.dismiss", value: "Zamknij" },
					{ name: "notfound.title", value: "Nic tu nie ma" },
					{ name: "notfound.text", value: "Pod tym adresem nie ma strony. Może się przeniosła, a może nigdy jej nie napisano." },
					{ name: "notfound.home", value: "Wróć do najnowszych tekstów" },
					{ name: "failed.title", value: "Coś poszło nie tak" },
					{ name: "failed.text", value: "Nie udało się pokazać tej strony. Spróbuj za chwilę." },
					{ name: "footer.about", value: "Mały dziennik o robieniu rzeczy powoli, pisany po angielsku i po polsku." },
					{ name: "footer.feed", value: "Kanał Atom" },
					{ name: "footer.api", value: "API JSON" },
					{ name: "footer.made", value: "Zrobione w Roc Solid" },
				],
			},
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
expect I18n.intl(Pl).t("posts.count", [{ name: "count", value: Int(12) }]) == "12 wpisów"
expect I18n.intl(En).t("search.found", [{ name: "count", value: Int(0) }, { name: "query", value: Text("kite") }]) == "Nothing matches “kite”."
