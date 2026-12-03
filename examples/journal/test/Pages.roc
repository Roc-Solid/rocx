## The journal's pages over HTTP (`rocx test examples/journal`), as a browser asks for them: each
## language's index, posts, tags and writers, the switcher, the 404s, and search without
## JavaScript. Dom has no heading-level query: a level is the heading's tag (`h1`, `h2`).
import pf.Http
import pf.Test
import testing.Dom

Pages := [].{

	language_redirect = Test.define(
		"/ sends a reader to the journal in their browser's language",
		|| {
			polish = Test.fetch!("/", { headers: [{ name: "accept", value: "text/html" }, { name: "accept-language", value: "pl-PL,pl;q=0.9,en;q=0.5" }], redirect: Manual })?
			expect polish.status == 303
			expect polish.header("location") == Ok("/pl")
			other = Test.fetch!("/", { headers: [{ name: "accept", value: "text/html" }, { name: "accept-language", value: "de-DE,de" }], redirect: Manual })?
			expect other.header("location") == Ok("/en")
			Ok({})
		},
	)

	the_index = Test.define(
		"each language's index: its latest writing, newest first, four to a page",
		|| {
			en = page!("/en")?
			expect en.status == 200
			expect lang_of(en.dom) == "en"
			expect heading(en.dom, "h1", "Latest writing")
			expect headings(en.dom, "h2") == ["How this journal is made", "A field guide to rain sounds", "Reading JSON by hand", "Truing a bicycle wheel at the kitchen table"]
			current = en.dom.get(Named("link", "Page 1 of 3"))?
			expect current.attr("aria-current") == Ok("page")

			pl = page!("/pl")?
			expect lang_of(pl.dom) == "pl"
			expect heading(pl.dom, "h1", "Najnowsze teksty")
			expect headings(pl.dom, "h2").first() == Ok("Niedziela z pierogami")
			expect pl.dom.contains(Named("link", "Starsze wpisy →"))

			last = page!("/en/page/3")?
			expect last.status == 200
			expect headings(last.dom, "h2") == ["Notes on slow bread", "A garden in winter"]
			beyond = page!("/en/page/4")?
			expect beyond.status == 404
			Ok({})
		},
	)

	dates_and_plurals = Test.define(
		"dates, numbers and plurals are written as each language writes them",
		|| {
			en = page!("/en/posts/slow-bread")?
			expect en.text.contains("February 14, 2026")
			expect en.text.contains("3 min read")
			pl = page!("/pl/posts/slow-bread")?
			expect pl.text.contains("14 lutego 2026")
			expect pl.text.contains("2 minuty czytania")
			# Polish has three plurals: 2 wpisy, 5 wpisów (and 1 wpis).
			kuchnia = page!("/pl/tags/kuchnia")?
			expect kuchnia.text.contains("2 wpisy")
			hanna = page!("/pl/authors/hanna-wierzba")?
			expect hanna.text.contains("4 wpisy")
			theo = page!("/en/authors/theo-marsh")?
			expect theo.text.contains("4 posts")
			Ok({})
		},
	)

	a_post = Test.define(
		"a post: its table of contents, reading time, notes, translation, and the posts around it",
		|| {
			page = page!("/en/posts/slow-bread")?
			expect page.status == 200
			dom = page.dom
			expect heading(dom, "h1", "Notes on slow bread")
			expect page.text.contains("<title data-rocx>Notes on slow bread · Journal</title>")
			contents = dom.get(Named("navigation", "Contents"))?
			expect hrefs(contents.all(Role("link"))) == ["#time-does-the-kneading", "#the-numbers-i-actually-use", "#what-goes-wrong", "#baking-it"]
			# Footnotes: numbered references, and notes that link back to them.
			reference = dom.get(Named("link", "1"))?
			expect reference.attr("href") == Ok("#fn-cold")
			expect reference.attr("id") == Ok("fnref-cold")
			notes = dom.get(Named("region", "Notes"))?
			expect notes.count(Role("listitem")) == 2
			back = notes.first(Named("link", "Back to the text"))?
			expect back.attr("href") == Ok("#fnref-cold")
			# A table and the cover, described.
			expect dom.count(Role("table")) == 2
			expect !named_like(dom, "img", "A round loaf on a wooden board").is_empty()
			# Its translation, and the newer and older posts.
			polish = dom.get(Named("link", "Czytaj po polsku →"))?
			expect polish.attr("href") == Ok("/pl/posts/slow-bread")
			expect polish.attr("hreflang") == Ok("pl")
			around = dom.get(Named("navigation", "More from the journal"))?
			expect hrefs(named_like(around, "link", "In praise of the pocket notebook")) == ["/en/posts/pocket-notebook"]
			expect hrefs(named_like(around, "link", "A garden in winter")) == ["/en/posts/winter-garden"]
			# Code blocks keep their language, and an image its caption.
			shell = page!("/en/posts/small-shell-scripts")?
			expect shell.dom.count(Label("Code: sh")) == 3
			tides = page!("/en/posts/reading-a-tide-table")?
			expect named_like(tides.dom, "img", "A curve of the water's height").map(|img| img.attr("loading") ?? "") == ["lazy"]
			expect tides.text.contains("One day of tides: two highs and two lows")
			Ok({})
		},
	)

	the_switcher = Test.define(
		"the language switcher keeps a reader on the post when it has a translation",
		|| {
			trains_pl = switched!("/en/posts/night-trains", "Polski")?
			expect trains_pl == "/pl/posts/night-trains"
			trains_en = switched!("/pl/posts/night-trains", "English")?
			expect trains_en == "/en/posts/night-trains"
			# No Polish rain sounds, no English pierogi: the other language's front page instead.
			rain_pl = switched!("/en/posts/rain-sounds", "Polski")?
			expect rain_pl == "/pl"
			pierogi_en = switched!("/pl/posts/niedziela-z-pierogami", "English")?
			expect pierogi_en == "/en"
			# A tag the other language doesn't have: its tags.
			bread_pl = switched!("/en/tags/bread", "Polski")?
			expect bread_pl == "/pl/tags"
			# The head names the real translations alone.
			trains = page!("/en/posts/night-trains")?
			expect trains.text.contains("<link rel=\"alternate\" hreflang=\"pl\" href=\"/pl/posts/night-trains\">")
			rain = page!("/en/posts/rain-sounds")?
			expect !rain.text.contains("<link rel=\"alternate\" hreflang=\"pl\"")
			Ok({})
		},
	)

	tags_and_writers = Test.define(
		"tag and writer pages",
		|| {
			tag = page!("/en/tags/code")?
			expect heading(tag.dom, "h1", "Posts tagged “code”")
			expect headings(tag.dom, "h2") == ["How this journal is made", "Reading JSON by hand", "Small shell scripts that earn their keep"]
			tags = page!("/pl/tags")?
			kuchnia = tags.dom.get(Named("link", "#kuchnia"))?
			expect kuchnia.attr("href") == Ok("/pl/tags/kuchnia")
			writer = page!("/pl/authors/iris-vale")?
			expect heading(writer.dom, "h1", "Teksty: Iris Vale")
			expect writer.text.contains("piecze w weekendy")
			Ok({})
		},
	)

	not_found = Test.define(
		"a page that isn't there is a 404, in the language of its address",
		|| {
			for path in ["/en/posts/no-such-post", "/en/tags/no-such-tag", "/en/authors/nobody", "/nothing/here"] {
				missing = page!(path)?
				expect missing.status == 404
				expect heading(missing.dom, "h1", "Nothing here")
			}
			# An English-only post has no Polish page; its reactions show nothing either.
			polish = page!("/pl/posts/rain-sounds")?
			expect polish.status == 404
			expect heading(polish.dom, "h1", "Nic tu nie ma")
			expect !polish.dom.contains(Named("region", "Jak się czytało?"))
			# A language the journal isn't written in.
			german = page!("/de")?
			expect german.status == 404
			search = page!("/de/search")?
			expect search.status == 404
			Ok({})
		},
	)

	searching = Test.define(
		"search without JavaScript: a plain form, answered by the server",
		|| {
			page = page!("/en/search?q=tide+table")?
			expect page.status == 200
			field = page.dom.get(Label("Search titles and tags"))?
			expect field.attr("value") == Ok("tide table")
			expect page.text.contains("1 post matches “tide table”.")
			expect headings(page.dom, "h2") == ["How to read a tide table"]
			polish = page!("/pl/search?q=ogr%C3%B3d")?
			expect headings(polish.dom, "h2") == ["Ogród zimą"]
			Ok({})
		},
	)
}

