# Its provider is its own tag, as in Solid 2.0: here, or in a module that imports it (contexts).
import pf.Context
import Tally
	picks_context = Context.required("contexts/provide.picks_context")
own = Context.provide!(picks_context, store!(), [Html.component(|| Tally.view!({})),])

# rocx: generated from provide.rocx: edit that file, not this one. Line N here is line N there.
