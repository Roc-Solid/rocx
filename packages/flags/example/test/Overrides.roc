## packages/flags' example app over HTTP (`rocx test packages/flags/example`): the package's flags
## while the server runs (`flags.FeatureFlags`), their overrides in the server's memory (`Kv`,
## D-043). A flag's override, set by an admin, turns maintenance on and off; a feature's route is
## there only for those who have it. Who is signed in is the `user` cookie (Middlewares.roc).
##
## `rocx test` runs the server under `--dev`, so the flags' environment is `dev`, where the code's
## rule for the new checkout is on for everyone (`.in_env("dev", Flags.on)`, Features.roc): a
## visitor has it until an override turns it off.
import pf.Http
import pf.Test

Overrides := [].{

	an_override = Test.define(
		"a flag's override: an admin turns maintenance on (every page 503, but /admin) and resets it",
		|| {
			# The visitor has the new checkout (the code's rule under --dev), and so has ada.
			beta = status!(Visitor, "/beta")?
			expect beta == 200
			adas = status!(Ada, "/beta")?
			expect adas == 200
			# For admins only.
			refused = set!(Visitor, "maintenance", "on")?
			expect refused == 403
			on = set!(Ada, "maintenance", "on")?
			expect on == 200
			down = Overrides.ask!(Visitor, "/flags", {})?
			expect down.status == 503
			expect (U64.from_str(down.header("retry-after") ?? "") ?? 0) > 0
			# /admin is spared.
			reset = set!(Ada, "maintenance", "reset")?
			expect reset == 200
			# The code's rule again.
			up = status!(Visitor, "/flags")?
			expect up == 200
			# The new checkout off for everyone, then the code's rule again.
			off = set!(Ada, "new_checkout", "off")?
			expect off == 200
			gone = [status!(Visitor, "/beta")?, status!(Ada, "/beta")?]
			expect gone == [404, 404]
			back = set!(Ada, "new_checkout", "reset")?
			expect back == 200
			again = status!(Visitor, "/beta")?
			expect again == 200
			# A state that isn't one (not on, off or reset), or a flag the app doesn't have, is refused
			# and changes nothing.
			wrong = [set!(Ada, "new_checkout", "of")?, set!(Ada, "old_checkout", "on")?]
			expect wrong == [400, 400]
			same = status!(Visitor, "/beta")?
			expect same == 200
			Ok({})
		},
	)

	## `path` asked by the visitor (no cookie) or by ada (`user=ada`, the app's admin), as JSON.
	ask! : [Visitor, Ada], Str, Http.Init => Try(Http.Response, [HttpErr(Str), TimedOut, TooLarge])
	ask! = |who, path, init| {
		json = [{ name: "accept", value: "application/json" }, { name: "content-type", value: "application/json" }]
		match who {
			Visitor => Test.visit!("visitor", path, { ..init, headers: init.headers.concat(json) })
			Ada => Test.visit!("ada", path, { ..init, headers: init.headers.concat(json).append({ name: "cookie", value: "user=ada" }) })
		}
	}
}

## The status `path` answers `who`.
status! : [Visitor, Ada], Str => Try(U16, [HttpErr(Str), TimedOut, TooLarge])
status! = |who, path| Ok(Overrides.ask!(who, path, {})?.status)

## Sets the flag `name` to `state` (`on`, `off`, `reset`) as `who`, at the admin's route: the status.
set! : [Visitor, Ada], Str, Str => Try(U16, [HttpErr(Str), TimedOut, TooLarge])
set! = |who, name, state| {
	body = Json.to_str({ name: name, state: state })
	Ok(Overrides.ask!(who, "/admin/flags", { method: Post, body: Http.plain_text(body) })?.status)
}
