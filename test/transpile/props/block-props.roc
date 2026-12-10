# The block's Props: getters, a default as one; an effect and children as they are.
Card := [].{
	Props := { title : () => Str, max : (() => U64) ?? (|| 5), pick! : Str => {}, children : List(Html) }

	view! : Props => Html
	view! = |{ title: title!, max: max!, pick!, children }| Html.element("div", [Html.attr_of("class", || Html.attr_value(title!())),], [Html.hole_of(|| Html.hole(max!().to_str())), Html.join(children),])
}

# rocx: generated from block-props.rocx: edit that file, not this one. Line N here is line N there.
