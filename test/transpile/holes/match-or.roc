# An or-pattern binds its names in each alternative: each is one getter, read by the arm.
x = Html.element("div", [], [Html.branched(|| Ok(match  said!()  { Ok(A(_)) | Ok(B(_)) => "0", Err(_) => "1" }), || match  said!()  {
	Ok(A(_)) | Ok(B(_)) => (|why!| Html.hole_of(|| Html.hole( Html.element("p", [], [Html.hole_of(|| Html.hole(why!())),]))))(|| match  said!()  { Ok(A(why)) | Ok(B(why)) => why, _ => Html.unmatched!("why is read after its match arm stopped matching") })
	Err(_) => Html.shown( Html.join([])
) }),])

# rocx: generated from match-or.rocx: edit that file, not this one. Line N here is line N there.
