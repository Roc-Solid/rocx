import pf.Db
import pf.Env
import pf.Log
import pf.Plugin
import pf.Router
import pf.Server
import pf.Time
import Consent
import "static/consent.js" as script : List(U8)

## Consent on the server: the plugin, what a page is told as it renders, what the server checks
## before it tracks anyone, and the answer a person posts. The app gives every call its
## `Consent.Config`, one value in a module of its own, and who is signed in (`Who`).
##
## A choice is kept in the `consent` cookie. With `keep: Account` it is kept on the signed-in
## person's account too (the plugin's table, `consent_choices`), and the latest of the two holds: a
## choice made on one browser reaches every browser they sign in on, and saying no on one says no
## on all of them.
##
##     # routes/api/consent/+server.roc
##     get! = |{ request, context, .. }| Ok(ConsentServer.state!(Privacy.consent, request, context.user))
##     post! = |{ request, context, body, .. }| Ok(ConsentServer.choose_route!(Privacy.consent, request, context.user, body))
ConsentServer := [].{

	## Who is asking: the app's id for whoever is signed in, or nobody (the union packages/guard,
	## posthog, push and flags take too).
	Who : [Nobody, User(Str)]

	## The plugin: `static/consent.js`, which every page loads, and with `keep: Account` the
	## `consent_choices` table (which needs a database). Listed once, in the app's plugins:
	##
	##     plugins: [ConsentServer.plugin(Privacy.consent)]
	plugin : Consent.Config -> Plugin.Value(context)
	plugin = |config| {
		files = [{ path: "consent.js", at: Plugin, content_type: "text/javascript", body: script }]
		match config.keep {
			Cookie => { name: "consent", files, scripts: ["consent.js"] }
			Account => { name: "consent", files, scripts: ["consent.js"], migrations: [{ name: "0001_choices", sql: choices_table }], needs: [Database] }
		}
	}

	## What a page is told as it renders: the app's GET, which its layout reads
	## (`Consented.store!`).
	state! : Consent.Config, Server.Request, ConsentServer.Who => Consent.State
	state! = |config, request, who| {
		found = kept!(config, request, who)
		{ purposes: config.purposes, said: found.record.said, resync: found.resync }
	}

	## What `who` left `purpose` as: what a middleware or an endpoint checks before it tracks.
	choice! : Consent.Config, Server.Request, ConsentServer.Who, Consent.Purpose => Consent.Choice
	choice! = |config, request, who, purpose| Consent.choice(ConsentServer.state!(config, request, who), purpose)

	## Whether `who` granted `purpose`: `Bool.False` until they did.
	##
	##     if ConsentServer.granted!(Privacy.consent, request, context.user, Analytics) { … }
	granted! : Consent.Config, Server.Request, ConsentServer.Who, Consent.Purpose => Bool
	granted! = |config, request, who, purpose| ConsentServer.choice!(config, request, who, purpose) == Granted

	## The app's POST: keeps `answer` in the `consent` cookie (and, with `keep: Account`, on the
	## account of whoever is signed in) for `max_age_days`. A form posted without a script goes back
	## to the page it came from (a path on this site, whatever its `Referer` says); the banner's
	## post, sent by the page, is answered with nothing, since the page has acted already.
	##
	## The cookie is the site's (`path=/`), `HttpOnly` and `SameSite=Lax`; `CONSENT_COOKIE_DOMAIN`
	## (`example.com`) shares it with the site's subdomains, as `AUTH_COOKIE_DOMAIN` does a session.
	choose_route! : Consent.Config, Server.Request, ConsentServer.Who, Consent.Answer => Server.Response
	choose_route! = |config, request, who, answer| {
		record = Consent.answered(config, answer, Time.now_millis!())
		match (config.keep, who) {
			(Account, User(id)) => stored!(id, record)
			_ => {}
		}
		domain = Env.var!("CONSENT_COOKIE_DOMAIN") ?? ""
		opts = { ..Server.cookie_defaults, max_age_s: config.max_age_days * 86_400, domain }
		answer_for =
			if Server.wants_html(request) {
				Server.redirect(back(Server.header(request, "referer") ?? ""))
			} else {
				Router.revalidate!([])
				Server.response({ status: 204 })
			}
		Server.set_cookie(answer_for, cookie_name, Consent.cookie(record), opts)
	}

	## What `who` left `purpose` as on their account, with no request to read a cookie from: for
	## work done away from a request (a job, a schedule, an event from another system) that is about
	## a person. `Unasked` for `Nobody`, for `keep: Cookie` (nothing is kept on an account) and for
	## someone who never answered while signed in; `ConsentErr` when the database couldn't say.
	##
	##     match ConsentServer.account_choice!(Privacy.consent, User(member.id), Analytics) {
	##         Ok(Denied) => PostHog.track!(Nobody, "post published", props)
	##         _ => PostHog.track!(User(member.id), "post published", props)
	##     }
	account_choice! : Consent.Config, ConsentServer.Who, Consent.Purpose => Try(Consent.Choice, [ConsentErr(Str)])
	account_choice! = |config, who, purpose|
		match (config.keep, who) {
			(Account, User(id)) => {
				record = account!(config, id, Time.now_millis!())?
				Ok(Consent.choice({ purposes: config.purposes, said: record.said, resync: Bool.False }, purpose))
			}
			_ => Ok(Unasked)
		}

	## Forgets what `who` said on their account (`keep: Account`): for an account that is deleted.
	## Their browsers' cookies stay until they expire, or they choose again.
	forget! : ConsentServer.Who => {}
	forget! = |who|
		match who {
			User(id) =>
				match Db.run!("delete from consent_choices where person = $1", [Text(id)]) {
					Ok(_) => {}
					Err(DbErr(why)) => Log.warn!("consent: an account's choice couldn't be forgotten", { error: why })
				}
			Nobody => {}
		}
}

