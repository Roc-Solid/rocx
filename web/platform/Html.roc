import Host
import Transition

## Markup in which holes are computations. A component builds it once; the engine runs each hole
## (`hole_of`, `list_of`, `attr_of`…) and runs it again when what it read changes, patching only its
## own node. Handlers are effects (`on`), not messages. A hole that reads nothing that changes is
## static (`shown`, `attr`, `class_if`…): written once, with nothing to run.
Html :: [
	Element(Str, List(Html.Attr), List(Html)),
	Void(Str, List(Html.Attr)),
	Text(Str),
	Raw(Str),
	Doctype,
	TextOf(() => Str),
	HtmlOf(() => Html),
	HoleOf(() => Html),
	ListOf(() => List(Html)),
	Fragment(List(Html)),
	Loading(Html, List(Html)),
	Errored((Str, (() => {}) -> Html), List(Html)),
	Switched(() => Try(Str, [None]), () => Html, Html),
	Branched(() => Try(Str, [None]), () => Html),
	Each(U64 => List({ key : Str, row : () => Html, known : Bool }), Html),
	Component(() => Html),
	Provided(Str, U64, List(Html)),
	NoHydration(List(Html)),
	Story(List(Html)),
	Listen(Str, List(Html.Attr)),
	Template(Str, Html),
	TemplateParts(U32, List(Html.Part)),
	Slot(Html),
	Shown(Html),
].{
	Attr := [
		Value(Str, Str),
		Literal(Str, Str),
		ValueOf(Str, () => Html.Valued),
		Optional(Str, Str),
		OptionalOf(Str, () => Str),
		Flag(Str, Bool),
		FlagOf(Str, () => Html.Flagged),
		ClassIf(Str, Bool),
		ClassOf(Str, () => Bool),
		StyleVar(Str, Str),
		StyleOf(Str, () => Str),
		On(Str, () => {}),
		OnValue(Str, Str => {}),
		OnChecked(Str, Bool => {}),
		OnKeys(Str, Html.Keys => {}),
		OnNamedKey(Str, Str, () => {}),
		OnPrevent(Str, () => {}),
		OnViewport(Html.Viewport => {}),
		OnInView(Bool => {}),
		OnPassing(Html.Passing => {}),
		OnPoint(Str, Html.Point => {}),
		OnTurn(Str, Html.Turn => {}),
		OnData(Str, List(Html.DragItem) => {}),
		OnFiles(Str, List(Html.File) => {}),
		DragData(List(Html.DragItem)),
		DragDataOf(() => List(Html.DragItem)),
		DragImage(Str),
		DragImageOf(() => Str),
		Key(Str),
		KeyOf(() => Str),
		Animate([In, Out, Both, Move], Transition),
		AnimateOf([In, Out, Both, Move], () => Transition),
		Enhanced,
	]

	## A part of a row's template (`Html.template_row!`): an attribute, with its element's tag, or a
	## child.
	Part := [OfAttr(Str, Html.Attr), OfChild(Html)]

	## A key pressed, and the modifier keys held with it (`on:keydown.keys={|keys| …}`): the key as
	## the browser names it (`event.key`: `"k"`, `"K"` with Shift, `"Enter"`, `"ArrowUp"`), and
	## whether each modifier key was held. `mod` is ⌘ on macOS and Ctrl elsewhere: `meta` there,
	## `ctrl` here.
	Keys : { key : Str, shift : Bool, ctrl : Bool, alt : Bool, meta : Bool, mod : Bool }

	## What of an element's content shows (`on:viewport={|view| …}`), in whole pixels: how far it is
	## scrolled (`top`, `left`: `scrollTop`, `scrollLeft`), and the width and height it shows inside
	## its borders (`width`, `height`: `clientWidth`, `clientHeight`). A virtual list reads it to
	## render only the rows that show.
	Viewport : { top : U64, left : U64, width : U64, height : U64 }

	## How far an element has gone through the screen as the page scrolls (`on:passing={|passing| …}`),
	## each a share from 0 to 1, to ten-thousandths:
	##
	## - `through`: from its top coming in at the bottom of the screen (0) to its bottom going out at
	##   the top (1). A parallax or a reading progress bar reads it.
	## - `within`: while it covers the screen, from its top at the top (0) to its bottom at the bottom
	##   (1); for one shorter than the screen, while all of it shows, from its bottom at the bottom (0)
	##   to its top at the top (1). A tall section whose sticky content changes as it scrolls reads it.
	##
	## The screen is the window's: an element in a box of its own that scrolls goes through it as that
	## box's scroll moves it too.
	Passing : { through : Dec, within : Dec }

	## Where the pointer is over an element (`on:pointermove.point={|point| …}`): shares of its box's
	## width and height, from 0 (its left, its top) to 1 (its right, its bottom), to thousandths, so the
	## same place on a narrow screen and a wide one is the same point. Live cursors send it.
	Point : { x : Dec, y : Dec }

	## A turn of the wheel over an element (`on:wheel.turn={|turn| …}`): how far it turned since the
	## last frame, in CSS pixels (`dx` to the right, `dy` down: a mouse's notch is about 100, a
	## trackpad's swipe many small ones, a pinch `dy` too), and where the pointer is, as an
	## `Html.Point`'s shares of the element's box (`x`, `y`). A chart zooms and moves by it.
	Turn : { x : Dec, y : Dec, dx : Dec, dy : Dec }

	## A piece of what a drag carries, by its type (`on:drop.data={|items| …}`): `text/plain`,
	## `text/uri-list`, `text/html`, or an app's own (`application/x-acme-card+json`), as another page
	## or program put it there, or a `drag:data={…}` here.
	DragItem : { type : Str, value : Str }

	## A file dropped, pasted or chosen (`on:drop.files={|files| …}`, `on:change.files` on an
	## `<input type="file">`): its name, its type (`image/png`; `""` when the browser can't tell), its
	## size in bytes, and a `blob:` URL the page reads it by (`<img src={file.url}>` shows a picture)
	## until 256 newer files have come, or the page is left. An action sends it (its URL is a form field's value).
	File : { name : Str, type : Str, size : U64, url : Str }

	text : Str -> Html
	text = |content| Text(content)

	text_of : (() => Str) -> Html
	text_of = |compute| TextOf(compute)

	## The static text of a `.rocx` file's `<script>` or `<style>`, as written. Only rocx writes this,
	## and `rocx check` refuses it in an app's hand-written code: it is source, never data.
	source_text : Str -> Html
	source_text = |content| Raw(content)

	## `<!doctype html>`, as a page's document begins.
	doctype : () -> Html
	doctype = || Doctype

	html_of : (() => Html) -> Html
	html_of = |compute| HtmlOf(compute)

	## What a hole (`{x}`, D-070) shows of its value, by its type: text (escaped), a number's digits
	## (`{count}`), or markup as it is. rocx writes `Html.shown(x)` for a hole that reads nothing
	## that changes, and `Html.hole_of(|| Html.hole(x))` for one that does; the compiler picks what to do from
	## `x`'s type, through Roc's encoding: `x.encode(Hole)` is a `Valued` for text and numbers
	## (`Hole.encode_str`, its `encode_*`) and a `Markup` for markup (`Html.encode`), whose `in_hole`
	## is what shows. An attribute's value is encoded the same way (`Html.attr`, D-180), so one value
	## may be both. A value of another type is a compile error at the hole: a record has no `encode`,
	## and a `Bool` (a `Flagged`, for an attribute) no `in_hole`.
	hole : a -> Html where [a.encode : a, Html.Hole -> Try(given, []), given.in_hole : given -> Html]
	hole = |value|
		match value.encode(Hole) {
			Ok(given) => given.in_hole()
		}

	## A hole that reads what changes, run again when it does: rocx writes `Html.hole_of(|| Html.hole(x))`.
	## While what it shows is text alone, the runtime patches the text, as a text hole's
	## (`<!--x-->`); when it is markup, it is a markup hole's range (`<!--html-->`).
	hole_of : (() => Html) -> Html
	hole_of = |compute| HoleOf(compute)

	## A hole that reads nothing that changes (`{x}`, written once): what `Html.hole` shows, marked as a
	## value, not markup written in the file, so a template (`Html.template`) takes it as one of its
	## parts. rocx writes this.
	shown : a -> Html where [a.encode : a, Html.Hole -> Try(given, []), given.in_hole : given -> Html]
	shown = |value| Shown(Html.hole(value))

	## A `.map`'s row as a template (D-084): `site` names where it is written (the module, and where in
	## it), and `markup` is the row. In the browser, once the page is up, the first row made there tells
	## the runtime its skeleton (its elements, the attributes and text written in the file) and each
	## row after sends only its parts (its holes, handlers, keys, attributes from values), which the
	## runtime puts into a copy of the skeleton (while hydrating too, in the engine's own document,
	## whose nodes then claim the server's). On the server and on a phone it is the markup itself. rocx
	## writes this, for a row whose value is markup written in the file: one that may be one shape or
	## another (an `if`, a `match`) is no template.
	template : Str, Html -> Html
	template = |site, markup| Template(site, markup)

	## The same, the row's parts given apart from its markup (D-201), as rocx writes a row whose root
	## is an element: `parts` is what the row doesn't share with every other row of its site (each
	## attribute not written in the file, `Html.part`; each child that isn't an element or text
	## written in the file, `Html.slot`), in the order they are written, and `make` is the row's
	## markup, with each part where it goes (`Html.part_at`, `Html.slot_at`, `Html.kept_at`). Once the
	## runtime has the site's skeleton, the row is its parts and `make` isn't called: nothing of the
	## markup every row shares is built again. The first row made at a site, the server and a phone
	## call it, and the row is `Html.template`'s.
	##
	## `make` is called here, as the row is made, and never kept in the markup: kept, every row's
	## would be reached from the one place that reads markup, which an optimizing build then makes
	## them all a part of, at every depth of the markup it reads.
	template_row! : Str, List(Html.Part), (List(Html.Part) -> Html) => Html
	template_row! = |site, parts, make| {
		answer = Host.template!(site)
		if (answer % 2 == 1) TemplateParts(answer, parts) else Template(site, make(parts))
	}

	## A template's part that is an attribute of a `tag` element (`Html.template_row!`). One written
	## as a literal is a value here: a skeleton's literals are the ones rocx left out of the parts.
	part : Str, Attr -> Html.Part
	part = |tag, attribute|
		match attribute {
			Literal(name, value) => OfAttr(tag, Value(name, value))
			_ => OfAttr(tag, attribute)
		}

	## A template's part that is a child.
	slot : Html -> Html.Part
	slot = |child| OfChild(child)

	## The attribute that is part `at` (`Html.template_row!`'s `make`).
	part_at : List(Html.Part), U64 -> Attr
	part_at = |parts, at|
		match parts.get(at) {
			Ok(OfAttr(_, attribute)) => attribute
			_ => Optional("", "")
		}

	## The child that is part `at`, as a slot whatever it is: a child that turns out to be an element
	## or text (a pure component's markup, say) is still one part, not more of the skeleton.
	slot_at : List(Html.Part), U64 -> Html
	slot_at = |parts, at|
		match parts.get(at) {
			Ok(OfChild(child)) => Slot(child)
			_ => Fragment([])
		}

	## The same for a child rocx knows is neither (a hole, a component put off, a value shown): as
	## it is.
	kept_at : List(Html.Part), U64 -> Html
	kept_at = |parts, at|
		match parts.get(at) {
			Ok(OfChild(child)) => child
			_ => Fragment([])
		}

	## What a name a `match` arm binds reads (D-070: rocx makes it a getter, so the arm stays while
	## its value changes) once its arm no longer holds: never, as the arm is made again first; if it
	## ever is, a failure, the nearest `<Errored>`'s.
	unmatched! : Str => a
	unmatched! = |why| {
		Host.fail!(why)
		crash "unreachable: fail! doesn't return"
	}

	## Markup in a hole is itself (`Html.hole`); an attribute takes none.
	encode : Html, Html.Hole -> Try(Html.Markup, [])
	encode = |self, _| Ok(Markup(self))

	## Markup given to a hole (`Html.encode`'s), which shows it as it is. It has no `fixed`: an
	## attribute's value is never markup.
	Markup := [Markup(Html)].{
		in_hole : Html.Markup -> Html
		in_hole = |Markup(markup)| markup
	}

	## The format a hole's value is encoded in (`Html.hole`), and an attribute's (`Html.attr`): text
	## as it is and a number as its digits (a `Valued`), a `Bool` as whether an attribute is there (a
	## `Flagged`). Nothing else: a record is a compile error.
	Hole := [Hole].{
		encode_str : Html.Hole, Str -> Try(Html.Valued, [])
		encode_str = |_, words| Ok(Valued(words))

		encode_bool : Html.Hole, Bool -> Try(Html.Flagged, [])
		encode_bool = |_, is_on| Ok(Flagged(is_on))

		encode_u8 : Html.Hole, U8 -> Try(Html.Valued, [])
		encode_u8 = |_, number| Ok(Valued(number.to_str()))

		encode_u16 : Html.Hole, U16 -> Try(Html.Valued, [])
		encode_u16 = |_, number| Ok(Valued(number.to_str()))

		encode_u32 : Html.Hole, U32 -> Try(Html.Valued, [])
		encode_u32 = |_, number| Ok(Valued(number.to_str()))

		encode_u64 : Html.Hole, U64 -> Try(Html.Valued, [])
		encode_u64 = |_, number| Ok(Valued(number.to_str()))

		encode_u128 : Html.Hole, U128 -> Try(Html.Valued, [])
		encode_u128 = |_, number| Ok(Valued(number.to_str()))

		encode_i8 : Html.Hole, I8 -> Try(Html.Valued, [])
		encode_i8 = |_, number| Ok(Valued(number.to_str()))

		encode_i16 : Html.Hole, I16 -> Try(Html.Valued, [])
		encode_i16 = |_, number| Ok(Valued(number.to_str()))

		encode_i32 : Html.Hole, I32 -> Try(Html.Valued, [])
		encode_i32 = |_, number| Ok(Valued(number.to_str()))

		encode_i64 : Html.Hole, I64 -> Try(Html.Valued, [])
		encode_i64 = |_, number| Ok(Valued(number.to_str()))

		encode_i128 : Html.Hole, I128 -> Try(Html.Valued, [])
		encode_i128 = |_, number| Ok(Valued(number.to_str()))

		encode_f32 : Html.Hole, F32 -> Try(Html.Valued, [])
		encode_f32 = |_, number| Ok(Valued(number.to_str()))

		encode_f64 : Html.Hole, F64 -> Try(Html.Valued, [])
		encode_f64 = |_, number| Ok(Valued(number.to_str()))

		encode_dec : Html.Hole, Dec -> Try(Html.Valued, [])
		encode_dec = |_, number| Ok(Valued(number.to_str()))
	}

	## Text, or a number's digits (`Html.Hole`'s): a text node in a hole, and an attribute written
	## with it.
	Valued := [Valued(Str)].{
		in_hole : Html.Valued -> Html
		in_hole = |Valued(words)| Text(words)

		fixed : Html.Valued, Str -> Attr
		fixed = |Valued(words), name| Value(name, words)

		computed : Str, (() => Html.Valued) -> Attr
		computed = |name, compute| ValueOf(name, compute)
	}

	## A `Bool` (`Html.Hole`'s): an attribute written bare while true (`disabled`), left out while
	## false. A hole doesn't show one.
	Flagged := [Flagged(Bool)].{
		fixed : Html.Flagged, Str -> Attr
		fixed = |Flagged(is_on), name| Flag(name, is_on)

		computed : Str, (() => Html.Flagged) -> Attr
		computed = |name, compute| FlagOf(name, compute)
	}

	list_of : (() => List(Html)) -> Html
	list_of = |compute| ListOf(compute)

	## Several, side by side: what a fragment (`<>…</>`) is, for plain Roc code.
	join : List(Html) -> Html
	join = |parts| Fragment(parts)

	## Nothing: the empty fragment (`<></>`), for plain Roc code.
	empty : () -> Html
	empty = || Fragment([])

	## An element, as markup in a `.rocx` file makes one. Its tag must be a plain name (an ASCII
	## letter, then letters, digits and `-`), and a `<script>`'s text as a file has it
	## (`source_text`): an element that isn't is never written, nor what is inside it (D-079).
	element : Str, List(Attr), List(Html) -> Html
	element = |tag, attrs, children| Element(tag, attrs, children)

	## An element with no children or closing tag (`<img>`, `<input>`); its tag as `element`'s.
	void : Str, List(Attr) -> Html
	void = |tag, attrs| Void(tag, attrs)

	## An attribute (`name={x}`, D-180), by its value's type, as Solid 2.0 sets one: text as it is,
	## a number's digits, and a `Bool` whether it is there at all (`disabled` while true, left out
	## while false). The compiler picks which from `x`'s type, through Roc's encoding, as a hole's
	## (D-070): `x.encode(Hole)` is a `Valued` or a `Flagged`, whose `fixed` makes the attribute. A
	## value of another type is a compile error: a record has no `encode`, and markup no `fixed`. Its
	## name must be a plain one (an ASCII letter, then letters, digits, `-`, `_`, `.` and `:`), and
	## not `on…`, an inline handler (a handler is `on`'s): one that isn't is never written (D-079).
	## `optional` and the computed ones' names are the same.
	attr : Str, a -> Attr where [a.encode : a, Html.Hole -> Try(given, []), given.fixed : given, Str -> Attr]
	attr = |name, value|
		match value.encode(Hole) {
			Ok(given) => given.fixed(name)
		}

	## An attribute written in the file (`class="row"`): a template's skeleton holds it. rocx writes
	## this; anything else is `Html.attr`.
	attr_literal : Str, Str -> Attr
	attr_literal = |name, value| Literal(name, value)

	## The same as `attr`, computed (`name={x}` reading what changes), patched as it changes: rocx
	## writes `Html.attr_of(name, || Html.attr_value(x))`. Which it is comes from `x`'s type alone
	## (`Valued.computed` or `Flagged.computed`), before it ever runs. The value is encoded inside the
	## closure the file wrote, as a hole's is (`Html.hole_of(|| Html.hole(x))`), and that closure is
	## kept as it is: wrapped in another one, each of a page's computed attributes would be a closure
	## of its own around a different one, which a build with lambda-set specialization (the
	## browser's) takes minutes over on a large page.
	attr_of : Str, (() => given) -> Attr where [given.computed : Str, (() => given) -> Attr]
	attr_of = |name, compute| {
		Kind : given
		Kind.computed(name, compute)
	}

	## A computed attribute's value (`Html.attr_of`'s), encoded in `Html.Hole`'s format as
	## `Html.attr`'s is: text and numbers a `Valued`, a `Bool` a `Flagged`.
	attr_value : a -> given where [a.encode : a, Html.Hole -> Try(given, [])]
	attr_value = |value|
		match value.encode(Hole) {
			Ok(given) => given
		}

	## The value of an attribute that takes its state spelled out (`"true"`, `"false"`, `"mixed"`):
	## an `aria-*` one, `draggable`, `spellcheck`, `contenteditable` and `translate` (D-180). Text or
	## a number, never a `Bool`: Solid's `false` leaves an attribute out and its `true` writes it
	## empty, which for these is another state than the one meant (`aria-expanded` left out says the
	## element doesn't expand at all). rocx writes `Html.attr(name, Html.token(x))` for them, so a
	## `Bool` there is a compile error at the attribute.
	token : a -> Str where [a.encode : a, Html.Hole -> Try(Html.Valued, [])]
	token = |value|
		match value.encode(Hole) {
			Ok(Valued(words)) => words
		}

	## An `<img>` whose `src` is a photo of this site the server makes smaller copies of
	## (`enhanced:src`, D-125): once they are made, the server writes their `srcset`, `sizes` and the
	## photo's `width` and `height` beside its `src`; until then, and in the browser, it is its `src`
	## alone. rocx writes it with the `src`.
	enhanced : Attr
	enhanced = Enhanced

	## An attribute that is there only when its value isn't empty (`name??={…}`), as Svelte leaves
	## out one whose value is undefined.
	optional : Str, Str -> Attr
	optional = |name, value| Optional(name, value)

	## The same, computed: there only while its value isn't empty.
	optional_of : Str, (() => Str) -> Attr
	optional_of = |name, compute| OptionalOf(name, compute)

	## One property of the element's `style` (`style:color={…}`), or a custom property
	## (`style:--size={…}`), joining its static `style`. Data can't write CSS: a name that isn't
	## letters and dashes (or `--` and letters, digits, `_` and `-`) is dropped, and so is a value
	## with anything but letters, digits, spaces and `.,%#()-+` in it, or a function that isn't one
	## that computes a value (`rgb(…)`, `calc(…)`, `var(…)`; never `url(…)`). In `Html.to_str` too,
	## so an email's colour may come from data, as email clients want it: inline, no variables.
	style_var : Str, Str -> Attr
	style_var = |name, value| StyleVar(name, value)

	## The same, computed (`style:color={…}` reading a signal), patched as it changes.
	style_of : Str, (() => Str) -> Attr
	style_of = |name, compute| StyleOf(name, compute)

	## The class `name` when `is_on` is true (`class:name={…}`), joining the element's other classes.
	class_if : Str, Bool -> Attr
	class_if = |name, is_on| ClassIf(name, is_on)

	class_of : Str, (() => Bool) -> Attr
	class_of = |name, compute| ClassOf(name, compute)

	on : Str, (() => {}) -> Attr
	on = |event, handler| On(event, handler)

	on_value : Str, (Str => {}) -> Attr
	on_value = |event, handler| OnValue(event, handler)

	on_checked : Str, (Bool => {}) -> Attr
	on_checked = |event, handler| OnChecked(event, handler)

	## A handler given the key pressed and the modifier keys held (`on:keydown.keys={|keys| …}`):
	## `if keys.mod and keys.key == "Enter" …`.
	on_keys : Str, (Html.Keys => {}) -> Attr
	on_keys = |event, handler| OnKeys(event, handler)

	## A handler for one key (`on:keydown.ArrowUp={…}`), pressed with no modifier key held, or for a
	## combination (`on:keydown.Shift+Enter`, `Mod+K`), pressed with exactly those held: Shift+Enter
	## isn't Enter. `wanted` is the key's name, as the browser has it, after the modifier keys
	## (`Shift`, `Ctrl`, `Alt`, `Meta`, and `Mod`: ⌘ on macOS, Ctrl elsewhere), joined by `+`. A
	## letter is the same in either case, and is the key in its place on the keyboard when the
	## layout types something else there (Alt+K on macOS types ˚). The browser doesn't also do what
	## the key would (an arrow key a game takes doesn't scroll the page; ⌘K doesn't focus its search).
	on_named_key : Str, Str, (() => {}) -> Attr
	on_named_key = |event, wanted, handler| OnNamedKey(event, wanted, handler)

	## A handler that takes over what the browser would do (`on:click.prevent={…}`): the event's
	## default is prevented before it runs, so a link's click goes where the handler says, not to its
	## `href`.
	on_prevent : Str, (() => {}) -> Attr
	on_prevent = |event, handler| OnPrevent(event, handler)

	## A handler given what of the element's content shows (`on:viewport={|view| …}`, a
	## `Html.Viewport`): once the element is on the page, then each time it scrolls or changes size, at
	## most once an animation frame. Nothing runs on the server, which can't measure: render a first
	## view the server and the browser agree on, and let the handler's measure replace it.
	on_viewport : (Html.Viewport => {}) -> Attr
	on_viewport = |handler| OnViewport(handler)

	## A handler told whether any of the element is on the screen (`on:inview={|shown| …}`): once the
	## element is on the page, then each time that changes (an `IntersectionObserver` in a browser).
	## Solid Primitives' `createVisibilityObserver`. Nothing runs on the server, which has no screen:
	## render what shows before it is seen (a section's fade-in starts from the server's markup).
	on_in_view : (Bool => {}) -> Attr
	on_in_view = |handler| OnInView(handler)

	## A handler told how far the element has gone through the screen (`on:passing={|passing| …}`, an
	## `Html.Passing`): once the element is on the page, then as the page scrolls or the element or
	## the screen changes size, at most once an animation frame and only when a share changed. Nothing
	## runs on the server.
	on_passing : (Html.Passing => {}) -> Attr
	on_passing = |handler| OnPassing(handler)

	## A handler given where the pointer is over the element (`on:pointermove.point={|point| …}`, a
	## `Html.Point`: shares of its box). For `pointermove` (and `mousemove`, `touchmove`), at most once an
	## animation frame, with the latest place: a pointer that moves 240 times a second runs it 60 times.
	on_point : Str, (Html.Point => {}) -> Attr
	on_point = |event, handler| OnPoint(event, handler)

	## A handler given each turn of the wheel over the element (`on:wheel.turn={|turn| …}`, an
	## `Html.Turn`: how far, and where the pointer is), at most once an animation frame, with the
	## frame's turns added up. The handler has the wheel: the page doesn't scroll while the pointer
	## is over the element, so give it to what a turn should move or zoom (a chart, a map), not to a
	## page's section. A phone has no wheel: nothing runs there.
	on_turn : Str, (Html.Turn => {}) -> Attr
	on_turn = |event, handler| OnTurn(event, handler)

	## A handler given whether the page shows (`<Document on:visibilitychange.visible={|shown| …} />`):
	## false when its tab is hidden (another tab, the window minimised, the screen locked), true when it
	## shows again.
	on_visible : Str, (Bool => {}) -> Attr
	on_visible = |event, handler| OnChecked(event, handler)

	## A handler given every piece a drag carries but its files (`on:drop.data={|items| …}`), each by
	## its type, in the order they were put on it; a paste's too (`on:paste.data`). `on:drop.value` is
	## its `text/plain` alone.
	on_data : Str, (List(Html.DragItem) => {}) -> Attr
	on_data = |event, handler| OnData(event, handler)

	## A handler given the files dropped (`on:drop.files={|files| …}`), pasted (`on:paste.files`), or
	## chosen in an `<input type="file">` (`on:change.files`): `Html.File`s, each read by its `blob:`
	## URL, which goes when the element that took it does.
	on_files : Str, (List(Html.File) => {}) -> Attr
	on_files = |event, handler| OnFiles(event, handler)

	## What the element's drag carries for other pages and programs, each by its type, put on it as
	## the drag starts: a link dropped in another tab opens, a title in an editor is typed. A drop on
	## this page reads the same items with `on:drop.data`.
	##
	##     drag:data={[{ type: "text/uri-list", value: url }, { type: "text/plain", value: title }]}
	drag_data : List(Html.DragItem) -> Attr
	drag_data = |items| DragData(items)

	## The same, computed: what it says as the drag starts.
	drag_data_of : (() => List(Html.DragItem)) -> Attr
	drag_data_of = |compute| DragDataOf(compute)

	## What a drag of the element shows under the pointer (`drag:image={"ghost-${card.id}"}`): the
	## element with that `id` (hidden or not), drawn as the drag starts, held where the element was
	## taken (a card grabbed a third of the way across is held a third of the way across its image).
	## The same image follows a finger (a drag by touch or a pen).
	drag_image : Str -> Attr
	drag_image = |id| DragImage(id)

	## The same, computed.
	drag_image_of : (() => Str) -> Attr
	drag_image_of = |compute| DragImageOf(compute)

	## The element's name on the page (`key={card.id}`): where one with a key goes and another with the
	## same key comes, in one change of the page, it is the same element, moved, and with
	## `transition:move` it glides from the one's place to the other's. Any value (`key_text`): on a
	## `.map` row's root, it is the row's key too (D-071).
	key : a -> Attr
	key = |id| Key(Html.key_text(id))

	## The same, computed (`key={card.id}` in a `.map`'s row, whose name is a getter).
	key_of : (() => a) -> Attr
	key_of = |compute| KeyOf(|| Html.key_text(compute()))

	## A key as text: a string as it is, any other value as `Str.inspect` writes it (`7`, `Done`).
	key_text : a -> Str
	key_text = |id| {
		inspected = Str.inspect(id)
		if inspected.starts_with("\"") and inspected.ends_with("\"") and inspected != "\"" {
			inspected.drop_prefix("\"").drop_suffix("\"")
		} else {
			inspected
		}
	}

	## An animation the element plays as it comes with a `.map`'s row or the part an `if` or `match` makes (`In`,
	## `transition:in={…}`), as it goes with one (`Out`, `transition:out={…}`), or both (`Both`,
	## `transition={…}`); or as it moves (`Move`, `transition:move={…}`: only its pace counts). See
	## `Transition`.
	transition : [In, Out, Both, Move], Transition -> Attr
	transition = |way, animation| Animate(way, animation)

	## The same, computed (it reads a signal or an accessor): the one it says when the element comes
	## or goes is the one played.
	transition_of : [In, Out, Both, Move], (() => Transition) -> Attr
	transition_of = |way, compute| AnimateOf(way, compute)

	loading : Html, List(Html) -> Html
	loading = |fallback, children| Loading(fallback, children)

	errored : (Str, (() => {}) -> Html), List(Html) -> Html
	errored = |fallback, children| Errored(fallback, children)

	## The part a hole's `if` or `match` makes, as Solid's `<Show>` and `<Switch>` make
	## theirs: `case!` names the branch that holds (`Ok(name)`; `Err(None)`: none, the fallback), and a
	## change of the name makes the part anew; `made!` makes the branch's part, as a component is made
	## (where it is rendered, once, its reads untracked). A level of the page (D-040) is one too.
	switched : (() => Try(Str, [None])), (() => Html), Html -> Html
	switched = |case!, made!, fallback| Switched(case!, made!, fallback)

	## What rocx writes for a hole's `if` or `match` that reads what changes (D-070): the part the
	## branch `case!` names makes (`made!`), made anew when the name changes, as `switched`'s is; but
	## no level of the page (D-040), so a read of where it is in it belongs to the level around it.
	branched : (() => Try(Str, [None])), (() => Html) -> Html
	branched = |case!, made!| Branched(case!, made!)

	## Rows, by key (`rows!`, `rows_at!`): `rows!`, given the list's id, says which rows there are
	## now, and how to make each (unless `known`: the page shows it already); the runtime keeps a row
	## while its key is there, and moves it.
	each : (U64 => List({ key : Str, row : () => Html, known : Bool })), Html -> Html
	each = |made!, fallback| Each(made!, fallback)

	## What rocx writes for a hole's `.map` whose list reads what changes (D-071):
	##
	##     {...todos!().map(|todo| <li key={todo.id}>{todo.text}</li>)}
	##
	## is a row per key (the row's root's `key`), made once, moved as the list changes, and dropped
	## with its key, as Solid 2.0's `<For>` keeps them. Roc's values have no identity, so the row says
	## its key. The row's name reads its item now (rocx makes it a getter, as a match arm's names), and
	## `.map_with_index(|todo, i| …)`'s index, which changes as rows move, too. `keyed` may read what
	## changes. Each time the list is read again, a row is told its item changed only when it isn't `==`
	## the one it had, and then its holes that read it run again (a value a node has already is no patch).
	rows! : (() => List(a)), (a => k), ((() => a), (() => U64) => Html) => Html where [a.is_eq : a, a -> Bool]
	rows! = |items!, keyed, make| {
		rows_now! = |id| {
			items = items!()
			var $inspected = List.with_capacity(items.len())
			for item in items {
				$inspected = $inspected.append(Html.key_text(keyed(item)))
			}
			keys = Host.row_keys!($inspected)
			var $rows = List.with_capacity(items.len())
			var $index = 0.U64
			for item in items {
				row_key = keys.get($index) ?? $index.to_str()
				$rows = $rows.append(Html.row!(id, row_key, item, |item!| make(item!, || Host.row_index!(id, row_key))))
				$index = $index + 1
			}
			$rows
		}
		Each(rows_now!, Html.empty())
	}

	## A `.map_with_index` whose row's key is its index (`key={i}`, D-071): a row per position (Solid's
	## old `<Index>`), its name reading the item there now; its index, the position's, a value.
	rows_at! : (() => List(a)), ((() => a), U64 => Html) => Html where [a.is_eq : a, a -> Bool]
	rows_at! = |items!, make| {
		rows_now! = |id| {
			var $rows = []
			var $index = 0.U64
			for item in items!() {
				at = $index
				$rows = $rows.append(Html.row!(id, at.to_str(), item, |item!| make(item!, at)))
				$index = $index + 1
			}
			$rows
		}
		Each(rows_now!, Html.empty())
	}

	## A row: its item kept by the host under its key (so the row's name reads the item there now),
	## how to make the row, and whether the page shows it already (`known`: the runtime keeps it).
	row! : U64, Str, a, ((() => a) => Html) => { key : Str, row : () => Html, known : Bool } where [a.is_eq : a, a -> Bool]
	row! = |id, row_key, item, make| {
		boxed = Box.box(|| item)
		last = Box.unbox(Host.row_last!(id, row_key, boxed))
		known = Host.row_set!(id, row_key, boxed, last() == item)
		item! = || {
			current = Box.unbox(Host.row_get!(Kept(id), row_key))
			current()
		}
		{ key: row_key, row: || make(item!), known }
	}

	## A component, as Solid runs one: where it is rendered, once, its reads not tracked. rocx writes
	## a component's call (`<Picks />`) inside one, so what it reads from a context is what is above
	## the place it is rendered. Its value props are getters (D-039): `<Shows label={word!()} />` is
	## `Html.component(|| Shows.view!({ label: || word!() }))`, and the component reads `label!()`
	## where its code reads `label`, so a hole that reads it is patched and the component is kept.
	component : (() => Html) -> Html
	component = |run!| Component(run!)

	## A `<Lazy>` part (D-254), which rocx writes as `Html.lazy(name, Box.box(|| { mark: …, children:
	## […] }))`: `name` is the part's name in the app (eight hex digits), and the box is what the
	## compiler erases, so the part's code is reached through it alone and a browser's split wasm
	## holds it in chunks of its own (`rocx build`). It is an `if`'s part whose case is the part's
	## code (`Host.part!`): made once its code is in, and until then waiting as a read does, the
	## nearest `<Loading>` showing its fallback; a chunk that can't be had fails it into the nearest
	## `<Errored>`. A case that didn't wait is static, so the server writes no comments around it.
	lazy : Str, Box(() => Lazy) -> Html
	lazy = |name, boxed|
		Branched(
			|| {
				Host.part!(name)
				Ok(name)
			},
			|| Fragment(Box.unbox(boxed)().children),
		)

	## What a `<Lazy>` part's box answers: what is inside, and a text nothing reads,
	## `rocx:lazy part <name>`, by which the split finds the box's function (`split/`'s `parts`).
	Lazy : { mark : Str, children : List(Html) }

	## What the dev bar's provider gives each component with variants (D-209): which variant to show
	## (0 for the default), and where to say that the component is on the page and is gone again.
	## Variants.root! provides it, under the name `Variants.context`.
	VariantsStore : { chosen! : Str => U64, show! : { key : Str, title : Str, names : List(Str) } => {}, hide! : Str => {} }

	## A component with variants (`<variant name="Behind">` blocks beside its `view!`, D-209): the one
	## the dev bar picked, made anew when the pick changes. rocx writes this as such a component's
	## `view!`; `render!` makes the variant at an index (0 is the component's own `view!`, then each
	## `<variant>` in order). `which` tells the component apart (`Landing/Proof.Proof`), `title` is
	## what the bar calls it, `names` are its variants'. Where no provider is (nothing above
	## Variants.root!: a story, a phone), it is the default; on the server too, which knows no pick.
	variants! : Str, Str, List(Str), (U64 => Html) => Html
	variants! = |which, title, names, render!| {
		found = Host.context_find!("Variants.context")
		if found == 0 {
			render!(0)
		} else {
			made : () -> Html.VariantsStore
			made = Box.unbox(Host.context_get!(Kept(found)))
			store = made()
			# On the page, the bar lists it; gone, it doesn't (an effect: never on the server).
			shown! = || {
				(store.show!)({ key: which, title: title, names: names })
				""
			}
			Host.effect_new!(Box.box(|| Host.keep!(Box.box(shown!)).to_str()))
			Host.cleanup!(
				Box.box(
					|| {
						(store.hide!)(which)
						""
					},
				),
			)
			Branched(|| Ok((store.chosen!)(which).to_str()), || render!((store.chosen!)(which)))
		}
	}

	## Reads, saying where (`Ui/Chart.rocx:44:39`): a dev build (`rocx dev`, `rocx generate --dev`)
	## writes each accessor a component's body calls (`goal!()`) as `Html.read_at!("…", goal!)`, so
	## the browser's runtime can say where a read made once, as the component runs, is (Solid 2.0's
	## dev warning: what shows won't follow it). rocx writes this; any other build has none.
	read_at! : Str, (() => a) => a
	read_at! = |place, read!| {
		outer = Host.read_at!(place)
		value = read!()
		_ = Host.read_at!(outer)
		value
	}

	## The document's title (`<Title>`, `Title.view!`): the text `children` say (their text, and
	## what their holes compute), told to the runtime by a hole of its own, which renders nothing,
	## so it is told again when what it read changes, and taken back when its part goes. The last
	## one rendered that is still there is the title: in the browser `document.title`, and, as the
	## server renders a page, a `<title data-rocx>` it puts first in `<head>`, before the root
	## layout's own `<title>`, which stands when there is none.
	document_title : List(Html) -> Html
	document_title = |children|
		TextOf(
			|| {
				Host.title!(plain!(children))
				""
			},
		)

	## `<Meta>`, `<Link>` and `<Style>` (@solidjs/meta's): `tag`, an element (rocx writes it, its
	## attributes an element's: `<Meta name="description" content={post!().summary} />`) in the
	## document's `<head>`, from anywhere in the page, while it is rendered. A text hole of its own
	## that renders nothing where it is (`<!--x--><!--/x-->`), whose run computes the element's
	## attributes and text (so it tracks what they read) and tells the runtime its markup
	## (`Host.head!`). They are in the order they first ran (a layout's before its page's), before
	## `</head>`; a `<Meta>` with the same `name` (or `property`), `http-equiv`, `charset` or
	## `itemprop`, and `media`, as one before it takes that one's place, as @solidjs/meta's do. A
	## `<Link>` or a `<Style>` is never taken out for another.
	document_head : Html -> Html
	document_head = |tag|
		TextOf(
			|| {
				now = head_filled!(tag)
				Host.head!(head_key(now), head_markup(now))
				""
			},
		)

	## Handlers on the whole document (`<Document on:keydown.Mod+K={open!} />`), written as an
	## element's are: attached where it is rendered, and taken off when that
	## goes (an `if`'s branch switched, a row going), as Solid's `makeEventListener` is. Nothing on the
	## page, on the server or in the browser.
	on_document : List(Attr) -> Html
	on_document = |handlers| Listen("document", handlers)

	## The same, on the window (`<Window on:resize={…} />`): its resizes, its scrolls, `online` and
	## `offline`.
	on_window : List(Attr) -> Html
	on_window = |handlers| Listen("window", handlers)

	## What is inside, given a context's value (its name, and the id the runtime keeps it by).
	provided : Str, U64, List(Html) -> Html
	provided = |name, value, children| Provided(name, value, children)

	## What is inside, rendered on the server only (`<NoHydration>`, Solid's name): as static markup,
	## every hole run once and written without its comments, between `<!--nohydration-->` and
	## `<!--/nohydration-->`. The browser keeps the server's nodes there and never builds, adopts or
	## patches them. In the browser's copy of a `.rocx` file, rocx leaves this with no children (a
	## placeholder), so what is inside isn't in the wasm. A handler inside would never run: rocx
	## refuses one written inside, and the server refuses to render one a component put there.
	no_hydration : List(Html) -> Html
	no_hydration = |children| NoHydration(children)

	## A story a dev build shows (D-258): what is inside, between comments of its own that the server
	## writes and the browser claims (`<!--story-->…<!--/story-->`), so a story's `test` is given its
	## part of the page alone. rocx writes it around each story in Generated/Root and Generated/Paged;
	## nothing else does.
	story : List(Html) -> Html
	story = |children| Story(children)

	## Markup with nothing to run in it as HTML, as the server renders it: an email's HTML, or what
	## an `expect` compares. A computation (a hole that reads a signal), an `if`'s part, a `.map`'s rows
	## or a component needs the runtime: here it is an error.
	to_str : Html -> Str
	to_str = |node| static_str(node, Bool.False)

	## The markup as JSON for the runtime, each computation, handler and fallback kept by it (its id
	## in the JSON). Static parts are plain: `{"t":"e","tag":…,"a":[…],"c":[…]}`, `{"t":"s","v":…}`,
	## `{"t":"raw","v":…}` (a `<script>`'s or `<style>`'s text, as written), `{"t":"doctype"}`;
	## holes name what they run: `{"t":"x","r":id}` text, `{"t":"h","r":id}` markup, `{"t":"hx","r":id}`
	## either (`Html.hole_of`: its run answers a JSON string while it shows text alone, else markup), `{"t":"l","r":id}` a list; boundaries hold their parts, and so does `{"t":"nh","c":[…]}`, a `<NoHydration>`.
	serialize! : Html => Str
	serialize! = |node|
		match node {
			Element(tag, attrs, children) => "{\"t\":\"e\",\"tag\":${json_str(tag)},\"a\":[${attributes!(tag, unfilled(tag, attrs))}],\"c\":[${nodes!(children)}]}"
			Void(tag, attrs) => "{\"t\":\"e\",\"tag\":${json_str(tag)},\"a\":[${attributes!(tag, unfilled(tag, attrs))}],\"c\":[]}"
			Text(content) => "{\"t\":\"s\",\"v\":${json_str(content)}}"
			Raw(content) => "{\"t\":\"raw\",\"v\":${json_str(content)}}"
			Doctype => "{\"t\":\"doctype\"}"
			TextOf(compute) => "{\"t\":\"x\",\"r\":${keep!(|| json_str(compute()))}}"
			HtmlOf(compute) => "{\"t\":\"h\",\"r\":${keep!(|| serialize!(compute()))}}"
			# What it shows: its text alone as a JSON string (as a text hole's, `"…"`), or its markup's JSON.
			HoleOf(compute) => "{\"t\":\"hx\",\"r\":${
				keep!(
					|| match compute() {
						Text(content) => json_str(content)
						Shown(Text(content)) => json_str(content)
						markup => serialize!(markup)
					},
				)
			}}"
			ListOf(compute) => "{\"t\":\"l\",\"r\":${keep!(|| "[${nodes!(compute())}]")}}"
			Fragment(parts) => "{\"t\":\"f\",\"c\":[${nodes!(parts)}]}"
			Loading(fallback, children) => "{\"t\":\"loading\",\"fallback\":${part_json!(fallback)},\"c\":[${nodes!(children)}]}"
			Errored(fallback, children) => {
				shown! = || {
					boundary = Host.boundary!({})
					serialize!(fallback(Host.problem!({}), || Host.retry!(boundary)))
				}
				"{\"t\":\"errored\",\"r\":${keep!(shown!)},\"c\":[${nodes!(children)}]}"
			}
			# A hole's if or match's part (D-070), a level's: what `r` answers is the case's name (`"#…"`:
			# never empty, so truthy), and the runtime makes the part anew when it changes.
			Switched(case!, made, fallback) => "{\"t\":\"show\",\"r\":${keep!(|| case_json!(case!))},\"with\":${keep!(|| serialize!(made()))},\"fallback\":${part_json!(fallback)}}"
			Branched(case!, made) => "{\"t\":\"show\",\"b\":1,\"r\":${keep!(|| case_json!(case!))},\"with\":${keep!(|| serialize!(made()))},\"fallback\":{\"t\":\"f\",\"c\":[]}}"
			Each(made_rows!, fallback) => {
				id = Host.for_new!({})
				listed! = || {
					rows = made_rows!(id)
					var $out = List.with_capacity(rows.len())
					for entry in rows {
						row = entry.row
						# A row the page shows already is kept: its key alone says so (`known`), with no box
						# to make it again; a new one's key comes with the box that makes it.
						$out = $out.append(if (entry.known) json_str(entry.key) else "{\"k\":${json_str(entry.key)},\"r\":${keep!(|| serialize!(row()))}}")
					}
					"[${Str.join_with($out, ",")}]"
				}
				"{\"t\":\"for\",\"id\":${id.to_str()},\"r\":${keep!(listed!)},\"fallback\":${part_json!(fallback)}}"
			}
			Component(run!) => "{\"t\":\"c\",\"r\":${keep!(|| serialize!(run!()))}}"
			Provided(name, value, children) => "{\"t\":\"ctx\",\"n\":${json_str(name)},\"v\":${value.to_str()},\"c\":[${nodes!(children)}]}"
			NoHydration(children) => "{\"t\":\"nh\",\"c\":[${nodes!(children)}]}"
			Story(children) => "{\"t\":\"story\",\"c\":[${nodes!(children)}]}"
			Listen(target, handlers) => "{\"t\":\"listen\",\"to\":${json_str(target)},\"a\":[${attributes!(target, handlers)}]}"
			Shown(markup) => serialize!(markup)
			Slot(markup) => serialize!(markup)
			Template(site, markup) => template!(site, markup)
			# A row whose site's skeleton the runtime has (`Html.template_row!`): its parts alone.
			TemplateParts(answer, parts) => "{\"t\":\"tpl\",\"s\":${(answer // 2).to_str()},\"p\":[${part_list!(parts)}]}"
		}
}

