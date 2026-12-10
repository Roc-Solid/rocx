import pf.Time
import pf.WebSocket
import tools.JsonValue
import crypto.Base64

## A tab of Chromium's headless shell (`Chrome.open!`), on a socket of its own: any method of the
## DevTools protocol (`call!`), and what a test or a renderer does with a page, each through the
## browser's own input pipeline where a person's hands would be: going to a URL, running JavaScript
## in the page, waiting for it to say something is true, clicking, typing, keys, its size, and
## photographs of it. Events the browser sends meanwhile wait on the socket; `console!` takes those
## that say the page threw or logged something. Each call fails when nothing answers it in a minute,
## or in the time `with_timeout` gives: a page that stopped answering (a script that never ends).
Tab := { socket : WebSocket, limit : U64 }.{

	## What a page said on its console (`console!`): what it threw (the browser's own words, its stack
	## after them), or what it logged, at a level, its arguments' text joined by spaces.
	Said : [Threw(Str), Logged(Tab.Level, Str)]

	## A console message's level: `console.error` (and a failed `console.assert`), `console.warn`,
	## `console.info`, `console.debug`, and `console.log` with the rest (`table`, `dir`, `trace`…).
	Level : [Error, Warning, Info, Log, Debug]

	## The tab on this socket (`ws://…/devtools/page/<id>`): what `Chrome.open!` gives. Its calls
	## wait a minute for an answer.
	at : WebSocket -> Tab
	at = |socket| { socket: socket, limit: 60_000 }

	## The same tab, its calls failing when nothing answers them in `ms` milliseconds (a minute
	## until this is set), and saying the page stopped answering: one whose script never ends fails
	## what is asked of it then. `goto!` and `wait!` keep to their own `ms` as well, their last look
	## given a second to be answered.
	with_timeout : Tab, U64 -> Tab
	with_timeout = |tab, ms| { socket: tab.socket, limit: U64.max(ms, 1) }

	## A method of the DevTools protocol (`Page.navigate`) with its params, and its result; `Failed`
	## with the method's name and the browser's message when it failed, or saying the page stopped
	## answering when nothing answered in time.
	call! : Tab, Str, JsonValue => Try(JsonValue, [Failed(Str)])
	call! = |tab, method, params| answered(called!(tab, method, params, tab.limit), tab.limit)

	## Runs `source` in every document the tab loads from now on, before the document's own scripts.
	before_each_document! : Tab, Str => Try({}, [Failed(Str)])
	before_each_document! = |tab, source| {
		_ = call!(tab, "Page.enable", Object([]))?
		_ = call!(tab, "Page.addScriptToEvaluateOnNewDocument", Object([{ name: "source", value: String(source) }]))?
		Ok({})
	}

	## Goes to `url`, and waits (up to `ms`) until its document has loaded (`readyState` complete).
	## `Failed` when the browser couldn't load it (nothing listens there), or saying the page stopped
	## answering when it didn't answer in `ms`.
	goto! : Tab, Str, U64 => Try({}, [Failed(Str)])
	goto! = |tab, url, ms| {
		started = Time.now_ms!()
		for method in ["Runtime.enable", "Page.enable"] {
			_ = answered(called!(tab, method, Object([]), left!(started, ms, tab.limit)), U64.min(ms, tab.limit))?
		}
		went = answered(called!(tab, "Page.navigate", Object([{ name: "url", value: String(url) }]), left!(started, ms, tab.limit)), U64.min(ms, tab.limit))?
		match went.get("errorText") {
			Ok(String(why)) if !why.is_empty() => Err(Failed("${url}: ${why}"))
			_ => waited!(tab, "document.readyState === 'complete'", started, ms)
		}
	}

	## The value of the JavaScript `expression` in the page (awaited when it is a promise), as JSON
	## (`Null` for `undefined`); `Failed` with what it threw.
	eval! : Tab, Str => Try(JsonValue, [Failed(Str)])
	eval! = |tab, expression| answered(evaluated!(tab, expression, tab.limit), tab.limit)

	## Waits until the JavaScript `expression` is true in the page, looking every 25 ms, up to `ms`
	## (a look begun near its end is given a second to be answered: `allowance`).
	wait! : Tab, Str, U64 => Try({}, [Failed(Str)])
	wait! = |tab, expression, ms| waited!(tab, expression, Time.now_ms!(), ms)

	## A real click in the middle of the element `selector` (CSS) finds, scrolled into view at once
	## first, through the browser's input pipeline.
	click! : Tab, Str => Try({}, [Failed(Str)])
	click! = |tab, selector| {
		point = center!(tab, selector)?
		click_at!(tab, point.x, point.y)
	}

	## A real click at a point of the page (CSS pixels from the viewport's top left).
	click_at! : Tab, F64, F64 => Try({}, [Failed(Str)])
	click_at! = |tab, x, y| {
		for kind in ["mousePressed", "mouseReleased"] {
			_ = call!(tab, "Input.dispatchMouseEvent", Object([{ name: "type", value: String(kind) }, { name: "x", value: number(x) }, { name: "y", value: number(y) }, { name: "button", value: String("left") }, { name: "clickCount", value: Number("1") }]))?
		}
		Ok({})
	}

	## Typing, as a keyboard does: the element `selector` finds focused, then `text` inserted where
	## the caret is (an `input` event).
	type! : Tab, Str, Str => Try({}, [Failed(Str)])
	type! = |tab, selector, text| {
		_ = eval!(tab, "document.querySelector(${JsonValue.to_str(String(selector))}).focus()")?
		_ = call!(tab, "Input.insertText", Object([{ name: "text", value: String(text) }]))?
		Ok({})
	}

	## A key pressed and released, by its `key` as the browser names it (`Enter`, `Escape`, `Tab`,
	## `Backspace`, `Delete`, `Home`, `End`, `ArrowUp`…, `" "` for the space bar, or a letter or a
	## digit). Enter, Space, a letter and a digit carry their text, as a keyboard's do: Enter submits a
	## form, and a letter types itself in the focused field, its `code` a keyboard's (`KeyA`, `Digit1`).
	press! : Tab, Str => Try({}, [Failed(Str)])
	press! = |tab, key| {
		{ code, virtual, text } = key_of(key)
		down = [{ name: "type", value: String(if (text.is_empty()) "rawKeyDown" else "keyDown") }, { name: "key", value: String(key) }, { name: "code", value: String(code) }, { name: "windowsVirtualKeyCode", value: JsonValue.uint(virtual) }]
		_ = call!(tab, "Input.dispatchKeyEvent", Object(if (text.is_empty()) down else down.append({ name: "text", value: String(text) })))?
		_ = call!(tab, "Input.dispatchKeyEvent", Object([{ name: "type", value: String("keyUp") }, { name: "key", value: String(key) }, { name: "code", value: String(code) }, { name: "windowsVirtualKeyCode", value: JsonValue.uint(virtual) }]))?
		Ok({})
	}

	## The page laid out `width` by `height` CSS pixels, each `scale` device pixels wide (2 for a
	## photograph twice as sharp), as a desktop browser (not a phone's).
	viewport! : Tab, { width : U64, height : U64, scale : F64 } => Try({}, [Failed(Str)])
	viewport! = |tab, { width, height, scale }| {
		_ = call!(tab, "Emulation.setDeviceMetricsOverride", Object([{ name: "width", value: JsonValue.uint(width) }, { name: "height", value: JsonValue.uint(height) }, { name: "deviceScaleFactor", value: number(scale) }, { name: "mobile", value: Boolean(Bool.False) }]))?
		Ok({})
	}

	## A PNG of the viewport, or of `Clip` (a box of the page in CSS pixels, from the document's top
	## left, even past the viewport), at the device's scale.
	screenshot! : Tab, [Viewport, Clip({ x : F64, y : F64, width : F64, height : F64 })] => Try(List(U8), [Failed(Str)])
	screenshot! = |tab, area| {
		params = match area {
			Viewport => [{ name: "format", value: String("png") }]
			Clip({ x, y, width, height }) => [{ name: "format", value: String("png") }, { name: "captureBeyondViewport", value: Boolean(Bool.True) }, { name: "clip", value: Object([{ name: "x", value: number(x) }, { name: "y", value: number(y) }, { name: "width", value: number(width) }, { name: "height", value: number(height) }, { name: "scale", value: Number("1") }]) }]
		}
		# The answer is the PNG in Base64 (megabytes, for a large page): read from where it starts, not
		# parsed as a whole.
		text = answered(asked!(tab, "Page.captureScreenshot", Object(params), tab.limit), tab.limit)?
		match text.split_first("\"data\":\"") {
			Ok({ after, .. }) =>
				match after.split_first("\"") {
					Ok({ before: data, .. }) => Base64.decode(data).map_err(|InvalidBase64| Failed("Page.captureScreenshot: its data isn't Base64"))
					Err(NotFound) => Err(Failed("Page.captureScreenshot: its data didn't end"))
				}
			Err(NotFound) => Err(Failed("Page.captureScreenshot: ${failure(text)}"))
		}
	}

	## What the page threw and logged since this was last asked, oldest first. Other events waiting
	## on the socket are passed over.
	console! : Tab => List(Tab.Said)
	console! = |tab| {
		var $said = []
		var $more = Bool.True
		while $more {
			match WebSocket.receive!(tab.socket, 0) {
				Ok(text) =>
					match JsonValue.parse(text) {
						Ok(event) =>
							match said_of(event) {
								Ok(said) => {
									$said = $said.append(said)
								}
								Err(NotSaid) => {}
							}
						Err(_) => {}
					}
				Err(_) => {
					$more = Bool.False
				}
			}
		}
		$said
	}

	## Closes the tab, and its socket.
	close! : Tab => {}
	close! = |tab| {
		_ = call!(tab, "Page.close", Object([]))
		WebSocket.close!(tab.socket)
	}
}

