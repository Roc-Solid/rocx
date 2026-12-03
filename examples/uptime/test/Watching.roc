## What the app's tests share: someone signed in to the admin, a monitor of the tests' own and its
## checks, the job queue settled, the dev mailbox, and forms as a browser and as the page's runtime
## send them.
##
## The JavaScript tests drove a fake target of their own (an HTTP server answering 200 or 500 as a
## test said). Here a test's monitor asks this app itself (a URL that starts with `/`, which a check
## asks where the server listens): `/health` while it should be up, and `/nowhere`, a 404, while it
## should be down.
import pf.Db
import pf.Http
import pf.Server
import pf.Test
import pf.Time
import auth.Auth
import jobs.Job
import ../Generated/Api
import ../Jobs
import ../Report
import ../Session

Watching := [].{

	## The result of asking for a path, or why there was none.
	Asked : Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])

	## A message in the dev mailbox (`GET /__rocx/mail.json`, packages/email's Mailbox).
	Mail : { id : I64, to : Str, subject : Str, text : Str, html : Str }

	## The browser `who` (any name), signed in to the admin. `rocx test` starts the server without
	## `ADMIN_PASSWORD`, so nobody can sign in with the password: the session is started as
	## Session.roc starts it after a right one (`Auth.sign_in!`, packages/auth's way in for an app's
	## own sign-in, and a test's), and its cookie given to that browser.
	admin! : Str => Try(Str, [DbErr(Str)])
	admin! = |who| {
		answer = Auth.sign_in!(Server.redirect("/admin"), Session.admin)?
		Test.keep!(who, answer)
		Ok(who)
	}

	## The seeded monitor of https://example.com paused, so no test asks the internet (its first
	## check is a minute after the first start).
	pause_example! : () => Try({}, [DbErr(Str)])
	pause_example! = || {
		_ = Db.run!("update monitors set paused = true where url like 'https://%'", [])?
		Ok({})
	}

	## A monitor of this app called `name`, up (it asks `/health`), opening an incident after
	## `threshold` failures, checked only when a test queues its check. Its id.
	watch! : Str, I64 => Try(I64, [NotFound, DbErr(Str), BadRow(Str)])
	watch! = |name, threshold| {
		tomorrow = Time.now_millis!() + 24 * 60 * 60 * 1000
		row : { id : I64 }
		row = Db.one!("insert into monitors (name, url, interval_s, group_name, threshold, next_check_at) values ($1, '/health', 3600, 'Tests', $2, $3) returning id", [Text(name), Int(threshold), Int(tomorrow)])?
		Ok(row.id)
	}

	## The monitor `id` up from its next check on (it asks `/health`), or down (`/nowhere`, a 404).
	answers! : I64, [Up, Down] => Try({}, [DbErr(Str)])
	answers! = |id, how| {
		url =
			match how {
				Up => "/health"
				Down => "/nowhere"
			}
		_ = Db.run!("update monitors set url = $1 where id = $2", [Text(url), Int(id)])?
		Ok({})
	}

	## Checks the monitor `id` now: its job queued, as the sweep queues it, and run.
	check! : I64 => Try({}, [JobErr(Str), DbErr(Str), BadRow(Str), NotFound, Unsettled])
	check! = |id| {
		Job.enqueue!(Jobs.check, { monitor: id }, {})?
		Watching.settle!()
	}

	## Waits (up to 15 s) until no job that is due is queued or running.
	settle! : () => Try({}, [DbErr(Str), BadRow(Str), NotFound, Unsettled])
	settle! = || {
		started = Time.now_millis!()
		while Time.now_millis!() - started < 15_000 {
			pending : { n : I64 }
			pending = Db.one!("select count(*) as n from rocx_jobs where state in ('queued', 'running') and run_at <= $1", [Int(Time.now_millis!())])?
			if pending.n == 0 {
				return Ok({})
			}
			Time.sleep!(20)
		}
		Err(Unsettled)
	}

	## The monitor called `name` on the status page's JSON, and the JSON.
	monitor_named! : Str => Try({ overview : Report.Overview, monitor : Report.Monitor }, [NotFound, HttpErr(Str), Refused(U16, Str), BadAnswer(Str)])
	monitor_named! = |name| {
		overview = Api.get_api({}).send!({})?
		monitor = overview.groups.join_map(|group| group.monitors).find_first(|each| each.name == name)?
		Ok({ overview: overview, monitor: monitor })
	}

	## Every message in the dev mailbox.
	mail! : () => Try(List(Watching.Mail), [HttpErr(Str), TimedOut, TooLarge, InvalidJson(Str)])
	mail! = || {
		answer = Test.fetch!("/__rocx/mail.json", {})?
		answer.json()
	}

	## The newest message's id in the dev mailbox (0 for none): what a test waits for mail after.
	last_mail! : () => Try(I64, [HttpErr(Str), TimedOut, TooLarge, InvalidJson(Str)])
	last_mail! = || {
		all = Watching.mail!()?
		Ok(all.fold(0, |most, each| if (each.id > most) each.id else most))
	}

	## Waits (up to 10 s) for a message to `to` with `subject`, newer than the message `after`.
	mail_for! : { to : Str, subject : Str, after : I64 } => Try(Watching.Mail, [HttpErr(Str), TimedOut, TooLarge, InvalidJson(Str), NoMail(Str)])
	mail_for! = |wanted| {
		started = Time.now_millis!()
		while Time.now_millis!() - started < 10_000 {
			all = Watching.mail!()?
			match all.find_first(|each| each.id > wanted.after and each.to == wanted.to and each.subject == wanted.subject) {
				Ok(found) => return Ok(found)
				Err(NotFound) => Time.sleep!(25)
			}
		}
		Err(NoMail("no mail to ${wanted.to} called \"${wanted.subject}\""))
	}

	## A page as a browser asks it (`accept: text/html`), its redirect not followed.
	page! : Str, Str => Watching.Asked
	page! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "text/html" }], redirect: Manual })

	## JSON, as a program asks for it.
	read! : Str, Str => Watching.Asked
	read! = |who, path| Test.visit!(who, path, { headers: [{ name: "accept", value: "application/json" }], redirect: Manual })

	## A form posted from the page `from` (a path), as a browser without the runtime posts it: an
	## endpoint answers it by going back to that page with a flash, a 303, not followed.
	post! : Str, Str, List((Str, Str)), Str => Watching.Asked
	post! = |who, path, fields, from| {
		headers = [
			{ name: "accept", value: "text/html" },
			{ name: "content-type", value: "application/x-www-form-urlencoded" },
			{ name: "referer", value: "${Test.url!()}${from}" },
		]
		Test.visit!(who, path, { method: Post, headers, body: Http.plain_text(Watching.form(fields)), redirect: Manual })
	}

	## A form as the page's runtime sends it once the page has hydrated (`x-rocx-submission`): the
	## endpoint's result or refusal comes back as it is.
	submit! : Str, Str, List((Str, Str)) => Watching.Asked
	submit! = |who, path, fields| {
		headers = [
			{ name: "accept", value: "application/json" },
			{ name: "content-type", value: "application/x-www-form-urlencoded" },
			{ name: "x-rocx-submission", value: "1" },
		]
		Test.visit!(who, path, { method: Post, headers, body: Http.plain_text(Watching.form(fields)), redirect: Manual })
	}

	## Fields as a form sends them: `name=value&…`, each `%XX` encoded.
	form : List((Str, Str)) -> Str
	form = |fields| Str.join_with(fields.map(|(name, value)| "${Server.encode_segment(name)}=${Server.encode_segment(value)}"), "&")

	## What the flash a post kept says (`x-rocx-flash`, under `--dev`): its status and body.
	flash : Http.Response -> { status : U16, body : Str }
	flash = |answer| {
		told : Try({ status : U16, body : Str }, _)
		told = Json.parse(Server.decode_segment(answer.header("x-rocx-flash") ?? ""))
		told ?? { status: 0, body: "" }
	}
}