## The cookie a choice is kept in.
cookie_name : Str
cookie_name = "consent"

## The plugin's table: a person (the app's id for them), what they said (as the cookie writes it)
## and when.
choices_table : Str
choices_table = "create table consent_choices (person text primary key, record text not null, at_ms bigint not null)"

## What holds for this request: the cookie's record; with `keep: Account` and someone signed in,
## the latest of it and their account's. A cookie newer than the account (they chose before signing
## in) is copied to the account; an account newer than the cookie (they chose on another browser)
## says `resync`, and the page sends it back so the cookie catches up. The database failing leaves
## the cookie's, with a warning.
kept! : Consent.Config, Server.Request, ConsentServer.Who => { record : Consent.Record, resync : Bool }
kept! = |config, request, who| {
	now = Time.now_millis!()
	browser = Consent.holding(config, Consent.of_cookie(Server.cookie(request, cookie_name) ?? ""), now)
	match (config.keep, who) {
		(Account, User(id)) =>
			match account!(config, id, now) {
				Ok(account) =>
					if account.at_ms > browser.at_ms {
						{ record: account, resync: Bool.True }
					} else {
						if (browser.at_ms > account.at_ms and !browser.said.is_empty()) stored!(id, browser)
						{ record: browser, resync: Bool.False }
					}
				Err(ConsentErr(why)) => {
					Log.warn!("consent: an account's choice couldn't be read; the cookie's holds", { error: why })
					{ record: browser, resync: Bool.False }
				}
			}
		_ => { record: browser, resync: Bool.False }
	}
}

## What still holds of `person`'s account's record at `now_ms`: `nothing` when they have none.
account! : Consent.Config, Str, I64 => Try(Consent.Record, [ConsentErr(Str)])
account! = |config, person, now_ms| {
	row : Try([Found({ record : Str }), Missing], [DbErr(Str), BadRow(Str)])
	row = Db.maybe!("select record from consent_choices where person = $1", [Text(person)])
	match row {
		Ok(Found(found)) => Ok(Consent.holding(config, Consent.of_cookie(found.record), now_ms))
		Ok(Missing) => Ok(Consent.nothing)
		Err(DbErr(why)) => Err(ConsentErr(why))
		Err(BadRow(why)) => Err(ConsentErr(why))
	}
}

## Keeps `record` on `person`'s account; a newer one already there stays.
stored! : Str, Consent.Record => {}
stored! = |person, record| {
	done = Db.run!(
		"insert into consent_choices (person, record, at_ms) values ($1, $2, $3) on conflict (person) do update set record = excluded.record, at_ms = excluded.at_ms where consent_choices.at_ms < excluded.at_ms",
		[Text(person), Text(Consent.cookie(record)), Int(record.at_ms)],
	)
	match done {
		Ok(_) => {}
		Err(DbErr(why)) => Log.warn!("consent: a choice couldn't be kept on the account; the cookie keeps it", { error: why })
	}
}

## Where a form's post goes back to: the path of `referer` on this site (its scheme and host
## dropped), or `/`. Never another site's.
back : Str -> Str
back = |referer| {
	path =
		match referer.split_first("://") {
			Ok({ after, .. }) =>
				match after.split_first("/") {
					Ok({ after: rest, .. }) => "/${rest}"
					Err(_) => "/"
				}
			Err(_) => referer
		}
	if (path.starts_with("/") and !path.starts_with("//") and !path.starts_with("/\\")) path else "/"
}

expect back("https://acme.example.com/pricing?plan=pro") == "/pricing?plan=pro"
expect back("https://acme.example.com") == "/"
expect back("") == "/"
expect back("//evil.example.com/x") == "/"
expect back("/privacy") == "/privacy"
expect back("javascript:alert(1)") == "/"
