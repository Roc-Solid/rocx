## Fields given their value once, for the tests: the app's root is Fields' body itself, as the
## playground's is (`main!` calls its view, no `Html.component` around it).
app [main!] { pf: platform "../../platform/main.roc" }

import pf.Html
import Fields

main! : () => Html
main! = || Fields.view!({})