## A template's markup for the runtime (`Html.template`, D-084): as it is (`serialize!`) where the
## runtime makes no templates (the server, a phone: `Host.template!` answers 0) or a skeleton can't
## hold it (`templatable`); else `{"t":"tpl","s":id,"p":[…]}`, its parts in its skeleton's slots'
## order, with its skeleton (`"k"`) the first time the runtime is told of it.
##
## A site's markup is the same elements and written attributes every time (rocx writes a template
## where a row's value is markup written in the file, not an `if` or a `match`, as the row or as a
## block's last expression), so once the runtime has the site's skeleton (an odd answer), a row is
## its parts alone: its own elements are neither read nor checked (`templatable`) again, as the copy
## is made of the skeleton's, which were.
template! : Str, Html => Str
template! = |site, markup| {
	rooted =
		match markup {
			Element(_, _, _) => Bool.True
			Void(_, _) => Bool.True
			_ => Bool.False
		}
	answer = if (rooted) Host.template!(site) else 0
	if answer % 2 == 1 {
		"{\"t\":\"tpl\",\"s\":${(answer // 2).to_str()},\"p\":[${Str.join_with(parts!(markup, []), ",")}]}"
	} else if answer != 0 and templatable(markup) {
		"{\"t\":\"tpl\",\"s\":${(answer // 2).to_str()},\"k\":${skeleton(markup)},\"p\":[${Str.join_with(parts!(markup, []), ",")}]}"
	} else {
		Html.serialize!(markup)
	}
}