## The answer's text, or why there is none: `NoAnswer` when nothing answered in `ms`. An answer that
## comes later waits on the socket with the events, and `console!` passes over it.
asked! : Tab, Str, JsonValue, U64 => Try(Str, [Failed(Str), NoAnswer])
asked! = |tab, method, params, ms| {
	request = JsonValue.to_str(Object([{ name: "method", value: String(method) }, { name: "params", value: params }]))
	match WebSocket.request!(tab.socket, request, ms) {
		Ok(text) => Ok(text)
		Err(Timeout) => Err(NoAnswer)
		Err(Closed(why)) => Err(Failed("${method}: the tab's socket closed (${why})"))
		Err(NotAnObject) => Err(Failed("${method}: the request isn't a JSON object"))
	}
}

## `wait!`, for a wait that started at `started`: a `goto!`'s, which went to the page first.
waited! : Tab, Str, U64, U64 => Try({}, [Failed(Str)])
waited! = |tab, expression, started, ms| {
	var $done = Bool.False
	while !$done {
		if answered(evaluated!(tab, "Boolean(${expression})", left!(started, ms, tab.limit)), U64.min(ms, tab.limit))? == Boolean(Bool.True) {
			$done = Bool.True
		} else if Time.now_ms!() - started >= ms {
			return Err(Failed("timed out after ${ms.to_str()} ms waiting for ${expression}"))
		} else {
			Time.sleep!(25)
		}
	}
	Ok({})
}

