import pf.Server
import pf.Endpoint
import flags.Flags
import flags.FeatureFlags
import ../../../Features
import ../../../Middlewares

## POST /admin/flags: a flag `on` or `off` for everyone, in place of the code's rule, or `reset`
## to the code's rule again. For admins only. A flag the app doesn't have, or a state that isn't one
## of the three, is a 400, and changes nothing.
post! : { request : Server.Request, params : {}, context : Middlewares.Context, body : { name : Str, state : Str } } => Try(Str, Endpoint.Refusal)
post! = |{ body, .. }| {
	flag =
		match Flags.find(Features.all, body.name) {
			Ok(found) => found
			Err(Unknown) => return Err(BadRequest("No flag is called ${body.name}."))
		}
	done =
		match body.state {
			"on" => FeatureFlags.set!(flag, Flags.on)
			"off" => FeatureFlags.set!(flag, Flags.off)
			"reset" => FeatureFlags.reset!(flag)
			_ => return Err(BadRequest("A flag's state is on, off or reset."))
		}
	match done {
		Ok({}) => Ok(body.state)
		Err(FlagErr(why)) => Err(Failed(why))
	}
}
