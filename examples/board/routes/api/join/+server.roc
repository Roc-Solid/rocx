import pf.Server
import pf.Endpoint
import auth.Auth
import ../../../Board
import ../../../Store

## GET /api/join: everyone who has joined, the joining page's quick picks.
get! : { request : Server.Request, params : {}, context : {} } => Try(List(Board.Person), Endpoint.Refusal)
get! = |_| Ok(Store.people!()?)

## POST /api/join, from the joining page (`name`, `color`, and `then`, where to go after): you are that
## person now, and on to `then`. A name someone has already is theirs: you are them now, in the
## colour you picked. Who you are is a session (packages/auth): `Auth.switch!` starts one for the
## person and sets its cookie, `board_session`, which holds a random token (the person's id stays on
## the server). The session you had ends as it starts, so a browser has one.
post! : { request : Server.Request, params : {}, context : {}, body : { name : Str, color : Str, then : Str } } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, body, .. }|
	match Board.person_name_of(body.name) {
		Err(why) => Err(BadRequest(why))
		Ok(name) =>
			if !Board.colors.contains(body.color) {
				Err(BadRequest("Pick one of the colours."))
			} else {
				me = Store.join!(name, body.color)?
				Ok(Auth.switch!(request, Server.redirect(Board.after_join(body.then)), me.id)?)
			}
	}
