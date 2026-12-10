# A pure component (`view`, no !) is called where it is written, as a function: rocx build says
# which other modules' views are pure (views). Given a value read from what changes, its call is a
# hole of its own (Html.html_of). A view! is put off, given getters; one not known to be pure is
# view!; a platform's is the platform's.
import Ui/Heading
import Counter
import Badge
import pf.Loading
pure = Heading.view({ id: "a", children: [Html.text("Hi"),], })
effect = Html.component(|| Counter.view!({ start: || 1, }))
read = Html.html_of(|| Heading.view({ id: id!(), children: [Html.text("Hi"),], }))
unknown = Html.component(|| Badge.view!({}))
static_rows = Html.element("ul", [], [Html.join(items.map(|item| Html.element("li", [], [Heading.view({ id: item, children: [Html.shown(item),], }),]))),])
platform = Loading.view!({ fallback: Html.element("p", [], []), children: [Html.element("p", [], []),], })

# rocx: generated from pure-views.rocx: edit that file, not this one. Line N here is line N there.
