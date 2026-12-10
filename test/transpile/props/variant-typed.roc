# A variant's view! has its component's type (D-209); a route's view!, in no type's block, has the
# route's props.
Varied := [].{
	variant_default! : {} => Html
	variant_default! = |_|
		Html.element("p", [], [Html.text("Plain"),])

	view! = |props| Html.variants!("props/variant-typed.Varied", "Varied", ["Loud"], |at| if (at == 1) Varied.variant_loud!(props) else Varied.variant_default!(props))
		variant_loud! = |_|
			Html.element("h2", [], [Html.text("Loud"),])
	
}

# rocx: generated from variant-typed.rocx: edit that file, not this one. Line N here is line N there.
