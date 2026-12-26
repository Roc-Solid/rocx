import pf.Browser
import pf.Endpoint
import pf.Events
import pf.Solid exposing [create_signal!, on_settled!]

## An app's updates over the air (D-268), as its pages see them. A phone's app built with
## `rocx build --android --updates …` looks for a newer version of itself, and has it ready for the
## next time it starts; a page can say so, and start it now.
##
##     ready! = Updates.ready!()
##     {if (ready!()) <button on:click={|| Updates.restart!()}>Restart to update</button> else <></>}
##
## In a browser there is nothing to update (a page is as new as its load): `ready!()` stays false,
## `version!()` stays "", and the two calls do nothing (the plugin's script, `Updater.plugin()`, answers).
Updates := [].{

	## Whether a newer version waits for the app to start again: false while the server renders, true
	## from when the phone has one. Ask for it in a component of the page (a phone draws
	## the pages without the root layout's document).
	ready! : () => (() => Bool)
	ready! = || {
		(value!, set_value!) = create_signal!(Bool.False)
		on_settled!(
			|| match state!() {
				None => {}
				Waiting => came.listen!(
					|heard| match heard {
						Event(_) => set_value!(Bool.True)
						Ended => {}
						Failed(_) => {}
					},
				)
				Ready => set_value!(Bool.True)
			},
		)
		value!
	}

	## The version that runs, as `version` in `mobile.properties` said when it was built: the update's
	## once one started, the installed app's until then. "" while the server renders, in a browser and
	## under `rocx dev`.
	version! : () => (() => Str)
	version! = || {
		(value!, set_value!) = create_signal!("")
		on_settled!(
			|| {
				said : Try(Str, [Unanswered, BadAnswer(Str)])
				said = Browser.ask!("updates.version", {})
				set_value!(said ?? "")
			},
		)
		value!
	}

	## Ends the app and opens it again, at its first page, with the version that waits. What the page
	## held and didn't keep (`Storage`, the server) is gone, so let the person choose when.
	restart! : () => {}
	restart! = || Browser.call!("updates.restart", {})

	## Looks for a newer version now. The app looks by itself as it starts, and when it comes back to
	## the screen after a while; a page that failed because the app is older than its server
	## (an `<Errored>`'s fallback) can ask at once.
	check! : () => {}
	check! = || Browser.call!("updates.check", {})
}

## What the phone says of the app's updates: it takes none, none waits yet, or one does.
State : [None, Waiting, Ready]

state! : () => State
state! = || {
	said : Try(Str, [Unanswered, BadAnswer(Str)])
	said = Browser.ask!("updates.state", {})
	state_of(said ?? "")
}

state_of : Str -> State
state_of = |said|
	match said {
		"ready" => Ready
		"waiting" => Waiting
		_ => None
	}

## The phone's own stream, which it answers itself, asking no server: an event when an update is ready.
came : Endpoint({}, {}, Events(Str))
came = Endpoint.remote(Get, "/rocx/phone/updates")

expect state_of("ready") == Ready and state_of("waiting") == Waiting and state_of("none") == None
