import Server

## What the runtime has of an endpoint's submissions, or, when it has none, the flash, read as
## `Submission` and `Submissions` read it: the rules they share, in one place. The platform doesn't
## expose it: an app reads submissions through those two.
Submitted := [].{

	## A submission as the runtime gives it (`Host.submission!`, the latest): its state (`pending`,
	## `done`, or `cleared`), what it sent (a form's body, or an action's arg as JSON: `json`), its
	## answer's status and body, and whether its form was emptied (D-122).
	Entry : { state : Str, input : Str, json : Bool, status : U16, body : Str, emptied : Bool }

	## One of the runtime's list of them (`Host.submissions!`): the same, with its id.
	Listed : { id : U64, state : Str, input : Str, json : Bool, status : U16, body : Str, emptied : Bool }

	## What the runtime gave of the endpoint at `url` (`live`, `Host.submission!`'s or
	## `Host.submissions!`'s); or, when it gave nothing, the flash, if it is the endpoint's (a plain
	## form's post came back with it); or neither.
	found! : Str, Str => [Live(Str), Flashed(Server.Flash), Neither]
	found! = |url, live|
		if live.is_empty() {
			match Server.flash!({}) {
				Ok(flash) => if (flash.url == url) Flashed(flash) else Neither
				Err(NoFlash) => Neither
			}
		} else {
			Live(live)
		}

	## The runtime's latest submission, read.
	entry : Str -> Try(Entry, [InvalidJson(Str)])
	entry = |live| Json.parse(live)

	## The runtime's submissions, read.
	listed : Str -> Try({ cleared : Bool, list : List(Listed) }, [InvalidJson(Str)])
	listed = |live| Json.parse(live)

	## Whether an answer's status says the endpoint took what was sent: any 2xx (a 204 has no body).
	succeeded : U16 -> Bool
	succeeded = |status| status >= 200 and status <= 299
}

expect Submitted.entry("{\"state\":\"done\",\"input\":\"name=\",\"json\":false,\"status\":400,\"body\":\"no\",\"emptied\":false}") == Ok({ state: "done", input: "name=", json: Bool.False, status: 400, body: "no", emptied: Bool.False })
expect Submitted.entry("{\"body\":\"\\\"7\\\"\",\"emptied\":true,\"input\":\"title=Tea\",\"json\":false,\"state\":\"done\",\"status\":200}").map_ok(|found| found.emptied) == Ok(Bool.True)
expect Submitted.listed("{\"cleared\":false,\"list\":[{\"body\":\"\",\"emptied\":false,\"id\":3,\"input\":\"{}\",\"json\":true,\"state\":\"pending\",\"status\":0}]}") == Ok({ cleared: Bool.False, list: [{ id: 3, state: "pending", input: "{}", json: Bool.True, status: 0, body: "", emptied: Bool.False }] })
expect Submitted.succeeded(204) and Submitted.succeeded(200) and !Submitted.succeeded(304) and !Submitted.succeeded(0)
