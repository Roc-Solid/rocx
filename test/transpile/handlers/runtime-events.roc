# The runtime's own events: on:viewport (what of the element shows), on:inview (whether any of it is
# on the screen) and on:passing (how far it has gone through it, D-198).
viewport = Html.element("div", [Html.on_viewport(seen!),], [])
in_view = Html.element("div", [Html.on_in_view(seen!), Html.on_passing(|p| went!(p)),], [])

# rocx: generated from runtime-events.rocx: edit that file, not this one. Line N here is line N there.