## A page as a browser asks for it (`accept: text/html`): its status, its text, and its tree.
page! : Str => Try({ status : U16, text : Str, dom : Dom }, [HttpErr(Str), TimedOut, TooLarge])
page! = |path| {
	answer = Test.fetch!(path, { headers: [{ name: "accept", value: "text/html" }] })?
	text = answer.text()
	Ok({ status: answer.status, text, dom: Dom.parse(text) })
}

## The page's `<html lang>`.
lang_of : Dom -> Str
lang_of = |dom|
	match dom.first(Tag("html")) {
		Ok(html) => html.attr("lang") ?? ""
		Err(_) => ""
	}

## The text of each heading the reader sees at that level (its tag: `"h2"`).
headings : Dom, Str -> List(Str)
headings = |dom, tag| dom.all(Role("heading")).keep_if(|each| each.tag() == tag).map(|each| each.text())

## Whether there is a heading at that level called `name`.
heading : Dom, Str, Str -> Bool
heading = |dom, tag, name| dom.all(Named("heading", name)).any(|each| each.tag() == tag)

## The elements with that role whose name holds `part` (a link's text, an image's `alt`): what a
## regular expression for a name finds in JavaScript.
named_like : Dom, Str, Str -> List(Dom)
named_like = |dom, role, part| dom.all(Role(role)).keep_if(|each| each.text().contains(part) or (each.attr("alt") ?? "").contains(part) or (each.attr("aria-label") ?? "").contains(part))

## Each one's `href`.
hrefs : List(Dom) -> List(Str)
hrefs = |links| links.map(|link| link.attr("href") ?? "")

## Where the page's language switcher (in English or Polish) sends a reader by `link`.
switched! : Str, Str => Try(Str, [HttpErr(Str), TimedOut, TooLarge, NotFound(Str), TooMany(Str), Missing])
switched! = |path, link| {
	page = page!(path)?
	nav =
		match page.dom.get(Named("navigation", "Language")) {
			Ok(found) => found
			Err(_) => page.dom.get(Named("navigation", "Język"))?
		}
	chosen = nav.get(Named("link", link))?
	chosen.attr("href")
}
