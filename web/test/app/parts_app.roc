## A state read by parts, memos of a signal (D-171, as D-053's stores did), for the tests: rendered
## as the server would, hydrated strictly in the browser.
app [main!] { pf: platform "../../platform/main.roc" }

import pf.Html
import Parts

main! : {} => Html
main! = |{}| Html.component(|| Parts.view!({}))
