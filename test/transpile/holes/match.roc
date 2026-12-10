# A match arm's names are getters, read through them where the arm reads them; the getter is the
# arm's pattern again, binding that name alone. A guard is the case's too, with the names it reads;
# a catch-all arm.
tabs = Html.element("div", [], [Html.branched(|| Ok(match  tab!()  { Home => "0", Other(_) => "1" }), || match  tab!()  {Home => Html.shown( Html.element("p", [], [Html.text("home"),])), Other(_) => (|name!| Html.hole_of(|| Html.hole( Html.element("p", [], [Html.hole_of(|| Html.hole(name!())),]) )))(|| match  tab!()  { Other(name) => name, _ => Html.unmatched!("name is read after its match arm stopped matching") }) }),])
guarded = Html.element("div", [], [Html.branched(|| Ok(match  pair!()  { (a, _) if  a > 1  => "0", _ => "1" }), || match  pair!()  {(a, _) if  a > 1  => (|a!| Html.hole_of(|| Html.hole( Html.element("p", [], [Html.hole_of(|| Html.hole(a!())),]))))(|| match  pair!()  { (a, _) if  a > 1  => a, _ => Html.unmatched!("a is read after its match arm stopped matching") }), _ => Html.shown( Html.join([]) ) }),])

# rocx: generated from match.rocx: edit that file, not this one. Line N here is line N there.
