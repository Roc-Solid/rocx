import Host
import Server
import Search
import Submitted

## An endpoint that changes something, as a page uses it (`Router.use_action!`): it sends it, and
## says how what was sent went. One value for a form, a button and a list whose rows are each sent.
##
##     adding = use_action!(Api.post_members({}))
##     <form method="post" action={adding.url()}>
##         <input name="email" value={adding.field!("email")} />
##         {match adding.error!() {
##             Ok(problem) => <p role="alert">{Server.explain(problem)}</p>
##             Err(_) => <></>
##         }}
##         <button disabled={adding.pending!()}>Add</button>
##     </form>
##
## Each time it is sent is a submission: a form's, which the runtime sends with `fetch`, or a
## handler's (`send!`). `error!`, `result!`, `input!` and `field!` are the latest one's, which is
## what a form shows. Where several may be on their way at once (two cards dragged quickly), `all!`
## and `refused!` give each on its own, by its id.
##
## Without the runtime (before it loads, or with no JavaScript) the form posts as a form does, and
## the endpoint sends the browser back with a flash (`Server.flash!`): until the runtime sends one,
## the latest submission is that flash, when it is the endpoint's. On the server it is the flash, or
## none. A submission the endpoint answers with its result stays pending until the page's reads
## (`Endpoint.read!`) have been read again, so what the page shows next is the server's, all at once.
##
## Submissions are kept by the endpoint's URL: an endpoint with params in its path has its own for
## each URL. In Solid Router it is `useAction`, `useSubmission` and `useSubmissions` in one (D-264).
Action(arg, result) :: { at : Str, form : List({ name : Str, value : Str }) -> Try(arg, Str), post : arg => {} }.{

	## A submission as it is now: whether it is on its way (`pending`), what it sent, as the endpoint
	## reads it (`input`), and the endpoint's result or refusal; its `id`, unique on the page, keys it
	## (`{...adds.all!().map(|sent| <li key={sent.id}>…)}`), forgets it (`forget!`) and sends it again
	## (`resend!`).
	Sent(arg, result) : { id : U64, pending : Bool, input : Try(arg, [NoInput]), result : Try(result, [NoResult]), error : Try(Server.Problem, [NoError]) }

	## The action of the endpoint at `at`, whose arg a form's fields are read as by `form`, sent by
	## `post`: `Router.use_action!` makes them.
	of : Str, (List({ name : Str, value : Str }) -> Try(arg, Str)), (arg => {}) -> Action(arg, result)
	of = |at, form, post| { at, form, post }

	## The endpoint's URL: what a form's `action` is.
	url : Action(arg, result) -> Str
	url = |action| action.at

	## Sends it, from a handler, without the handler waiting for its answer: each call is a submission
	## of its own, sent once the handler is done (so a handler that waits for the server and runs again
	## sends it once). `Endpoint.send!` is the one that waits, and answers. Called from anywhere but a
	## handler it fails; on the server, no handler runs. A file the page has goes with it: see
	## `Router.use_action!`.
	##
	##     moves = use_action!(Api.post_move({}))
	##     <li on:drop={|| moves.send!({ card: dragged!(), day })}>…</li>
	send! : Action(arg, result), arg => {}
	send! = |action, arg| {
		post! = action.post
		post!(arg)
	}

	## Runs `hook!` as each submission is sent, given what it sends (Solid Router's `onSubmit`): where
	## a page writes what it shows ahead of the server, in an optimistic value
	## (`create_optimistic!`, `create_optimistic_store!`). Answers the action, so it is said where the
	## action is made:
	##
	##     (cards!, set_cards!) = create_optimistic_store!(|| board.read!())
	##     moves = use_action!(Api.post_move({})).on_submit!(|move| set_cards!(|cards| moved(cards, move)))
	##
	## What it writes there is held until that submission is done, and goes with it: another on its way
	## holds its own. It runs whatever sends it: `send!`, `retry!` and `resend!`, and a form the runtime
	## sends, which needs no `on:submit` to show its change at once.
	##
	## It runs as a handler, before the submission is among the action's: `error!`, `all!` and the rest
	## are those before it (so `clear!()` in it forgets the last one's refusal). A form whose fields the
	## endpoint can't read as its arg doesn't call it: the endpoint refuses that one. Call it while a
	## component is made; it goes with the component. Several run in the order they were made, those of
	## other components with the endpoint's action too. On the server nothing is sent, and it does nothing.
	on_submit! : Action(arg, result), (arg => {}) => Action(arg, result) where [arg.Json.Parseable([InvalidJson(Str)])]
	on_submit! = |action, hook!| {
		run! = || {
			match Submitted.entry(Host.event_value!({})) {
				Ok(sent) =>
					match parse_input(action.form, sent.input, sent.json) {
						Ok(arg) => hook!(arg)
						Err(NoInput) => {}
					}
				Err(_) => {}
			}
			""
		}
		Host.on_submit!(Action.url(action), Box.box(run!))
		action
	}

	## Whether any is on its way: sent, and not yet answered (or answered, and the page's reads being
	## read again).
	pending! : Action(arg, result) => Bool
	pending! = |action|
		match listed!(Action.url(action)) {
			Listed(entries) => entries.any(|entry| entry.state == Pending)
			_ => Bool.False
		}

	## What went wrong with the latest, once its answer is in: the endpoint's refusal (`Refused(status, why)`), or
	## none at all (`HttpErr`). `Err(NoError)` before, without one, or after a success (any 2xx).
	error! : Action(arg, result) => Try(Server.Problem, [NoError])
	error! = |action|
		match latest!(action) {
			Done(_, 0, why) => Ok(HttpErr(why))
			Done(_, status, _) if Submitted.succeeded(status) => Err(NoError)
			Done(_, status, why) => Ok(Refused(status, why))
			_ => Err(NoError)
		}

	## The latest's result, once it is in. `Err(NoResult)` before, without one (a success with no
	## body, such as a 204), or after a refusal.
	result! : Action(arg, result) => Try(result, [NoResult]) where [result.Json.Parseable([InvalidJson(Str)])]
	result! = |action|
		match latest!(action) {
			Done(_, status, body) if Submitted.succeeded(status) =>
				match Json.parse(body) {
					Ok(parsed) => Ok(parsed)
					Err(InvalidJson(_)) => Err(NoResult)
				}
			_ => Err(NoResult)
		}

	## What the latest sent, as the endpoint reads it (its arg: a form's fields, as a record, or an
	## action's arg). `Err(NoInput)` with no submission, or fields it doesn't read.
	input! : Action(arg, result) => Try(arg, [NoInput]) where [arg.Json.Parseable([InvalidJson(Str)])]
	input! = |action|
		match what_sent(latest!(action)) {
			Ok(Form(fields)) => parse_input(action.form, fields, Bool.False)
			Ok(Json(json)) => parse_input(action.form, json, Bool.True)
			Err(NoInput) => Err(NoInput)
		}

	## A field of the latest as it was typed (`FormData.get`), to put back in its input after a refusal: "" after a
	## result that emptied its form (D-122: the form starts empty again, as the page a plain post
	## comes back to has it, and as SvelteKit's does; `input!` still says what was sent; a form marked
	## `data-rocx-keep` keeps it: `emptied!`), with no submission, no such field, or for an action's
	## (its arg isn't a form's fields: `input!` reads it).
	field! : Action(arg, result), Str => Str
	field! = |action, name| {
		state = latest!(action)
		took =
			match state {
				Done(_, status, _) => Submitted.succeeded(status)
				_ => Bool.False
			}
		if took and Action.emptied!(action) {
			return ""
		}
		match what_sent(state) {
			Ok(Form(body)) =>
				match Server.form_fields(body).find_first(|field| field.name == name) {
					Ok(found) => found.value
					Err(_) => ""
				}
			Ok(Json(_)) => ""
			Err(NoInput) => ""
		}
	}

	## Forgets the latest (Solid's `clear`), the flash too, from a handler: it leaves the endpoint's
	## submissions, and there is none until the next is sent.
	clear! : Action(arg, result) => {}
	clear! = |action| Host.submission_clear!(Action.url(action))

	## Sends the latest again (Solid's `retry`), from a handler, with what it sent before: pending
	## again, its answer to come. One still on its way isn't sent twice; with none (or the flash: a
	## plain form's, which the runtime never had), nothing.
	##
	##     {if adding.error!().is_ok() { <button on:click={|| adding.retry!()}>Try again</button> }}
	retry! : Action(arg, result) => {}
	retry! = |action| Host.submission_retry!(Action.url(action), 0)

	## Each submission, oldest first, as it is now: those on their way, and those answered, until
	## forgotten. A computation that reads them runs again when one changes. Without the runtime, the
	## flash of a plain form's post, when it is the endpoint's (its id 0); on the server, that flash,
	## or none.
	all! : Action(arg, result) => List(Sent(arg, result))
		where [arg.Json.Parseable([InvalidJson(Str)]), result.Json.Parseable([InvalidJson(Str)])]
	all! = |action|
		match listed!(Action.url(action)) {
			Listed(entries) => entries.map(|entry| sent_of(entry.id, entry.state == Pending, parse_input(action.form, entry.input, entry.json), entry.status, entry.body))
			Flashed(flash) => [sent_of(0, Bool.False, parse_input(action.form, form_body(flash.fields), Bool.False), flash.status, flash.body)]
			Unlisted => []
		}

	## Those refused, or never answered, oldest first: why, what was sent, and the id `forget!` takes.
	##
	##     {...moves.refused!().map(|each|
	##         <p key={each.id} role="alert">{Server.explain(each.why)}</p>
	##     )}
	refused! : Action(arg, result) => List({ id : U64, input : Try(arg, [NoInput]), why : Server.Problem })
		where [arg.Json.Parseable([InvalidJson(Str)])]
	refused! = |action| {
		refusal = |id, input, status, body| if (Submitted.succeeded(status)) Err(Took) else Ok({ id, input, why: problem_of(status, body) })
		match listed!(Action.url(action)) {
			Listed(entries) => entries.keep_if(|entry| entry.state == Done).keep_oks(|entry| refusal(entry.id, parse_input(action.form, entry.input, entry.json), entry.status, entry.body))
			Flashed(flash) => [refusal(0, parse_input(action.form, form_body(flash.fields), Bool.False), flash.status, flash.body)].keep_oks(|each| each)
			Unlisted => []
		}
	}

	## What those on their way sent, oldest first, as the endpoint reads it: what an optimistic value
	## derived from them applies to the server's. None on the server. The guesses can be written
	## instead as each is sent (`on_submit!`), as Solid 2.0 writes them: `create_optimistic_store!`,
	## each its own, or `create_optimistic!` for one value.
	pending_inputs! : Action(arg, result) => List(arg) where [arg.Json.Parseable([InvalidJson(Str)])]
	pending_inputs! = |action|
		match listed!(Action.url(action)) {
			Listed(entries) => entries.keep_if(|entry| entry.state == Pending).keep_oks(|entry| parse_input(action.form, entry.input, entry.json))
			_ => []
		}

	## Forgets one, by its id, from a handler: it leaves the list. Its answer, should it come later, is
	## dropped. Id 0, the flash, forgets the latest too (`clear!`).
	forget! : Action(arg, result), U64 => {}
	forget! = |action, id| {
		at = Action.url(action)
		if (id == 0) Host.submission_clear!(at) else Host.submission_drop!(at, id)
	}

	## Forgets every one refused (`refused!`), from a handler: a page's "Dismiss".
	forget_refused! : Action(arg, result) => {}
	forget_refused! = |action| {
		at = Action.url(action)
		match listed!(at) {
			Listed(entries) =>
				for entry in entries {
					if entry.state == Done and !Submitted.succeeded(entry.status) {
						Host.submission_drop!(at, entry.id)
					}
				}
			Flashed(flash) => if (Submitted.succeeded(flash.status)) {} else Host.submission_clear!(at)
			Unlisted => {}
		}
	}

	## Sends one again, by its id, from a handler, with what it sent before: pending again, its answer
	## to come. One still on its way, or forgotten, isn't sent.
	resend! : Action(arg, result), U64 => {}
	resend! = |action, id| Host.submission_retry!(Action.url(action), id)

	## Where its form is with the latest: `Unsent` when no form sent it (none was sent, or a handler
	## did, with `send!`), `Sending`, or `Answered`. A page's record of a form's fields (packages/forms'
	## `LiveForm`) follows only its form's submissions: one a handler sends after checking it there and
	## starting it afresh isn't its form sent again (D-249).
	form! : Action(arg, result) => [Unsent, Sending, Answered]
	form! = |action|
		match latest!(action) {
			Pending(Form(_)) => Sending
			Done(Form(_), _, _) => Answered
			_ => Unsent
		}

	## Whether its form was emptied once the endpoint accepted it (D-122): its inputs show what the
	## page wrote in them again. The form the runtime sent succeeded (a result, or a redirect), is
	## still on the screen, and neither it nor what is around it says `data-rocx-keep`; or a plain
	## post succeeded, and the page came back with the form as it writes it. `Bool.False` while it is
	## on its way, after a refusal, with no submission, and for a form that keeps what was typed. What
	## a page keeps of the form's fields follows it: packages/forms' `LiveForm` starts afresh then.
	emptied! : Action(arg, result) => Bool
	emptied! = |action| was_emptied!(Action.url(action))
}