## A method's result, answered in `ms`.
called! : Tab, Str, JsonValue, U64 => Try(JsonValue, [Failed(Str), NoAnswer])
called! = |tab, method, params, ms| {
	text = asked!(tab, method, params, ms)?
	match JsonValue.parse(text) {
		Ok(answer) =>
			match answer.get("error") {
				Ok(_) => Err(Failed("${method}: ${failure(text)}"))
				Err(Missing) => Ok(answer.get("result") ?? Object([]))
			}
		Err(InvalidJson(why)) => Err(Failed("${method}: an answer that isn't JSON (${why})"))
	}
}

## The JavaScript `expression`'s value in the page, answered in `ms`.
evaluated! : Tab, Str, U64 => Try(JsonValue, [Failed(Str), NoAnswer])
evaluated! = |tab, expression, ms| {
	evaluated = called!(tab, "Runtime.evaluate", Object([{ name: "expression", value: String(expression) }, { name: "awaitPromise", value: Boolean(Bool.True) }, { name: "returnByValue", value: Boolean(Bool.True) }]), ms)?
	match evaluated.get("exceptionDetails") {
		Ok(details) => Err(Failed(thrown(details)))
		Err(Missing) => Ok(field(evaluated, ["result", "value"]) ?? Null)
	}
}

## What a call came to, `NoAnswer` said in words: nothing answered in `ms`.
answered : Try(a, [Failed(Str), NoAnswer]), U64 -> Try(a, [Failed(Str)])
answered = |got, ms|
	match got {
		Ok(value) => Ok(value)
		Err(NoAnswer) => Err(Failed("the page stopped answering: nothing in ${span(ms)}"))
		Err(Failed(why)) => Err(Failed(why))
	}

