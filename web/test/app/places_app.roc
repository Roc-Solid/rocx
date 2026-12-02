## Where elements are on the screen alone, for the tests: rendered on the server, hydrated in the
## browser.
app [main!] { pf: platform "../../platform/main.roc" }

import pf.Html
import Places

main! : {} => Html
main! = |{}| Html.component(|| Places.view!({}))
