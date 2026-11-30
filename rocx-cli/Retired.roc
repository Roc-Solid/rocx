import Text

## Code an app may still have from APIs Roc Solid has taken away (D-170, D-171, D-176, D-177,
## D-180, D-183), each found at its line with what to write instead. `rocx build` (and so `rocx
## check`) says these before the compiler does, whose errors (a module the platform or a package
## doesn't expose, a field the program doesn't have) don't say what replaced them. A line of comment
## is passed over.
## What was gone only in one place is looked for there alone, so an app's own code that happens to
## use the name is its own: a removed option among its call's options (`Auth.plugin`'s `key_env`,
## on the call's line or below it), a removed member of a module the code imports from where it was
## (`Search.here` of `pf.Search`, not of the app's own `Search`).
Retired := [].{

	## What a module's code still uses that is gone: each at its line (from 1).
	problems : Str -> List({ line : U64, said : Str })
	problems = |code| {
		lines = Text.lines(code)
		names = {
			http: imported_as(lines, "pf", "Http"),
			search: imported_as(lines, "pf", "Search"),
			log: imported_as(lines, "pf", "Log"),
			guard: imported_as(lines, "guard", "Guard"),
			flag_store: imported_as(lines, "guard", "FlagStore"),
		}
		var $found = []
		var $at = 0
		var $open = []
		for line in lines {
			$at = $at + 1
			read = within(line, $open)
			$open = read.open
			bare = Text.trim_start(line)
			if !bare.starts_with("#") {
				for said in retired_in(bare, names, read.inside) {
					$found = $found.append({ line: $at, said: said })
				}
			}
		}
		$found
	}
}

## The name a module gives `pkg.name` (`Http` for `import pf.Http`, `Client` for `import pf.Http as
## Client`), or "" when it doesn't import it: an app's own module may have that name too.
imported_as : List(Str), Str, Str -> Str
imported_as = |lines, pkg, name| {
	plain = "import ${pkg}.${name}"
	var $given = ""
	for line in lines {
		bare = Text.trim(line)
		if bare == plain or bare.starts_with("${plain} exposing ") {
			$given = name
		} else if bare.starts_with("${plain} as ") {
			$given = Text.trim(bare.drop_prefix("${plain} as "))
		}
	}
	$given
}

## The calls and records an option was taken from (D-170, D-171, D-177), each by how it starts, and
## how deep its options sit past that: 1 in a call's record (`Auth.plugin({ key_env: … })`), 0 in a
## record update's (`{ ..Auth.google, client_id_env: … }`), a record's (`program = { logs: … }`) or
## a list's (`import pf.Solid exposing [latest!]`).
openers : List({ start : Str, options : U64 })
openers = [
	{ start: "Auth.plugin(", options: 1 },
	{ start: "Auth.oidc(", options: 1 },
	{ start: "..Auth.google", options: 0 },
	{ start: "..Auth.github", options: 0 },
	{ start: "..Auth.oidc", options: 0 },
	{ start: "Stripe.plugin(", options: 1 },
	{ start: "Ai.plugin(", options: 1 },
	{ start: "PostHog.plugin(", options: 1 },
	{ start: "Slack.plugin(", options: 1 },
	{ start: "program = {", options: 0 },
	{ start: "import pf.Solid exposing [", options: 0 },
]

