# A record spread on a component passes its fields on as they are (D-052): the fields rocx knows
# written out, getters as they are; an attribute after one replaces it (Solid's merge: the last of a
# name wins), and a spread after an attribute replaces that, as in JSX; with a pattern's ..rest,
# Solid's omit. A field of the rest is read through its getter, as a whole record's is.
import Base
Button := [].{
	view! : { kind : () => Str, label : () => Str, size : () => U64, on_press! : () => {} } => Html
	view! = |{ kind: kind!, ..rest }| Html.component(|| Base.view!({ label: rest.label, on_press!: rest.on_press!, size: || 3, class: || kind!(), }))
}

Before := [].{
	view! : { label : () => Str } => Html
	view! = |props| Html.component(|| Base.view!({ label: props.label, }))
}

Alone := [].{
	view! : { kind : () => Str, label : () => Str } => Html
	view! = |{ kind: kind!, ..rest }| Html.component(|| Base.view!({ label: rest.label, }))
}

Read := [].{
	view! : { kind : () => Str, label : () => Str } => Html
	view! = |{ kind: kind!, ..rest }| Html.element("p", [], [Html.hole_of(|| Html.hole((rest.label)())), Html.text(" "), Html.hole_of(|| Html.hole(kind!())),])
}

# rocx: generated from spreads.rocx: edit that file, not this one. Line N here is line N there.
