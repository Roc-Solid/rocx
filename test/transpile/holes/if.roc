# A hole's if and match (D-070): one that reads what changes is the part its branch makes
# (Html.branched), each branch a hole of its own; the case names the branch; else if, and blocks.
# Text in every branch is a text hole, patched; a condition that reads nothing that changes is
# static.
big = Html.element("div", [], [Html.branched(|| Ok(if (count!() > 3) "0" else "1"), || if (count!() > 3) Html.shown( Html.element("b", [], [Html.text("big"),]) ) else Html.shown( Html.join([]))),])
blocks = Html.element("div", [], [Html.branched(|| Ok(if (open!() and big ) "0" else if (loading!() ) "1" else "2"), || if (open!() and big ) Html.shown({ Html.element("i", [], []) } ) else if (loading!() ) Html.shown({ Html.element("u", [], []) } ) else Html.shown( { Html.join([]) })),])
text = Html.element("p", [], [Html.hole_of(|| Html.hole(if (n!() > 1) "items" else "item")),])
static = Html.element("div", [], [Html.shown(if (ready) Html.element("i", [], []) else Html.element("u", [], [])),])

# rocx: generated from if.rocx: edit that file, not this one. Line N here is line N there.
