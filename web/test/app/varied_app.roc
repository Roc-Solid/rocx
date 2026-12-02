## A component with variants alone, for the tests (D-209), in the bar's provider as rocx's root puts
## every page outside a release build: rendered on the server, hydrated in the browser.
app [main!] { pf: platform "../../platform/main.roc" }

import pf.Html
import pf.Variants
import Varied

main! : {} => Html
main! = |{}| Variants.root!([Html.component(|| Varied.view!({}))])
