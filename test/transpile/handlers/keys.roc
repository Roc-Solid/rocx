# A key's name (capitalised, or one letter or digit; .Space for the space bar) runs the handler for
# that key, with no modifier key held; the modifier keys held go before it, each once (Shift, Ctrl,
# Alt, Meta, and Mod: ⌘ on macOS, Ctrl elsewhere).
named = Html.element("div", [Html.attr_literal("tabindex", "0"), Html.on_named_key("keydown", "ArrowUp", up!), Html.on_named_key("keydown", "w", up!),], [])
space = Html.element("p", [Html.on_named_key("keydown", " ", go!),], [])
combinations = Html.void("input", [Html.on_named_key("keydown", "Shift+Enter", send!), Html.on_named_key("keydown", "Mod+K", open!), Html.on_named_key("keydown", "Ctrl+Alt+Delete", reset!), Html.on_named_key("keyup", "Mod+ ", go!),])

# rocx: generated from keys.rocx: edit that file, not this one. Line N here is line N there.
