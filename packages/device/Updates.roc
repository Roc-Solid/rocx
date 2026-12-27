import pf.Browser
import pf.Solid exposing [create_effect!, create_signal!, on_settled!, set_interval!]

## An app's updates over the air (D-268), as its pages see them. A phone's app built with
## `rocx build --android --updates …` looks for a newer version of itself, and has it ready for the
## next time it starts; a page can say so, and start it now.
##
##     ready! = Updates.ready!()
##     {if (ready!()) <button on:click={|| Updates.restart!()}>Restart to update</button> else <></>}
##
## An update can't bring what the phone's half of the app lacks: then `needs_install!()` says that the
## person installs the newer app, from where they got this one.
##
## In a browser there is nothing to update (a page is as new as its load): `ready!()` and `needs_install!()`
## stay false, `version!()` stays "", and the two calls do nothing (the plugin's script, `Updater.plugin()`, answers).
Updates := [].{

	## Whether a newer version waits for the app to start again: false while the server renders, true
	## from when the phone has one. Ask for it in a component of the page (a phone draws
	## the pages without the root layout's document).
	ready! : () => (() => Bool)
	ready! = || once!(Ready)

	## Whether a newer version is there that no update brings, since it needs more of the phone than this
	## app has (D-275): the person installs it. True from when the phone has found that out, soon after a start
	## with a network; false on an app built before rocx had this.
	needs_install! : () => (() => Bool)
	needs_install! = || once!(Install)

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
	## the screen after a while; one that stays open can ask now and then (`set_interval!`), and a page that failed because the app is older than its server
	## (an `<Errored>`'s fallback) can ask at once.
	check! : () => {}
	check! = || Browser.call!("updates.check", {})
}

## What the phone says of the app's updates: it takes none, there is none yet, one waits for the app to
## start again, or there is one that needs the app installed again.
State : [None, Waiting, Ready, Install]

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
		"install" => Install
		_ => None
	}

## False until the phone says `news`, then true. The phone is asked every five seconds until it does (it
## answers at once, from memory), and never again where there is nothing to update, as in a browser: a
## stream the phone could speak on would put the engine's part for streams in every such page.
once! : State => (() => Bool)
once! = |news| {
	(came!, set_came!) = create_signal!(Bool.False)
	look! = || if (state!() == news) set_came!(Bool.True)
	create_effect!(
		came!,
		|come| if !come and state!() != None {
			look!()
			_ = set_interval!(5_000, look!)
		},
	)
	came!
}

expect ["none", "waiting", "ready", "install", ""].map(state_of) == [None, Waiting, Ready, Install, None]
