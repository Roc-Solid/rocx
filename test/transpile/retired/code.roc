# Code from an API Roc Solid has taken away, in a .rocx file's code and its holes' code, is named at its
# line with what to write instead (Retired.roc): the transpiler writes the file as it is, and rocx
# check says these before the compiler does.
import pf.Endpoint
import pf.Router exposing [use_submission!]

Join := [].{
	view! : {} => Html
	view! = |{}| {
		joining = use_submission!(Api.post_members({}))
		Html.element("p", [Html.class_of("on", || joining.pending!()),], [Html.shown(Endpoint.to_request(joining, {}).url),])
	}
}

# rocx: generated from code.rocx: edit that file, not this one. Line N here is line N there.
