# A match arm's name its code doesn't read isn't bound, though a name it does read ends as it does
# (`data!` ends in `a!`).
x = Html.element("div", [], [Html.branched(|| Ok(match  found!()  { Ok(_) => "0", Err(_) => "1" }), || match  found!()  {Ok(_) => Html.hole_of(|| Html.hole( Html.element("p", [], [Html.hole_of(|| Html.hole(data!())),]))), Err(_) => Html.shown( Html.join([]) ) }),])

# rocx: generated from match-name-in-another.rocx: edit that file, not this one. Line N here is line N there.
