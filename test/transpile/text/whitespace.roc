# HTML's whitespace rule, as Svelte has it, but for a space on the tag's line: runs collapsed; a space
# on the tag's line stays; a line break next to a link or a value is a space, as in HTML; whitespace
# with a line break before the closing tag goes, spaces before the break too, and after the
# opening tag; a comment's whitespace is the run's; a line break alone is nothing.
import Button
published = Html.element("p", [], [Html.text("Published "), Html.shown(at),])
around = Html.element("p", [], [Html.text("a "), Html.element("b", [], [Html.text("b"),]), Html.text(" c"),])
lines = Html.element("p", [], [
		Html.text("one two"),
		
	])
spaced = Html.element("p", [], [Html.text(" spaced out "),])
before_closing = Html.element("span", [], [Html.text("You are "),])
after_opening = Html.element("b", [], [Html.text(" x"),])
alone = Html.element("span", [], [Html.text(" "),])
break_alone = Html.element("span", [], [
])
trailing = Html.element("p", [], [Html.text(" one"),
])
leading = Html.element("p", [], [
	Html.text("one "),])
commented = Html.element("p", [], [Html.text("Hi"),
])
after_element = Html.element("p", [], [Html.element("b", [], [Html.text("a"),]), Html.text(" "),])
links = Html.element("p", [], [
	Html.text("the "), Html.element("a", [Html.attr_literal("href", "/t"),], [Html.text("terms"),]), Html.text(" and "),
	Html.element("a", [Html.attr_literal("href", "/p"),], [Html.text("policy"),]), Html.text(" of "),
	Html.shown(name),
])
items = Html.element("ul", [], [
	Html.element("li", [], [Html.text("a"),]), Html.text(" "),
	Html.element("li", [], [Html.text("b"),]),
])
nbsp = Html.element("p", [], [Html.text("a "),
])
component = Html.component(|| Button.view!({ children: [
	Html.text("Save"),
], }))

# rocx: generated from whitespace.rocx: edit that file, not this one. Line N here is line N there.
