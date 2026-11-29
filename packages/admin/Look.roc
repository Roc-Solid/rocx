## The admin look, in one place: whole HTML documents in the shape of a console (a sidebar, a
## header, panels), under one class, `rocx-admin`, in light or dark as the reader's scheme is. Its
## rules every admin page shares, part by part (`shared`), and its helpers (`side`, `nav_link`,
## `nav_label`, `header`, `panel`, `empty`, `icon`, `button`, `button_with`): the tables admin's
## pages are drawn with them and its own rules (`stylesheet`, `document`), and so are the server's
## pages (`AdminHtml`: the dev mailbox), with theirs. On no platform, so a page in
## the browser can show the tables admin too.
Look := [].{

	## Text as HTML has it, in an element or an attribute's quotes.
	escape : Str -> Str
	escape = |text| text.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;").replace_each("\"", "&quot;").replace_each("'", "&#39;")

	## A whole page: whose it is (its icon in the browser's tab, `Look.brand_icon`), its title, its
	## sidebar (`Look.side`; "" for none) and its main part, as HTML.
	document : { brand : Brand, title : Str, sidebar : Str, body : Str } -> Str
	document = |{ brand, title, sidebar, body }| {
		shell = if (sidebar.is_empty()) "shell bare" else "shell"
		"<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><meta name=\"color-scheme\" content=\"light dark\"><meta name=\"robots\" content=\"noindex\"><title>${escape(title)}</title>${brand_icon(brand)}<style>${stylesheet}</style></head><body class=\"rocx-admin\"><div class=\"${shell}\">${sidebar}<main>${body}</main></div></body></html>"
	}

	## Whose page it is, as the mark at the top of its sidebar (`Look.brand_mark`) and its icon in
	## the browser's tab (`Look.brand_icon`) show: Roc Solid's (`Roc`: the docs' bird on its slab) or
	## a plugin's own: the jobs page's (`Jobs`: the bird on a conveyor belt, a parcel riding it), the
	## dev mailbox's (`Mailbox`: the bird on its slab, a letter in its beak), the tables admin's
	## (`Tables`: the bird perched on a table) or the stories catalog's (`Stories`: the bird on an open
	## book). The catalog isn't drawn with `Look`: rocx-cli/catalog.html has its own copy of that mark,
	## as rocx can't import this package; `Stories` is here so the marks are in one place (the docs
	## site's stories/Marks.rocx shows them together).
	Brand : [Roc, Jobs, Mailbox, Tables, Stories]

	## The headers every page is sent with: HTML, never kept by a cache, never in another site's
	## frame, and no script, no request elsewhere, no form sent elsewhere.
	headers : List({ name : Str, value : Str })
	headers = [
		{ name: "content-type", value: "text/html; charset=utf-8" },
		{ name: "cache-control", value: "no-store" },
		{ name: "x-frame-options", value: "DENY" },
		{ name: "content-security-policy", value: "default-src 'none'; style-src 'unsafe-inline'; img-src 'self' data:; form-action 'self'; base-uri 'none'; frame-ancestors 'none'" },
		{ name: "referrer-policy", value: "same-origin" },
	]

	## The sidebar: a brand (the page's mark, `Look.brand_mark`, then `name`, a `note` under it, a
	## link `home`), the navigation's links (`Look.nav_link`, `Look.nav_label`) and, at its foot, "Back
	## to the app" (to `to_app`, as `Look.back_to_app` says; "" for none) and a line (`foot`, HTML; ""
	## for none).
	side : { brand : Brand, name : Str, note : Str, home : Str, nav : Str, to_app : Str, foot : Str } -> Str
	side = |{ brand, name, note, home, nav, to_app, foot }| {
		home_link = if (to_app.is_empty()) "" else "<a class=\"to-app\" href=\"${escape(to_app)}\">${Look.icon("leave")}<span class=\"label\">Back to the app</span></a>"
		line = if (foot.is_empty()) "" else "<p class=\"side-foot\">${foot}</p>"
		end = if (home_link.is_empty() and line.is_empty()) "" else "<div class=\"side-end\">${home_link}${line}</div>"
		"<aside class=\"side\"><a class=\"brand\" href=\"${escape(home)}\">${brand_mark(brand)}<span><strong>${escape(name)}</strong><small>${escape(note)}</small></span></a><nav class=\"side-nav\" aria-label=\"${escape(name)}\">${nav}</nav>${end}</aside>"
	}

	## Where "Back to the app" goes (`Look.side`'s `to_app`) on a page at `mount`, as the request's
	## headers say, and the headers its answer adds. Come from a page of the app's own (this site's
	## `Referer`, outside `mount`), it goes back there, and `mount`'s other pages remember it (a cookie
	## for `mount`'s path, `rocx_back`, until the browser closes); come from one of `mount`'s pages
	## (another filter, a drawer, a form's redirect back), to the page remembered; come from nowhere
	## (an address typed, a bookmark) or from another site, to the app's front page, `/`.
	back_to_app : List({ name : Str, value : Str }), Str -> { href : Str, headers : List({ name : Str, value : Str }) }
	back_to_app = |asked, mount| {
		path = cookie_path(mount)
		kept = cookie_of(asked, back_cookie)
		match came_from(asked) {
			Ok(from) =>
				if within(from, path) {
					{ href: if (is_local(kept)) kept else "/", headers: [] }
				} else {
					{ href: from, headers: [{ name: "set-cookie", value: "${back_cookie}=${cookie_text(from)}; Path=${path}; HttpOnly; SameSite=Lax" }] }
				}
			Err(Elsewhere) =>
				if kept.is_empty() {
					{ href: "/", headers: [] }
				} else {
					{ href: "/", headers: [{ name: "set-cookie", value: "${back_cookie}=; Path=${path}; HttpOnly; SameSite=Lax; Max-Age=0" }] }
				}
		}
	}

	## The page's mark at the top of its sidebar (`Look.Brand`), in its inks, a thin line of the
	## sidebar's colour keeping its parts apart; for the reader's eyes only.
	brand_mark : Brand -> Str
	brand_mark = |brand| "<svg class=\"mark\" viewBox=\"0 0 64 64\" aria-hidden=\"true\">${brand_parts(brand)}</svg>"

	## The page's icon in the browser's tab (`Look.Brand`), as a `<link>` for its head: its mark on a
	## dark tile, inline (`Look.brand_icon_url`), so the page has it with nothing to serve, and the
	## browser asks the app for no `/favicon.ico`, which an app guarded by sign-in answers with its
	## login page.
	brand_icon : Brand -> Str
	brand_icon = |brand| "<link rel=\"icon\" href=\"${brand_icon_url(brand)}\">"

	## The tab's icon of `Look.brand_icon` as a `data:` URL of SVG, quoted for an attribute (an
	## `<img>`'s `src` too): the mark on a dark tile, inked by a `<style>` of its own.
	brand_icon_url : Brand -> Str
	brand_icon_url = |brand| {
		ground = "#0c0b12"
		drawn = "<svg xmlns=\"http://www.w3.org/2000/svg\" class=\"mark\" viewBox=\"0 0 64 64\"><style>${brand_inks(ground)}</style><rect width=\"64\" height=\"64\" rx=\"14\" fill=\"${ground}\"/><g transform=\"translate(5.6 5.2) scale(.8)\">${brand_parts(brand)}</g></svg>"
		encoded = drawn.replace_each("%", "%25").replace_each("\"", "'").replace_each("#", "%23").replace_each("<", "%3C").replace_each(">", "%3E").replace_each("{", "%7B").replace_each("}", "%7D")
		"data:image/svg+xml,${encoded}"
	}

	## A mark's parts (`brand_parts`) as shapes a page draws as elements: each one's tag and its
	## attributes, in order (D-167: the package's `Side` draws a console's mark with them).
	brand_shapes : Brand -> List({ tag : Str, attrs : List((Str, Str)) })
	brand_shapes = |brand| shapes_of(brand_parts(brand))

	## A mark's parts, in a 64-unit box: Roc Solid's bird (the docs site's Logo, "Perch": a bird of
	## folded paper), standing on its slab (`Roc`); on a conveyor belt with a parcel riding it up to
	## the bird (`Jobs`); on its slab with a letter in its beak, drawn first so the beak holds it
	## (`Mailbox`); on a table, a top and two legs (`Tables`); or on an open book, its two pages in
	## the stories' amber (`Stories`).
	brand_parts : Brand -> Str
	brand_parts = |brand| {
		bird = "<rect class=\"mark-bird\" x=\"29\" y=\"40\" width=\"2.6\" height=\"9\"/><rect class=\"mark-bird\" x=\"35\" y=\"39\" width=\"2.6\" height=\"10\"/><polygon class=\"mark-bird\" points=\"5,35 22,30 28,42 8,45\"/><polygon class=\"mark-shade\" points=\"22,30 38,18 44,24 38,41 28,42\"/><polygon class=\"mark-bird\" points=\"44,24 51,21 47,31 38,41\"/><polygon class=\"mark-bird\" points=\"38,18 45,10 51,12 51,21 44,24\"/><polygon class=\"mark-beak\" points=\"51,12 60,16.5 51,21\"/><polygon class=\"mark-wing\" points=\"19,32 43,25 31,37\"/>"
		slab = "<polygon class=\"mark-shade\" points=\"10,49 54,49 58,58 6,58\"/>"
		match brand {
			Roc => "${bird}${slab}"
			Jobs => "${bird}<rect class=\"mark-belt\" x=\"4\" y=\"49\" width=\"56\" height=\"9.5\" rx=\"4.75\"/><circle class=\"mark-hole\" cx=\"11\" cy=\"53.75\" r=\"2\"/><circle class=\"mark-hole\" cx=\"21.5\" cy=\"53.75\" r=\"2\"/><circle class=\"mark-hole\" cx=\"32\" cy=\"53.75\" r=\"2\"/><circle class=\"mark-hole\" cx=\"42.5\" cy=\"53.75\" r=\"2\"/><circle class=\"mark-hole\" cx=\"53\" cy=\"53.75\" r=\"2\"/><polygon class=\"mark-parcel\" points=\"47,38 58,38 58,49 47,49\"/><rect class=\"mark-tape\" x=\"51.6\" y=\"38\" width=\"1.8\" height=\"11\"/>"
			Mailbox => "<polygon class=\"mark-letter\" points=\"50,17 63.5,17 63.5,27 50,27\"/><path class=\"mark-flap\" d=\"M50.6 17.6 56.75 22.4 62.9 17.6\"/>${bird}${slab}"
			Tables => "${bird}<polygon class=\"mark-top\" points=\"4,49 60,49 60,54 4,54\"/><polygon class=\"mark-leg\" points=\"9,54 14,54 13,63 10,63\"/><polygon class=\"mark-leg\" points=\"50,54 55,54 54,63 51,63\"/>"
			Stories => "${bird}<polygon class=\"mark-page\" points=\"5,47 32,50.5 32,60 5,57\"/><polygon class=\"mark-page-shade\" points=\"32,50.5 59,47 59,57 32,60\"/>"
		}
	}

	## The marks' inks, their parts kept apart by a thin line of `cut` (the sidebar's colour, or the
	## icon's ground), which the belt's rollers are holes of.
	brand_inks : Str -> Str
	brand_inks = |cut| ".mark-wing{fill:#2ee8ff}.mark-bird{fill:#a99bff}.mark-beak{fill:#ff4fd0}.mark-shade{fill:#7c38f5}.mark-belt{fill:#55c7bb}.mark-parcel{fill:#a6ebe2}.mark-tape{fill:#2f8f84}.mark-hole{fill:${cut}}.mark-letter{fill:#ff8a65}.mark-flap{fill:none;stroke:#d65a36;stroke-width:1.5}.mark-top{fill:#6ca6e8}.mark-leg{fill:#3f78c4}.mark-page{fill:#ffd447}.mark-page-shade{fill:#e8a317}.mark polygon,.mark .mark-belt{stroke:${cut};stroke-width:1.5;stroke-linejoin:round}"

	## A link in the sidebar: where it goes, its icon (`Look.icon`'s name, or "" for a dot of
	## `tone`), its label (HTML), a count ("" for none), and whether it is the page shown.
	nav_link : { href : Str, icon : Str, tone : Str, label : Str, count : Str, on : Bool } -> Str
	nav_link = |item| {
		current = if (item.on) " aria-current=\"page\"" else ""
		mark = if (item.icon.is_empty()) "<i class=\"dot tone-${item.tone}\"></i>" else Look.icon(item.icon)
		number = if (item.count.is_empty()) "" else "<span class=\"count tone-${item.tone}\">${item.count}</span>"
		"<a href=\"${escape(item.href)}\"${current}>${mark}<span class=\"label\">${item.label}</span>${number}</a>"
	}

	## A link back to the app's own pages, first in a sidebar's navigation: its `label`, to `href`
	## (`{ label: "Status", href: "/admin" }`); nothing when `href` is "", as an admin's option
	## `back` is unless the app says.
	back_link : { label : Str, href : Str } -> Str
	back_link = |back|
		if back.href.is_empty() {
			""
		} else {
			"<a class=\"back\" href=\"${escape(back.href)}\">${Look.icon("back")}<span class=\"label\">${escape(back.label)}</span></a>"
		}

	## A heading between the sidebar's links.
	nav_label : Str -> Str
	nav_label = |text| "<p class=\"nav-label\">${escape(text)}</p>"

	## The top of the main part: a line over the title (`eyebrow`), the title (HTML), and what goes
	## on its right (`actions`, HTML).
	header : { eyebrow : Str, title : Str, actions : Str } -> Str
	header = |{ eyebrow, title, actions }| "<header class=\"top\"><div class=\"top-title\"><p class=\"eyebrow\">${eyebrow}</p><h1>${title}</h1></div><div class=\"top-actions\">${actions}</div></header>"

	## A panel: a line over its title, its title, what goes on the right of its head (HTML), its
	## body (HTML), and a class of its own ("" for none).
	panel : { eyebrow : Str, title : Str, aside : Str, body : Str, class : Str } -> Str
	panel = |{ eyebrow, title, aside, body, class }| {
		over = if (eyebrow.is_empty()) "" else "<p class=\"eyebrow\">${eyebrow}</p>"
		classes = if (class.is_empty()) "panel" else "panel ${class}"
		"<section class=\"${classes}\"><header class=\"panel-head\"><div>${over}<h2>${title}</h2></div><div class=\"panel-aside\">${aside}</div></header>${body}</section>"
	}

	## What a panel says when it has nothing to show: an icon, a title and a line.
	empty : Str, Str, Str -> Str
	empty = |symbol, title, line| "<div class=\"empty\">${Look.icon(symbol)}<strong>${escape(title)}</strong><span>${line}</span></div>"

	## An icon, drawn with lines, as tall as the text: `AdminHtml`'s (`refresh`, `overview`,
	## `clock`, `close`, `alert`, `check`, `back`, `next`, `mail`, `play`, `retry`, `stop`,
	## `layers`), and the admin's own (`table`, `plus`, `trash`, `search`, `filter`).
	icon : Str -> Str
	icon = |name| {
		paths =
			match name {
				"refresh" => "<path d=\"M20 11a8 8 0 1 0-2.3 5.7\"/><path d=\"M20 4v7h-7\"/>"
				"overview" => "<rect x=\"3.5\" y=\"3.5\" width=\"7\" height=\"7\" rx=\"1.5\"/><rect x=\"13.5\" y=\"3.5\" width=\"7\" height=\"7\" rx=\"1.5\"/><rect x=\"3.5\" y=\"13.5\" width=\"7\" height=\"7\" rx=\"1.5\"/><rect x=\"13.5\" y=\"13.5\" width=\"7\" height=\"7\" rx=\"1.5\"/>"
				"clock" => "<circle cx=\"12\" cy=\"12\" r=\"8.5\"/><path d=\"M12 7.5V12l3 2\"/>"
				"close" => "<path d=\"M6 6l12 12M18 6 6 18\"/>"
				"alert" => "<path d=\"M12 3.5 2.8 19.5h18.4L12 3.5Z\"/><path d=\"M12 10v4.2M12 17h.01\"/>"
				"check" => "<circle cx=\"12\" cy=\"12\" r=\"8.5\"/><path d=\"m8.5 12.2 2.4 2.4 4.6-5\"/>"
				"back" => "<path d=\"m14.5 6-6 6 6 6\"/>"
				"leave" => "<path d=\"m11 18-6-6 6-6\"/><path d=\"M19 12H5\"/>"
				"next" => "<path d=\"m9.5 6 6 6-6 6\"/>"
				"mail" => "<rect x=\"3\" y=\"5\" width=\"18\" height=\"14\" rx=\"2\"/><path d=\"m3.5 7 8.5 6 8.5-6\"/>"
				"play" => "<path d=\"M8 5.5v13l10-6.5-10-6.5Z\"/>"
				"retry" => "<path d=\"M4 12a8 8 0 1 0 2.3-5.7\"/><path d=\"M4 4v5h5\"/>"
				"stop" => "<circle cx=\"12\" cy=\"12\" r=\"8.5\"/><path d=\"m9 9 6 6M15 9l-6 6\"/>"
				"layers" => "<path d=\"m12 3.5 8.5 4.5-8.5 4.5L3.5 8 12 3.5Z\"/><path d=\"m3.5 12 8.5 4.5 8.5-4.5\"/><path d=\"m3.5 16 8.5 4.5 8.5-4.5\"/>"
				# The admin's own.
				"table" => "<rect x=\"3.5\" y=\"4.5\" width=\"17\" height=\"15\" rx=\"2\"/><path d=\"M3.5 9.5h17M3.5 14.5h17M9.5 9.5v10\"/>"
				"plus" => "<path d=\"M12 5v14M5 12h14\"/>"
				"trash" => "<path d=\"M4.5 7h15\"/><path d=\"M9.5 7V4.5h5V7\"/><path d=\"m6.5 7 .9 12.5h9.2L17.5 7\"/>"
				"search" => "<circle cx=\"11\" cy=\"11\" r=\"6.5\"/><path d=\"m16 16 4 4\"/>"
				"filter" => "<path d=\"M4 5.5h16l-6.2 7.3v5.4l-3.6 1.8v-7.2L4 5.5Z\"/>"
				_ => ""
			}
		"<svg class=\"icon\" viewBox=\"0 0 24 24\" width=\"16\" height=\"16\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\">${paths}</svg>"
	}

	## A form that posts `fields` (hidden) to `action`, as a button saying `label`.
	button : Str, List((Str, Str)), Str -> Str
	button = |action, fields, label| Look.button_with("", "", action, fields, label)

	## A form's button as `button` draws it, with a class on its form (`act-primary`, `act-danger`;
	## "" for none) and an icon before its label ("" for none).
	button_with : Str, Str, Str, List((Str, Str)), Str -> Str
	button_with = |class, symbol, action, fields, label| {
		hidden = fields.map(|(name, value)| "<input type=\"hidden\" name=\"${escape(name)}\" value=\"${escape(value)}\">")
		drawn = if (symbol.is_empty()) "" else Look.icon(symbol)
		classes = if (class.is_empty()) "act" else "act ${class}"
		"<form class=\"${classes}\" method=\"post\" action=\"${escape(action)}\">${Str.join_with(hidden, "")}<button>${drawn}${escape(label)}</button></form>"
	}

	## The rules every admin page shares, part by part (the dev mailbox's, the
	## tables admin's), in the order a stylesheet has them: each page's stylesheet puts its own rules
	## among them (`Look.stylesheet`, `AdminHtml`'s).
	Shared : { tokens : Str, shell : Str, top : Str, panels : Str, tables : Str, buttons : Str, empty : Str, narrower : Str }

	shared : Shared
	shared = {
		# Tokens: light, and dark when the reader's scheme is.
		tokens: Str.join_with(
			[
				":root{color-scheme:light dark;--canvas:#f4f6f7;--side:#fafbfb;--surface:#fff;--soft:#f6f8f9;--line:#e2e7ea;--line-strong:#cdd5da;--text:#121a1f;--muted:#5b6870;--subtle:#7a868d;--accent:#0e8a7e;--good:#1d8a3a;--warn:#a96a00;--bad:#c63a2f;--active:#2c6cc2;--neutral:#6b777e;--bar-good:#45b260;--bar-warn:#e6a63a;--bar-bad:#e0685d;--bar-active:#5b93e0;--bar-neutral:#a6b0b6;--shadow:0 1px 2px rgba(16,24,32,.04),0 1px 3px rgba(16,24,32,.06);--radius:10px}",
				"@media (prefers-color-scheme:dark){:root{--canvas:#090c0f;--side:#0c1013;--surface:#11161a;--soft:#0e1317;--line:#232b31;--line-strong:#354047;--text:#edf1f2;--muted:#8e9aa1;--subtle:#76828a;--accent:#55c7bb;--good:#68c778;--warn:#e7ad52;--bad:#e8766e;--active:#6ca6e8;--neutral:#8e9aa1;--bar-good:#68c778;--bar-warn:#e7ad52;--bar-bad:#e26a62;--bar-active:#6ca6e8;--bar-neutral:#5d6a71;--shadow:none}}",
				".tone-good{--tone:var(--good)}.tone-warn{--tone:var(--warn)}.tone-bad{--tone:var(--bad)}.tone-active{--tone:var(--active)}.tone-neutral{--tone:var(--neutral)}.tone-accent{--tone:var(--accent)}",
				"*{box-sizing:border-box}",
				"html{background:var(--canvas)}",
				"body.rocx-admin{margin:0;min-width:320px;background:var(--canvas);color:var(--text);font:14px/1.5 Inter,ui-sans-serif,system-ui,-apple-system,\"Segoe UI\",sans-serif;font-feature-settings:\"cv11\",\"ss01\";-webkit-font-smoothing:antialiased}",
				"a{color:inherit;text-decoration:none}",
				"code,pre,.mono{font-family:ui-monospace,\"SF Mono\",SFMono-Regular,Menlo,Consolas,monospace;font-size:.92em}",
				"button,input,select{font:inherit;color:inherit}",
				"a:focus-visible,button:focus-visible{outline:2px solid var(--accent);outline-offset:2px;border-radius:6px}",
				".icon{display:block;flex:none}",
				".muted{color:var(--muted)}.problem{color:var(--bad)}",
			],
			"",
		),
		# The shell: a sidebar, and the main part.
		shell: Str.join_with(
			[
				".shell{display:grid;grid-template-columns:232px minmax(0,1fr);min-height:100vh}",
				".shell.bare{grid-template-columns:minmax(0,1fr)}.shell.bare main{max-width:60rem;margin:0 auto;width:100%}",
				".side{position:sticky;top:0;height:100vh;overflow:auto;display:flex;flex-direction:column;border-right:1px solid var(--line);background:var(--side)}",
				".brand{display:flex;align-items:center;gap:12px;min-height:84px;padding:18px 20px;border-bottom:1px solid var(--line)}",
				".brand strong,.brand small{display:block}.brand strong{font-size:14px;letter-spacing:-.01em}.brand small{color:var(--muted);font-size:13px}",
				".mark{flex:none;width:32px;height:32px;overflow:visible}",
				brand_inks("var(--side)"),
				".side-nav{display:grid;gap:2px;padding:14px 10px}",
				".side-nav a{display:flex;align-items:center;gap:10px;min-height:36px;padding:0 10px;border:1px solid transparent;border-radius:8px;color:var(--muted)}",
				".side-nav a:hover{background:color-mix(in srgb,var(--text) 5%,transparent);color:var(--text)}",
				".side-nav a[aria-current=page]{border-color:color-mix(in srgb,var(--accent) 22%,transparent);background:color-mix(in srgb,var(--accent) 11%,transparent);color:var(--text)}",
				".side-nav a[aria-current=page] .icon{color:var(--accent)}",
				".side-nav .label{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}",
				".side-nav code{font-size:12.5px}",
				".side-nav .count{font-size:12px;font-variant-numeric:tabular-nums;color:var(--subtle)}",
				".side-nav .count.tone-bad{color:var(--bad);font-weight:600}",
				".nav-label{margin:14px 10px 4px;color:var(--subtle);font-size:11px;font-weight:600;letter-spacing:.08em;text-transform:uppercase}",
				".side-end{margin:auto 0 0;padding:14px 10px 18px;border-top:1px solid var(--line)}",
				".to-app{display:flex;align-items:center;gap:10px;min-height:36px;padding:0 10px;border:1px solid var(--line);border-radius:8px;color:var(--text);font-size:14px}",
				".to-app:hover{background:color-mix(in srgb,var(--text) 5%,transparent)}.to-app .label{flex:1;min-width:0}",
				".side-foot{margin:0 10px;color:var(--subtle);font-size:12.5px}.to-app+.side-foot{margin-top:14px}",
				".dot{display:inline-block;width:7px;height:7px;border-radius:50%;background:var(--tone,var(--neutral));flex:none}",
				".side-nav .dot{margin:0 4px}",
				".side-nav a.back{margin-bottom:8px;border-color:var(--line);color:var(--text)}",
			],
			"",
		),
		# The main part's header.
		top: Str.join_with(
			[
				"main{min-width:0;padding:0 32px 56px}",
				".top{display:flex;align-items:center;justify-content:space-between;gap:16px;min-height:84px;padding:16px 0;margin-bottom:20px;border-bottom:1px solid var(--line)}",
				".eyebrow{margin:0 0 2px;color:var(--subtle);font-size:11px;font-weight:600;letter-spacing:.1em;text-transform:uppercase}",
				"h1{margin:0;font-size:26px;line-height:1.2;letter-spacing:-.025em;font-weight:650}",
				"h1 code{font-size:.85em;letter-spacing:-.01em}",
				"h1 .meta{margin-left:12px;color:var(--muted);font-size:14px;font-weight:400;letter-spacing:0}",
				".top-title{min-width:0}.top-title h1{overflow-wrap:anywhere}",
				".top-actions{display:flex;align-items:center;gap:10px;flex-wrap:wrap;justify-content:flex-end}",
				".stamp{color:var(--muted);font-size:13px}",
				".live{display:none;align-items:center;gap:7px;height:28px;padding:0 10px;border:1px solid var(--line);border-radius:999px;color:var(--muted);font-size:12.5px}",
				".live i{width:7px;height:7px;border-radius:50%;background:var(--neutral)}",
				"html[data-live] .live{display:inline-flex}.live-on{display:none}",
				"html[data-live=on] .live-on{display:inline}html[data-live=on] .live-off{display:none}",
				"html[data-live=on] .live i{background:var(--good);box-shadow:0 0 0 0 color-mix(in srgb,var(--good) 55%,transparent);animation:pulse 2s infinite}",
				"@keyframes pulse{70%{box-shadow:0 0 0 6px transparent}100%{box-shadow:0 0 0 0 transparent}}",
				".icon-btn{display:grid;place-items:center;width:34px;height:34px;border:1px solid var(--line-strong);border-radius:8px;background:var(--surface);color:var(--text)}",
				".icon-btn:hover{background:var(--soft)}",
			],
			"",
		),
		# Panels.
		panels: Str.join_with(
			[
				".grid{display:grid;grid-template-columns:minmax(0,2fr) minmax(0,1fr);gap:16px;margin-bottom:16px;align-items:stretch}",
				".panel{min-width:0;margin-bottom:16px;border:1px solid var(--line);border-radius:var(--radius);background:var(--surface);box-shadow:var(--shadow)}",
				".grid>.panel{margin-bottom:0;display:flex;flex-direction:column}",
				".panel-head{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:14px 18px;border-bottom:1px solid var(--line)}",
				".panel-head h2{margin:0;font-size:15px;font-weight:600;letter-spacing:-.01em}",
				".panel-head h2 code{font-size:.9em}",
				".panel-aside{display:flex;align-items:center;gap:8px;flex-wrap:wrap;justify-content:flex-end;color:var(--muted);font-size:13px}",
				".panel-body{padding:16px 18px}",
				".panel-foot{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 18px;border-top:1px solid var(--line);color:var(--muted);font-size:13px}",
				".panel-foot .pages{display:flex;gap:8px;margin-left:auto}",
			],
			"",
		),
		# Tables.
		tables: Str.join_with(
			[
				".table-wrap{overflow-x:auto}",
				"table{width:100%;border-collapse:collapse}",
				"th{padding:10px 18px;text-align:left;color:var(--subtle);font-size:11px;font-weight:600;letter-spacing:.08em;text-transform:uppercase;white-space:nowrap;border-bottom:1px solid var(--line)}",
				"td{padding:11px 18px;border-bottom:1px solid var(--line);vertical-align:middle}",
				"tbody tr:last-child td{border-bottom:0}",
				"tbody tr{position:relative}",
				"tbody tr:hover td{background:color-mix(in srgb,var(--text) 2.5%,transparent)}",
				"td.n,th.n{text-align:right;font-variant-numeric:tabular-nums}",
				"td.nowrap{white-space:nowrap}",
				".row-link::after{content:\"\";position:absolute;inset:0}",
				".row-link{display:block;min-width:0}",
				".row-link strong{display:block;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}",
				".row-link span{display:block;color:var(--subtle);font-size:12.5px;font-family:ui-monospace,\"SF Mono\",Menlo,monospace}",
				"tbody tr:hover .row-link strong{color:var(--accent)}",
				"tr.selected td{background:color-mix(in srgb,var(--accent) 9%,transparent)}",
				".kinds th,.kinds td{padding-left:10px;padding-right:10px}.kinds th:first-child,.kinds td:first-child{padding-left:18px}.kinds th:last-child,.kinds td:last-child{padding-right:18px}",
				"td .act,td a:not(.row-link),td .err{position:relative;z-index:1}",
				".key{display:inline-block;max-width:16rem;padding:1px 7px;border:1px solid var(--line);border-radius:6px;background:var(--soft);font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;vertical-align:middle}",
				"td.job,td.last{width:100%;max-width:0}",
				".err{display:block;max-width:100%;margin-top:3px;color:var(--bad);font-family:ui-monospace,\"SF Mono\",Menlo,monospace;font-size:12.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}",
				".tries{font-variant-numeric:tabular-nums;white-space:nowrap}.tries small{color:var(--subtle);font-size:inherit}",
				".when{white-space:nowrap;color:var(--muted)}",
				"td.actions{text-align:right;white-space:nowrap}",
			],
			"",
		),
		# Buttons.
		buttons: Str.join_with(
			[
				".act{display:inline-block;margin:0 0 0 6px}",
				".act button,.btn{display:inline-flex;align-items:center;gap:6px;height:30px;padding:0 11px;border:1px solid var(--line-strong);border-radius:7px;background:var(--surface);color:var(--text);font-size:13px;font-weight:500;cursor:pointer;white-space:nowrap}",
				".act button:hover,.btn:hover{background:var(--soft);border-color:var(--subtle)}",
				".act button .icon,.btn .icon{width:14px;height:14px}",
				".act-primary button{background:var(--text);border-color:var(--text);color:var(--surface)}",
				".act-primary button:hover{background:color-mix(in srgb,var(--text) 85%,var(--surface));border-color:transparent}",
				".act-danger button:hover{color:var(--bad);border-color:color-mix(in srgb,var(--bad) 50%,transparent);background:color-mix(in srgb,var(--bad) 8%,transparent)}",
				".btn[aria-disabled=true]{opacity:.45;pointer-events:none}",
			],
			"",
		),
		# Nothing to show; a callout.
		empty: Str.join_with(
			[
				".empty{display:flex;flex-direction:column;align-items:center;gap:4px;padding:36px 18px;text-align:center;color:var(--muted)}",
				".empty .icon{width:26px;height:26px;margin-bottom:6px;color:var(--good)}",
				".empty strong{color:var(--text);font-weight:600}",
				".callout{display:flex;gap:12px;align-items:flex-start;padding:14px 18px;background:color-mix(in srgb,var(--tone,var(--accent)) 9%,transparent);color:var(--text)}",
				".callout>.icon{width:18px;height:18px;margin-top:2px;color:var(--tone,var(--accent))}",
				".callout div{flex:1;min-width:0}.callout strong{display:block;font-weight:600}.callout p{margin:0}.callout span{display:block;color:var(--muted);font-size:13px}",
				".callout .acts{flex:none;display:flex;gap:6px;align-items:center}.callout .act{margin:0}",
			],
			"",
		),
		# Narrower screens.
		narrower: Str.join_with(
			[
				"@media (max-width:1180px){.grid{grid-template-columns:minmax(0,1fr)}.metrics{grid-template-columns:repeat(3,minmax(0,1fr))}.metric:nth-child(4){border-left:0}.metric:nth-child(n+4){border-top:1px solid var(--line)}}",
				"@media (max-width:820px){.shell{grid-template-columns:minmax(0,1fr);align-content:start}.side{position:static;height:auto;border-right:0;border-bottom:1px solid var(--line)}.brand{min-height:0;padding:14px 16px}.side-nav{display:flex;overflow-x:auto;padding:8px 10px}.side-nav a{flex:none}.nav-label,.side-foot{display:none}.side-end{margin:0;padding:0 10px 10px;border-top:0}.to-app{display:inline-flex}main{padding:0 16px 40px}.top{min-height:0;flex-wrap:wrap}h1 .meta{display:block;margin:4px 0 0}.stamp{display:none}.facts{grid-template-columns:minmax(0,1fr)}th,td{padding-left:12px;padding-right:12px}}",
				"@media (max-width:820px){table.jobs thead{display:none}table.jobs tbody tr{display:grid;grid-template-columns:minmax(0,1fr) auto;align-items:center;gap:6px 12px;padding:12px 14px;border-bottom:1px solid var(--line)}table.jobs tbody tr:last-child{border-bottom:0}table.jobs td{padding:0;border:0}table.jobs td:nth-child(3),table.jobs td:nth-child(5),table.jobs td.actions:empty{display:none}table.jobs td.job{grid-column:1;grid-row:1;width:auto;max-width:none;min-width:0}table.jobs td:nth-child(2){grid-column:2;grid-row:1;text-align:right;align-self:start}table.jobs td.when{grid-column:1;grid-row:2}table.jobs td.actions{grid-column:2;grid-row:2}}",
				"@media (prefers-reduced-motion:reduce){*{animation:none!important}}",
			],
			"",
		),
	}

	## The tables admin's stylesheet: the shared rules, then its own.
	stylesheet : Str
	stylesheet = Str.join_with([Look.shared.tokens, Look.shared.shell, Look.shared.top, Look.shared.panels, Look.shared.tables, Look.shared.buttons, Look.shared.empty, Look.shared.narrower, own], "")
}

