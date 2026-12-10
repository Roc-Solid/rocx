# A component's call is put off: it runs where it is rendered, so it sees the contexts above that
# place, as in Solid. A platform's component (import pf.Loading) is markup, made now.
import pf.Loading
import Tally
x = Loading.view!({ fallback: Html.element("p", [], []), children: [Html.component(|| Tally.view!({})),], })

# rocx: generated from put-off.rocx: edit that file, not this one. Line N here is line N there.
