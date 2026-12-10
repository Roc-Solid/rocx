# A module of the file's own by a name rocx gives a tag of its own (<Document>, <Meta>, <Show>) is a
# component: its value props getters (D-039).
import Document
import Meta
import Show

document = Html.component(|| Document.view!({ title: || "t", }))
meta = Html.component(|| Meta.view!({ title: || "t", }))
show = Html.component(|| Show.view!({ when: || a, }))

# rocx: generated from own-module-names.rocx: edit that file, not this one. Line N here is line N there.
