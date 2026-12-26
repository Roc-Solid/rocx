import pf.Html
Route_RootPage := [].{
## The front page: a welcome, and where to start. Replace it with your app's own.
meta = { title: "Home" }

view! = |_|
	Html.join([
		Html.element("section", [Html.attr_literal("class", "hello rx-z2q1eq"),], [
			Html.element("h1", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("Your app is running"),]), Html.text(" "),
			Html.element("p", [Html.attr_literal("class", "lead rx-z2q1eq"),], [Html.text("Signing in, sessions, mail and security headers are set up. Here is where to start."),]),
		]), Html.text(" "),
		Html.element("ol", [Html.attr_literal("class", "steps rx-z2q1eq"),], [
			Html.element("li", [Html.attr_literal("class", "rx-z2q1eq"),], [
				Html.element("h2", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("This page"),]), Html.text(" "),
				Html.element("p", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("It is "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("routes/+page.rocx"),]), Html.text(". Change it and save: "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("rocx dev"),]), Html.text(" builds again and reloads the page."),]),
			]), Html.text(" "),
			Html.element("li", [Html.attr_literal("class", "rx-z2q1eq"),], [
				Html.element("h2", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("Sign in"),]), Html.text(" "),
				Html.element("p", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("At "), Html.element("a", [Html.attr_literal("href", "/sign-in"), Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("/sign-in"),]), Html.text(", by a mailed link. Under "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("rocx dev"),]), Html.text(" the mail lands in the dev mailbox, "), Html.element("a", [Html.attr_literal("href", "/__rocx/mail"), Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("/__rocx/mail"),]), Html.text(", and any address can sign in at once."),]),
			]), Html.text(" "),
			Html.element("li", [Html.attr_literal("class", "rx-z2q1eq"),], [
				Html.element("h2", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("A page for signed-in people"),]), Html.text(" "),
				Html.element("p", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.element("a", [Html.attr_literal("href", "/account"), Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("Your account"),]), Html.text(" is the page "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("routes/(signed-in)/account/+page.rocx"),]), Html.text(", and what it reads and posts is the endpoints under "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("routes/(signed-in)/api/account/"),]), Html.text(". The group's "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("+middleware.roc"),]), Html.text(" lets only signed-in people through to both; the brackets keep it out of the path."),]),
			]), Html.text(" "),
			Html.element("li", [Html.attr_literal("class", "rx-z2q1eq"),], [
				Html.element("h2", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("Your data"),]), Html.text(" "),
				Html.element("p", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("Add a table in "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("migrations/"),]), Html.text(" (the first file is "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("0001_….sql"),]), Html.text("), then read and write it with "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("Db.all!"),]), Html.text(" and "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("Db.run!"),]), Html.text(" in a route's "), Html.element("code", [Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("+server.roc"),]), Html.text("."),]),
			]),
		]), Html.text(" "),
		Html.element("p", [Html.attr_literal("class", "more rx-z2q1eq"),], [Html.text("README.md says the rest: mail, the database, going live. The guide is at "), Html.element("a", [Html.attr_literal("href", "https://roc-solid.github.io/"), Html.attr_literal("class", "rx-z2q1eq"),], [Html.text("roc-solid.github.io"),]), Html.text("."),]),
	])
}

# rocx: generated from ../routes/+page.rocx: edit that file, not this one. Line N here is line N there.