## The latest submission, as the runtime has it, or, when it has none, the flash, if it is the
## endpoint's: what was sent (a form's body, or an action's arg as JSON), and its answer's status
## and body.
latest! : Action(arg, result) => [Idle, Pending([Form(Str), Json(Str)]), Done([Form(Str), Json(Str)], U16, Str)]
latest! = |action| {
	url = Action.url(action)
	match Submitted.found!(url, Host.submission!(url)) {
		Flashed(flash) => Done(Form(form_body(flash.fields)), flash.status, flash.body)
		Live(live) =>
			match Submitted.entry(live) {
				Ok(found) => {
					sent = if (found.json) Json(found.input) else Form(found.input)
					match found.state {
						Pending => Pending(sent)
						Done => Done(sent, found.status, found.body)
						Cleared => Idle
					}
				}
				Err(_) => Idle
			}
		Neither => Idle
	}
}

## Whether the latest submission to the endpoint at `url` emptied its form (`emptied!`): the
## runtime's says so; a plain post's flash, when it is the endpoint's and succeeded.
was_emptied! : Str => Bool
was_emptied! = |url|
	match Submitted.found!(url, Host.submission!(url)) {
		Flashed(flash) => Submitted.succeeded(flash.status)
		Live(live) =>
			match Submitted.entry(live) {
				Ok(found) => found.state == Done and found.emptied
				Err(_) => Bool.False
			}
		Neither => Bool.False
	}

