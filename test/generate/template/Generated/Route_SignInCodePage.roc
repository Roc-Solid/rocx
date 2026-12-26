import pf.Html
import pf.Search
import pf.Router exposing [use_search_params!]
import pf.Solid exposing [create_memo!]
import auth.SignInError
import Api
Route_SignInCodePage := [].{
## The second step of signing in, for someone who turned on two-factor sign-in: the code their
## authenticator app shows, or one of their recovery codes, posted to packages/auth's /auth/code.
## A wrong code comes back here saying so (`?error=code`); the fifth ends the sign-in. A plain form,
## so it works before the page's JavaScript has loaded.
meta = { title: "Enter your code" }

view! = |_| {
	search = use_search_params!()
	problem! = || SignInError.message(Search.text(search.all!()))
	# Whom the waiting sign-in is for, or why there is none (410), as a value: one read.
	waiting! = create_memo!(|| Api.get_sign_in_code({}).send!({}))
	Html.element("section", [Html.attr_literal("class", "code card rx-vf4jl9"),], [
		Html.branched(|| Ok(match  waiting!()  { Ok(_) => "0", Err(_) => "1" }), || match  waiting!()  {
			Ok(_) => (|found!| Html.hole_of(|| Html.hole(
				Html.element("form", [Html.attr_literal("method", "post"), Html.attr_literal("action", "/auth/code"), Html.attr_literal("class", "rx-vf4jl9"),], [
					Html.element("h1", [Html.attr_literal("class", "rx-vf4jl9"),], [Html.text("Enter your code"),]), Html.text(" "),
					Html.element("p", [Html.attr_literal("class", "rx-vf4jl9"),], [Html.text("Signing in as "), Html.element("strong", [Html.attr_literal("class", "rx-vf4jl9"),], [Html.hole_of(|| Html.hole(found!().email)),]), Html.text(". Enter the code your authenticator app shows, or one of your recovery codes."),]), Html.text(" "),
					Html.branched(|| Ok(if (!problem!().is_empty() ) "0" else "1"), || if (!problem!().is_empty() ) Html.hole_of(|| Html.hole({
						Html.element("p", [Html.attr_literal("class", "problem rx-vf4jl9"), Html.attr_literal("role", "alert"),], [Html.hole_of(|| Html.hole(problem!())),])
					})) else Html.empty()), Html.text(" "),
					Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "then"), Html.attr_of("value", || Html.attr_value(search.get!("then") ?? "")), Html.attr_literal("class", "rx-vf4jl9"),]), Html.text(" "),
					Html.element("label", [Html.attr_literal("for", "code"), Html.attr_literal("class", "rx-vf4jl9"),], [Html.text("Code"),]), Html.text(" "),
					Html.void("input", [Html.attr_literal("id", "code"), Html.attr_literal("name", "code"), Html.attr("required", Bool.True), Html.attr_literal("autocomplete", "one-time-code"), Html.attr_literal("autocapitalize", "off"), Html.attr_literal("spellcheck", "false"), Html.attr_literal("class", "rx-vf4jl9"),]), Html.text(" "),
					Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "primary rx-vf4jl9"),], [Html.text("Sign in"),]),
				]))))(|| match  waiting!()  { Ok(found) => found, _ => Html.unmatched!("found is read after its match arm stopped matching") })
			Err(_) => Html.hole_of(|| Html.hole(
				Html.element("div", [Html.attr_literal("role", "alert"), Html.attr_literal("class", "rx-vf4jl9"),], [
					Html.element("h1", [Html.attr_literal("class", "rx-vf4jl9"),], [Html.text("Sign in again"),]), Html.text(" "),
					Html.element("p", [Html.attr_literal("class", "rx-vf4jl9"),], [Html.branched(|| Ok(if (problem!().is_empty()) "0" else "1"), || if (problem!().is_empty()) Html.shown( "No sign-in is waiting for a code in this browser: it waits ten minutes." ) else Html.hole_of(|| Html.hole( problem!()))),]), Html.text(" "),
					Html.element("p", [Html.attr_literal("class", "rx-vf4jl9"),], [Html.element("a", [Html.attr_literal("class", "button primary rx-vf4jl9"), Html.attr_literal("href", "/sign-in"),], [Html.text("Sign in"),]),]),
				])
		)) }), Html.text(" "),
		Html.element("form", [Html.attr_literal("method", "post"), Html.attr_literal("action", "/auth/sign-out"), Html.attr_literal("class", "rx-vf4jl9"),], [
			Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "quiet rx-vf4jl9"),], [Html.text("Start again"),]),
		]),
	])
}
}

# rocx: generated from ../routes/sign-in/code/+page.rocx: edit that file, not this one. Line N here is line N there.
