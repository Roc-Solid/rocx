## Frames (`Frames.rocx`, D-183), a whole app, for the tests: the server's render runs no frame;
## the browser runs them for as long as what made them lives, or while a signal says so. The page
## is a component, as an app's pages are, so its frames are named by its first element.
app [main!] { pf: platform "../../platform/main.roc" }

import pf.Html
import Frames

main! : {} => Html
main! = |{}| Html.component(|| Frames.view!({}))
