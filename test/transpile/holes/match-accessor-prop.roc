# A match arm's name given to a component as an accessor, written with its `!` (`found!={found!}`):
# the arm binds it, a getter, as it does a name read without one.
import Card
x = Html.element("div", [], [Html.branched(|| Ok(match  card!()  { Ok(_) => "0", Err(_) => "1" }), || match  card!()  {Ok(_) => (|found!| Html.hole_of(|| Html.hole( Html.component(|| Card.view!({ found!: found!, })))))(|| match  card!()  { Ok(found) => found, _ => Html.unmatched!("found is read after its match arm stopped matching") }), Err(_) => Html.shown( Html.join([]) ) }),])

# rocx: generated from match-accessor-prop.rocx: edit that file, not this one. Line N here is line N there.
