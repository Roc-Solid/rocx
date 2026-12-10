# A prop named as an effect is an accessor, as Solid makes a prop a getter: an expression is wrapped
# in one; an accessor's name or a lambda is passed as it is; other props are getters (D-039).
import Stats
import Heading
import Field
named = Html.component(|| Stats.view!({ likes!: likes!, label: || "Likes", }))
wrapped = Html.component(|| Heading.view!({ text!: || user!().name, level: || 2, }))
as_they_are = Html.component(|| Field.view!({ value!: Store.title!, save!: |text| set_title!(text), }))
static = Html.component(|| Heading.view!({ text!: || user.name, level: || 2, }))

# rocx: generated from accessors.rocx: edit that file, not this one. Line N here is line N there.