## The tables admin's own rules: a trail in an eyebrow, its forms, a list's search, filters and
## pages, a row's fields.
own : Str
own =
	Str.join_with(
		[
			# The admin's own: a trail in an eyebrow, links as buttons, a note or a problem over a page.
			".eyebrow a:hover{color:var(--text)}.eyebrow code{font-size:12px;letter-spacing:0;text-transform:none}",
			".btn.primary{background:var(--text);border-color:var(--text);color:var(--surface)}.btn.primary:hover{background:color-mix(in srgb,var(--text) 85%,var(--surface));border-color:transparent}",
			".btn.danger:hover{color:var(--bad);border-color:color-mix(in srgb,var(--bad) 50%,transparent);background:color-mix(in srgb,var(--bad) 8%,transparent)}",
			".confirm .act-danger button{background:var(--bad);border-color:var(--bad);color:var(--surface)}.confirm .act-danger button:hover{background:color-mix(in srgb,var(--bad) 85%,var(--text));border-color:transparent;color:var(--surface)}",
			".panel>.callout:first-child{border-radius:calc(var(--radius) - 1px) calc(var(--radius) - 1px) 0 0}.panel>.callout:last-child{border-radius:0 0 calc(var(--radius) - 1px) calc(var(--radius) - 1px)}.panel>.callout:only-child{border-radius:calc(var(--radius) - 1px)}",
			".callout .problem{overflow-wrap:anywhere}",
			# Inputs, selects and text areas.
			"input,select,textarea{height:32px;padding:0 10px;border:1px solid var(--line-strong);border-radius:7px;background:var(--surface);color:var(--text);font:inherit;font-size:13.5px}",
			"textarea{display:block;width:100%;height:auto;min-height:5rem;padding:8px 10px;line-height:1.5;resize:vertical}",
			"textarea.code{font-family:ui-monospace,\"SF Mono\",SFMono-Regular,Menlo,Consolas,monospace;font-size:12.5px}",
			"input:focus,select:focus,textarea:focus{outline:none;border-color:var(--accent);box-shadow:0 0 0 3px color-mix(in srgb,var(--accent) 22%,transparent)}",
			"input[type=checkbox]{width:16px;height:16px;padding:0;margin:8px 0 0;accent-color:var(--accent)}",
			"input::placeholder{color:var(--subtle)}[aria-invalid=true]{border-color:var(--bad)}",
			# The index of tables.
			"td.name a{display:block;font-weight:600}td.name a:hover{color:var(--accent)}td.name code{display:block;color:var(--subtle);font-size:12.5px}",
			"td.about{color:var(--muted)}",
			# A list: its search and the filters' button; its rows, which scroll sideways, a filter under each
			# heading, each input as wide as its column (and at least as its kind needs); its pages.
			".tools{display:flex;flex-wrap:wrap;align-items:center;gap:10px 16px;padding:12px 18px;border-bottom:1px solid var(--line)}",
			"form.search{display:flex;flex:1 1 18rem;max-width:34rem;align-items:center;gap:8px;margin:0}form.search input{flex:1;min-width:0}",
			".filtering{display:flex;align-items:center;gap:12px;margin-left:auto}",
			".tools a{color:var(--muted);font-size:13px}.tools a:hover{color:var(--text)}",
			".tools input{height:30px}",
			"form.filters{display:block;margin:0}",
			".rows{overflow-x:auto}",
			".rows th,.rows td{padding-left:12px;padding-right:12px}.rows th:first-child,.rows td:first-child{padding-left:18px}.rows th:last-child,.rows td:last-child{padding-right:18px}",
			".rows td{max-width:26rem;overflow-wrap:break-word}",
			".rows td a{color:var(--accent)}.rows td a:hover{text-decoration:underline}",
			".rows tbody td:first-child>a{color:var(--text);font-weight:600}.rows tbody td:first-child>a:hover{color:var(--accent);text-decoration:none}",
			"td.null,.value.null{color:var(--subtle);font-style:italic}",
			"th a{color:inherit}th a:hover,th a.on{color:var(--text)}",
			"tr.filter td{padding-top:8px;padding-bottom:8px;background:var(--soft);vertical-align:top}",
			"tbody tr:hover td.none{background:none}",
			"tr.filter input,tr.filter select{display:block;width:100%;min-width:6rem;height:28px;padding:0 8px;font-size:12.5px}",
			"tr.filter input[type=number]{min-width:4.5rem}tr.filter input[type=date]{min-width:8.5rem}tr.filter input[type=datetime-local]{min-width:12rem}tr.filter input[type=time]{min-width:6rem}",
			"tr.filter .range{display:grid;grid-template-columns:max-content 1fr;gap:4px 6px;align-items:center}",
			"tr.filter .range span{color:var(--subtle);font-size:11px}",
			"tr.filter select.nulls{margin-top:4px}",
			"tr.filter .note{display:block;margin-top:4px;color:var(--bad);font-size:11.5px;font-weight:500;white-space:normal}",
			"td.none{padding:36px 18px;text-align:center;color:var(--muted)}",
			".pager{display:flex;flex-wrap:wrap;gap:4px;margin-left:auto}",
			".pager a{display:inline-grid;place-items:center;min-width:30px;height:30px;padding:0 8px;border:1px solid var(--line-strong);border-radius:7px;background:var(--surface);color:var(--text);font-variant-numeric:tabular-nums}",
			".pager a:hover{background:var(--soft)}.pager a.on{background:var(--text);border-color:var(--text);color:var(--surface)}",
			".pager .gap{display:inline-grid;place-items:center;min-width:20px;color:var(--subtle)}",
			# A row's fields: a label, then its input, the column's comment and type.
			".fields{display:grid;grid-template-columns:minmax(9rem,max-content) minmax(0,1fr);gap:16px 28px;align-items:start;padding:20px 18px}",
			".fields>label,.fields>.label{padding-top:6px;font-weight:600}",
			".fields>div{min-width:0}",
			".fields input:not([type=checkbox]),.fields select{width:100%;max-width:32rem}",
			".fields input[type=number],.fields input[type=date],.fields input[type=time],.fields input[type=datetime-local]{width:auto;min-width:12rem}",
			".fields textarea{max-width:48rem}",
			".fields div>a{margin-left:6px;color:var(--accent);font-size:13px}.fields div>a:hover{text-decoration:underline}",
			".help{display:block;margin-top:5px;color:var(--muted);font-size:12.5px}",
			".help .muted{color:var(--subtle);font-family:ui-monospace,\"SF Mono\",SFMono-Regular,Menlo,Consolas,monospace;font-size:12px}",
			".value{display:block;padding-top:6px;white-space:pre-wrap;overflow-wrap:anywhere}",
			".panel-foot .act{margin:0}",
			"@media (max-width:820px){.tools{padding:12px 14px}form.search{max-width:none}.filtering{margin-left:0}.rows th:first-child,.rows td:first-child{padding-left:12px}.rows th:last-child,.rows td:last-child{padding-right:12px}.fields{grid-template-columns:minmax(0,1fr);gap:6px;padding:16px 14px}.fields>div{margin-bottom:10px}.fields>label,.fields>.label{padding-top:0}}",
		],
		"",
	)

