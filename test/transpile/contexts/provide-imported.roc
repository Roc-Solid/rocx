# Another module's context, by its provider's tag (rocx build says which: contexts).
import pf.Context
import Picks
x = Context.provide!(Picks.picks_context, s, [Html.element("p", [], [Html.text("Hi"),]),])

# rocx: generated from provide-imported.rocx: edit that file, not this one. Line N here is line N there.