## How long a call started at `started` within `ms` may wait for its answer (`allowance`).
left! : U64, U64, U64 => U64
left! = |started, ms, limit| allowance(Time.now_ms!() - started, ms, limit)

## How long a call may wait for its answer, `spent` into a wait of `ms`: what is left of `ms`, at
## most `limit`, and at least a second (or `limit`, when that is less). A wait's last look, sent with
## only a few milliseconds left of it, would otherwise find a busy machine's page "stopped
## answering" though it answers; given a second, it answers, and the wait then says it timed out.
allowance : U64, U64, U64 -> U64
allowance = |spent, ms, limit| {
	left = if (spent >= ms) 0 else ms - spent
	U64.max(U64.min(left, limit), U64.min(limit, 1_000))
}

## A time in milliseconds as a person reads it: `10 s`, `1500 ms`.
span : U64 -> Str
span = |ms| if (ms % 1000 == 0) "${(ms // 1000).to_str()} s" else "${ms.to_str()} ms"

## The middle of the element `selector` finds, scrolled into view at once (even on a page that
## scrolls smoothly): where a real pointer would press it.
center! : Tab, Str => Try({ x : F64, y : F64 }, [Failed(Str)])
center! = |tab, selector| {
	found = Tab.eval!(tab, "(() => { const element = document.querySelector(${JsonValue.to_str(String(selector))}); if (!element) return null; element.scrollIntoView({ block: \"center\", behavior: \"instant\" }); const r = element.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()")?
	match (found.get("x"), found.get("y")) {
		(Ok(Number(x)), Ok(Number(y))) => Ok({ x: F64.from_str(x) ?? 0, y: F64.from_str(y) ?? 0 })
		_ => Err(Failed("nothing matches ${selector}"))
	}
}

## A number as JSON (0 for what JSON can't write: NaN, an infinity).
number : F64 -> JsonValue
number = |value| if (value.is_finite()) Number(value.to_str()) else Number("0")

## The value at a path of fields (`["result", "value"]`); `Missing` when one isn't there.
field : JsonValue, List(Str) -> Try(JsonValue, [Missing])
field = |value, path|
	match path {
		[] => Ok(value)
		[first, .. as rest] =>
			match value.get(first) {
				Ok(inner) => field(inner, rest)
				Err(Missing) => Err(Missing)
			}
	}

## What a failed answer's `error` says (its message), or the answer itself when it has none.
failure : Str -> Str
failure = |text|
	match JsonValue.parse(text) {
		Ok(answer) if !text_of(field(answer, ["error"]) ?? Null, "message").is_empty() => text_of(field(answer, ["error"]) ?? Null, "message")
		_ => "an answer with no result: ${text}"
	}

## What an event of the protocol's says the page said: an exception thrown (`Runtime.exceptionThrown`)
## or a call of the console's (`Runtime.consoleAPICalled`), its arguments' text joined by spaces;
## `NotSaid` for any other event.
said_of : JsonValue -> Try(Tab.Said, [NotSaid])
said_of = |event|
	match event.get("method") {
		Ok(String("Runtime.exceptionThrown")) => Ok(Threw(thrown(field(event, ["params", "exceptionDetails"]) ?? Null)))
		Ok(String("Runtime.consoleAPICalled")) => {
			args =
				match field(event, ["params", "args"]) {
					Ok(Array(given)) => given
					_ => []
				}
			Ok(Logged(level_of(text_of(field(event, ["params"]) ?? Null, "type")), Str.join_with(args.map(arg_text), " ")))
		}
		_ => Err(NotSaid)
	}

## A console call's type, as the protocol names it, as a `Level`.
level_of : Str -> Tab.Level
level_of = |kind|
	match kind {
		"error" => Error
		"assert" => Error
		"warning" => Warning
		"info" => Info
		"debug" => Debug
		_ => Log
	}

## A console call's argument as the console shows it: a string as it is, a number, a truth or null
## as JSON writes it, anything else by its description (`HTMLDivElement`, `Error: …`), else its type.
arg_text : JsonValue -> Str
arg_text = |arg|
	match arg.get("value") {
		Ok(String(text)) => text
		Ok(Number(digits)) => digits
		Ok(Boolean(truth)) => if (truth) "true" else "false"
		_ =>
			match arg.get("description") {
				Ok(String(description)) => description
				_ => text_of(arg, "type")
			}
	}

