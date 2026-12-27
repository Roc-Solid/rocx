import Text

## The addresses of an app's files (D-281): which file of `static/` one written in markup, a stylesheet or a
## script names, and that address with the file's content's hash in it, as a release serves it. Pure, as
## the transpiler is, which the site's playground runs in a page; `Hashed` reads and writes the files.
Address := [].{

	## The file of `static/` (`paths`) an address names, from the file at `from` (`css/theme.css`), and
	## what follows its path (`?v=2`, `#icon`). None for another site's, a `data:`, or an address
	## `static/` has no file for (a plugin's, an endpoint's).
	resolved : List(Str), Str, Str -> Try({ path : Str, suffix : Str }, [Elsewhere])
	resolved = |paths, from, url| {
		bytes = url.to_utf8()
		end = Text.run_end(bytes, 0, |b| b != '?' and b != '#')
		written = Text.cut(bytes, 0, end)
		first = written.split_on("/").first() ?? ""
		if written.is_empty() or url.starts_with("//") or first.contains(":") {
			return Err(Elsewhere)
		}
		suffix = Text.rest(bytes, end)
		for path in [Address.decoded(written), written].map(|each| Address.within(from, each)) {
			if paths.contains(path) {
				return Ok({ path, suffix })
			}
		}
		Err(Elsewhere)
	}

	## A path written in the file at `from` (`css/theme.css`), from the site's root: `../a.png` is `a.png`,
	## `/a.png` too.
	within : Str, Str -> Str
	within = |from, path| {
		folder = if (path.starts_with("/")) [] else from.split_on("/").drop_last(1)
		parts = folder.concat(path.split_on("/")).fold(
			[],
			|so_far, part|
				match part {
					"" | "." => so_far
					".." => so_far.drop_last(1)
					_ => so_far.append(part)
				},
		)
		Str.join_with(parts, "/")
	}

	## `%20` and its like as the bytes they are.
	decoded : Str -> Str
	decoded = |path| {
		bytes = path.to_utf8()
		digit = |b| if (b >= '0' and b <= '9') b - '0' else if (b >= 'a' and b <= 'f') b - 'a' + 10 else if (b >= 'A' and b <= 'F') b - 'A' + 10 else 16
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			high = digit(Text.at(bytes, $i + 1))
			low = digit(Text.at(bytes, $i + 2))
			if Text.at(bytes, $i) == '%' and high < 16 and low < 16 {
				$out = $out.append(high * 16 + low)
				$i = $i + 3
			} else {
				$out = $out.append(Text.at(bytes, $i))
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	## A path as an address writes it: what isn't plain in every place one is written (markup, a
	## stylesheet's string, a script's) as `%XX`.
	encoded : Str -> Str
	encoded = |path| {
		var $out = []
		for byte in path.to_utf8() {
			$out =
				if Text.is_alnum(byte) or "/-._~@+,=".to_utf8().contains(byte) {
					$out.append(byte)
				} else {
					$out.append('%').concat(Text.upper(Text.pad_start(Text.in_base(byte.to_u64(), 16), 2, "0")).to_utf8())
				}
		}
		Str.from_utf8_lossy($out)
	}

	## The hashed address of a file, from the site's root.
	url_of : List({ key : Str, value : Str }), Str -> Try(Str, [Elsewhere])
	url_of = |names_, path|
		match names_.find_first(|each| each.key == path) {
			Ok(found) => Ok("/${Address.encoded(found.value)}")
			Err(_) => Err(Elsewhere)
		}

	## An address written in markup (`/theme.css`, `/sprite.svg#moon`), with its file's hash where it is
	## one of `names`. One that doesn't begin with `/` depends on the page it is on, so it stays.
	address : List({ key : Str, value : Str }), Str -> Str
	address = |names_, url|
		if names_.is_empty() or !url.starts_with("/") {
			url
		} else {
			match Address.resolved(names_.map(|each| each.key), "", url) {
				Ok(found) => "${Address.url_of(names_, found.path) ?? url}${found.suffix}"
				Err(Elsewhere) => url
			}
		}

	## A `srcset`: each of its addresses (`address`), its width or density kept.
	srcset : List({ key : Str, value : Str }), Str -> Str
	srcset = |names_, text| {
		bytes = text.to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			start = Text.run_end(bytes, $i, |b| Address.is_blank(b) or b == ',')
			end = Text.run_end(bytes, start, |b| !Address.is_blank(b))
			# A `,` right after an address ends it; one inside is the address's own.
			address_end = if (end > start and Text.at(bytes, end - 1) == ',') end - 1 else end
			rest = if (address_end < end) end else Text.run_end(bytes, end, |b| b != ',')
			$out = $out.concat(Text.slice(bytes, $i, start)).concat(Address.address(names_, Text.cut(bytes, start, address_end)).to_utf8()).concat(Text.slice(bytes, address_end, rest))
			$i = if (rest > $i) rest else bytes.len()
		}
		Str.from_utf8_lossy($out)
	}

	## An element's attributes that name what the page loads: given what each is written as (`written`:
	## name and text), whether `name` is one. A link is one by its `rel`: a stylesheet, an icon, a
	## manifest, a script fetched ahead; `alternate`, `canonical` and their like are addresses for others,
	## as an `<a>`'s is. A `preload` for `fetch` stays, since the script that fetches it names it as it is.
	## An element with `integrity` says which bytes it takes, so its file is served as it is.
	loads : Str, List({ name : Str, text : Str }), Str -> Bool
	loads = |tag, written, name| {
		value = |of|
			match written.find_first(|each| each.name == of) {
				Ok(found) => Text.lower(found.text)
				Err(_) => ""
			}
		if written.any(|each| each.name == "integrity") {
			return Bool.False
		}
		match (tag, name) {
			("link", "href") | ("link", "imagesrcset") => {
				rels = value("rel").split_on(" ")
				rels.any(|rel| ["stylesheet", "icon", "apple-touch-icon", "apple-touch-icon-precomposed", "apple-touch-startup-image", "mask-icon", "manifest", "modulepreload"].contains(rel)) or (rels.contains("preload") and value("as") != "fetch")
			}
			("script", "src") | ("img", "src") | ("img", "srcset") | ("source", "src") | ("source", "srcset") | ("video", "src") | ("video", "poster") | ("audio", "src") | ("track", "src") | ("embed", "src") | ("object", "data") | ("input", "src") => Bool.True
			("image", "href") | ("image", "xlink:href") | ("use", "href") | ("use", "xlink:href") => Bool.True
			_ => Bool.False
		}
	}

	## A space, a tab or a line's end.
	is_blank : U8 -> Bool
	is_blank = |b| b == ' ' or (b >= 0x09 and b <= 0x0D)
}

expect Address.within("css/theme.css", "../fonts/a.woff2") == "fonts/a.woff2"
expect Address.within("css/theme.css", "./b.css") == "css/b.css"
expect Address.within("css/theme.css", "/logo.svg") == "logo.svg"
expect Address.resolved(["css/theme.css", "my photo.png"], "", "/my%20photo.png?v=2#a") == Ok({ path: "my photo.png", suffix: "?v=2#a" })
expect Address.resolved(["theme.css"], "", "//cdn.example/theme.css") == Err(Elsewhere)
expect Address.resolved(["theme.css"], "", "https://example.com/theme.css") == Err(Elsewhere)
expect Address.resolved(["theme.css"], "", "/other.css") == Err(Elsewhere)
expect Address.address([{ key: "sprite.svg", value: "sprite-00.svg" }], "/sprite.svg#moon") == "/sprite-00.svg#moon"
expect Address.address([{ key: "sprite.svg", value: "sprite-00.svg" }], "sprite.svg") == "sprite.svg"
expect Address.address([{ key: "my photo.png", value: "my photo-00.png" }], "/my photo.png") == "/my%20photo-00.png"
expect Address.srcset([{ key: "a.png", value: "a-00.png" }, { key: "b.png", value: "b-00.png" }], "/a.png 1x, /b.png 2x, /c.png 3x") == "/a-00.png 1x, /b-00.png 2x, /c.png 3x"
expect Address.srcset([{ key: "a.png", value: "a-00.png" }], "/a.png") == "/a-00.png"
expect Address.srcset([{ key: "a.png", value: "a-00.png" }], "/a.png, /b.png 2x") == "/a-00.png, /b.png 2x"
expect Address.loads("link", [{ name: "rel", text: "Stylesheet" }], "href")
expect !Address.loads("link", [{ name: "rel", text: "canonical" }], "href")
expect !Address.loads("link", [{ name: "rel", text: "preload" }, { name: "as", text: "fetch" }], "href")
expect Address.loads("link", [{ name: "rel", text: "preload" }, { name: "as", text: "font" }], "href")
expect !Address.loads("a", [], "href")
expect !Address.loads("script", [{ name: "integrity", text: "sha384-x" }], "src")
