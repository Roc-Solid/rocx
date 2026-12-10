# Markup in a default, as anywhere.
Gate := [].{
	Props := { open : () => Bool, fallback : (() => Html) ?? (|| Html.join([])), note : (() => Html) ?? (|| Html.element("em", [], [Html.shown("none"),])), n : (() => U64) ?? (|| 1) }

	view! : Props => Html
	view! = |{ open: open!, fallback: fallback!, note: note!, n: n! }| Html.element("p", [], [Html.branched(|| Ok(if (open!()) "0" else "1"), || if (open!()) Html.hole_of(|| Html.hole( note!() )) else Html.hole_of(|| Html.hole( fallback!()))),])
}

# rocx: generated from markup-defaults.rocx: edit that file, not this one. Line N here is line N there.