## A template's parts as the runtime reads them, in their order: each as `parts!` writes it.
part_list! : List(Html.Part) => Str
part_list! = |parts| {
	var $out = List.with_capacity(parts.len())
	for one in parts {
		$out =
			$out.append(
				match one {
					OfAttr(tag, attribute) => attribute!(tag, attribute)
					OfChild(child) => Html.serialize!(child)
				},
			)
	}
	Str.join_with($out, ",")
}

## Whether a skeleton can hold markup: an element at its root, no element whose content the
## browser doesn't read as markup (`script`, `style`, `title`, `textarea`), which the runtime makes
## its own way, and no name markup can't have (D-079), which only `element` leaves out.
templatable : Html -> Bool
templatable = |node|
	match node {
		Element(tag, attrs, children) => !unparsed.contains(tag) and written(tag, children) and literals_plain(attrs) and children.all(|child| skeletal(child))
		Void(tag, attrs) => !unparsed.contains(tag) and written(tag, []) and literals_plain(attrs)
		_ => Bool.False
	}

## Whether the attributes written in the file have names markup may have.
literals_plain : List(Html.Attr) -> Bool
literals_plain = |attrs|
	attrs.all(
		|attribute|
			match attribute {
				Literal(name, _) => plain_name(name, Bool.True)
				_ => Bool.True
			},
	)

