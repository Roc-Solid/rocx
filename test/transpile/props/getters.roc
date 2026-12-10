# A component's value props are getters inside it (D-039): its type, its pattern, and each read where
# it is written. A read in its body is made once, as it runs; one in a hole or an attribute is a
# computation's; a handler's when it runs; what the body read is static.
Shows := [].{
	view! : { label : () => Str, n : () => U64 } => Html
	view! = |{ label: label!, n: n! }| {
		first = label!()
		Html.element("p", [Html.attr_of("title", || Html.attr_value(label!())), Html.on("click", || say!(label!())),], [Html.hole_of(|| Html.hole(label!())), Html.text(" "), Html.shown(first), Html.text(" "), Html.hole_of(|| Html.hole(n!().to_str())),])
	}
}

# rocx: generated from getters.rocx: edit that file, not this one. Line N here is line N there.
