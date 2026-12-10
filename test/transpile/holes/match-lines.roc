# As many lines: the arm's pattern on its line, indented as written, binding only what its guard
# reads; the arm's markup on its line.
x = Html.element("div", [], [Html.branched(|| Ok(match  user!()  { Ok({ name: _, age: years }) if  years > 17  => "0", Err(_) => "1" }), || match  user!()  {
	Ok({ name: _, age: years }) if  years > 17  => (|name!| Html.hole_of(|| Html.hole(
		Html.element("p", [], [Html.hole_of(|| Html.hole(name!())),]))))(|| match  user!()  { Ok({ name, age: years }) if  years > 17  => name, _ => Html.unmatched!("name is read after its match arm stopped matching") })
	Err(_) => Html.shown( Html.join([])
) }),])

# rocx: generated from match-lines.rocx: edit that file, not this one. Line N here is line N there.