## A child a skeleton holds as one of its own elements: an element, its own children checked too.
skeletal : Html -> Bool
skeletal = |child|
	match child {
		Element(_, _, _) => templatable(child)
		Void(_, _) => templatable(child)
		_ => Bool.True
	}

unparsed : List(Str)
unparsed = ["script", "style", "title", "textarea"]

## A template's skeleton: its elements, with the attributes written in the file (`Literal`) and a
## slot (`["?"]`) for each other, and the text written in the file, a slot (`{"t":"?"}`) for any
## other child (a hole, a component, a value's text).
skeleton : Html -> Str
skeleton = |node|
	match node {
		Element(tag, attrs, children) => "{\"t\":\"e\",\"tag\":${json_str(tag)},\"a\":[${skeleton_attributes(tag, unfilled(tag, attrs))}],\"c\":[${Str.join_with(children.map(skeleton_child), ",")}]}"
		Void(tag, attrs) => "{\"t\":\"e\",\"tag\":${json_str(tag)},\"a\":[${skeleton_attributes(tag, unfilled(tag, attrs))}],\"c\":[]}"
		_ => "{\"t\":\"?\"}"
	}

skeleton_child : Html -> Str
skeleton_child = |child|
	match child {
		Element(_, _, _) => skeleton(child)
		Void(_, _) => skeleton(child)
		Text(content) => "{\"t\":\"s\",\"v\":${json_str(content)}}"
		_ => "{\"t\":\"?\"}"
	}

