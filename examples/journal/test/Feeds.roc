## What the journal answers programs rather than readers (`rocx test examples/journal`): the Atom
## feeds and the sitemap (well-formed XML), the JSON API, and its OpenAPI document.
import pf.Http
import pf.Test
import tools.JsonValue
import ../Listing
import ../Generated/Api

Feeds := [].{

	atom_feeds = Test.define(
		"an Atom feed for each language, well-formed, every post whole",
		|| {
			url = Test.url!()
			for (lang, count) in [("en", 10), ("pl", 9)] {
				feed = Test.fetch!("/${lang}/feed.xml", {})?
				expect feed.status == 200
				expect feed.header("content-type") == Ok("application/atom+xml; charset=utf-8")
				text = feed.text()
				expect well_formed(text) == Ok("feed")
				expect text.split_on("<entry>").len() - 1 == count
				expect text.contains("xml:lang=\"${lang}\"")
				expect text.contains("<link rel=\"self\" type=\"application/atom+xml\" href=\"${url}/${lang}/feed.xml\"/>")
			}
			en_feed = Test.fetch!("/en/feed.xml", {})?
			en = en_feed.text()
			# The newest first, with whole URLs, and the HTML of the body (its notes too) escaped.
			expect en.contains("<entry><title>How this journal is made</title><link rel=\"alternate\" type=\"text/html\" href=\"${url}/en/posts/how-this-journal-is-made\"/>")
			expect en.contains("&lt;section class=&quot;footnotes&quot; data-footnotes&gt;")
			unknown = Test.fetch!("/xx/feed.xml", {})?
			expect unknown.status == 404
			# A HEAD is answered as a GET is; another method is rocx's 405, which says what is allowed.
			head = Test.fetch!("/en/feed.xml", { method: Head })?
			expect head.status == 200
			wrong = Test.fetch!("/en/feed.xml", { method: Delete })?
			expect wrong.status == 405
			expect (wrong.header("allow") ?? "").contains("GET")
			Ok({})
		},
	)

	the_sitemap = Test.define(
		"sitemap.xml lists every page with its translations as hreflang alternates",
		|| {
			url = Test.url!()
			sitemap = Test.fetch!("/sitemap.xml", {})?
			expect sitemap.status == 200
			text = sitemap.text()
			expect well_formed(text) == Ok("urlset")
			bread = entry(text, url, "/en/posts/slow-bread")?
			expect bread.contains("<lastmod>2026-02-14</lastmod>")
			expect bread.contains("hreflang=\"pl\" href=\"${url}/pl/posts/slow-bread\"")
			expect bread.contains("hreflang=\"x-default\" href=\"${url}/en/posts/slow-bread\"")
			rain = entry(text, url, "/en/posts/rain-sounds")?
			expect !rain.contains("hreflang")
			_ = entry(text, url, "/pl/page/3")?
			_ = entry(text, url, "/pl/tags/kuchnia")?
			_ = entry(text, url, "/en/authors/theo-marsh")?
			Ok({})
		},
	)

	the_json_api = Test.define(
		"the JSON API: posts by language, tag, writer and search, and one post whole",
		|| {
			all = posts!("")?
			expect all.len() == 19
			pl = posts!("?lang=pl")?
			expect pl.len() == 9
			bread = pl.find_first(|post| post.slug == "slow-bread")?
			expect bread.translations == [{ lang: "en", url: "/en/posts/slow-bread" }]
			expect bread.author_name == "Iris Vale"
			expect bread.url == "/pl/posts/slow-bread"
			code = posts!("?lang=en&tag=code")?
			expect code.map(|post| post.slug) == ["how-this-journal-is-made", "json-by-hand", "small-shell-scripts"]
			theo = posts!("?author=theo-marsh")?
			expect theo.len() == 7
			tides = posts!("?lang=pl&q=plywow")?
			expect tides.map(|post| post.title) == ["Jak czytać tablicę pływów"]
			wrong = Test.fetch!("/api/posts?lang=de", { headers: [{ name: "accept", value: "application/json" }] })?
			expect wrong.status == 400

			post = Api.get_posts_lang_slug({ lang: "en", slug: "night-trains" }).send!({})?
			expect post.post.title == "Night trains, again"
			expect post.words > 400
			expect post.toc.map(|heading| heading.id) == ["the-compartment", "the-night", "the-morning", "a-few-practical-notes"]
			expect post.html.contains("<h2 id=\"the-night\">The night</h2>")
			expect post.html.contains("<li id=\"fn-etiquette\">")
			missing = Test.fetch!("/api/posts/pl/rain-sounds", { headers: [{ name: "accept", value: "application/json" }] })?
			expect missing.status == 404
			Ok({})
		},
	)

	openapi = Test.define(
		"OpenAPI: the document and Scalar's page, from routes of the app's (D-116)",
		|| {
			answer = Test.fetch!("/openapi.json", { headers: [{ name: "accept", value: "application/json" }] })?
			document = JsonValue.parse(answer.text())?
			expect document.get("openapi") == Ok(String("3.2.0"))
			# The JSON API, and the routes whose answer is a response of their own (D-106): `/`'s redirect,
			# the feeds and the sitemap.
			paths = document.get("paths")?
			listed = names(paths)
			expected = ["/", "/api/posts", "/api/posts/{lang}/{slug}", "/api/posts/{lang}/{slug}/reactions", "/sitemap.xml", "/{lang}/feed.xml"]
			expect listed.len() == expected.len() and expected.all(|path| listed.contains(path))
			react = at(paths, ["/api/posts/{lang}/{slug}/reactions", "post"])?
			summary = at(react, ["summary"])?
			expect summary.to_text().map_ok(|text| text.starts_with("A reader's reaction")) == Ok(Bool.True)
			json = at(react, ["requestBody", "content", "application/json", "schema"])?
			on_type = at(json, ["properties", "on", "type"])?
			expect on_type == String("boolean")
			required = json.get("required")?
			expect required == Array([String("kind"), String("on")])
			# What the no-JavaScript buttons send: the same fields as a form (D-054), read by their types
			# (D-038), where a yes or no left out is no, as a box left unticked sends nothing.
			form = at(react, ["requestBody", "content", "application/x-www-form-urlencoded", "schema"])?
			expect form == with_field(json, "required", Array([String("kind")]))
			multipart = at(react, ["requestBody", "content", "multipart/form-data"])
			expect multipart.is_ok()
			page = Test.fetch!("/openapi.html", {})?
			expect page.status == 200
			expect page.text().contains("@scalar/api-reference")
			# The page loads Scalar from jsDelivr, so guard's CSP is on every other answer but not this one.
			# Under --dev, as `rocx test` runs the server, guard's CSP only reports.
			expect page.header("content-security-policy") == Err(Missing)
			expect page.header("content-security-policy-report-only") == Err(Missing)
			en = Test.fetch!("/en", { headers: [{ name: "accept", value: "text/html" }] })?
			expect (en.header("content-security-policy-report-only") ?? "").contains("script-src 'self' 'wasm-unsafe-eval'")
			Ok({})
		},
	)
}

