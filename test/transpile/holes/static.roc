# A hole that calls nothing named with ! reads nothing that changes: static, written once (no
# computation, nothing for the runtime to run again). One that does is a computation; a hole is
# computed if anything in it is. A component in a hole is an effect, and so is a provider.
import Card
text = Html.element("p", [], [Html.text("Hi "), Html.shown(name), Html.text(" "), Html.hole_of(|| Html.hole(count!().to_str())),])
lists = Html.element("div", [], [Html.shown(header), Html.join(rows),])
computed = Html.element("div", [], [Html.hole_of(|| Html.hole(if (big) Html.element("b", [], [Html.shown(n),]) else Html.element("i", [], [Html.hole_of(|| Html.hole(m!())),]))),])
component = Html.element("div", [], [Html.hole_of(|| Html.hole(if (big) Html.component(|| Card.view!({})) else Html.join([]))),])

# rocx: generated from static.rocx: edit that file, not this one. Line N here is line N there.