skeleton_attributes : Str, List(Html.Attr) -> Str
skeleton_attributes = |tag, attrs|
	Str.join_with(
		attrs.map(
			|attribute|
				match attribute {
					Literal(name, value) => "[\"v\",${json_str(name)},${json_str(safe_value(tag, name, value))}]"
					_ => "[\"?\"]"
				},
		),
		",",
	)

## A template's parts, in its skeleton's slots' order: an element's attributes not written in the
## file, then its children's (an element's own, in turn), each as `serialize!` writes it.
parts! : Html, List(Str) => List(Str)
parts! = |node, out|
	match node {
		Element(tag, attrs, children) => {
			var $out = attribute_parts!(tag, unfilled(tag, attrs), out)
			for child in children {
				$out =
					match child {
						Element(_, _, _) => parts!(child, $out)
						Void(_, _) => parts!(child, $out)
						Text(_) => $out
						_ => $out.append(Html.serialize!(child))
					}
			}
			$out
		}
		Void(tag, attrs) => attribute_parts!(tag, unfilled(tag, attrs), out)
		_ => out.append(Html.serialize!(node))
	}

attribute_parts! : Str, List(Html.Attr), List(Str) => List(Str)
attribute_parts! = |tag, attrs, out| {
	var $out = out
	for attribute in attrs {
		$out =
			match attribute {
				Literal(_, _) => $out
				_ => $out.append(attribute!(tag, attribute))
			}
	}
	$out
}

## Markup's text, its holes computed (`<Title>`'s children): what `textContent` would say.
plain! : List(Html) => Str
plain! = |parts| {
	var $out = ""
	for part in parts {
		said =
			match part {
				Text(content) => content
				TextOf(compute) => compute()
				Element(_, _, children) => plain!(children)
				Fragment(children) => plain!(children)
				NoHydration(children) => plain!(children)
				Shown(markup) => plain!([markup])
				Slot(markup) => plain!([markup])
				Template(_, markup) => plain!([markup])
				HtmlOf(compute) => plain!([compute()])
				HoleOf(compute) => plain!([compute()])
				ListOf(compute) => plain!(compute())
				_ => ""
			}
		$out = $out.concat(said)
	}
	$out
}

## A `<Meta>`, `<Link>` or `<Style>`'s element as it is now: its computed attributes run (so its
## hole tracks what they read), and its text (a `<Style>`'s CSS) read.
head_filled! : Html => Html
head_filled! = |element|
	match element {
		Void(tag, attrs) => Void(tag, filled_attributes!(attrs))
		Element(tag, attrs, children) => Element(tag, filled_attributes!(attrs), [Raw(raw_text!(children))])
		_ => element
	}

## Attributes with each computed one run: static ones.
filled_attributes! : List(Html.Attr) => List(Html.Attr)
filled_attributes! = |attrs| {
	var $out = []
	for attribute in attrs {
		now =
			match attribute {
				ValueOf(name, compute) =>
					match compute() {
						Valued(words) => Value(name, words)
					}
				OptionalOf(name, compute) => Optional(name, compute())
				FlagOf(name, compute) =>
					match compute() {
						Flagged(is_on) => Flag(name, is_on)
					}
				ClassOf(name, compute) => ClassIf(name, compute())
				StyleOf(name, compute) => StyleVar(name, compute())
				other => other
			}
		$out = $out.append(now)
	}
	$out
}

## The text of an element whose content isn't markup (`<style>`): as written (`Html.source_text`)
## and as its holes say, never escaped, with nothing that could close it (`</` becomes `<\/`, which
## CSS reads as the same).
raw_text! : List(Html) => Str
raw_text! = |parts| {
	var $out = ""
	for part in parts {
		said =
			match part {
				Raw(content) => content
				Text(content) => content
				Shown(markup) => raw_text!([markup])
				Slot(markup) => raw_text!([markup])
				Template(_, markup) => raw_text!([markup])
				TextOf(compute) => compute()
				Fragment(children) => raw_text!(children)
				HtmlOf(compute) => raw_text!([compute()])
				HoleOf(compute) => raw_text!([compute()])
				ListOf(compute) => raw_text!(compute())
				_ => ""
			}
		$out = $out.concat(said)
	}
	$out.replace_each("</", "<\\/")
}

## A head element's markup: `data-rocx` first, so hydrating passes over it.
head_markup : Html -> Str
head_markup = |element|
	match element {
		Void(tag, attrs) => static_str(Void(tag, [Flag("data-rocx", Bool.True)].concat(attrs)), Bool.True)
		Element(tag, attrs, children) => static_str(Element(tag, [Flag("data-rocx", Bool.True)].concat(attrs), children), Bool.True)
		_ => ""
	}

## What a later `<Meta>` takes the place of an earlier one by (@solidjs/meta's): its `name` (or
## `property`, the same), `http-equiv`, `charset` or `itemprop`, with its `media`. "" for any
## other element, and a `<meta>` with none of them: kept beside the others.
head_key : Html -> Str
head_key = |element|
	match element {
		Void("meta", attrs) => {
			valued = |wanted|
				attrs.keep_oks(
					|attribute|
						match attribute {
							Value(name, value) if name.caseless_ascii_equals(wanted) => Ok(value)
							Literal(name, value) if name.caseless_ascii_equals(wanted) => Ok(value)
							Optional(name, value) if name.caseless_ascii_equals(wanted) and !value.is_empty() => Ok(value)
							Flag(name, on) if name.caseless_ascii_equals(wanted) and on => Ok("")
							_ => Err(NotIt)
						},
				).first()
			media =
				match valued("media") {
					Ok(value) => " media=${value}"
					Err(_) => ""
				}
			named =
				match (valued("name"), valued("property"), valued("http-equiv"), valued("charset"), valued("itemprop")) {
					(Ok(name), _, _, _, _) => "name=${name}"
					(_, Ok(name), _, _, _) => "name=${name}"
					(_, _, Ok(equiv), _, _) => "http-equiv=${equiv.with_ascii_lowercased()}"
					(_, _, _, Ok(_), _) => "charset"
					(_, _, _, _, Ok(prop)) => "itemprop=${prop}"
					_ => ""
				}
			if (named.is_empty()) "" else "meta ${named}${media}"
		}
		_ => ""
	}

## What an `if`'s or `match`'s part shows, and a fallback (a `<Loading>`'s), for its JSON:
## made when it shows, as a component is (`{"t":"c"}`): where it is rendered, once, its reads
## untracked, owned by its part, and made again each time it shows again. So a value prop in it is
## read then, not when the page was. Nothing to make for none (`Html.empty`, a fallback's default).
## A `.map`'s rows and an `if`'s or `match`'s part are made when they come too, by computations
## of their own (`"r"`, `"with"`).
part_json! : Html => Str
part_json! = |part| {
	later = "{\"t\":\"c\",\"r\":${keep!(|| Html.serialize!(part))}}"
	match part {
		Fragment(parts) => if (parts.is_empty()) "{\"t\":\"f\",\"c\":[]}" else later
		_ => later
	}
}