## What a submission sent.
what_sent : [Idle, Pending([Form(Str), Json(Str)]), Done([Form(Str), Json(Str)], U16, Str)] -> Try([Form(Str), Json(Str)], [NoInput])
what_sent = |latest|
	match latest {
		Pending(sent) => Ok(sent)
		Done(sent, _, _) => Ok(sent)
		Idle => Err(NoInput)
	}

## A form's fields as its body again (`name=Ada%20L`), as the runtime keeps one.
form_body : List({ name : Str, value : Str }) -> Str
form_body = |fields| Search.text(fields)

## The arg a submission's input is, as its endpoint reads it: a form's body (`name=Ada`), read by
## `form`, the endpoint's reader (its arg's types: a number from its text, a box left unticked
## `Bool.False`); or, `json`, an action's arg as JSON. `Err(NoInput)` when it isn't one.
parse_input : (List({ name : Str, value : Str }) -> Try(arg, Str)), Str, Bool -> Try(arg, [NoInput]) where [arg.Json.Parseable([InvalidJson(Str)])]
parse_input = |form, input, json|
	if json {
		match Json.parse(input) {
			Ok(parsed) => Ok(parsed)
			Err(InvalidJson(_)) => Err(NoInput)
		}
	} else {
		match form(Server.form_fields(input)) {
			Ok(parsed) => Ok(parsed)
			Err(_) => Err(NoInput)
		}
	}

