# An attribute that takes its state spelled out (aria-*, draggable, spellcheck, contenteditable,
# translate) takes no Bool (D-180): its value goes through Html.token.
x = Html.element("button", [Html.attr("aria-pressed", Html.token(p)), Html.attr_of("aria-expanded", || Html.attr_value(Html.token(open!()))), Html.attr("draggable", Html.token(d)), Html.attr_literal("aria-label", "Bold"),], [])

# rocx: generated from spelled-out.rocx: edit that file, not this one. Line N here is line N there.
