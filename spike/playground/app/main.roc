## The playground's app: the page in Page.roc on the web platform, with no router and no
## document around it, so the engine mounts it into the preview from nothing.
app [main!] { pf: platform "../../../web/platform/main.roc" }

import pf.Html
import Page

main! : {} => Html
main! = |{}| Page.view!({})
