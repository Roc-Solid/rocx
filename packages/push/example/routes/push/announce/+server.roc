import pf.Server
import pf.Endpoint
import push.Push

## POST /push/announce: queues a notification for every browser that subscribed. How many; a
## database that failed is a plain 500, its why on the server's log (`Failed`).
post! : { request : Server.Request, params : {}, context : c, body : {} } => Try(Str, Endpoint.Refusal)
post! = |_|
	match Push.broadcast!({ title: "Hello", body: "A notification from the example", url: "/" }) {
		Ok(count) => Ok("Queued: ${count.to_str()}")
		Err(BadTopic) => Err(BadRequest("the topic isn't 32 characters at most of letters, digits, - and _"))
		Err(TooLarge) => Err(BadRequest("the notification is too large for a push message"))
		Err(PushErr(why)) => Err(Failed(why))
	}
