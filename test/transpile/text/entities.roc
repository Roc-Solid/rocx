# Entities, by these names and numbers; a value's text in a hole is text, and so is an attribute's.
named = Html.element("p", [], [Html.text("Tom & Jerry · — '"),])
held = Html.element("p", [], [Html.shown("<"), Html.text(" and "), Html.shown("{"),])
quoted = Html.element("p", [Html.attr_literal("title", "a \"b\""),], [])

# rocx: generated from entities.rocx: edit that file, not this one. Line N here is line N there.
