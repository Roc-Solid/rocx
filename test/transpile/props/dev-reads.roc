# A dev build says where a component's body calls an accessor (Html.read_at!), for the browser's
# warning of a read made once (D-052): a prop read in the body, an accessor called with nothing, in a
# record (punned too), a pure helper's read where the helper is made; not inside untrack!'s lambda, a
# field's accessor, nor markup's holes and handlers.
Chart := [].{
	view! : { goal : () => U64, label : () => Str } => Html
	view! = |{ goal: goal!, label: label! }| {
		(drawn!, set_drawn!) = create_signal!(Html.read_at!("props/dev-reads.rocx:8:41", goal!))
		first = Html.read_at!("props/dev-reads.rocx:9:11", drawn!)
		x = { id: Html.read_at!("props/dev-reads.rocx:10:13", label!), goal: Html.read_at!("props/dev-reads.rocx:10:20", goal!) }
		fmt = (|label| |x| "${x} ${label}")(Html.read_at!("props/dev-reads.rocx:11:9", label!))
		kept = untrack!(|| goal!())
		n = store.count!()
		Html.element("p", [Html.on("click", || set_drawn!(goal!())),], [Html.hole_of(|| Html.hole(label!())), Html.text(" "), Html.hole_of(|| Html.hole(drawn!().to_str())),])
	}
}

# Outside a component: as written.
x! = || count!()
y = count!()

# rocx: generated from dev-reads.rocx: edit that file, not this one. Line N here is line N there.
