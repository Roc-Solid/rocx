# Comments before an arm (the first, and one after another) are passed over: the match is still its
# arms, kept while their case holds. The comments' lines are kept as lines, not taken into an arm's
# code, where they hid what closes it.
x = Html.element("div", [], [Html.branched(|| Ok(match  found!()  { Found(_) => "0", Missing => "1" }), || match  found!()  {

	Found(_) => (|data!| Html.hole_of(|| Html.hole( Html.element("p", [], [Html.hole_of(|| Html.hole(data!())),]))))(|| match  found!()  { Found(data) => data, _ => Html.unmatched!("data is read after its match arm stopped matching") })


	Missing => Html.shown( Html.join([])
) }),])

# rocx: generated from match-comments.rocx: edit that file, not this one. Line N here is line N there.