## What an exception's details say: its description (the message and the stack), else their text.
thrown : JsonValue -> Str
thrown = |details|
	match field(details, ["exception", "description"]) {
		Ok(String(description)) => description
		_ => text_of(details, "text")
	}

## A string field of an object, or "".
text_of : JsonValue, Str -> Str
text_of = |value, key|
	match value.get(key) {
		Ok(String(text)) => text
		_ => ""
	}

## A key's `code`, its Windows virtual key code, and the text it types, as a keyboard reports them.
key_of : Str -> { code : Str, virtual : U64, text : Str }
key_of = |key|
	match key {
		"Enter" => { code: "Enter", virtual: 13, text: "\r" }
		"Escape" => { code: "Escape", virtual: 27, text: "" }
		"Backspace" => { code: "Backspace", virtual: 8, text: "" }
		"Tab" => { code: "Tab", virtual: 9, text: "" }
		" " => { code: "Space", virtual: 32, text: " " }
		"ArrowUp" => { code: "ArrowUp", virtual: 38, text: "" }
		"ArrowDown" => { code: "ArrowDown", virtual: 40, text: "" }
		"ArrowLeft" => { code: "ArrowLeft", virtual: 37, text: "" }
		"ArrowRight" => { code: "ArrowRight", virtual: 39, text: "" }
		"Delete" => { code: "Delete", virtual: 46, text: "" }
		"Home" => { code: "Home", virtual: 36, text: "" }
		"End" => { code: "End", virtual: 35, text: "" }
		_ =>
			match key.to_utf8() {
				# A letter: its key's code (`KeyA`) and Windows code (its capital's), typing itself.
				[c] if (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') => {
					upper = if (c >= 'a') c - 32 else c
					{ code: "Key${Str.from_utf8_lossy([upper])}", virtual: upper.to_u64(), text: key }
				}
				[c] if c >= '0' and c <= '9' => { code: "Digit${key}", virtual: c.to_u64(), text: key }
				_ => { code: key, virtual: 0, text: "" }
			}
	}

expect number(12.5) == Number("12.5")
expect span(10_000) == "10 s"
expect span(1_500) == "1500 ms"
expect answered(Err(NoAnswer), 60_000) == Err(Failed("the page stopped answering: nothing in 60 s"))
# What is left of a wait, at most the tab's limit; never under a second (nor over the limit).
expect allowance(0, 10_000, 10_000) == 10_000
expect allowance(40, 10_000, 60_000) == 9_960
expect allowance(97, 100, 60_000) == 1_000
expect allowance(150, 100, 60_000) == 1_000
expect allowance(0, 100, 50) == 50
expect field(Object([{ name: "result", value: Object([{ name: "value", value: Number("3") }]) }]), ["result", "value"]) == Ok(Number("3"))
expect field(Object([{ name: "result", value: Null }]), ["result", "value"]) == Err(Missing)
expect key_of("Enter").text == "\r"
expect key_of("a") == { code: "KeyA", virtual: 65, text: "a" }
expect key_of("Q") == { code: "KeyQ", virtual: 81, text: "Q" }
expect key_of("7") == { code: "Digit7", virtual: 55, text: "7" }
expect key_of("F5") == { code: "F5", virtual: 0, text: "" }
expect thrown(Object([{ name: "text", value: String("Uncaught") }, { name: "exception", value: Object([{ name: "description", value: String("Error: boom") }]) }])) == "Error: boom"
expect thrown(Object([{ name: "text", value: String("Uncaught") }])) == "Uncaught"
expect said_of(Object([{ name: "method", value: String("Runtime.consoleAPICalled") }, { name: "params", value: Object([{ name: "type", value: String("warning") }, { name: "args", value: Array([Object([{ name: "type", value: String("string") }, { name: "value", value: String("rocx:") }]), Object([{ name: "type", value: String("number") }, { name: "value", value: Number("2") }]), Object([{ name: "type", value: String("object") }, { name: "description", value: String("HTMLDivElement") }])]) }]) }])) == Ok(Logged(Warning, "rocx: 2 HTMLDivElement"))
expect said_of(Object([{ name: "method", value: String("Runtime.exceptionThrown") }, { name: "params", value: Object([{ name: "exceptionDetails", value: Object([{ name: "text", value: String("Uncaught") }]) }]) }])) == Ok(Threw("Uncaught"))
expect said_of(Object([{ name: "method", value: String("Page.loadEventFired") }])) == Err(NotSaid)
expect level_of("assert") == Error
expect level_of("table") == Log
