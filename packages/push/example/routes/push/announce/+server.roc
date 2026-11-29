import pf.Server
import pf.Endpoint
import push.Notification
import push.Options
import push.Push

## POST /push/announce: queues a notification for every browser that subscribed. How many; a
## database that failed is a plain 500, its why on the server's log (`Failed`).
post! : { request : Server.Request, params : {}, context : c, body : {} } => Try(Str, Endpoint.Refusal)
post! = |_|
	match Push.broadcast!({ ..Notification.new("Hello", "A notification from the example"), url: "/" }, Options.defaults) {
		Ok(count) => Ok("Queued: ${count.to_str()}")
		Err(why) => Err(Failed(why))
	}
