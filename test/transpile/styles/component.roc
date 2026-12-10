# A component's <style>, in its block, is lifted out (its line left blank) and scoped: each element in
# its block gets its class, joined to its own class, in a computed one too. A <style> in its markup is
# raw text, as written.
import pf.Html

Card := [].{
	view! : {} => Html
	view! = |{}| Html.element("p", [Html.attr_literal("class", "a rx-i1il2t"),], [Html.hole_of(|| Html.hole(n!())), Html.element("style", [], [Html.source_text("i {}"),]),])


}

Computed := [].{
	view! : {} => Html
	view! = |{}| Html.element("p", [Html.attr_of("class", || Html.attr_value(Str.concat(c!(), " rx-brqubc"))),], [])

}

# rocx: generated from component.rocx: edit that file, not this one. Line N here is line N there.
