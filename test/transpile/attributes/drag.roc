# What a drag of an element carries (drag:data, { type, value } records) and shows (drag:image, an
# element's id), static or computed (D-055, D-216).
static = Html.element("li", [Html.attr_literal("draggable", "true"), Html.drag_data([{ type: "text/plain", value: title }]), Html.drag_image("ghost"),], [])
computed = Html.element("li", [Html.drag_data_of(|| [{ type: "text/plain", value: card!().title }]), Html.drag_image_of(|| "ghost-${card!().id}"),], [])

# rocx: generated from drag.rocx: edit that file, not this one. Line N here is line N there.
