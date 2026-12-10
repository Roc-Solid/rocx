# on:event={handler} runs an effect; on:event.value={…} and the others give it what the event says:
# .value, .checked, .keys (the key and the modifier keys held), .point (where the pointer is), .turn
# (how far the wheel turned), .visible (whether the page shows), .data and .files (what a drop or a
# paste carries, a file input's files); .prevent takes over what the browser would do.
click = Html.element("button", [Html.on("click", save!),], [Html.text("Save"),])
checked = Html.void("input", [Html.attr_literal("type", "checkbox"), Html.on_checked("change", set_done!),])
keys = Html.void("input", [Html.on_keys("keydown", pressed!),])
drag = Html.element("li", [Html.attr_literal("draggable", "true"), Html.on("dragstart", start!), Html.on("dragend", stop!),], [Html.text("a"),])
drop = Html.element("ul", [Html.on("dragenter", over!), Html.on("dragleave", out!), Html.on("drop", || put!(day)), Html.on_value("drop", dropped!),], [])
prevent = Html.element("a", [Html.attr_literal("href", "/next"), Html.on_prevent("click", go!),], [Html.text("Next"),])
point = Html.element("div", [Html.on_point("pointermove", moved!), Html.on_data("drop", took!), Html.on_files("drop", kept!),], [])
turn = Html.element("div", [Html.on_turn("wheel", turned!),], [])
files = Html.void("input", [Html.attr_literal("type", "file"), Html.on_files("change", chose!),])
static = Html.element("button", [Html.on("click", go), Html.key(id),], [Html.text("Go"),])

# rocx: generated from events.rocx: edit that file, not this one. Line N here is line N there.