## A case's name as the runtime compares it (`"#name"`), or `false` when none holds.
case_json! : (() => Try(Str, [None])) => Str
case_json! = |case!|
	match case!() {
		Ok(name) => json_str("#${name}")
		Err(_) => "false"
	}

## Runs a handler; a handler answers nothing.
handled! : (() => {}) => Str
handled! = |handler| {
	handler()
	""
}

keep! : (() => Str) => Str
keep! = |run| Host.keep!(Box.box(run)).to_str()

nodes! : List(Html) => Str
nodes! = |parts| {
	var $out = List.with_capacity(parts.len())
	for part in parts {
		$out = $out.append(Html.serialize!(part))
	}
	Str.join_with($out, ",")
}

## An element's attributes, `tag`'s (which URLs it may have depends on it: `safe_value`).
attributes! : Str, List(Html.Attr) => Str
attributes! = |tag, attrs| {
	var $out = List.with_capacity(attrs.len())
	for attribute in attrs {
		$out = $out.append(attribute!(tag, attribute))
	}
	Str.join_with($out, ",")
}

## One of them, as the runtime reads it: `[kind, name, value]` (a handler's or a computed one's value
## the id of the box the runtime keeps).
attribute! : Str, Html.Attr => Str
attribute! = |tag, attribute|
	match attribute {
		Value(name, value) => "[\"v\",${json_str(name)},${json_str(safe_value(tag, name, value))}]"
		Literal(name, value) => "[\"v\",${json_str(name)},${json_str(safe_value(tag, name, value))}]"
		ValueOf(name, compute) =>
			"[\"vo\",${json_str(name)},${
				keep!(
					|| match compute() {
						Valued(words) => json_str(safe_value(tag, name, words))
					},
				)
			}]"
		Optional(name, value) => "[\"o\",${json_str(name)},${json_str(safe_value(tag, name, value))}]"
		OptionalOf(name, compute) => "[\"oo\",${json_str(name)},${keep!(|| json_str(safe_value(tag, name, compute())))}]"
		StyleVar(name, value) => "[\"sv\",${json_str(name)},${json_str(safe_style(name, value))}]"
		StyleOf(name, compute) =>
			if plain_property(name) {
				"[\"so\",${json_str(name)},${keep!(|| json_str(safe_css(compute())))}]"
			} else {
				"[\"sv\",${json_str(name)},\"\"]"
			}
		Flag(name, is_on) => "[\"f\",${json_str(name)},${if (is_on) "true" else "false"}]"
		FlagOf(name, compute) =>
			"[\"fo\",${json_str(name)},${
				keep!(
					|| match compute() {
						Flagged(is_on) => if (is_on) "true" else "false"
					},
				)
			}]"
		ClassIf(name, is_on) => "[\"ci\",${json_str(name)},${if (is_on) "true" else "false"}]"
		ClassOf(name, compute) => "[\"co\",${json_str(name)},${keep!(|| if (compute()) "true" else "false")}]"
		On(event, handler) => "[\"on\",${json_str(event)},${keep!(|| handled!(handler))}]"
		OnValue(event, handler) => "[\"on\",${json_str(event)},${keep!(|| handled!(|| handler(Host.event_value!({}))))}]"
		OnChecked(event, handler) => "[\"on\",${json_str(event)},${keep!(|| handled!(|| handler(Host.event_value!({}) == "true")))}]"
		OnKeys(event, handler) => "[\"onk\",${json_str(event)},${keep!(|| handled!(|| handler(keys_of(Host.event_value!({})))))},\"keys\"]"
		OnNamedKey(event, wanted, handler) => "[\"on\",${json_str(event)},${keep!(|| handled!(handler))},${json_str(wanted)}]"
		OnPrevent(event, handler) => "[\"onp\",${json_str(event)},${keep!(|| handled!(handler))}]"
		OnViewport(handler) => "[\"view\",\"viewport\",${keep!(|| handled!(|| handler(Host.event_viewport!({}))))}]"
		OnInView(handler) => "[\"view\",\"inview\",${keep!(|| handled!(|| handler(Host.event_value!({}) == "true")))}]"
		OnPassing(handler) => "[\"view\",\"passing\",${keep!(|| handled!(|| handler(Host.event_passing!({}))))}]"
		OnPoint(event, handler) => "[\"pt\",${json_str(event)},${keep!(|| handled!(|| handler(Host.event_point!({}))))}]"
		OnTurn(_, handler) => "[\"pt\",\"turn\",${keep!(|| handled!(|| handler(Host.event_turn!({}))))}]"
		OnData(event, handler) => "[\"on\",${json_str(event)},${keep!(|| handled!(|| handler(Host.event_drag_items!({}))))},\".data\"]"
		OnFiles(event, handler) => "[\"on\",${json_str(event)},${keep!(|| handled!(|| handler(Host.event_files!({}))))},\".files\"]"
		DragData(items) => "[\"dd\",\"data\",${json_str(items_json(items))}]"
		DragDataOf(compute) => "[\"ddo\",\"data\",${keep!(|| json_str(items_json(compute())))}]"
		DragImage(id) => "[\"dd\",\"image\",${json_str(id)}]"
		DragImageOf(compute) => "[\"ddo\",\"image\",${keep!(|| json_str(compute()))}]"
		Key(id) => "[\"k\",${json_str(id)}]"
		KeyOf(compute) => "[\"ko\",${keep!(|| json_str(compute()))}]"
		Animate(way, animation) => "[\"tr\",${way_name(way)},${animation.json()}]"
		AnimateOf(way, compute) => "[\"tro\",${way_name(way)},${keep!(|| compute().json())}]"
		Enhanced => "[\"e\"]"
	}

## An element's attributes, without an `<input type="password">`'s `value`: what was typed in one is
## never written into a page (a form filled in again after a refused post, say), whatever the
## component says.
unfilled : Str, List(Html.Attr) -> List(Html.Attr)
unfilled = |tag, attrs| {
	secret = |attribute|
		match attribute {
			Value("type", kind) => kind.with_ascii_lowercased() == "password"
			Literal("type", kind) => kind.with_ascii_lowercased() == "password"
			_ => Bool.False
		}
	filled = |attribute|
		match attribute {
			Value(name, _) => name == "value"
			Literal(name, _) => name == "value"
			ValueOf(name, _) => name == "value"
			Optional(name, _) => name == "value"
			OptionalOf(name, _) => name == "value"
			_ => Bool.False
		}
	if tag == "input" and attrs.any(secret) {
		attrs.keep_if(|attribute| !filled(attribute))
	} else {
		attrs
	}
}

## Which way a transition plays, as the runtime names it.
way_name : [In, Out, Both, Move] -> Str
way_name = |way|
	match way {
		In => "\"in\""
		Out => "\"out\""
		Both => "\"both\""
		Move => "\"move\""
	}

## Markup with nothing to run in it as HTML (`Html.to_str`), `quiet` inside a `<NoHydration>`,
## where the server writes no comments but the region's own.
static_str : Html, Bool -> Str
static_str = |node, quiet|
	match node {
		# A name markup can't have is never written (D-079).
		Element(tag, _, children) if !written(tag, children) => ""
		Void(tag, _) if !written(tag, []) => ""
		Element(tag, attrs, children) => {
			open = "<${tag}${static_attributes(tag, unfilled(tag, attrs))}>"
			if (void_elements.contains(tag)) open else "${open}${static_content(tag, attrs, children, quiet)}</${tag}>"
		}
		Void(tag, attrs) => {
			open = "<${tag}${static_attributes(tag, unfilled(tag, attrs))}>"
			if (void_elements.contains(tag)) open else "${open}${static_content(tag, attrs, [], quiet)}</${tag}>"
		}
		Text(content) => escape(content)
		Raw(content) => content
		Doctype => "<!doctype html>"
		Fragment(parts) => static_nodes(parts, quiet)
		Loading(_, children) => marked("loading", static_nodes(children, quiet), quiet)
		Errored(_, children) => marked("errored", static_nodes(children, quiet), quiet)
		Provided(_, _, children) => static_nodes(children, quiet)
		NoHydration(children) => marked("nohydration", static_nodes(children, Bool.True), quiet)
		Story(children) => marked("story", static_nodes(children, quiet), quiet)
		Shown(markup) => static_str(markup, quiet)
		Slot(markup) => static_str(markup, quiet)
		Template(_, markup) => static_str(markup, quiet)
		# Handlers on the document or the window: nothing on the page.
		Listen(_, _) => ""
		_ => crash "Html.to_str renders markup with nothing to run in it: a computation, an if's part, a .map's rows or a component needs the runtime"
	}

## `inner` between a part's comments (`<!--label-->…<!--/label-->`), or as it is when `quiet`.
marked : Str, Str, Bool -> Str
marked = |label, inner, quiet| if (quiet) inner else "<!--${label}-->${inner}<!--/${label}-->"

## An element's content, as `Html.to_str` renders it: its children; a `<textarea>`'s value
## (`value={…}`, which is its text in markup: the parser reads no `value` attribute on one), else
## its children, a newline first where it starts with one (the parser drops the newline just after
## `<textarea>`), as the server's renderer writes it.
static_content : Str, List(Html.Attr), List(Html), Bool -> Str
static_content = |tag, attrs, children, quiet|
	if tag == "textarea" {
		text =
			match textarea_value(attrs) {
				Ok(value) => escape(value)
				Err(NoValue) => static_nodes(children, quiet)
			}
		if (text.starts_with("\n")) "\n${text}" else text
	} else {
		static_nodes(children, quiet)
	}

## A `<textarea>`'s `value` written in its attributes, the last one, as a static one's.
textarea_value : List(Html.Attr) -> Try(Str, [NoValue])
textarea_value = |attrs| {
	given = attrs.keep_oks(
		|attribute|
			match attribute {
				Value("value", value) => Ok(value)
				Literal("value", value) => Ok(value)
				Optional("value", value) if !value.is_empty() => Ok(value)
				_ => Err(NoValue)
			},
	)
	match given.last() {
		Ok(value) => Ok(value)
		Err(_) => Err(NoValue)
	}
}

## Static parts, as `Html.to_str` renders them.
static_nodes : List(Html), Bool -> Str
static_nodes = |parts, quiet| parts.fold("", |out, part| out.concat(static_str(part, quiet)))

