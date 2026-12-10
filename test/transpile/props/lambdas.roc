# A prop read in a lambda that may be pure is read where that lambda is made (D-039): given to
# keep_if, read when the lambda is made; in a hole, the hole reads it; a pure helper in the body
# reads it once, as it is made; one named as an effect when called; an effect's halves where they
# run; markup in a pure lambda reads for itself (a root inside another's run names its own); a
# record's label is no read, a punned field is; an if's else ends a lambda that is its branch.
Day := [].{
	view! : { day : () => { id : U64 }, me : () => Str } => Html
	view! = |{ day: day!, me: me! }| {
		here! = || plans!().keep_if((|day| |plan| plan.day == day.id)(day!()))
		hole = Html.element("p", [], [Html.hole_of(|| Html.hole(xs.map((|me, day| |x| x.concat(me).concat(day))(me!(), day!())).join(","))),])
		fmt = (|me| |x| "${x} ${me}")(me!())
		fmt! = |x| "${x} ${me!()}"
		create_effect!(|| day!().id, |id| log!(id, me!()))
		rows = xs.map(|x| Html.element("li", [Html.on("click", || pick!(xs.keep_if((|me_2| |y| y == me_2)(me!())))),], [Html.hole_of(|| Html.hole(me!())),]))
		roots = xs.map((|me| |x| (x, me, Html.element("b", [Html.on("click", || f!(xs.keep_if((|me_2| |y| y == me_2)(me!())))),], [])))(me!()))
		record = { id: day!().id, me: me!() }
		field = card.me
		ifs = xs.map((|me| |y| if y == me { 1 } else { 2 })(me!()))
		else_ifs = xs.map((|me, day| |y| if y == me { 1 } else if y == day { 2 } else { 3 })(me!(), day!()))
		branch = if (me!() == 1) (|day| |y| y + day )(day!())else |y| y
		Html.element("p", [], [Html.hole_of(|| Html.hole(me!())),])
	}
}

# rocx: generated from lambdas.rocx: edit that file, not this one. Line N here is line N there.
