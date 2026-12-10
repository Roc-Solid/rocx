# An element's key: static, or computed when it reads what changes.
static = Html.element("li", [Html.key(item.id),], [Html.shown(item.text),])
quoted = Html.element("li", [Html.key("one"),], [Html.text("a"),])

# rocx: generated from keys.rocx: edit that file, not this one. Line N here is line N there.