## An element's static attributes, as the server's walker writes them: its classes in one `class`
## first, the others as written, its styles in one `style` last. Values are made safe as
## `serialize!` makes them, and escaped.
static_attributes : Str, List(Html.Attr) -> Str
static_attributes = |tag, attrs| {
	found = attrs.fold(
		{ classes: [], styles: [], others: [] },
		|state, attribute|
			match attribute {
				# An attribute's name markup can't have is never written (D-079).
				Value(name, _) if !plain_name(name, Bool.True) => state
				Optional(name, _) if !plain_name(name, Bool.True) => state
				Flag(name, _) if !plain_name(name, Bool.True) => state
				Literal(name, _) if !plain_name(name, Bool.True) => state
				# A <textarea>'s value is its content (`static_content`).
				Value("value", _) if tag == "textarea" => state
				Literal("value", _) if tag == "textarea" => state
				Optional("value", _) if tag == "textarea" => state
				Value("class", value) => { ..state, classes: state.classes.append(value) }
				Literal("class", value) => { ..state, classes: state.classes.append(value) }
				Value("style", value) => { ..state, styles: state.styles.append(value) }
				Literal("style", value) => { ..state, styles: state.styles.append(value) }
				Optional("class", value) => if (value.is_empty()) state else { ..state, classes: state.classes.append(value) }
				Optional("style", value) => if (value.is_empty()) state else { ..state, styles: state.styles.append(value) }
				Value(name, value) => { ..state, others: state.others.append("${name}=\"${escape(safe_value(tag, name, value))}\"") }
				Literal(name, value) => { ..state, others: state.others.append("${name}=\"${escape(safe_value(tag, name, value))}\"") }
				Optional(name, value) => if (value.is_empty()) state else { ..state, others: state.others.append("${name}=\"${escape(safe_value(tag, name, value))}\"") }
				Flag(name, is_on) => if (is_on) { ..state, others: state.others.append(name) } else state
				ClassIf(name, is_on) => if (is_on) { ..state, classes: state.classes.append(name) } else state
				StyleVar(name, value) => {
					safe = safe_style(name, value)
					if (safe.is_empty()) state else { ..state, styles: state.styles.append("${name}: ${safe}") }
				}
				ValueOf(_, _) => crash "Html.to_str renders static attributes: a computed one needs the runtime"
				OptionalOf(_, _) => crash "Html.to_str renders static attributes: a computed one needs the runtime"
				FlagOf(_, _) => crash "Html.to_str renders static attributes: a computed one needs the runtime"
				ClassOf(_, _) => crash "Html.to_str renders static attributes: a computed one needs the runtime"
				StyleOf(_, _) => crash "Html.to_str renders static attributes: a computed one needs the runtime"
				# Handlers, keys and transitions render nothing.
				_ => state
			},
	)
	classes = if (found.classes.is_empty()) [] else ["class=\"${escape(Str.join_with(found.classes, " "))}\""]
	styles = if (found.styles.is_empty()) [] else ["style=\"${escape(Str.join_with(found.styles, "; "))}\""]
	classes.concat(found.others).concat(styles).fold("", |out, attribute| out.concat(" ${attribute}"))
}

void_elements : List(Str)
void_elements = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]

## Whether an element is written (D-079), as the server's renderer (the engine's server mode) and the runtime say:
## its tag a plain name, and a `<script>` only as a `.rocx` file has it, its text as written
## (`Html.source_text`). One built by hand from data never is.
written : Str, List(Html) -> Bool
written = |tag, children|
	if !plain_name(tag, Bool.False) {
		Bool.False
	} else if tag.caseless_ascii_equals("script") {
		!children.is_empty()
			and children.all(
				|child|
					match child {
						Raw(_) => Bool.True
						_ => Bool.False
					},
			)
	} else {
		Bool.True
	}

## Whether markup may have a name (D-079): an ASCII letter, then letters, digits and `-`; an
## attribute's (`attribute`) `_`, `.` and `:` too, and never `on…`, an inline handler.
plain_name : Str, Bool -> Bool
plain_name = |name, attribute| {
	letter = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z')
	rest = |byte| letter(byte) or (byte >= '0' and byte <= '9') or byte == '-' or (attribute and (byte == '_' or byte == '.' or byte == ':'))
	bytes = name.to_utf8()
	handler =
		match bytes {
			[o, n, ..] => attribute and (o == 'o' or o == 'O') and (n == 'n' or n == 'N')
			_ => Bool.False
		}
	match bytes {
		[first, .. as others] => letter(first) and others.all(rest) and !handler
		[] => Bool.False
	}
}

expect plain_name("custom-element", Bool.False) and plain_name("linearGradient", Bool.False) and !plain_name("img src=x", Bool.False) and !plain_name("a_b", Bool.False) and !plain_name("", Bool.False)
expect plain_name("data-id", Bool.True) and plain_name("xml:lang", Bool.True) and plain_name("viewBox", Bool.True) and !plain_name("onclick", Bool.True) and !plain_name("ONLOAD", Bool.True) and !plain_name("a\"b", Bool.True) and !plain_name("x y", Bool.True) and !plain_name("_x", Bool.True)
expect Html.to_str(Html.element("form", [], [Html.element("textarea", [Html.attr_literal("name", "note"), Html.attr("value", "\nA <note> & more")], [Html.text("left out")]), Html.element("textarea", [], [Html.text("written")])])) == "<form><textarea name=\"note\">\n\nA &lt;note&gt; &amp; more</textarea><textarea>written</textarea></form>"
expect Html.to_str(Html.element("textarea", [Html.attr("value", "\r\nPosted\r\nby a form")], [])) == "<textarea>&#13;\nPosted&#13;\nby a form</textarea>"
expect Html.to_str(Html.element("p", [Html.attr("onclick", "go()"), Html.attr("x onmouseover", "y"), Html.attr("onfocus", Bool.True), Html.attr("data-ok", "1")], [Html.element("img src=x", [], []), Html.element("script", [], [Html.text("go()")]), Html.element("script", [], [Html.source_text("go()")])])) == "<p data-ok=\"1\"><script>go()</script></p>"

## Text as HTML: `<`, `>`, `&` and quotes as entities, and a carriage return as `&#13;`, which the
## parser keeps where it would read one written as it is as a line feed (as the server's
## `html::escape`).
escape : Str -> Str
escape = |text| text.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;").replace_each("\"", "&quot;").replace_each("'", "&#39;").replace_each("\r", "&#13;")

## A key press, as the runtime says it for `.keys`: whether Shift, Ctrl, Alt, Meta and Mod were held
## (`1` or `0` each), then the key.
keys_of : Str -> Html.Keys
keys_of = |said| {
	bytes = said.to_utf8()
	held = |at|
		match bytes.get(at) {
			Ok(byte) => byte == '1'
			Err(_) => Bool.False
		}
	{ key: Str.from_utf8_lossy(bytes.drop_first(5)), shift: held(0), ctrl: held(1), alt: held(2), meta: held(3), mod: held(4) }
}

## Types and values as the runtime reads a drag's data: `[["text/plain","…"],…]`.
items_json : List(Html.DragItem) -> Str
items_json = |items| "[${Str.join_with(items.map(|item| "[${json_str(item.type)},${json_str(item.value)}]"), ",")}]"

expect items_json([{ type: "text/plain", value: "a \"b\"" }]) == "[[\"text/plain\",\"a \\\"b\\\"\"]]" and items_json([]) == "[]"

## A style's value, if it is plain: letters, digits, spaces and `.,%#()-+*/`, but no comment
## (`/*` or `*/`, which could hide the declarations after it), and no function but one that
## computes a value (`css_functions`); otherwise none. So `calc(var(--done) / var(--total) * 100%)`,
## `rgb(0 0 0 / 50%)` and `16 / 9` are kept.
safe_css : Str -> Str
safe_css = |value| {
	bytes = value.to_utf8()
	plain = bytes.all(|byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or " .,%#()-+*/".to_utf8().contains(byte))
	if (plain and !value.contains("/*") and !value.contains("*/") and computes_only(bytes)) value else ""
}

## A style property's value as `safe_css` makes it, and none for a name that isn't plain.
safe_style : Str, Str -> Str
safe_style = |name, value| if (plain_property(name)) safe_css(value) else ""

## A property's name as rocx takes one: letters and dashes (`color`, `-webkit-line-clamp`), or a
## custom property's, `--` then letters, digits, `_` and `-`.
plain_property : Str -> Bool
plain_property = |name| {
	bytes = name.to_utf8()
	if name.starts_with("--") {
		bytes.len() > 2 and bytes.drop_first(2).all(|byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '_' or byte == '-')
	} else {
		!bytes.is_empty() and bytes.all(|byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or byte == '-')
	}
}

