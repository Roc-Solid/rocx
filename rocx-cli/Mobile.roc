## An app's settings on phones (D-269): `mobile.properties`, beside its main.roc, which `rocx build
## --android` and `--ios` both read. `name=value` lines, a comment one that starts with `#`; a flag of
## the build (`--origin`) wins over its line. It is committed: no secret goes in it (the key updates are
## signed with is the environment's or the `.env`'s).
import Fs
import Text

Mobile := [].{

	## The app's server, as a phone's build is told it: an address, or none (D-160: an app whose pages
	## and data are on the phone; a request it makes fails at once).
	Origin : [At(Str), NoServer]

	## The server's address as the shells read it.
	origin_said : Origin -> Str
	origin_said = |origin|
		match origin {
			At(address) => address
			NoServer => "none"
		}

	## Each setting, "" for one the file doesn't have or leaves empty.
	Settings : { id : Str, label : Str, origin : Str, updates : Str, google : Str }

	none : Settings
	none = { id: "", label: "", origin: "", updates: "", google: "" }

	file : Str
	file = "mobile.properties"

	## Where the app's settings were before D-269, and what `rocx check` and the builds say of it.
	old_file : Str
	old_file = "android/app.properties"

	moved : Str
	moved = "android/app.properties is gone (D-269): the settings of both phones are in mobile.properties, beside main.roc. The lines are the same: git mv android/app.properties mobile.properties"

	## The settings of the app in `dir`; none without a file.
	read! : Str => Try(Settings, [Failed(Str)])
	read! = |dir|
		if Fs.exists!(Fs.join([dir, Mobile.old_file])) {
			Err(Failed(Mobile.moved))
		} else {
			Mobile.read(Fs.read_or_empty!(Fs.join([dir, Mobile.file])))
		}

	## The file's text. Spaces around a name and its value don't count, and the last of two lines of
	## one name holds. A line that says no setting is refused: a misspelt `origin` would build an app
	## that asks this machine.
	read : Str -> Try(Settings, [Failed(Str)])
	read = |text| {
		var $settings = Mobile.none
		var $number = 0.U64
		for raw in Text.lines(text) {
			$number = $number + 1
			line = Text.trim(raw)
			if !(line.is_empty() or line.starts_with("#")) {
				parts = line.split_on("=")
				name = Text.trim(parts.first() ?? "")
				value = Text.trim(Str.join_with(parts.drop_first(1), "="))
				wrong = |why| Err(Failed("${Mobile.file}:${$number.to_str()}: ${why}"))
				if parts.len() < 2 {
					return wrong("${line}: a setting is name=value")
				}
				match name {
					"id" => {
						$settings = { ..$settings, id: value }
					}
					"label" => {
						$settings = { ..$settings, label: value }
					}
					"origin" => {
						if !(value.is_empty() or value == "none" or Mobile.is_address(value)) {
							return wrong("origin is the app's server, http:// or https://, or none for an app without one, not ${value}")
						}
						$settings = { ..$settings, origin: value.drop_suffix("/") }
					}
					"updates" => {
						$settings = { ..$settings, updates: value }
					}
					"google" => {
						$settings = { ..$settings, google: value }
					}
					_ => return wrong("no setting is called ${name}: id, label, origin, updates or google")
				}
			}
		}
		Ok($settings)
	}

	is_address : Str -> Bool
	is_address = |text| text.starts_with("http://") or text.starts_with("https://")

	## The app's server: what the build was asked (`--origin`, `--no-server`), else the file's
	## `origin`, else `rocx dev`'s on this machine (`default`), and whether anyone said it.
	server : [Given(Origin), Setting], Settings, Str -> { origin : Origin, said : Bool }
	server = |asked, settings, default|
		match asked {
			Given(origin) => { origin, said: Bool.True }
			Setting =>
				match settings.origin {
					"" => { origin: At(default), said: Bool.False }
					"none" => { origin: NoServer, said: Bool.True }
					address => { origin: At(address), said: Bool.True }
				}
		}

	## The first that isn't empty: a flag's value, the file's, then the default.
	first : Str, Str, Str -> Str
	first = |given, setting, default| if (!given.is_empty()) given else if (!setting.is_empty()) setting else default
}

expect Mobile.read("# Acme's\nid = dev.acme.app \nlabel=A = B\norigin=https://acme.example/\nupdates=/updates\ngoogle=\n\n") == Ok({ id: "dev.acme.app", label: "A = B", origin: "https://acme.example", updates: "/updates", google: "" })
expect Mobile.read("") == Ok(Mobile.none)
expect Mobile.read("label=A\nlabel=C") == Ok({ ..Mobile.none, label: "C" })
expect {
	refused = |text|
		match Mobile.read(text) {
			Err(Failed(said)) => said
			Ok(_) => ""
		}
	refused("\norgin=https://acme.example").contains("mobile.properties:2: no setting is called orgin")
		and refused("origin=acme.example").contains("http:// or https://")
		and refused("https://acme.example").contains("name=value")
}
expect Mobile.server(Given(NoServer), { ..Mobile.none, origin: "https://acme.example" }, "http://here") == { origin: NoServer, said: Bool.True }
expect Mobile.server(Setting, { ..Mobile.none, origin: "https://acme.example" }, "http://here") == { origin: At("https://acme.example"), said: Bool.True }
expect Mobile.server(Setting, { ..Mobile.none, origin: "none" }, "http://here") == { origin: NoServer, said: Bool.True }
expect Mobile.server(Setting, Mobile.none, "http://here") == { origin: At("http://here"), said: Bool.False }
