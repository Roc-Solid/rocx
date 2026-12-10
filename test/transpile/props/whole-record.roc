# A view given its props whole: an accessor field as it is; a value field through its getter (in
# parentheses: `props.label()` would call a method).
Chart := [].{
	view! : { label : () => Str, data! : () => List(U64) } => Html
	view! = |props| {
		data! = props.data!
		Html.element("p", [], [Html.hole_of(|| Html.hole((props.label)())),])
	}
}

# rocx: generated from whole-record.rocx: edit that file, not this one. Line N here is line N there.
