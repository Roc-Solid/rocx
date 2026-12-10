# A component's value props are getters (D-039): read where the component reads them. An accessor
# (a prop named with !) and an effect are given as they are; a lambda, a string and a flag as
# getters; children as markup. A component in a hole is the component's: the hole reads nothing.
import Shows
in_hole = Html.element("p", [], [Html.hole_of(|| Html.hole(Html.component(|| Shows.view!({ label: || word!(), })))),])
outside = Html.component(|| Shows.view!({ label: || word!(), size: || 2, }))
every_kind = Html.component(|| Shows.view!({ label!: || word!(), save!: save!, pick: || |it| pick!(it), size: || "2", on: || Bool.True, children: [Html.text("Hi"),], }))

# rocx: generated from getters.rocx: edit that file, not this one. Line N here is line N there.
