import pf.Html
import pf.Endpoint
import pf.Server
import pf.Router exposing [use_submission!]
import pf.Solid exposing [create_memo!]
import qr/QrCode
import Api
Route_SignedInAccountPage := [].{
## Your account: the address you sign in with, every browser you are signed in on (with a way to
## sign out of all of them), and two-factor sign-in: set up with an authenticator app's QR code,
## turned on with its first code (the recovery codes shown once), turned off with a code. What it
## reads and posts is under `api/account/` in this group (`routes/(signed-in)/`, whose middleware
## lets only signed-in people through to both): the account at /api/account, and the two-factor
## forms' posts at /api/account/two-factor.
meta = { title: "Your account" }

## The account, as `GET /api/account` says. Only signed-in people get here, as only they get the
## page's data: anyone else goes to sign in, and back here after.
account! : () => { email : Str, sessions : List({ id : Str, current : Bool, started : Str }), two_factor : [Off, Pending({ secret : Str, uri : Str }), On({ recovery_codes : U64 })] }
account! = || Api.get_account({}).read!()

view! = |_| {
	# Read in a memo and shown where it is read, so it is read again after each of the forms.
	me! = create_memo!(|| account!())
	two_factor! = || me!().two_factor
	setting_up = use_submission!(Api.post_account_two_factor({}))
	confirming = use_submission!(Api.post_account_two_factor_confirm({}))
	stopping = use_submission!(Api.post_account_two_factor_off({}))
	Html.join([
		Html.element("section", [Html.attr_literal("class", "who rx-xzi4pi"),], [
			Html.element("h1", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Your account"),]), Html.text(" "),
			Html.element("p", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("You sign in as "), Html.element("strong", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.hole_of(|| Html.hole(me!().email)),]), Html.text("."),]),
		]), Html.text(" "),
		Html.element("section", [Html.attr_literal("class", "sessions card rx-xzi4pi"), Html.attr_literal("aria-labelledby", "sessions-title"),], [
			Html.element("h2", [Html.attr_literal("id", "sessions-title"), Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Where you're signed in"),]), Html.text(" "),
			Html.element("ul", [Html.attr_literal("class", "rx-xzi4pi"),], [
				Html.rows!(|| me!().sessions, |session| session.id, |session!, _| Html.template_row!("Generated/Route_SignedInAccountPage:0", [
					Html.part("li", Html.key(session!().id)), 
						Html.slot(Html.hole_of(|| Html.hole(if (session!().current) "This browser" else "Another browser"))), 
						Html.slot(Html.hole_of(|| Html.hole(session!().started))), 
					
				], |rocx_row_parts| Html.element("li", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "rx-xzi4pi"),], [Html.element("span", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.kept_at(rocx_row_parts, 1),]), Html.text(" "),Html.element("span", [Html.attr_literal("class", "when rx-xzi4pi"),], [Html.text("signed in "), Html.kept_at(rocx_row_parts, 2),]),]))),
			]), Html.text(" "),
			Html.element("form", [Html.attr_literal("method", "post"), Html.attr("action", Endpoint.url_of(Api.post_account({}))), Html.attr("data-rocx-reload", Bool.True), Html.attr_literal("class", "rx-xzi4pi"),], [
				Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Sign out everywhere"),]),
			]),
		]), Html.text(" "),
		Html.element("section", [Html.attr_literal("class", "two-factor card rx-xzi4pi"), Html.attr_literal("aria-labelledby", "two-factor-title"),], [
			Html.element("h2", [Html.attr_literal("id", "two-factor-title"), Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Two-factor sign-in"),]), Html.text(" "),
			Html.branched(|| Ok(match  confirming.result!()  { Ok(_) => "0", Err(_) => "1" }), || match  confirming.result!()  {
				Ok(_) => (|done!| Html.hole_of(|| Html.hole(
					Html.element("div", [Html.attr_literal("class", "codes rx-xzi4pi"), Html.attr_literal("role", "status"),], [
						Html.element("p", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.element("strong", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("It's on."),]), Html.text(" Save these recovery codes somewhere safe. Each signs you in once in place of a code, if you lose your phone. They won't be shown again."),]), Html.text(" "),
						Html.element("ul", [Html.attr_literal("class", "rx-xzi4pi"),], [
							Html.rows!(|| done!().recovery_codes, |code| code, |code!, _| Html.template_row!("Generated/Route_SignedInAccountPage:1", [Html.part("li", Html.key(code!())), Html.slot(Html.hole_of(|| Html.hole(code!()))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "rx-xzi4pi"),], [Html.element("code", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.kept_at(rocx_row_parts, 1),]),]))),
						]),
					]))))(|| match  confirming.result!()  { Ok(done) => done, _ => Html.unmatched!("done is read after its match arm stopped matching") })
				Err(_) => Html.shown( Html.join([])
			) }), Html.text(" "),
			Html.branched(|| Ok(match  two_factor!()  { On({ recovery_codes: _ }) => "0", Pending({ secret: _, uri: _ }) => "1", Off => "2" }), || match  two_factor!()  {
				On({ recovery_codes: _ }) => (|recovery_codes!| Html.hole_of(|| Html.hole(
					Html.element("form", [Html.attr_literal("method", "post"), Html.attr("action", Endpoint.url_of(Api.post_account_two_factor_off({}))), Html.attr_literal("class", "rx-xzi4pi"),], [
						Html.element("p", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("On: signing in asks for the code your authenticator app shows. You have "), Html.hole_of(|| Html.hole(recovery_codes!())), Html.text(" recovery codes left."),]), Html.text(" "),
						Html.element("label", [Html.attr_literal("for", "off-code"), Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("To turn it off, a code from your app or a recovery code"),]), Html.text(" "),
						Html.void("input", [Html.attr_literal("id", "off-code"), Html.attr_literal("name", "code"), Html.attr("required", Bool.True), Html.attr_literal("autocomplete", "one-time-code"), Html.attr_literal("autocapitalize", "off"), Html.attr_literal("spellcheck", "false"), Html.attr_literal("class", "rx-xzi4pi"),]), Html.text(" "),
						Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Turn off"),]), Html.text(" "),
						Html.branched(|| Ok(match  stopping.error!()  { Ok(_) => "0", Err(_) => "1" }), || match  stopping.error!()  {
							Ok(_) => (|problem!| Html.hole_of(|| Html.hole( Html.element("p", [Html.attr_literal("class", "problem rx-xzi4pi"), Html.attr_literal("role", "alert"),], [Html.hole_of(|| Html.hole(Server.explain(problem!()))),]))))(|| match  stopping.error!()  { Ok(problem) => problem, _ => Html.unmatched!("problem is read after its match arm stopped matching") })
							Err(_) => Html.shown( Html.join([])
						) }),
					]))))(|| match  two_factor!()  { On({ recovery_codes }) => recovery_codes, _ => Html.unmatched!("recovery_codes is read after its match arm stopped matching") })
				Pending({ secret: _, uri: _ }) => (|secret!, uri!| Html.hole_of(|| Html.hole(
					Html.element("form", [Html.attr_literal("method", "post"), Html.attr("action", Endpoint.url_of(Api.post_account_two_factor_confirm({}))), Html.attr_literal("class", "rx-xzi4pi"),], [
						Html.element("p", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Scan this with your authenticator app, or type in the key below it. Then enter the code the app shows."),]), Html.text(" "),
						Html.element("div", [Html.attr_literal("class", "qr rx-xzi4pi"),], [
							Html.component(|| QrCode.view!({ text: || uri!(), label: || "A QR code for your authenticator app", })),
						]), Html.text(" "),
						Html.element("p", [Html.attr_literal("class", "key rx-xzi4pi"),], [Html.element("code", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.hole_of(|| Html.hole(secret!())),]),]), Html.text(" "),
						Html.element("label", [Html.attr_literal("for", "confirm-code"), Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("The code your app shows"),]), Html.text(" "),
						Html.void("input", [Html.attr_literal("id", "confirm-code"), Html.attr_literal("name", "code"), Html.attr("required", Bool.True), Html.attr_literal("inputmode", "numeric"), Html.attr_literal("autocomplete", "one-time-code"), Html.attr_literal("class", "rx-xzi4pi"),]), Html.text(" "),
						Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_literal("class", "primary rx-xzi4pi"),], [Html.text("Turn on"),]), Html.text(" "),
						Html.branched(|| Ok(match  confirming.error!()  { Ok(_) => "0", Err(_) => "1" }), || match  confirming.error!()  {
							Ok(_) => (|problem!| Html.hole_of(|| Html.hole( Html.element("p", [Html.attr_literal("class", "problem rx-xzi4pi"), Html.attr_literal("role", "alert"),], [Html.hole_of(|| Html.hole(Server.explain(problem!()))),]))))(|| match  confirming.error!()  { Ok(problem) => problem, _ => Html.unmatched!("problem is read after its match arm stopped matching") })
							Err(_) => Html.shown( Html.join([])
						) }),
					]))))(|| match  two_factor!()  { Pending({ secret, uri: _ }) => secret, _ => Html.unmatched!("secret is read after its match arm stopped matching") }, || match  two_factor!()  { Pending({ secret: _, uri }) => uri, _ => Html.unmatched!("uri is read after its match arm stopped matching") })
				Off => Html.hole_of(|| Html.hole(
					Html.element("form", [Html.attr_literal("method", "post"), Html.attr("action", Endpoint.url_of(Api.post_account_two_factor({}))), Html.attr_literal("class", "rx-xzi4pi"),], [
						Html.element("p", [Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Off. Turned on, signing in asks for a code from an authenticator app on your phone too, so a stolen email account isn't enough to get in."),]), Html.text(" "),
						Html.element("button", [Html.attr_literal("type", "submit"), Html.attr_of("disabled", || Html.attr_value(setting_up.pending!())), Html.attr_literal("class", "rx-xzi4pi"),], [Html.text("Set up"),]), Html.text(" "),
						Html.branched(|| Ok(match  setting_up.error!()  { Ok(_) => "0", Err(_) => "1" }), || match  setting_up.error!()  {
							Ok(_) => (|problem!| Html.hole_of(|| Html.hole( Html.element("p", [Html.attr_literal("class", "problem rx-xzi4pi"), Html.attr_literal("role", "alert"),], [Html.hole_of(|| Html.hole(Server.explain(problem!()))),]))))(|| match  setting_up.error!()  { Ok(problem) => problem, _ => Html.unmatched!("problem is read after its match arm stopped matching") })
							Err(_) => Html.shown( Html.join([])
						) }),
					])
			)) }),
		]),
	])
}
}

# rocx: generated from ../routes/(signed-in)/account/+page.rocx: edit that file, not this one. Line N here is line N there.
