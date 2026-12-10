import pf.Html
import pf.Router
import pf.Server
import auth.SignInError
import Api
Route_SignInLinkPage := [].{
## Where a mailed link lands: whom it signs in, and a button that does (posting the token to
## packages/auth's /auth/link). Opening the link signs nobody in by itself, so a mail scanner that
## opens every link in a message doesn't use yours up.
meta = { title: "Sign in" }

## Whom the link signs in, or why it doesn't (used, or expired: 410).
link! : Str => Try({ email : Str }, Server.Problem)
link! = |token| Api.get_sign_in_link({}).with_query([{ name: "token", value: token }]).send!({})

view! = |_| {
	token = SignInError.field(Router.location!().query, "token")
	Html.element("section", [Html.attr_literal("class", "link card rx-198f1s"),], [
		Html.branched(|| Ok(match  link!(token)  { Ok(_) => "0", Err(_) => "1" }), || match  link!(token)  {
			Ok(_) => (|found!| Html.hole_of(|| Html.hole(
				Html.element("form", [Html.attr_literal("method", "post"), Html.attr_literal("action", "/auth/link"), Html.attr_literal("class", "rx-198f1s"),], [
					Html.element("h1", [Html.attr_literal("class", "rx-198f1s"),], [Html.text("Sign in?"),]), Html.text(" "),
					Html.element("p", [Html.attr_literal("class", "rx-198f1s"),], [Html.text("This link signs in "), Html.element("strong", [Html.attr_literal("class", "rx-198f1s"),], [Html.hole_of(|| Html.hole(found!().email)),]), Html.text("."),]), Html.text(" "),
					Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "token"), Html.attr("value", token), Html.attr_literal("class", "rx-198f1s"),]), Html.text(" "),
					Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "primary rx-198f1s"),], [Html.text("Sign in"),]),
				]))))(|| match  link!(token)  { Ok(found) => found, _ => Html.unmatched!("found is read after its match arm stopped matching") })
			Err(_) => Html.shown(
				Html.element("div", [Html.attr_literal("role", "alert"), Html.attr_literal("class", "rx-198f1s"),], [
					Html.element("h1", [Html.attr_literal("class", "rx-198f1s"),], [Html.text("This link has expired"),]), Html.text(" "),
					Html.element("p", [Html.attr_literal("class", "rx-198f1s"),], [Html.text("A sign-in link works once, for 15 minutes. This one has been used, or its time is up."),]), Html.text(" "),
					Html.element("p", [Html.attr_literal("class", "rx-198f1s"),], [Html.element("a", [Html.attr_literal("class", "button primary rx-198f1s"), Html.attr_literal("href", "/sign-in"),], [Html.text("Get a new link"),]),]),
				])
		) }),
	])
}
}

# rocx: generated from ../routes/sign-in/link/+page.rocx: edit that file, not this one. Line N here is line N there.