## Whether every function a value calls (the name before each `(`) is one that only computes a
## value (`css_functions`): none that loads something (`url(…)`, `image-set(…)`, `src(…)`).
computes_only : List(U8) -> Bool
computes_only = |bytes| {
	var $name = []
	var $ok = Bool.True
	for byte in bytes {
		if byte == '(' {
			called = Str.from_utf8_lossy($name).with_ascii_lowercased()
			if !(called.is_empty() or css_functions.contains(called)) {
				$ok = Bool.False
			}
			$name = []
		} else if (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '-' {
			$name = $name.append(byte)
		} else {
			$name = []
		}
	}
	$ok
}

## The functions a style's value may call: colours, arithmetic, transforms, gradients, timing and
## filters, which compute a value and load nothing.
css_functions : List(Str)
css_functions = ["rgb", "rgba", "hsl", "hsla", "hwb", "lab", "lch", "oklab", "oklch", "color", "color-mix", "light-dark", "calc", "min", "max", "clamp", "var", "round", "mod", "rem", "abs", "sign", "pow", "sqrt", "hypot", "sin", "cos", "tan", "translate", "translatex", "translatey", "translate3d", "scale", "scalex", "scaley", "rotate", "skew", "skewx", "skewy", "matrix", "perspective", "linear-gradient", "radial-gradient", "conic-gradient", "repeating-linear-gradient", "repeating-radial-gradient", "repeating-conic-gradient", "cubic-bezier", "steps", "minmax", "repeat", "fit-content", "blur", "brightness", "contrast", "drop-shadow", "grayscale", "hue-rotate", "invert", "opacity", "saturate", "sepia"]

url_attributes : List(Str)
url_attributes = ["href", "src", "action", "formaction", "poster", "cite"]

## The attributes in which the browser only ever shows a URL as an image: `<img src>`, `<link
## href>` (an icon), `<source src>` and `<video poster>`. (`srcset`, `<img>`'s and `<source>`'s, is
## never checked: it holds nothing but images.)
image_attributes : List({ element : Str, attribute : Str })
image_attributes = [{ element: "img", attribute: "src" }, { element: "link", attribute: "href" }, { element: "source", attribute: "src" }, { element: "video", attribute: "poster" }]

## An attribute's value on a `tag` element, made safe: a URL that could run script is replaced
## with `about:invalid#rocx-unsafe-url`. Allowed anywhere: a relative URL, or http, https, mailto
## and tel (`safe_url`). Allowed in an image attribute (`image_attributes`) too: a `data:image/…`
## URL, svg included (`data:image/svg+xml,…`, a favicon an app writes inline). An image of any type
## runs no script: the browser shows an SVG in an `<img>` or as an icon as a picture, its scripts
## off. But an SVG the browser opens as a document runs its scripts, so a `data:` URL anywhere else
## is refused as before: an `<iframe>`'s or `<embed>`'s `src`, an `<a href>` someone opens, a form's
## `action`. A picture's own URL (an `<img>`'s, a `<source>`'s, a poster) may be a `blob:` one: a file just
## picked (`Html.File`'s `url`), shown before it is sent. A `<link>`'s may not, for it could be a
## stylesheet. The tag and the attribute are compared without case, as the browser reads them.
safe_value : Str, Str, Str -> Str
safe_value = |tag, name, value| {
	if !url_attributes.any(|each| name.caseless_ascii_equals(each)) or safe_url(value) {
		value
	} else if image_attributes.any(|image| tag.caseless_ascii_equals(image.element) and name.caseless_ascii_equals(image.attribute)) {
		url = compact(value)
		if (url.starts_with("data:image/") or (url.starts_with("blob:") and !tag.caseless_ascii_equals("link"))) value else "about:invalid#rocx-unsafe-url"
	} else {
		"about:invalid#rocx-unsafe-url"
	}
}

## A URL as the browser reads its scheme: case aside, without the tabs, line breaks and spaces it
## ignores (`java\nscript:` runs; so does `DATA:image/…`).
compact : Str -> Str
compact = |url| Str.from_utf8_lossy(url.to_utf8().keep_if(|byte| byte > ' ')).with_ascii_lowercased()

## A relative URL, or one whose scheme is http, https, mailto or tel. Browsers ignore tabs, line
## breaks and leading spaces in a URL (`java\nscript:` runs), so those are dropped before looking.
safe_url : Str -> Bool
safe_url = |url| {
	match compact(url).split_first(":") {
		Err(NotFound) => Bool.True
		Ok({ before, after: _ }) =>
			if before.contains("/") or before.contains("?") or before.contains("#") {
				Bool.True
			} else {
				["http", "https", "mailto", "tel"].contains(before)
			}
	}
}

hex_digits : List(U8)
hex_digits = "0123456789abcdef".to_utf8()

## Text as a JSON string. Most text needs nothing escaped: it is quoted as it is, in one allocation
## (each string of a page's markup went through here a byte at a time, the list growing as it went).
json_str : Str -> Str
json_str = |text| {
	bytes = text.to_utf8()
	if !bytes.any(|byte| byte == '"' or byte == '\\' or byte < 32) {
		return "\"${text}\""
	}
	var $out = List.with_capacity(bytes.len() + 8).append('"')
	for byte in bytes {
		$out =
			if byte == '"' {
				$out.concat(['\\', '"'])
			} else if byte == '\\' {
				$out.concat(['\\', '\\'])
			} else if byte == '\n' {
				$out.concat(['\\', 'n'])
			} else if byte < 32 {
				$out.concat(['\\', 'u', '0', '0', hex_digits.get((byte // 16).to_u64()) ?? '0', hex_digits.get((byte % 16).to_u64()) ?? '0'])
			} else {
				$out.append(byte)
			}
	}
	Str.from_utf8_lossy($out.append('"'))
}

expect json_str("Hello, Roc Solid") == "\"Hello, Roc Solid\""
expect json_str("") == "\"\""
expect json_str("say \"hi\" \\ there\nnext\t\u(1)") == "\"say \\\"hi\\\" \\\\ there\\nnext\\u0009\\u0001\""
expect json_str("naïve 日本") == "\"naïve 日本\""

expect safe_value("a", "href", "java\nscript:alert(1)") == "about:invalid#rocx-unsafe-url"
expect safe_value("a", "href", "/signals?x=1") == "/signals?x=1"
expect safe_value("a", "title", "javascript:fine as text") == "javascript:fine as text"
unsafe = "about:invalid#rocx-unsafe-url"

svg = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg'/%3E"

png = "data:image/png;base64,iVBORw0KGgo="

# data:image/… only where it is shown as an image; svg too there.
expect [("img", "src"), ("link", "href"), ("source", "src"), ("video", "poster")].all(|(tag, name)| safe_value(tag, name, svg) == svg and safe_value(tag, name, png) == png)
expect [("a", "href"), ("iframe", "src"), ("embed", "src"), ("area", "href"), ("form", "action"), ("button", "formaction"), ("blockquote", "cite"), ("img", "href"), ("link", "src"), ("audio", "poster")].all(|(tag, name)| safe_value(tag, name, svg) == unsafe and safe_value(tag, name, png) == unsafe)
expect safe_value("img", "srcset", "data:text/html,x 1x") == "data:text/html,x 1x"
# A picked file's, where it is shown as a picture and nowhere else.
picked = "blob:https://example.com/9b2f"

expect [("img", "src"), ("source", "src"), ("video", "poster")].all(|(tag, name)| safe_value(tag, name, picked) == picked)
expect [("link", "href"), ("a", "href"), ("iframe", "src"), ("embed", "src"), ("form", "action")].all(|(tag, name)| safe_value(tag, name, picked) == unsafe)
# Case and what the browser drops from a URL change nothing.
expect safe_value("img", "src", "DATA:image/svg+xml,x") == "DATA:image/svg+xml,x" and safe_value("IMG", "SRC", " Data:Image/PNG;base64,x") == " Data:Image/PNG;base64,x"
expect safe_value("link", "href", "data:\nimage/svg+xml,x") == "data:\nimage/svg+xml,x" and safe_value("source", "src", "da\tta:image/webp,x") == "da\tta:image/webp,x"
expect safe_value("iframe", "src", "DATA:image/svg+xml,x") == unsafe and safe_value("a", "href", "data:\nimage/svg+xml,x") == unsafe and safe_value("A", "HREF", "javascript:x") == unsafe and safe_value("EMBED", "Src", " data:image/svg+xml,x") == unsafe
# data:text/html, and any other data: that isn't an image, nowhere.
expect [("img", "src"), ("link", "href"), ("source", "src"), ("video", "poster"), ("a", "href"), ("iframe", "src")].all(|(tag, name)| safe_value(tag, name, "data:text/html,<script>alert(1)</script>") == unsafe and safe_value(tag, name, "DATA:text/html;image/png,x") == unsafe and safe_value(tag, name, "data:,image/png") == unsafe)
expect safe_value("img", "src", "javascript:alert(1)") == unsafe and safe_value("link", "href", "jav\nascript:alert(1)") == unsafe
expect safe_css("12.5%") == "12.5%" and safe_css("red; background: url(x)") == ""
expect safe_css("url(x)") == "" and safe_css("URL(x)") == "" and safe_css("image-set(a 1x)") == "" and safe_css("calc(var(--a) + (2px - 1%))") == "calc(var(--a) + (2px - 1%))"
expect safe_css("hsl(120 50% 40%)") == "hsl(120 50% 40%)" and safe_css("#11734b") == "#11734b"

expect safe_css("52 / 96") == "52 / 96" and safe_css("calc(var(--a) / 3 * 100%)") == "calc(var(--a) / 3 * 100%)" and safe_css("rgb(0 0 0 / 50%)") == "rgb(0 0 0 / 50%)"

expect safe_css("1px /* x") == "" and safe_css("red */ ") == "" and safe_css("1px/*x*/") == ""
expect plain_property("color") and plain_property("-webkit-line-clamp") and plain_property("--size-2") and !plain_property("col0r") and !plain_property("--") and !plain_property("a:b") and !plain_property("")
expect Html.to_str(Html.element("h1", [Html.attr("style", "font-size: 22px"), Html.style_var("color", "#11734b"), Html.style_var("background", "url(x)"), Html.style_var("x;y", "red")], [])) == "<h1 style=\"font-size: 22px; color: #11734b\"></h1>"
expect keys_of("01001k") == { key: "k", shift: Bool.False, ctrl: Bool.True, alt: Bool.False, meta: Bool.False, mod: Bool.True }
expect keys_of("10000Enter").shift and keys_of("10000Enter").key == "Enter" and keys_of("").key == ""
expect Html.to_str(Html.join([Html.doctype(), Html.element("p", [], [Html.text("Tom & 'Jerry' <b>"), Html.empty()])])) == "<!doctype html><p>Tom &amp; &#39;Jerry&#39; &lt;b&gt;</p>"
expect Html.to_str(Html.element("style", [], [Html.source_text("p > a { color: red }")])) == "<style>p > a { color: red }</style>"
expect Html.to_str(Html.element("li", [Html.attr("id", "a"), Html.attr("class", "row"), Html.class_if("active", Bool.True), Html.class_if("gone", Bool.False)], [])) == "<li class=\"row active\" id=\"a\"></li>"
expect Html.to_str(Html.void("input", [Html.attr("type", "checkbox"), Html.attr("checked", Bool.True), Html.attr("disabled", Bool.False), Html.optional("name", ""), Html.optional("title", "a \"b\"")])) == "<input type=\"checkbox\" checked title=\"a &quot;b&quot;\">"
expect Html.to_str(Html.void("input", [Html.attr("type", "range"), Html.attr("max", 10.U64), Html.attr("step", 0.5), Html.attr("aria-valuenow", Html.token(-3.I32)), Html.attr("aria-label", Html.token("Volume"))])) == "<input type=\"range\" max=\"10\" step=\"0.5\" aria-valuenow=\"-3\" aria-label=\"Volume\">"
expect Html.to_str(Html.element("a", [Html.attr("href", " java\tscript:alert(1)"), Html.optional("formaction", "javascript:x")], [Html.text("x")])) == "<a href=\"about:invalid#rocx-unsafe-url\" formaction=\"about:invalid#rocx-unsafe-url\">x</a>"
expect Html.to_str(Html.join([Html.void("link", [Html.attr("rel", "icon"), Html.attr("href", "data:image/svg+xml,<svg/>")]), Html.element("iframe", [Html.attr("src", "data:image/svg+xml,<svg/>")], [])])) == "<link rel=\"icon\" href=\"data:image/svg+xml,&lt;svg/&gt;\"><iframe src=\"about:invalid#rocx-unsafe-url\"></iframe>"
expect Html.to_str(Html.element("span", [Html.style_var("--size", "32px"), Html.attr("style", "color: red"), Html.style_var("--bad", "1px; background: url(x)")], [])) == "<span style=\"--size: 32px; color: red\"></span>"
expect Html.to_str(Html.element("div", [], [Html.void("br", []), Html.element("img", [Html.attr("src", "/a.png")], []), Html.void("p", [])])) == "<div><br><img src=\"/a.png\"><p></p></div>"
expect Html.to_str(Html.element("button", [Html.on("click", || {}), Html.key("k")], [Html.join([Html.text("a"), Html.text("b")])])) == "<button>ab</button>"
expect Html.to_str(Html.element("main", [], [Html.no_hydration([Html.element("p", [], [Html.text("a & b")]), Html.join([Html.text("c")])]), Html.text("d")])) == "<main><!--nohydration--><p>a &amp; b</p>c<!--/nohydration-->d</main>"
expect Html.to_str(Html.no_hydration([Html.loading(Html.empty(), [Html.text("in")]), Html.no_hydration([Html.text("nested")])])) == "<!--nohydration-->innested<!--/nohydration-->"
expect Html.to_str(Html.void("input", [Html.attr("type", "password"), Html.attr("name", "password"), Html.attr("value", "hunter2")])) == "<input type=\"password\" name=\"password\">"
expect Html.to_str(Html.void("input", [Html.attr("name", "q"), Html.optional("value", "roc"), Html.attr("type", "PASSWORD")])) == "<input name=\"q\" type=\"PASSWORD\">"
expect Html.to_str(Html.void("input", [Html.attr("type", "text"), Html.attr("value", "Ada")])) == "<input type=\"text\" value=\"Ada\">"

expect head_markup(Void("meta", [Value("name", "description"), Value("content", "A \"quiet\" place")])) == "<meta data-rocx name=\"description\" content=\"A &quot;quiet&quot; place\">"
expect head_markup(Element("style", [], [Raw("p { color: red }")])) == "<style data-rocx>p { color: red }</style>"
expect head_key(Void("meta", [Value("property", "og:title"), Value("content", "x")])) == "meta name=og:title"
expect head_key(Void("meta", [Value("name", "theme-color"), Value("media", "(prefers-color-scheme: dark)")])) == "meta name=theme-color media=(prefers-color-scheme: dark)"
expect head_key(Void("meta", [Flag("charset", Bool.True)])) == "meta charset"
expect head_key(Void("link", [Value("rel", "canonical")])) == ""