## GET /api/posts with `query` (`?lang=pl`), as a page reads it.
posts! : Str => Try(List(Listing.Summary), [HttpErr(Str), TimedOut, TooLarge, InvalidJson(Str), Status(U16)])
posts! = |query| {
	answer = Test.fetch!("/api/posts${query}", { headers: [{ name: "accept", value: "application/json" }] })?
	if answer.status == 200 {
		answer.json()
	} else {
		Err(Status(answer.status))
	}
}

## The `<url>` of the sitemap whose `<loc>` is the app's `path`.
entry : Str, Str, Str -> Try(Str, [NoUrl(Str)])
entry = |sitemap, url, path|
	match sitemap.split_first("<url><loc>${url}${path}</loc>") {
		Ok({ after, .. }) =>
			match after.split_first("</url>") {
				Ok({ before, .. }) => Ok(before)
				Err(_) => Err(NoUrl(path))
			}
		Err(_) => Err(NoUrl(path))
	}

## An object's field names.
names : JsonValue -> List(Str)
names = |value|
	match value {
		Object(fields) => fields.map(|field| field.name)
		_ => []
	}

## The value at `path` inside `value`, a field at a time.
at : JsonValue, List(Str) -> Try(JsonValue, [Missing])
at = |value, path|
	match path.first() {
		Ok(name) => at(value.get(name)?, path.drop_first(1))
		Err(_) => Ok(value)
	}

## An object with its field `name` set to `to`.
with_field : JsonValue, Str, JsonValue -> JsonValue
with_field = |value, name, to|
	match value {
		Object(fields) => Object(fields.map(|field| if (field.name == name) { name, value: to } else field))
		_ => value
	}