## The cookie that remembers, for a page's path, the page of the app's own the reader came from
## (`Look.back_to_app`).
back_cookie : Str
back_cookie = "rocx_back"

## The path and query of this site's page a request came from (`Referer`, at the `Host` the
## request names); `Err(Elsewhere)` without one, or from another site.
came_from : List({ name : Str, value : Str }) -> Try(Str, [Elsewhere])
came_from = |asked|
	match (header_of(asked, "referer"), header_of(asked, "host")) {
		(Ok(referer), Ok(host)) =>
			match referer.split_first("://") {
				Ok({ after, .. }) if after == host => Ok("/")
				Ok({ after, .. }) if after.starts_with("${host}/") => Ok(after.drop_prefix(host))
				_ => Err(Elsewhere)
			}
		_ => Err(Elsewhere)
	}

## Whether a page (its path and query) is at `path` or under it.
within : Str, Str -> Bool
within = |page, path| {
	at = match page.split_first("?") {
		Ok({ before, .. }) => before
		Err(_) => page
	}
	path == "/" or at == path or at.starts_with("${path}/")
}

## Whether a link is one of this site's paths: a page `back_to_app` remembered, as a cookie may
## have been written by another hand.
is_local : Str -> Bool
is_local = |href| href.starts_with("/") and !href.starts_with("//") and !href.contains("\\")

