# A function of the file's is called in a hole, not written as a tag (D-169); its props are values,
# as written: a hole that reads what changes is made anew when it does.
stats! = |{ n }| Html.element("p", [], [Html.shown(n),])
called = Html.element("p", [], [Html.hole_of(|| Html.hole(stats!({ n: count!() }))),])
card = |{ title }| Html.element("h2", [], [Html.shown(title),])
pure = Html.element("p", [], [Html.shown(card({ title: "T" })),])

# rocx: generated from function-called-in-hole.rocx: edit that file, not this one. Line N here is line N there.