## A line's text inside each call or record of `openers` that is open on it, at its options' depth
## (what is deeper blanked, as are strings and comments, so a field of the app's own record inside an
## option isn't one), and those still open past the line (`before`: those open before it).
within : Str, List({ start : Str, options : U64, depth : U64, from : U64, text : List(U8) }) -> { inside : List({ start : Str, text : Str }), open : List({ start : Str, options : U64, depth : U64, from : U64, text : List(U8) }) }
within = |line, before| {
	starting = openers.keep_if(|opener| line.contains(opener.start))
	if before.is_empty() and starting.is_empty() {
		return { inside: [], open: [] }
	}
	bytes = code_of(line)
	var $open = before.map(|each| { ..each, from: 0, text: [] })
	var $inside = []
	var $i = 0
	while $i < bytes.len() {
		byte = Text.at(bytes, $i)
		var $still = []
		for each in $open {
			if $i < each.from {
				$still = $still.append(each)
			} else if byte == ')' or byte == ']' or byte == '}' {
				if each.depth == 0 {
					$inside = $inside.append({ start: each.start, text: Str.from_utf8_lossy(each.text) })
				} else {
					$still = $still.append({ ..each, depth: each.depth - 1, text: each.text.append(' ') })
				}
			} else if byte == '(' or byte == '[' or byte == '{' {
				$still = $still.append({ ..each, depth: each.depth + 1, text: each.text.append(' ') })
			} else {
				$still = $still.append({ ..each, text: each.text.append(if (each.depth == each.options) byte else ' ') })
			}
		}
		$open = $still
		for opener in starting {
			if opens_at(bytes, opener.start, $i) {
				$open = $open.append({ start: opener.start, options: opener.options, depth: 0, from: $i + opener.start.to_utf8().len(), text: [] })
			}
		}
		$i = $i + 1
	}
	{
		inside: $inside.concat($open.map(|each| { start: each.start, text: Str.from_utf8_lossy(each.text) })),
		open: $open,
	}
}

## Whether `start` is at `i` where a name starts (not `MyAuth.plugin(`, nor `acme.Auth.plugin(`),
## and, when it ends in a name, where that name ends (not `..Auth.google_workspace`).
opens_at : List(U8), Str, U64 -> Bool
opens_at = |bytes, start, i| {
	wanted = start.to_utf8()
	if !Text.starts_with_at(bytes, wanted, i) {
		return Bool.False
	}
	before = if (i == 0) ' ' else Text.at(bytes, i - 1)
	before_that = if (i < 2) ' ' else Text.at(bytes, i - 2)
	last = Text.at(wanted, wanted.len() - 1)
	after = Text.at(bytes, i + wanted.len())
	!Text.is_word(before) and !(before == '.' and Text.is_word(before_that)) and !(Text.is_word(last) and Text.is_word(after))
}

## A line's code: its bytes without what its strings and characters hold (their quotes kept) and
## without its comment, so a bracket or a name in them isn't taken for code. A line of a multi-line
## string (`\\`) has none.
code_of : Str -> List(U8)
code_of = |line| {
	if Text.trim_start(line).starts_with("\\\\") {
		return []
	}
	bytes = line.to_utf8()
	var $code = []
	var $quoted = Bool.False
	var $i = 0
	while $i < bytes.len() {
		byte = Text.at(bytes, $i)
		if $quoted {
			if byte == '\\' {
				$i = $i + 2
			} else {
				if byte == '"' {
					$quoted = Bool.False
					$code = $code.append(byte)
				}
				$i = $i + 1
			}
		} else if byte == '"' {
			$quoted = Bool.True
			$code = $code.append(byte)
			$i = $i + 1
		} else if byte == '#' {
			$i = bytes.len()
		} else if byte == '\'' and Text.at(bytes, $i + 2) == '\'' {
			$code = $code.append(' ')
			$i = $i + 3
		} else if byte == '\'' and Text.at(bytes, $i + 1) == '\\' and Text.at(bytes, $i + 3) == '\'' {
			$code = $code.append(' ')
			$i = $i + 4
		} else {
			$code = $code.append(byte)
			$i = $i + 1
		}
	}
	$code
}

