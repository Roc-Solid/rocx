import Html
import Context
import Browser
import Solid exposing [create_signal!, on_settled!, update!]

## Variants (D-209): a component may hold, beside its own `view!` and `<style>`, other versions of
## itself to compare, each a `<variant name="Behind">` block with a `view!` of the same props and a
## `<style>` of its own:
##
##     Proof := [].{
##         Props := { title : Str }
##         view! = |props| …                  # the default
##         <style> … </style>                 # the default's alone
##         <variant name="Behind">
##             view! = |props| …
##             <style> … </style>             # Behind's alone
##         </variant>
##     }
##
## rocx writes such a component's `view!` as `Html.variants!`, which shows the one picked. In a dev
## build of an app with variants, rocx's root wraps every page in `root!`: it keeps the picks and, once the page is
## in the browser and has a component with variants, shows a button in the page's corner that
## lists them and switches each in place. A pick is kept in the browser (`localStorage`), so a reload
## keeps it; the server renders the default, and the page switches once it is drawn. A release build
## (`rocx build`) refuses a component with variants: keep one first.
Variants := [].{

	## A component with variants on the page: its key, what the bar calls it, its variants' names (the
	## default's first), and how many of it are on the page.
	Shown : { key : Str, title : Str, names : List(Str), count : U64 }

	## A pick: a component's key, and the index of the variant shown (0: its own `view!`).
	Pick : { key : Str, at : U64 }

	## What a component with variants reads (Html.variants! finds it by this name).
	context : Context(Html.VariantsStore)
	context = Context.define("Variants.context", { chosen!: |_| 0, show!: |_| {}, hide!: |_| {} })

	## The page, with the picks given to every component with variants in it, and the bar after it.
	root! : List(Html) => Html
	root! = |children| {
		(picks!, set_picks!) = create_signal!([])
		(shown!, set_shown!) = create_signal!([])
		(open!, set_open!) = create_signal!(Bool.False)
		(awake!, set_awake!) = create_signal!(Bool.False)
		# The picks kept from before, once the page is drawn (the server knows none).
		on_settled!(
			|| {
				kept : List(Variants.Pick)
				kept = Browser.ask!("rocx:variants.get", {}) ?? []
				set_picks!(kept)
				set_awake!(Bool.True)
			},
		)
		store : Html.VariantsStore
		store = {
			chosen!: |key| Variants.chosen(picks!(), key),
			show!: |seen| update!(shown!, set_shown!, |all| Variants.with_shown(all, seen)),
			hide!: |key| update!(shown!, set_shown!, |all| Variants.without(all, key)),
		}
		choose! = |which, at| {
			now = Variants.picked(picks!(), which, at)
			set_picks!(now)
			Browser.call!("rocx:variants.set", now)
		}
		Html.join([
			Context.provide!(Variants.context, store, children),
			Html.hole_of(|| if (awake!() and !shown!().is_empty()) Variants.bar(shown!(), picks!(), open!(), || set_open!(!open!()), choose!) else Html.empty({})),
		])
	}

	## The variant picked for a component: its index, 0 when none was.
	chosen : List(Variants.Pick), Str -> U64
	chosen = |picks, key|
		match picks.find_first(|pick| pick.key == key) {
			Ok(pick) => pick.at
			Err(_) => 0
		}

	## The picks with a component's pick changed.
	picked : List(Variants.Pick), Str, U64 -> List(Variants.Pick)
	picked = |picks, key, at| picks.drop_if(|pick| pick.key == key).append({ key: key, at: at })

	## The components on the page, one more of `seen`.
	with_shown : List(Variants.Shown), { key : Str, title : Str, names : List(Str) } -> List(Variants.Shown)
	with_shown = |all, seen|
		if all.any(|one| one.key == seen.key) {
			all.map(|one| if (one.key == seen.key) { ..one, count: one.count + 1 } else one)
		} else {
			all.append({ key: seen.key, title: seen.title, names: seen.names, count: 1 })
		}

	## The components on the page, one fewer of `key` (gone at none).
	without : List(Variants.Shown), Str -> List(Variants.Shown)
	without = |all, key|
		all
			.map(|one| if (one.key == key) { ..one, count: one.count - 1 } else one)
			.drop_if(|one| one.count == 0)

	## The bar: a button in the page's corner, and over it, while open, each component with variants
	## and a button for each of its variants, the one shown pressed.
	bar : List(Variants.Shown), List(Variants.Pick), Bool, (() => {}), (Str, U64 => {}) -> Html
	bar = |shown, picks, open, toggle!, choose!| {
		count = shown.len()
		label = if (count == 1) "1 component with variants" else "${count.to_str()} components with variants"
		panel =
			if open {
				[
					Html.element(
						"div",
						[Html.attr_literal("class", "rocx-variants-panel"), Html.attr_literal("role", "group"), Html.attr_literal("aria-label", "Variants")],
						shown.map(
							|one| {
								at = Variants.chosen(picks, one.key)
								Html.element(
									"div",
									[Html.attr_literal("class", "rocx-variants-one")],
									[
										Html.element("p", [Html.attr_literal("class", "rocx-variants-title")], [Html.text(one.title)]),
										Html.element(
											"div",
											[Html.attr_literal("class", "rocx-variants-picks"), Html.attr_literal("role", "group"), Html.attr_literal("aria-label", one.title)],
											["Default"].concat(one.names).map_with_index(
												|name, index|
													Html.element(
														"button",
														[
															Html.attr_literal("type", "button"),
															Html.attr_literal("class", "rocx-variants-pick"),
															Html.attr_literal("aria-pressed", if (index == at) "true" else "false"),
															Html.on("click", || choose!(one.key, index)),
														],
														[Html.text(name)],
													),
											),
										),
									],
								)
							},
						),
					),
				]
			} else {
				[]
			}
		Html.element(
			"div",
			[Html.attr_literal("class", "rocx-variants")],
			[Html.element("style", [], [Html.source_text(Variants.css)])]
				.concat(panel)
				.concat([
					Html.element(
						"button",
						[
							Html.attr_literal("type", "button"),
							Html.attr_literal("class", "rocx-variants-toggle"),
							Html.attr_literal("aria-expanded", if (open) "true" else "false"),
							Html.attr_literal("title", label),
							Html.on("click", toggle!),
						],
						[Html.text("Variants · ${count.to_str()}")],
					),
				]),
		)
	}

	## The bar's look: its own, over everything, the same in a light page and a dark one.
	css : Str
	css =
		\\.rocx-variants { position: fixed; right: 16px; bottom: 16px; z-index: 2147483647; display: flex; flex-direction: column; align-items: flex-end; gap: 8px; font: 13px/1.4 system-ui, -apple-system, "Segoe UI", sans-serif; color: #f4f4f5; }
		\\.rocx-variants-toggle { padding: 8px 14px; border: 1px solid #3f3f46; border-radius: 999px; background: #18181b; color: #f4f4f5; font: inherit; font-weight: 600; cursor: pointer; box-shadow: 0 6px 24px rgba(0, 0, 0, 0.35); }
		\\.rocx-variants-toggle[aria-expanded="true"] { background: #27272a; }
		\\.rocx-variants-panel { display: grid; gap: 12px; max-width: min(420px, calc(100vw - 32px)); max-height: 60vh; overflow: auto; padding: 14px; border: 1px solid #3f3f46; border-radius: 14px; background: #18181b; box-shadow: 0 12px 40px rgba(0, 0, 0, 0.45); }
		\\.rocx-variants-title { margin: 0 0 6px; font-weight: 600; }
		\\.rocx-variants-picks { display: flex; flex-wrap: wrap; gap: 6px; }
		\\.rocx-variants-pick { padding: 5px 11px; border: 1px solid #3f3f46; border-radius: 999px; background: transparent; color: #d4d4d8; font: inherit; cursor: pointer; }
		\\.rocx-variants-pick[aria-pressed="true"] { border-color: #a3e635; background: #a3e635; color: #18181b; font-weight: 600; }
		\\.rocx-variants-pick:focus-visible, .rocx-variants-toggle:focus-visible { outline: 2px solid #a3e635; outline-offset: 2px; }
}

expect Variants.chosen([{ key: "A.B", at: 2 }], "A.B") == 2 and Variants.chosen([], "A.B") == 0
expect Variants.picked([{ key: "A.B", at: 2 }, { key: "C.D", at: 1 }], "A.B", 0) == [{ key: "C.D", at: 1 }, { key: "A.B", at: 0 }]
expect Variants.without(Variants.with_shown(Variants.with_shown([], { key: "A.B", title: "B", names: ["X"] }), { key: "A.B", title: "B", names: ["X"] }), "A.B") == [{ key: "A.B", title: "B", names: ["X"], count: 1 }]