## Whether `text` is well-formed XML: one root element, every element closed in order, attributes
## double-quoted, and `&` only as an entity. Enough for the feeds and the sitemap, which have no
## comments, CDATA, doctype or `>` inside an attribute. Its root element's name.
well_formed : Str -> Try(Str, [NotWellFormed(Str)])
well_formed = |text| {
	body =
		if text.starts_with("<?xml") {
			match text.split_first("?>") {
				Ok({ after, .. }) => after
				Err(_) => text
			}
		} else {
			text
		}
	pieces = body.split_on("<")
	leading = pieces.first() ?? ""
	if !leading.trim().is_empty() {
		Err(NotWellFormed("text before the root element"))
	} else {
		walk(pieces.drop_first(1), [], "")
	}
}

## Each piece is a tag and the text after it, up to the next `<`.
walk : List(Str), List(Str), Str -> Try(Str, [NotWellFormed(Str)])
walk = |pieces, open, root|
	match pieces.first() {
		Err(_) =>
			match open.last() {
				Ok(name) => Err(NotWellFormed("<${name}> is never closed"))
				Err(_) => if (root.is_empty()) Err(NotWellFormed("no root element")) else Ok(root)
			}
		Ok(piece) =>
			match piece.split_first(">") {
				Err(_) => Err(NotWellFormed("not a tag: <${piece}"))
				Ok({ before: tag, after: rest }) => {
					closing = tag.starts_with("/")
					inner = tag.drop_prefix("/").drop_suffix("/")
					name = match inner.split_first(" ") {
						Ok({ before, .. }) => before
						Err(_) => inner
					}
					attributes = inner.drop_prefix(name)
					if name.is_empty() {
						Err(NotWellFormed("not a tag: <${tag}>"))
					} else if !entities_ok(attributes) or !quoted(attributes) {
						Err(NotWellFormed("<${name}>'s attributes: ${attributes}"))
					} else if !entities_ok(rest) {
						Err(NotWellFormed("a bare & in text: ${rest}"))
					} else if closing {
						if open.last() == Ok(name) {
							still = open.drop_last(1)
							if still.is_empty() and !rest.trim().is_empty() {
								Err(NotWellFormed("text after the root element"))
							} else {
								walk(pieces.drop_first(1), still, root)
							}
						} else {
							Err(NotWellFormed("</${name}> closes <${open.last() ?? ""}>"))
						}
					} else if open.is_empty() and !root.is_empty() {
						Err(NotWellFormed("a second root element, <${name}>"))
					} else {
						now = if (open.is_empty()) name else root
						still = if (tag.ends_with("/")) open else open.append(name)
						if still.is_empty() and !rest.trim().is_empty() {
							Err(NotWellFormed("text after the root element"))
						} else {
							walk(pieces.drop_first(1), still, now)
						}
					}
				}
			}
	}

## Whether every `&` in `text` starts an entity (`&amp;`, `&#38;`, `&#x26;`).
entities_ok : Str -> Bool
entities_ok = |text|
	text.split_on("&").drop_first(1).all(
		|after|
			match after.split_first(";") {
				Ok({ before, .. }) => ["amp", "lt", "gt", "quot", "apos"].contains(before) or numeric(before)
				Err(_) => Bool.False
			},
	)

## `#38` or `#x26`.
numeric : Str -> Bool
numeric = |name| {
	bytes = name.to_utf8()
	digit = |b| b >= '0' and b <= '9'
	hex = |b| digit(b) or (b >= 'a' and b <= 'f') or (b >= 'A' and b <= 'F')
	if name.starts_with("#x") {
		rest = bytes.drop_first(2)
		!rest.is_empty() and rest.all(hex)
	} else if name.starts_with("#") {
		rest = bytes.drop_first(1)
		!rest.is_empty() and rest.all(digit)
	} else {
		Bool.False
	}
}

## Whether a tag's attributes are each `name="value"`: outside the quotes, a name and `=` before
## each value, and nothing after the last.
quoted : Str -> Bool
quoted = |attributes| {
	parts = attributes.split_on("\"")
	outside = parts.map_with_index(|part, index| { part, index }).keep_if(|each| each.index % 2 == 0).map(|each| each.part.trim())
	last = outside.last() ?? ""
	before = outside.drop_last(1)
	parts.len() % 2 == 1 and last.is_empty() and before.all(|name| name.ends_with("=") and name.count_utf8_bytes() > 1 and !name.drop_suffix("=").contains(" ") and !name.drop_suffix("=").contains("="))
}

expect well_formed("<?xml version=\"1.0\"?>\n<feed a=\"1\"><entry>A &amp; B</entry><link href=\"x\"/></feed>") == Ok("feed")
expect well_formed("<feed><entry></feed>").is_err()
expect well_formed("<feed>A & B</feed>").is_err()
expect well_formed("<feed a=1></feed>").is_err()
expect well_formed("<feed></feed><feed></feed>").is_err()
expect well_formed("<feed>").is_err()