## What is gone on one line of code, and what to write instead. `names` are what the module calls
## the modules a removed member was in; `inside` is the line's text among the options of each call or
## record of `openers` open on it.
retired_in : Str, { http : Str, search : Str, log : Str, guard : Str, flag_store : Str }, List({ start : Str, text : Str }) -> List(Str)
retired_in = |line, names, inside| {
	fetch = "Http's API from before fetch! is gone (D-170): Http.fetch!(url, init), whose headers are { name, value } records and whose answer is an Http.Response (server/README.md, \"Requests to other servers\")"
	old_http = if (names.http.is_empty()) [] else ["send!(", "send_request!(", "defaults", "post_form(", "post_json(", "with_header(", "get(", "header(", "text(", "Request", "Opts"].map(|name| "${names.http}.${name}")
	store = "stores are gone (D-171): a signal of the whole (create_signal!) and a memo of each part read (create_memo!(|| todos!().filter)), which tells its readers only when that part changes"
	# A word anywhere on the line; a member of a module the code imports; an option of a call or
	# record of `openers`.
	anywhere = |words| words.any(|word| has_word(line, word))
	of = |name, member| if (name.is_empty()) [] else ["${name}.${member}"]
	given = |start, words| inside.any(|each| each.start == start and words.any(|word| has_word(each.text, word)))
	solid = "import pf.Solid exposing ["
	ids = ["client_id_env:", "client_secret_env:"]
	checks = [
		(anywhere(["import pf.Store", "Solid.create_store!"]) or given(solid, ["create_store!"]), store),
		(anywhere(["import pf.Call"]), "Call is gone (D-171): an endpoint's own methods send it and listen to it (Api.post_x({}).send!(arg), Api.events_x({}).listen!(heard!))"),
		(anywhere(of(names.search, "here")), "Search.here is the platform's own (D-171): search = use_search_params!({}) (import pf.Router exposing [use_search_params!])"),
		(anywhere(["Solid.latest!"]) or given(solid, ["latest!"]), "latest! is gone (D-171): read the accessor itself (read!()); a memo read again shows its last value meanwhile"),
		(anywhere([".with_fields(", "Endpoint.base_of("]), "with_fields and base_of are gone (D-171): a form's fields given ahead of time are a query, action={Endpoint.url_of(toggle.with_query([(\"id\", id)]))}; its submissions are the endpoint's (Endpoint.url_of)"),
		(anywhere(["}).with_query(\"", ".with_query(Search.text(", ".with_query(Router.location!({}).query)"]), "with_query takes pairs now (D-171), each encoded: with_query([(\"q\", q)]); the page's own query is use_search_params!({}).all!()"),
		(anywhere(["import pf.OpenApi"]), "OpenApi is a package now (D-170): name it in the app's header, openapi: \"…/packages/openapi/main.roc\", and import openapi.OpenApi"),
		(anywhere(["import forms.Date", "import intl.Date"]), "Date is packages/time's now (D-176), one for forms, intl and the app: name it in the app's header, time: \"…/packages/time/main.roc\", and import time.Date (from_iso_str, to_iso_str, to_days_since_epoch, from_days_since_epoch, from_millis_since_epoch)"),
		(anywhere(["import jobs.Calendar"]), "Calendar is gone (D-176): packages/time's Date.from_days_since_epoch(days) is the day, and Date.weekday(date) its weekday"),
		(anywhere(["import pf.HttpResponse"]), "HttpResponse is Http.Response now (D-170): import pf.Http and name Http.Response"),
		(given("program = {", ["logs:"]), "the program has no logs field now (D-170): ROCX_LOG=json or ROCX_LOG=pretty sets the log's format where the server runs, else it is pretty on a terminal and JSON elsewhere"),
		(anywhere(of(names.log, "line!(")), "Log.line! is gone (D-170): Log.info!(message, {})"),
		(anywhere(["Server.without_cookie("]), "Server.without_cookie is gone (D-170): Server.clear_cookie(answer, name, Server.cookie_defaults)"),
		(anywhere(["Html.flag(", "Html.flag_of("]), "Html.flag and Html.flag_of are gone (D-180): Html.attr(name, is_on) and Html.attr_of(name, || Html.attr_value(is_on)) take a Bool, there while it is true and left out while it is false, as name={…} is in markup"),
		(anywhere(["Html.on_frame("]), "Html.on_frame is gone (D-183): frames are a hook in the component's body, on_frame!(|ms| …) for as long as it lives, or on_frame_with!(|ms| …, { running: moving! }) while moving!() is true (import pf.Solid exposing [on_frame!, on_frame_with!])"),
		(anywhere(old_http), fetch),
		(anywhere(["import guard.FlagStore", "import guard.Flag", "import guard.Flags", "import guard.Flagged"].concat(of(names.flag_store, ""))), "feature flags are packages/flags now (D-177): name flags: \"…/packages/flags/main.roc\" in the app's header, import flags.Flag, flags.Flags and flags.Flagged, and flags.FeatureFlags for what FlagStore was (FeatureFlags.plugin({}), FeatureFlags.set!)"),
		(anywhere(["import audio.Audio", "import audio.AudioPlayer", "import vibrate.Vibrate", "import vibrate.Vibrator", "import local.Local", "import local.LocalStore", "packages/audio/main.roc", "packages/vibrate/main.roc", "packages/local/main.roc"]), "packages/audio, packages/vibrate and packages/local are packages/device now (D-177): name device: \"…/packages/device/main.roc\" in the app's header in their place, and import device.Audio, device.Vibrate and device.Local, and their plugins (device.AudioPlayer, device.Vibrator, device.LocalStore)"),
		(anywhere(of(names.guard, "feature(")), "Guard.feature is FeatureFlags.required now, in packages/flags (D-177)"),
		(anywhere(of(names.guard, "maintenance(")), "Guard.maintenance is FeatureFlags.maintenance now, in packages/flags (D-177)"),
		(given("Auth.plugin(", ["key_env:", "apps_env:"]), "Auth.plugin's key_env and apps_env are gone (D-177): it reads APP_SECRET and AUTH_APPS, and takes the secret from elsewhere as a function, app_secret!: |{}| … (called once as the server starts)"),
		(given("Auth.oidc(", ids) or given("..Auth.google", ids) or given("..Auth.github", ids) or given("..Auth.oidc", ids), "a provider's client id and secret are functions now (D-177): client_id!: |{}| Env.var!(\"ACME_ID\") ?? \"\", client_secret!: |{}| …, called once as the server starts"),
		(given("Stripe.plugin(", ["webhook_at:"]), "Stripe.plugin has no webhook_at now (D-177): the webhook is the app's route file, wherever it is, and the plugin needs nothing more"),
		(given("Ai.plugin(", ["key:"]), "Ai.plugin's key is key! now (D-177): the plugin reads ANTHROPIC_API_KEY, or calls key!: |{}| … once as the server starts"),
		(given("PostHog.plugin(", ["key:"]), "PostHog.plugin's key is key! now (D-177): the plugin reads POSTHOG_KEY, or calls key!: |{}| … once as the server starts"),
		(given("Slack.plugin(", ["bot_token:", "app_token:", "signing_secret:"]), "Slack.plugin's credentials are functions now (D-177): the plugin reads SLACK_BOT_TOKEN, SLACK_APP_TOKEN and SLACK_SIGNING_SECRET, or calls bot_token!: |{}| … (app_token!, signing_secret!) once as the server starts"),
	]
	checks.keep_if(|(yes, _)| yes).map(|(_, said)| said)
}

