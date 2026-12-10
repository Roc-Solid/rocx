# <Document> and <Window>: handlers on the whole document or window, written as an element's.
document = Html.on_document([Html.on_named_key("keydown", "Mod+K", open!), Html.on_named_key("keydown", "Escape", close!), Html.on_prevent("click", away!),])
window = Html.on_window([Html.on("resize", fit!), Html.on_keys("keydown", pressed!),])
visible = Html.on_document([Html.on_visible("visibilitychange", shown!), Html.on_files("paste", pasted!),])

# rocx: generated from listeners.rocx: edit that file, not this one. Line N here is line N there.
