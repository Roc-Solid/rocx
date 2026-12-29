## An app's settings on phones (D-269): `mobile.properties`, beside its main.roc, which `rocx build
## --android` and `--ios` both read. `name=value` lines, a comment one that starts with `#`; a flag of
## the build (`--origin`) wins over its line. It is committed: no secret goes in it (the key updates are
## signed with is the environment's or the `.env`'s).
import pf.Env
import pf.File
import pf.Time
import Fs
import Hosts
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
	Settings : { id : Str, label : Str, version : Str, icon : Str, origin : Str, updates : Str, google : Str }

	none : Settings
	none = { id: "", label: "", version: "", icon: "", origin: "", updates: "", google: "" }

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
				number = $number
				wrong = |why| Err(Failed("${Mobile.file}:${number.to_str()}: ${why}"))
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
					"version" => {
						if !(value.is_empty() or Mobile.is_version(value)) {
							return wrong("version is one to three numbers with dots between (1.2.0), as both phones take it, not ${value}")
						}
						$settings = { ..$settings, version: value }
					}
					"icon" => {
						$settings = { ..$settings, icon: value }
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
					_ => return wrong("no setting is called ${name}: id, label, version, icon, origin, updates or google")
				}
			}
		}
		Ok($settings)
	}

	## One to three numbers with dots between: what Apple takes, and Android too.
	is_version : Str -> Bool
	is_version = |text| {
		numbers = text.split_on(".")
		numbers.len() <= 3 and numbers.all(|number| !number.is_empty() and Text.length(number) <= 9 and Text.all_of(number, Text.is_digit))
	}

	## The app's version as people read it: its settings', else 0.1.
	version : Settings -> Str
	version = |settings| Mobile.first("", settings.version, "0.1")

	## A build's version as the phones compare it: minutes since 1970, so a later build is always the
	## newer one, and Google Play's limit (2,100,000,000) is some 4,000 years away.
	version_code! : () => Str
	version_code! = || (Time.now_ns!() // 60_000_000_000).to_str()

	## The app's icon (D-276), a file beside main.roc, checked: its path, or "" for an app without one.
	icon! : Str, Settings => Try(Str, [Failed(Str)])
	icon! = |dir, settings| {
		if settings.icon.is_empty() {
			return Ok("")
		}
		path = Fs.join([dir, settings.icon])
		wrong = |why| Err(Failed("${Mobile.file}: icon=${settings.icon}: ${why}"))
		match File.read_bytes!(path) {
			Err(CantRead(_)) => wrong("there is no such file beside main.roc")
			Ok(bytes) =>
				match Mobile.png_size(bytes) {
					Err(NotPng) => wrong("an icon is a PNG")
					Ok({ width, height }) => if (width != height or width < Mobile.icon_least) wrong("an icon is a square of ${Mobile.icon_least.to_str()} pixels at least (1024 suits both stores), not ${width.to_str()}×${height.to_str()}") else Ok(path)
				}
		}
	}

	## Google Play's own size: a smaller one is blurred on a phone.
	icon_least : U64
	icon_least = 512

	## A PNG's size, from its first bytes: its signature, then its header's chunk.
	png_size : List(U8) -> Try({ width : U64, height : U64 }, [NotPng])
	png_size = |bytes| {
		number = |from| bytes.sublist({ start: from, len: 4 }).fold(0.U64, |sum, byte| sum * 256 + byte.to_u64())
		if bytes.len() >= 24 and bytes.sublist({ start: 0, len: 8 }) == [137, 80, 78, 71, 13, 10, 26, 10] {
			Ok({ width: number(16), height: number(20) })
		} else {
			Err(NotPng)
		}
	}

	## One of the app's secrets: the environment's, else its `.env`'s; "" for none.
	secret! : Str, Str => Str
	secret! = |dir, name| Hosts.setting(Env.var!(name) ?? "", Hosts.env_settings(Fs.read_or_empty!(Fs.join([dir, ".env"]))), name)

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

expect Mobile.read("# Acme's\nid = dev.acme.app \nlabel=A = B\nversion=1.2.0\nicon=icon.png\norigin=https://acme.example/\nupdates=/updates\ngoogle=\n\n") == Ok({ id: "dev.acme.app", label: "A = B", version: "1.2.0", icon: "icon.png", origin: "https://acme.example", updates: "/updates", google: "" })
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
		and refused("version=1.2-beta").contains("one to three numbers")
		and refused("https://acme.example").contains("name=value")
}
expect Mobile.server(Given(NoServer), { ..Mobile.none, origin: "https://acme.example" }, "http://here") == { origin: NoServer, said: Bool.True }
expect Mobile.server(Setting, { ..Mobile.none, origin: "https://acme.example" }, "http://here") == { origin: At("https://acme.example"), said: Bool.True }
expect Mobile.server(Setting, { ..Mobile.none, origin: "none" }, "http://here") == { origin: NoServer, said: Bool.True }
expect Mobile.server(Setting, Mobile.none, "http://here") == { origin: At("http://here"), said: Bool.False }
expect ["1", "1.2", "1.20.3"].all(Mobile.is_version) and !["", "1.", "v1", "1.2.3.4", "1.2-beta"].any(Mobile.is_version)
expect Mobile.version(Mobile.none) == "0.1"
expect {
	header = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 4, 0, 0, 0, 2, 1]
	Mobile.png_size(header) == Ok({ width: 1024, height: 513 }) and Mobile.png_size(header.drop_last(1)) == Err(NotPng) and Mobile.png_size("<svg xmlns='http://www.w3.org/2000/svg'>".to_utf8()) == Err(NotPng)
}
