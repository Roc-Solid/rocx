import pf.Server
import pf.Endpoint
import ../../../../../Game
import ../../../../../Rooms
import ../../../../../Visitor

## POST /api/rooms/:code/picks: the visitor's answer to the question being asked. A post, not a
## message on the room's channel, so the phone hears whether it counted, and can send again one that
## got lost: the same answer twice counts once. One that comes too late, or from someone who isn't
## playing, is a 409 with why; a room whose turn failed is a 500, its why on the server's log.
post! : { request : Server.Request, params : { code : Str }, context : Visitor.Context, body : Game.Picking } => Try({}, Endpoint.Refusal)
post! = |{ params, context, body, .. }|
	match Rooms.pick.ask!(params.code, { visitor: context.visitor, picking: body }) {
		Ok(Counted) => Ok({})
		Ok(Refused(why)) => Err(Conflict(why))
		Err(ActorErr(why)) => Err(Failed(why))
	}
