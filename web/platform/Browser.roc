import Host

## The page's own JavaScript, from a handler, for what the platform has no module for: a vibration,
## the clipboard, an analytics event (a sound file is packages/device's `Audio.play!`, a call of its
## plugin's effect `audio.play`). `Browser.call!("vibrate",
## { ms: 50 })` calls the function the page gave the runtime as `vibrate`, with the argument as JSON,
## parsed, as Elm's ports do:
##
##     Engine.load(wasm, { effects: { vibrate: ({ ms }) => navigator.vibrate(ms) } })
##
## (or `window.rocxEffects = { vibrate… }`, for a page start.js wakes up). A plugin's script
## (`Plugin.scripts`, which every page loads before start.js) registers its effects on
## `window.rocxEffects` too, named with the plugin's name first (`audio.play`). Every effect is given
## a second argument, `{ under }`: `under(url)` is a URL that begins with `/` under the site's base,
## as the runtime asks for an endpoint's. A call runs once the handler is done, after the page is
## patched with what it wrote, so the function sees the page as the handler left it; a handler that
## waits for the server, and runs again, calls it once. It answers nothing. Only a handler calls:
## while computing (a hole, a memo, a component's body), and on the server, it fails. Names beginning
## with `rocx:` are the runtime's own (`rocx:focus` is `Browser.focus!`).
##
## `Browser.ask!` is the call that answers (D-159): the page's function runs at once, where it is
## asked, and what it returns comes back as a value. A page registers it on `window.rocxAsks` (or
## `Engine.load(wasm, { asks })`): `window.rocxAsks = { "storage.get": ({ key }) => …stored value… }`.
## On a phone the shell answers it (Android's `Calls.answer`, iOS's shell), by the same name and
## JSON. packages/device keeps signals on the device with it.
Browser := [].{

	## Calls the page's function `name` with `arg`, as JSON, once the handler is done. It fails
	## outside a handler, on the server, and for an argument JSON can't write.
	call! : Str, arg => {} where [arg.Json.Encodable(e)]
	call! = |name, arg|
		match Json.to_str_try(arg) {
			Ok(json) => Host.browser_call!(name, json)
			Err(_) => Host.fail!("Browser.call!(\"${name}\"): its argument holds a number JSON can't write (an F64 that is NaN or an infinity)")
		}

	## Moves the keyboard's focus to the element whose `id` this is, once the handler is done and the
	## page is patched, so a field the handler's writes show is there by then; nothing if there is
	## none. From a handler, or an effect's apply: `on_settled!(|| Browser.focus!("card-title"))`
	## focuses a field as its part shows. While computing, and on the server, it fails, as
	## `Browser.call!` does.
	focus! : Str => {}
	focus! = |id| Host.browser_call!("rocx:focus", Json.to_str(id))

	## Asks the page's function `name` (on a phone, the shell's answer by that name), given `arg` as
	## JSON, at once, and reads what it returned as JSON: a value kept in `localStorage`, a setting
	## the system has. Anywhere: a handler, an effect's apply, a component's body, a memo; nothing
	## tracks it, so a computation that asks runs again only when a signal it read changes.
	## `Err(Unanswered)` when nothing answers `name` (no function by that name, or one that returned
	## nothing), and always on the server, whose render has no page; `Err(BadAnswer(why))` when the
	## answer isn't the type asked for. It fails for an argument JSON can't write.
	##
	##     stored : Try(Str, _)
	##     stored = Browser.ask!("storage.get", { key: "theme" })
	##
	## Reading what the device keeps while a page hydrates would make the browser's first render
	## differ from the server's, so ask after it, in an effect's apply (`on_settled!`), as
	## packages/device does.
	ask! : Str, arg => Try(answer, [Unanswered, BadAnswer(Str)]) where [arg.Json.Encodable(e), answer.Json.Parseable([InvalidJson(Str)])]
	ask! = |name, arg|
		match Json.to_str_try(arg) {
			Ok(json) => {
				answer = Host.browser_ask!(name, json)
				if answer.is_empty() {
					Err(Unanswered)
				} else {
					match Json.parse(answer) {
						Ok(value) => Ok(value)
						Err(InvalidJson(why)) => Err(BadAnswer(why))
					}
				}
			}
			Err(_) => {
				Host.fail!("Browser.ask!(\"${name}\"): its argument holds a number JSON can't write (an F64 that is NaN or an infinity)")
				crash "unreachable: fail! doesn't return"
			}
		}

	## The languages the person prefers, most wanted first, as BCP 47 tags (`["pl-PL", "en"]`): the
	## browser's (`navigator.languages`), a phone's system's (D-164). An app with no server (a static
	## copy, a phone app) picks its language by them, as a server reads `Accept-Language`
	## (packages/intl's `Locale.best`). None in the server's render, which reads the request's
	## instead; like any question for the device, ask once the page is drawn (`on_settled!`), so
	## hydration finds what the server wrote.
	languages! : () => List(Str)
	languages! = || Browser.ask!("rocx:languages", {}) ?? []
}
