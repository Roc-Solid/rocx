import pf.Browser
import pf.Solid exposing [create_signal!, on_settled!]

## Data kept on the device (D-159): a signal that keeps itself (`Storage.signal!`), so what a page
## knows outlives a reload, a closed tab or a closed app, with no server. In a browser it is kept in
## `localStorage` (the plugin's script: `BrowserStorage.plugin()` in the app's plugins), in an Android
## app in its `SharedPreferences`, in an iOS app in its `NSUserDefaults` (the phone's shell answers
## itself). Each value is kept as its JSON, under the key the app gives it.
## (Files a server keeps are packages/file-storage's.)
##
##     (games!, set_games!) = Storage.signal!("rack.games", [])
##
## It is solid-primitives' `makePersisted` the Roc way: the key and a default instead of a signal and
## options, the value's type its JSON's, the storage the device's own.
##
## What the device keeps is read once the page is on the screen (`on_settled!`): after a browser
## hydrates the server's HTML, which was rendered with the default (the server has no device), so
## the first render matches it; at once on a phone. Until then the signal holds its default, and
## `Storage.loaded!` says when it no longer does.
Storage := [].{

	## A signal kept on the device under `key`, as `create_signal!`'s: `(value!, set!)`. It holds
	## `default` until what the device keeps under `key` is read (`Storage.loaded!`), and keeps holding
	## it when the device keeps nothing there, or something that isn't this type's JSON (an older
	## shape: it is replaced at the next `set!`). Each `set!` keeps the value at once.
	signal! : Str, a => ((() => a), (a => {})) where [a.is_eq : a, a -> Bool, a.Json.Encodable([]), a.Json.Parseable([InvalidJson(Str)])]
	signal! = |key, default| {
		(value!, set_value!) = create_signal!(default)
		on_settled!(
			|| match Storage.read!(key) {
				Ok(kept) => set_value!(kept)
				Err(_) => {}
			},
		)
		set! = |next| {
			set_value!(next)
			_ = Storage.write!(key, next)
			{}
		}
		(value!, set!)
	}

	## Whether the page's kept signals hold what the device keeps: false while the server renders and
	## a browser hydrates, true once the page is on the screen. A page shows a placeholder until then,
	## not its defaults, so nothing flashes by on the way. Ask for it after the page's
	## `Storage.signal!`s, whose reads it follows.
	##
	##     ready! = Storage.loaded!()
	##     {if ready!() <Scores /> else <p class="placeholder"></p>}
	loaded! : () => (() => Bool)
	loaded! = || {
		(ready!, set_ready!) = create_signal!(Bool.False)
		on_settled!(|| set_ready!(Bool.True))
		ready!
	}

	## What the device keeps under `key`, read now: `Err(Missing)` when it keeps nothing there,
	## `Err(BadAnswer(why))` when what it keeps isn't this type's JSON, `Err(Unanswered)` where
	## nothing answers (the server's render; a browser without the plugin's script).
	read! : Str => Try(a, [Missing, Unanswered, BadAnswer(Str)]) where [a.Json.Parseable([InvalidJson(Str)])]
	read! = |key| {
		kept : Try(Str, [Unanswered, BadAnswer(Str)])
		kept = Browser.ask!("storage.get", { key: key })
		match kept {
			Ok(text) =>
				if text.is_empty() {
					Err(Missing)
				} else {
					match Json.parse(text) {
						Ok(value) => Ok(value)
						Err(InvalidJson(why)) => Err(BadAnswer(why))
					}
				}
			Err(Unanswered) => Err(Unanswered)
			Err(BadAnswer(why)) => Err(BadAnswer(why))
		}
	}

	## Keeps `value` under `key` now, as its JSON: `Err(NotKept)` when the device wouldn't (a browser
	## whose storage is off or full: the value lives as long as the page), `Err(Unanswered)` where
	## nothing answers.
	write! : Str, a => Try({}, [NotKept, Unanswered]) where [a.Json.Encodable([])]
	write! = |key, value| {
		kept : Try(Bool, [Unanswered, BadAnswer(Str)])
		kept = Browser.ask!("storage.set", { key: key, value: Json.to_str(value) })
		match kept {
			Ok(done) => if (done) Ok({}) else Err(NotKept)
			Err(BadAnswer(_)) => Err(NotKept)
			Err(Unanswered) => Err(Unanswered)
		}
	}

	## Keeps nothing under `key` any more: `Ok` when nothing was kept there either. A signal made
	## with the key holds what it held until the page is made again.
	remove! : Str => Try({}, [NotKept, Unanswered])
	remove! = |key| {
		gone : Try(Bool, [Unanswered, BadAnswer(Str)])
		gone = Browser.ask!("storage.remove", { key: key })
		match gone {
			Ok(done) => if (done) Ok({}) else Err(NotKept)
			Err(BadAnswer(_)) => Err(NotKept)
			Err(Unanswered) => Err(Unanswered)
		}
	}
}