## A submission as the runtime has it: its result once it is answered with one (a 2xx: none for a
## 204's empty body), its refusal otherwise (`HttpErr` with no answer at all).
sent_of : U64, Bool, Try(arg, [NoInput]), U16, Str -> { id : U64, pending : Bool, input : Try(arg, [NoInput]), result : Try(result, [NoResult]), error : Try(Server.Problem, [NoError]) }
	where [result.Json.Parseable([InvalidJson(Str)])]
sent_of = |id, pending, input, status, body| {
	result =
		if pending or !Submitted.succeeded(status) {
			Err(NoResult)
		} else {
			match Json.parse(body) {
				Ok(parsed) => Ok(parsed)
				Err(InvalidJson(_)) => Err(NoResult)
			}
		}
	error =
		if pending or Submitted.succeeded(status) {
			Err(NoError)
		} else {
			Ok(problem_of(status, body))
		}
	{ id, pending, input, result, error }
}

## Why an answer that isn't a success failed: the endpoint's refusal, or no answer at all.
problem_of : U16, Str -> Server.Problem
problem_of = |status, body| if (status == 0) HttpErr(body) else Refused(status, body)

## The runtime's submissions to the URL; or, with none (and none forgotten), the flash, if it is the
## endpoint's.
listed! : Str => [Listed(List(Submitted.Listed)), Flashed(Server.Flash), Unlisted]
listed! = |url|
	match Submitted.found!(url, Host.submissions!(url)) {
		Flashed(flash) => Flashed(flash)
		Live(live) =>
			match Submitted.listed(live) {
				Ok(found) => Listed(found.list)
				Err(_) => Unlisted
			}
		Neither => Unlisted
	}

# Any 2xx is a success: a 204 is no refusal, and has no result.
expect {
	empty : { id : U64, pending : Bool, input : Try({}, [NoInput]), result : Try({}, [NoResult]), error : Try(Server.Problem, [NoError]) }
	empty = sent_of(1, Bool.False, Err(NoInput), 204, "")
	empty.error == Err(NoError) and empty.result == Err(NoResult)
}
expect {
	created : { id : U64, pending : Bool, input : Try({}, [NoInput]), result : Try({}, [NoResult]), error : Try(Server.Problem, [NoError]) }
	created = sent_of(1, Bool.False, Err(NoInput), 201, "{}")
	created.result == Ok({}) and created.error == Err(NoError)
}
expect {
	refused : { id : U64, pending : Bool, input : Try({}, [NoInput]), result : Try({}, [NoResult]), error : Try(Server.Problem, [NoError]) }
	refused = sent_of(1, Bool.False, Err(NoInput), 409, "taken")
	refused.error == Ok(Refused(409, "taken"))
}
expect Server.form_fields(form_body([{ name: "name", value: "Ada L" }, { name: "plan", value: "a&b" }])) == [{ name: "name", value: "Ada L" }, { name: "plan", value: "a&b" }]
