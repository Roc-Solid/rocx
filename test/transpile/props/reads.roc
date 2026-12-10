# The same component in any other build: its reads as written, through their getters.
Chart := [].{
	view! : { goal : () => U64, label : () => Str } => Html
	view! = |{ goal: goal!, label: label! }| {
		(drawn!, set_drawn!) = create_signal!(goal!())
		first = drawn!()
		x = { id: label!(), goal: goal!() }
		fmt = (|label| |x| "${x} ${label}")(label!())
		kept = untrack!(|| goal!())
		n = store.count!()
		Html.element("p", [Html.on("click", || set_drawn!(goal!())),], [Html.hole_of(|| Html.hole(label!())), Html.text(" "), Html.hole_of(|| Html.hole(drawn!().to_str())),])
	}
}

# rocx: generated from reads.rocx: edit that file, not this one. Line N here is line N there.
