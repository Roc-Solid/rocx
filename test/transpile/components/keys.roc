# A component's key is its .map row's (D-071), never a prop; a component's prop may be called on.
import Pill
import Row
on = Html.component(|| Pill.view!({ on: || a, }))
static_rows = Html.element("ul", [], [Html.list_of(|| rows.map(|r| Html.component(|| Row.view!({})))),])

# rocx: generated from keys.rocx: edit that file, not this one. Line N here is line N there.