## Whether `word` is in `line` where a name starts (not inside a longer name: `MyHttp.get(`). A
## word that starts with `.` is a method's call, anywhere (`board.with_fields(`).
has_word : Str, Str -> Bool
has_word = |line, word|
	if word.starts_with(".") {
		line.contains(word)
	} else {
		match line.split_first(word) {
			Ok({ before, after }) => {
				last = before.to_utf8().last() ?? ' '
				starts = !(Text.is_word(last) or last == '.')
				# A name that goes on past `word` (`Http.defaults_for`) is another.
				ends = !Text.is_word(word.to_utf8().last() ?? ' ') or !Text.is_word(after.to_utf8().first() ?? ' ')
				if (starts and ends) Bool.True else has_word(after, word)
			}
			Err(_) => Bool.False
		}
	}

expect Retired.problems("import pf.OpenApi\n\nx = 1\n").map(|found| found.line) == [1]
expect Retired.problems("## Was pf.OpenApi: import pf.OpenApi\n").is_empty()
expect Retired.problems("program = {\n\tlogs: { format: Auto },\n}\n").map(|found| found.line) == [2]
expect Retired.problems("import pf.Log\n\nLog.line!(\"hi\")\n").map(|found| found.line) == [3]
# An app's own module called Log is its own.
expect Retired.problems("import Log\n\nLog.line!(\"hi\")\n").is_empty()
expect Retired.problems("answer = Server.without_cookie(given, \"session\")\n").len() == 1
expect Retired.problems("x = Html.void(\"input\", [Html.flag(\"checked\", on), Html.flag_of(\"disabled\", || busy!())])\n").len() == 1
expect Retired.problems("x = Html.attr(\"checked\", on)\ny = Html.flagged(1)\n").is_empty()
expect Retired.problems("x = Html.element(\"i\", [Html.on_frame(tick!)], [])\n").len() == 1
expect Retired.problems("on_frame!(tick!)\non_frame_with!(tick!, { running: moving! })\n").is_empty()
expect Retired.problems("import pf.Http\n\nres = Http.send!(Http.get(url), Http.defaults)\n").map(|found| found.line) == [3]
expect Retired.problems("import pf.Http as Client\n\nres = Client.send!(request, { ..Client.defaults, timeout_ms: 5 })\n").len() == 1
expect Retired.problems("import pf.Http\n\nres : Http.Response\nres = Http.fetch!(url, {})?\n").is_empty()
# An app's own module called Http: its `get` and `Request` are its own.
expect Retired.problems("import Http\n\nrequest : Http.Request\nrequest = Http.get(url, [])\n").is_empty()
expect Retired.problems("import pf.Http\n\nx = MyHttp.get(1)\ny = Http.defaults_for(2)\n").is_empty()
expect Retired.problems("import pf.Store\n\nat = Store.of(read!)\n").map(|found| found.line) == [1]
expect Retired.problems("(todos, set_todos!) = Solid.create_store!({ items: [] })\n").len() == 1
# An app's own module called Store is its own.
expect Retired.problems("import Store\n\nids = Store.ids!({})\n").is_empty()
expect Retired.problems("import pf.Call\n").len() == 1
expect Retired.problems("import forms.Date\nimport intl.Date\nimport jobs.Calendar\nimport time.Date\n").map(|found| found.line) == [1, 2, 3]
expect Retired.problems("import pf.Search\n\npicked! = || Search.here.get!(\"game\") ?? \"\"\n").map(|found| found.line) == [3]
expect Retired.problems("import Search\n\nhits = Search.here\n").is_empty()
expect Retired.problems("import pf.Solid exposing [create_memo!, latest!]\n\nx = latest!(sum!)\n").map(|found| found.line) == [1]
expect Retired.problems("x = Solid.latest!(sum!)\ny = phone_latest!(1)\nz = signal_latest!(2)\n").map(|found| found.line) == [1]
expect Retired.problems("<form action={Endpoint.url_of(toggle.with_fields({ id: 7 }))}>\n").len() == 1
expect Retired.problems("url = Endpoint.base_of(toggle)\n").len() == 1
expect Retired.problems("r! = create_memo!(|| Api.get_x({}).with_query(\"days=7\").read!())\n").len() == 1
# An app's own with_query of a URL is its own.
expect Retired.problems("url = Http.with_query(\"https://example.com/auth\", [(\"state\", state)])\n").is_empty()
expect Retired.problems("r! = create_memo!(|| Api.get_x({}).with_query(Router.location!({}).query).read!())\n").len() == 1
expect Retired.problems("r! = create_memo!(|| stats.with_query([(\"days\", days!())]).read!())\n").is_empty()
expect Retired.problems("import guard.FlagStore\n\nx = FlagStore.is_on!(f, who)\n").map(|found| found.line) == [1, 3]
expect Retired.problems("import guard.Guard\n\nm = Guard.feature(Features.beta, who)\n").len() == 1
expect Retired.problems("plugins: [Ai.plugin({ model: \"x\", key: k })]\n").len() == 1
expect Retired.problems("plugins: [Ai.plugin({ key!: |{}| Vault.key!({}) })]\n").is_empty()
expect Retired.problems("x = { key: 1 }\n").is_empty()
expect Retired.problems("app [program] { local: \"../../packages/local/main.roc\", pf: platform \"x\" }\nimport local.Local\n").map(|found| found.line) == [1, 2]
# A removed option is found among its call's options, on the call's line or a line below it, with
# what it says on one line; an app's own record with a field of that name is its own.
expect {
	given = "program = App.program({\n\tplugins: [\n\t\tAuth.plugin({\n\t\t\tcookie: \"acme_session\",\n\t\t\tkey_env: \"ACME_SECRET\",\n\t\t\tapps_env: \"ACME_APPS\",\n\t\t}),\n\t],\n})\n"
	found = Retired.problems(given)
	found.map(|each| each.line) == [5, 6] and found.map(|each| each.said) == Retired.problems("x = Auth.plugin({ key_env: \"ACME_SECRET\" })\n").map(|each| each.said).concat(Retired.problems("x = Auth.plugin({ apps_env: \"ACME_APPS\" })\n").map(|each| each.said))
}
expect Retired.problems("settings = {\n\tkey_env: \"ACME_SECRET\",\n\tapps_env: \"ACME_APPS\",\n\tclient_id_env: \"ACME_ID\",\n\twebhook_at: \"/hooks/acme\",\n\tbot_token: token,\n}\nx = { key_env: 1, webhook_at: 2 }\n").is_empty()
expect Retired.problems("providers = [\n\t{\n\t\t..Auth.google,\n\t\tclient_id_env: \"ACME_ID\",\n\t\tclient_secret_env: \"ACME_SECRET\",\n\t},\n\tAuth.github,\n]\n").map(|found| found.line) == [4, 5]
expect Retired.problems("acme = Auth.oidc({\n\tname: \"acme\",\n\tclient_id_env: \"ACME_ID\",\n})\nlater = { ..acme, label: \"Acme\" }\n").map(|found| found.line) == [3]
expect Retired.problems("acme = { ..Auth.oidc({ name: \"acme\" }), client_secret_env: \"ACME_SECRET\" }\n").len() == 1
expect Retired.problems("plugins: [\n\tStripe.plugin({\n\t\twebhook_at: \"/stripe/webhook\",\n\t}),\n]\n").map(|found| found.line) == [3]
expect Retired.problems("plugins: [\n\tAi.plugin({\n\t\tmodel: \"x\",\n\t\tkey: k,\n\t}),\n\tSlack.plugin({\n\t\ton_message!: answer!,\n\t\tbot_token: t,\n\t}),\n]\n").map(|found| found.line) == [4, 8]
# Once the call is closed, or deeper than its options, a field is the app's own.
expect Retired.problems("plugins: [Ai.plugin({\n\tmodel: pick({ key: 1 }),\n})]\nkeys = { key: 1 }\nhook = { webhook_at: 1 }\n").is_empty()
# A call in a string or a comment (a sample on a docs page) isn't one.
expect Retired.problems("sample = \"Auth.plugin({ key_env: X })\"\n# Stripe.plugin({\nhook = { webhook_at: 1 }\n").is_empty()
expect Retired.problems("program = { ..App.program({ init!: |_| Ok({}) }), logs: { format: Json } }\n").len() == 1
expect Retired.problems("export = { logs: { format: Csv } }\n").is_empty()
expect Retired.problems("import pf.Solid exposing [\n\tcreate_memo!,\n\tcreate_store!,\n\tlatest!,\n]\n").map(|found| found.line) == [3, 4]
# A shop's own create_store! is its own.
expect Retired.problems("shop = create_store!(db, \"Acme\")\n").is_empty()
expect Retired.problems("import Guard\nimport FlagStore\n\nm = Guard.feature(beta)\nx = FlagStore.get!(1)\n").is_empty()
