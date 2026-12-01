## Rows that fly in and out (`Flights.rocx`), for the test of scroll anchoring: rendered as the
## server would, hydrated.
app [main!] { pf: platform "../../platform/main.roc" }

import pf.Html
import Flights

main! : {} => Html
main! = |{}| Html.component(|| Flights.view!({}))
