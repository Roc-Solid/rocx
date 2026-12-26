import pf.Html
import pf.Search
import pf.Server
import pf.Router exposing [use_action!, use_search_params!]
import pf.Solid exposing [create_memo!]
import auth.SignInError
import Api
Route_SignInPage := [].{
## Signing in: an address, and a link mailed to it; a button for each provider set up; and, under
## `rocx dev`, any address at once. Plain forms and links, so it works before the page's JavaScript
## has loaded. A sign-in that didn't work comes back here with `?error=`, and the page says why
## (packages/auth's `SignInError`); `?then=` is where to go after.
meta = { title: "Sign in" }

## What the page offers besides an address (`GET /api/sign-in`).
offered! : () => { providers : List({ name : Str, label : Str, path : Str }), dev : Bool }
offered! = || Api.get_sign_in({}).read!()

view! = |_| {
	search = use_search_params!()
	then! = || search.get!("then") ?? ""
	failed! = || SignInError.message(Search.text(search.all!()))
	sending = use_action!(Api.post_sign_in_mail({}))
	# Read in a memo and shown where it is read, not in the body: only what shows it waits for it.
	offers! = create_memo!(|| offered!())
	Html.element("section", [Html.attr_literal("class", "sign-in card rx-a5l2do"),], [
		Html.branched(|| Ok(match  sending.result!()  { Ok(_) => "0", Err(_) => "1" }), || match  sending.result!()  {
			Ok(_) => (|sent!| Html.hole_of(|| Html.hole(
				Html.element("div", [Html.attr_literal("class", "sent rx-a5l2do"), Html.attr_literal("role", "status"),], [
					Html.element("h1", [Html.attr_literal("class", "rx-a5l2do"),], [Html.text("Check your inbox"),]), Html.text(" "),
					Html.element("p", [Html.attr_literal("class", "rx-a5l2do"),], [Html.text("We sent a sign-in link to "), Html.element("strong", [Html.attr_literal("class", "rx-a5l2do"),], [Html.hole_of(|| Html.hole(sent!().sent)),]), Html.text(". It works once, for the next 15 minutes."),]),
				]))))(|| match  sending.result!()  { Ok(sent) => sent, _ => Html.unmatched!("sent is read after its match arm stopped matching") })
			Err(_) => Html.hole_of(|| Html.hole(
				Html.element("form", [Html.attr_literal("method", "post"), Html.attr("action", sending.url()), Html.attr_literal("class", "rx-a5l2do"),], [
					Html.element("h1", [Html.attr_literal("class", "rx-a5l2do"),], [Html.text("Sign in"),]), Html.text(" "),
					Html.branched(|| Ok(if (!failed!().is_empty() ) "0" else "1"), || if (!failed!().is_empty() ) Html.hole_of(|| Html.hole({
						Html.element("p", [Html.attr_literal("class", "problem rx-a5l2do"), Html.attr_literal("role", "alert"),], [Html.hole_of(|| Html.hole(failed!())),])
					})) else Html.empty()), Html.text(" "),
					Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "then"), Html.attr_of("value", || Html.attr_value(then!())), Html.attr_literal("class", "rx-a5l2do"),]), Html.text(" "),
					Html.element("label", [Html.attr_literal("for", "email"), Html.attr_literal("class", "rx-a5l2do"),], [Html.text("Email address"),]), Html.text(" "),
					Html.void("input", [Html.attr_literal("id", "email"), Html.attr_literal("name", "email"), Html.attr_literal("type", "email"), Html.attr("required", Bool.True), Html.attr_literal("autocomplete", "email"), Html.attr_literal("placeholder", "you@example.com"), Html.attr_of("value", || Html.attr_value(sending.field!("email"))), Html.attr_literal("class", "rx-a5l2do"),]), Html.text(" "),
					Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "primary rx-a5l2do"), Html.attr_of("disabled", || Html.attr_value(sending.pending!())),], [Html.hole_of(|| Html.hole(if (sending.pending!()) "Sending…" else "Email me a link")),]), Html.text(" "),
					Html.branched(|| Ok(match  sending.error!()  { Ok(_) => "0", Err(_) => "1" }), || match  sending.error!()  {
						Ok(_) => (|problem!| Html.hole_of(|| Html.hole( Html.element("p", [Html.attr_literal("class", "problem rx-a5l2do"), Html.attr_literal("role", "alert"),], [Html.hole_of(|| Html.hole(Server.explain(problem!()))),]))))(|| match  sending.error!()  { Ok(problem) => problem, _ => Html.unmatched!("problem is read after its match arm stopped matching") })
						Err(_) => Html.shown( Html.join([])
					) }),
				])
		)) }), Html.text(" "),
		Html.branched(|| Ok(if (!offers!().providers.is_empty() ) "0" else "1"), || if (!offers!().providers.is_empty() ) Html.hole_of(|| Html.hole({
			Html.element("div", [Html.attr_literal("class", "providers rx-a5l2do"),], [
				Html.element("p", [Html.attr_literal("class", "or rx-a5l2do"),], [Html.text("or"),]), Html.text(" "),
				Html.rows!(|| offers!().providers, |provider| provider.name, |provider!, _| Html.template_row!("Generated/Route_SignInPage:0", [
					Html.part("a", Html.key(provider!().name)), Html.part("a", Html.attr_of("href", || Html.attr_value("${provider!().path}?then=${Server.encode_segment(then!())}"))), Html.slot(Html.hole_of(|| Html.hole(provider!().label))), 
				], |rocx_row_parts| Html.element("a", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "button rx-a5l2do"), Html.part_at(rocx_row_parts, 1),], [Html.text("Continue with "), Html.kept_at(rocx_row_parts, 2),]))),
			])
		})) else Html.empty()), Html.text(" "),
		Html.branched(|| Ok(if (offers!().dev ) "0" else "1"), || if (offers!().dev ) Html.hole_of(|| Html.hole({
			Html.element("form", [Html.attr_literal("class", "dev rx-a5l2do"), Html.attr_literal("method", "post"), Html.attr_literal("action", "/auth/dev"),], [
				Html.element("h2", [Html.attr_literal("class", "rx-a5l2do"),], [Html.text("Dev sign-in"),]), Html.text(" "),
				Html.element("p", [Html.attr_literal("class", "rx-a5l2do"),], [Html.text("Under "), Html.element("code", [Html.attr_literal("class", "rx-a5l2do"),], [Html.text("rocx dev"),]), Html.text(" only: any address, signed in at once."),]), Html.text(" "),
				Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "then"), Html.attr_of("value", || Html.attr_value(then!())), Html.attr_literal("class", "rx-a5l2do"),]), Html.text(" "),
				Html.element("label", [Html.attr_literal("for", "dev-email"), Html.attr_literal("class", "rx-a5l2do"),], [Html.text("Email address"),]), Html.text(" "),
				Html.void("input", [Html.attr_literal("id", "dev-email"), Html.attr_literal("name", "email"), Html.attr_literal("type", "email"), Html.attr("required", Bool.True), Html.attr_literal("placeholder", "ada@example.com"), Html.attr_literal("class", "rx-a5l2do"),]), Html.text(" "),
				Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "rx-a5l2do"),], [Html.text("Sign in as them"),]),
			])
		})) else Html.empty()),
	])
}
}

# rocx: generated from ../routes/sign-in/+page.rocx: edit that file, not this one. Line N here is line N there.
