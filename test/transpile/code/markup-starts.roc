# < is markup only where an expression can start: after `=`, `(`, `[`, `,`, `=>`, `|…|`, `??`,
# `else`, `return` and the like, or first on a line after a statement; never in a comparison, a
# string, a character or a comment.
compared = a < b
called = f(y)<z
named = n<b
branches = if (a < b) Html.element("b", [], []) else Html.element("i", [], [])
arms = match m { A => Html.element("b", [], []), B => [Html.element("i", [], [])] }
lambda = |p| Html.element("b", [], [])
Props := { fallback : Html ?? Html.join([]), n : U64 }
default = found ?? Html.element("i", [], [])
# A lone ? ends a value.
tried = f? <b
lambda_default = a ?? |b| b
statement = {
	m = match a { B => 1 }
	Html.element("b", [], [])
}
char = '<'
string = "<b>" # <i>
escaped = "a\"<b>${1}"
multiline =
	\\<b>${y}</b>
interpolated = "${Html.element("b", [], [])}"
looped = while (i < n) Html.element("b", [], [])

# rocx: generated from markup-starts.rocx: edit that file, not this one. Line N here is line N there.