## A path as a cookie's value: what a value can't hold (a space, `"`, `,`, `;`, `\`, a byte past
## ASCII) written `%XX`, which a URL reads as the same.
cookie_text : Str -> Str
cookie_text = |text| {
	digit = |n| if (n < 10) '0' + n else 'A' + n - 10
	Str.from_utf8_lossy(text.to_utf8().fold([], |out, byte| if (byte > 32 and byte < 127 and byte != 34 and byte != 44 and byte != 59 and byte != 92) out.append(byte) else out.concat(['%', digit(byte // 16), digit(byte % 16)])))
}

## A path as a cookie's `Path`: the characters a header may carry, with no `/` at its end (a cookie
## for `/admin/jobs/` isn't sent to `/admin/jobs`), `/` if it isn't one.
cookie_path : Str -> Str
cookie_path = |mount| {
	kept = Str.from_utf8_lossy(mount.to_utf8().keep_if(|byte| byte > 32 and byte < 127 and byte != ';' and byte != ','))
	if (!kept.starts_with("/")) "/" else if (kept != "/" and kept.ends_with("/")) kept.drop_suffix("/") else kept
}

## A request header's value, its name in any case.
header_of : List({ name : Str, value : Str }), Str -> Try(Str, [Missing])
header_of = |headers, wanted|
	match headers.find_first(|each| each.name.with_ascii_lowercased() == wanted) {
		Ok(found) => Ok(found.value)
		Err(_) => Err(Missing)
	}

## The value of the cookie `name` ("" without one): the first, which is the one for the longest path.
cookie_of : List({ name : Str, value : Str }), Str -> Str
cookie_of = |headers, name| {
	pairs = headers.keep_if(|each| each.name.with_ascii_lowercased() == "cookie").map(|each| each.value.split_on(";")).join()
	found = pairs.keep_oks(
		|pair|
			match pair.trim().split_first("=") {
				Ok({ before, after }) if before == name => Ok(after)
				_ => Err(Elsewhere)
			},
	)
	found.first() ?? ""
}

expect Look.escape("<a href=\"x\">'&") == "&lt;a href=&quot;x&quot;&gt;&#39;&amp;"
expect Look.document({ brand: Roc, title: "A <b>", sidebar: "", body: "<p>hi</p>" }).contains("<title>A &lt;b&gt;</title>") and Look.document({ brand: Roc, title: "A", sidebar: "", body: "" }).contains("<div class=\"shell bare\"><main>")
expect Look.document({ brand: Roc, title: "A", sidebar: Look.side({ brand: Roc, name: "Db", note: "", home: "/db", nav: "", to_app: "", foot: "" }), body: "" }).contains("<div class=\"shell\"><aside class=\"side\"><a class=\"brand\" href=\"/db\">")
expect Look.side({ brand: Roc, name: "Db", note: "", home: "/db", nav: "", to_app: "", foot: "" }).contains("<a class=\"brand\" href=\"/db\"><svg class=\"mark\"")
expect Look.side({ brand: Roc, name: "Db", note: "", home: "/db", nav: "", to_app: "", foot: "" }).ends_with("</nav></aside>")
expect Look.side({ brand: Roc, name: "Db", note: "", home: "/db", nav: "", to_app: "/posts?a=1&b=2", foot: "Kept 7 d." }).contains("<div class=\"side-end\"><a class=\"to-app\" href=\"/posts?a=1&amp;b=2\"><svg")
expect Look.side({ brand: Roc, name: "Db", note: "", home: "/db", nav: "", to_app: "/", foot: "Kept 7 d." }).ends_with("<span class=\"label\">Back to the app</span></a><p class=\"side-foot\">Kept 7 d.</p></div></aside>")
# Each page's own mark: the bird on its slab, or the jobs page's on a belt.
expect Look.brand_mark(Roc).contains("points=\"10,49 54,49 58,58 6,58\"") and !Look.brand_mark(Roc).contains("mark-belt")
expect Look.brand_mark(Jobs).contains("<rect class=\"mark-belt\"") and !Look.brand_mark(Jobs).contains("10,49 54,49")
expect Look.brand_mark(Mailbox).starts_with("<svg class=\"mark\" viewBox=\"0 0 64 64\" aria-hidden=\"true\"><polygon class=\"mark-letter\"") and Look.brand_mark(Mailbox).contains("10,49 54,49 58,58 6,58")
expect Look.brand_mark(Tables).contains("<polygon class=\"mark-top\"") and Look.brand_mark(Tables).contains("mark-leg") and !Look.brand_mark(Tables).contains("10,49 54,49")
expect Look.brand_icon(Mailbox).contains("mark-letter") and Look.brand_icon(Tables).contains("mark-top")
expect Look.brand_mark(Stories).contains("<polygon class=\"mark-page\" points=\"5,47 32,50.5 32,60 5,57\"/>") and !Look.brand_mark(Stories).contains("10,49 54,49")
expect Look.brand_icon(Jobs) == "<link rel=\"icon\" href=\"${Look.brand_icon_url(Jobs)}\">" and Look.brand_icon_url(Stories).starts_with("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' class='mark'")
expect Look.side({ brand: Jobs, name: "Jobs", note: "", home: "/jobs", nav: "", to_app: "", foot: "" }).contains("<a class=\"brand\" href=\"/jobs\"><svg class=\"mark\" viewBox=\"0 0 64 64\" aria-hidden=\"true\"><rect class=\"mark-bird\"")
# And its icon in the tab, inline, quoted for an attribute: no double quote, <, >, # or brace left in it.
expect Look.document({ brand: Jobs, title: "A", sidebar: "", body: "" }).contains("</title><link rel=\"icon\" href=\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' class='mark'")
expect {
	icon = Look.brand_icon(Jobs)
	inside = icon.drop_prefix("<link rel=\"icon\" href=\"").drop_suffix("\">")
	inside != icon and !inside.contains("\"") and !inside.contains("<") and !inside.contains(">") and !inside.contains("#") and !inside.contains("{") and inside.contains("mark-belt") and Look.brand_icon(Roc).contains("10,49 54,49 58,58 6,58")
}
# Back to the app: from a page of the app's own, there, remembered for the page's path.
expect Look.back_to_app([{ name: "Host", value: "localhost:5173" }, { name: "Referer", value: "http://localhost:5173/posts/7?tab=a;b" }], "/admin/jobs") == { href: "/posts/7?tab=a;b", headers: [{ name: "set-cookie", value: "rocx_back=/posts/7?tab=a%3Bb; Path=/admin/jobs; HttpOnly; SameSite=Lax" }] }
expect Look.back_to_app([{ name: "host", value: "example.com" }, { name: "referer", value: "https://example.com" }], "/admin/jobs").href == "/"
# From one of its own pages (a filter, a form's redirect back): the page remembered, nothing sent.
expect Look.back_to_app([{ name: "host", value: "example.com" }, { name: "referer", value: "https://example.com/admin/jobs?state=failed" }, { name: "cookie", value: "a=1; rocx_back=/posts/7?tab=a%3Bb" }], "/admin/jobs") == { href: "/posts/7?tab=a%3Bb", headers: [] }
expect Look.back_to_app([{ name: "host", value: "example.com" }, { name: "referer", value: "https://example.com/admin/jobs" }], "/admin/jobs/") == { href: "/", headers: [] }
expect Look.back_to_app([{ name: "host", value: "example.com" }, { name: "referer", value: "https://example.com/admin/jobs" }, { name: "cookie", value: "rocx_back=//evil.example" }], "/admin/jobs").href == "/"
# A page beside it whose path starts the same is the app's.
expect Look.back_to_app([{ name: "host", value: "example.com" }, { name: "referer", value: "https://example.com/admin/jobsite" }], "/admin/jobs").href == "/admin/jobsite"
# From nowhere, or another site: the front page, what was remembered forgotten.
expect Look.back_to_app([{ name: "host", value: "example.com" }, { name: "cookie", value: "rocx_back=/posts" }], "/admin/jobs") == { href: "/", headers: [{ name: "set-cookie", value: "rocx_back=; Path=/admin/jobs; HttpOnly; SameSite=Lax; Max-Age=0" }] }
expect Look.back_to_app([{ name: "host", value: "example.com" }, { name: "referer", value: "https://example.com.evil.example/posts" }], "/admin/jobs") == { href: "/", headers: [] }
expect Look.back_link({ label: "", href: "" }) == ""
expect Look.back_link({ label: "Acme <Status>", href: "/admin?a=1&b=2" }).starts_with("<a class=\"back\" href=\"/admin?a=1&amp;b=2\"><svg") and Look.back_link({ label: "Acme <Status>", href: "/admin" }).ends_with("<span class=\"label\">Acme &lt;Status&gt;</span></a>")
expect Look.nav_link({ href: "/db?table=a&b", icon: "", tone: "good", label: "A", count: "", on: Bool.True }) == "<a href=\"/db?table=a&amp;b\" aria-current=\"page\"><i class=\"dot tone-good\"></i><span class=\"label\">A</span></a>"
expect Look.icon("plus").contains("<path d=\"M12 5v14M5 12h14\"/>") and Look.icon("nothing").contains("aria-hidden=\"true\"></svg>")

## The shapes of a mark's parts (`<rect class="mark-bird" x="29" …/>`, each closed in itself): each
## tag, and its attributes as written, in order.
shapes_of : Str -> List({ tag : Str, attrs : List((Str, Str)) })
shapes_of = |parts|
	parts.split_on("<").keep_oks(
		|piece| {
			inside = piece.trim().drop_suffix("/>").drop_suffix(">").trim()
			words = inside.split_on(" ")
			tag = words.first() ?? ""
			if tag.is_empty() {
				Err(Empty)
			} else {
				attrs = inside.drop_prefix(tag).split_on("\"").chunks_of(2).keep_oks(
					|pair|
						match pair {
							[name, value] => Ok((name.trim().drop_suffix("=").trim(), value))
							_ => Err(Unpaired)
						},
				)
				Ok({ tag, attrs })
			}
		},
	)

expect Look.brand_shapes(Jobs).first() == Ok({ tag: "rect", attrs: [("class", "mark-bird"), ("x", "29"), ("y", "40"), ("width", "2.6"), ("height", "9")] })
expect Look.brand_shapes(Jobs).any(|shape| shape.tag == "circle" and shape.attrs.contains(("class", "mark-hole")))
expect Look.brand_shapes(Roc).len() == 9
expect Look.brand_icon(Jobs) == "<link rel=\"icon\" href=\"${Look.brand_icon_url(Jobs)}\">"
expect [Roc, Jobs, Mailbox, Tables, Stories].all(|brand| Look.brand_shapes(brand).all(|shape| !shape.tag.is_empty() and shape.attrs.any(|(name, _)| name == "class")))
