# An attribute that calls something named with ! is a computation (Html.…_of), set again when what it
# reads changes; a ! in a string's interpolation, a lambda or a field counts; one in a string, a
# character or a comment, `!=` and `!cond` don't.
computed = Html.void("input", [Html.attr_of("value", || Html.attr_value(v!())), Html.optional_of("title", || t!()), Html.attr_of("disabled", || Html.attr_value(off!())), Html.class_of("on", || on!()), Html.attr_of("class", || Html.attr_value(c!())),])
mixed = Html.element("p", [Html.attr_literal("title", "Hi"), Html.class_of("on", || a.get!()),], [Html.text("Hi "), Html.hole_of(|| Html.hole(name.get!())),])
custom = Html.element("p", [Html.style_of("--a", || b!()),], [])
optional = Html.element("p", [Html.optional_of("title", || t!()),], [])
style = Html.element("p", [Html.style_of("color", || b!()), Html.style_var("-webkit-line-clamp", n),], [])
interpolated = Html.element("p", [Html.attr_of("title", || Html.attr_value("${n!()} left")),], [Html.hole_of(|| Html.hole("${n!()} left")),])
lambda = Html.element("p", [], [Html.hole_of(|| Html.hole(xs.map(|x| f!(x)))),])
field = Html.element("p", [], [Html.hole_of(|| Html.hole(props.title!())),])
not_calls = Html.element("p", [Html.attr("title", "Go!"),], [Html.shown(if (a != b) "yes!" else "no"), Html.shown(if (!done) '!' else '.'),])
handler_and_value = Html.element("button", [Html.on("click", || n.set!(1)), Html.attr_of("disabled", || Html.attr_value(busy.get!())),], [Html.text("Go"),])
input = Html.void("input", [Html.on_value("input", |v| draft.set!(v)), Html.attr_of("value", || Html.attr_value(draft.get!())),])

# rocx: generated from computed.rocx: edit that file, not this one. Line N here is line N there.
