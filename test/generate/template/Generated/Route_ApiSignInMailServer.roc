import pf.Server
import pf.Endpoint
import pf.Log
import auth.Auth
import email.Email
Route_ApiSignInMailServer := [].{
## POST /api/sign-in/mail, from the sign-in page's form: a link that signs `email` in, mailed to
## it (over SMTP_URL; without it, under `rocx dev`, to the dev mailbox), going on to `then` after.
## The answer is the same whether the address has an account, so it tells nobody who uses the app.
## The folder's middleware limits it per client and per address (packages/guard), so it counts
## mails, not page loads.
post! : { request : Server.Request, params : {}, context : {}, body : { email : Str, then : Str } } => Try({ sent : Str }, Endpoint.Refusal)
post! = |{ body, .. }| {
	to = body.email.trim().with_ascii_lowercased()
	match Auth.link!(to, body.then)? {
		Link(url) =>
			match Email.send!(message(to, url)) {
				Ok({}) => Ok({ sent: to })
				Err(EmailErr(why)) => {
					Log.error!("sign-in: a link couldn't be mailed", { error: why })
					Err(Status(503, "The email couldn't be sent just now. Try again in a minute."))
				}
			}
		NotAnAddress => Err(BadRequest("That isn't an email address."))
	}
}

## The mail with the link `url` in it, to `to`.
message : Str, Str -> Email.Message
message = |to, url| {
	to: to,
	subject: "Sign in to Acme",
	text: "Open this link to sign in to Acme:\n\n${url}\n\nIt works once, for the next 15 minutes. If you didn't ask for it, ignore this email.\n",
	html: "<p><a href=\"${url}\">Sign in to Acme</a></p><p>It works once, for the next 15 minutes. If you didn't ask for it, ignore this email.</p>",
}
}

# rocx: generated from ../routes/api/sign-in/mail/+server.roc: edit that file, not this one. Line N here is line N there.
