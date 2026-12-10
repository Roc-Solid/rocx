# A word in a string's text or a comment is no name: left as it is, though the server's copy has it
# twice.
import pf.Html

view! = |{}| {
	item = { label: "Comments, entities, raw ${"text"}", sign: '"' } # entities, too
	Html.element("main", [], [Html.element("p", [], [Html.shown(item.label),]), Html.no_hydration([Html.element("p", [], [Html.shown("entities, "),]),]),])
}

# rocx: generated from text.rocx: edit that file, not this one. Line N here is line N there.
