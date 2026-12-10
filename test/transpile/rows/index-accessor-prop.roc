# A keyed row's index given to a component as an accessor, written with its `!` (`at!={i!}`): the
# row binds it, a getter, as it does a name read without one.
import Item
x = Html.element("ul", [], [Html.rows!(|| todos!(), |todo| todo.id, |_, i!| Html.template("rows/index-accessor-prop:0",  Html.component(|| Item.view!({ at!: i!, })))),])

# rocx: generated from index-accessor-prop.rocx: edit that file, not this one. Line N here is line N there.
