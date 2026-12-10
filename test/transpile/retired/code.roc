# Code from an API Roc Solid has taken away, in a .rocx file's code and its holes' code, is named at its
# line with what to write instead (Retired.roc): the transpiler writes the file as it is, and rocx
# check says these before the compiler does.
import pf.Search
import pf.Solid exposing [latest!]

Filter := [].{
	view! : {} => Html
	view! = |{}| {
		query = Search.here
		Html.element("p", [Html.class_if("on", Html.flag("on", Bool.True)),], [Html.hole_of(|| Html.hole(latest!(query))),])
	}
}

# rocx: generated from code.rocx: edit that file, not this one. Line N here is line N there.
