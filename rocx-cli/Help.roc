## rocx's help (D-107): `rocx`, `rocx help` or `rocx --help`, the commands by what they're for; and
## `rocx help <command>` or `rocx <command> --help`, one command's page. Written to standard output,
## its headings bold at a terminal. The pages are the one place the commands are described: the
## docs site's tooling page shows them too (`rocx site prepare` writes them into the site,
## SiteReference's `commands_text`), and README points here (D-172).
import pf.Env
import pf.Stdout
import Term
import Text

Help := [].{

	## The commands, in the order the overview lists them, each with its line there.
	Entry : { usage : Str, what : Str }

	sections : List({ title : Str, entries : List(Entry) })
	sections = [
		{
			title: "Start",
			entries: [
				{ usage: "new [dir]", what: "a new app, asking which database (SQLite, Postgres or Turso)" },
				{ usage: "dev [dir]", what: "serve the app, rebuilt and reloaded as you save" },
			],
		},
		{
			title: "Ship",
			entries: [
				{ usage: "build [dir]", what: "the app to deploy: dist/server and dist/static" },
				{ usage: "build --image", what: "a container image of it: <name>.tar" },
				{ usage: "build --static", what: "every page as plain files, in dist/" },
				{ usage: "build --android", what: "an Android app of it: <name>.apk (an experiment)" },
				{ usage: "build --ios", what: "an app for the iOS simulator: <Name>.app (an experiment)" },
				{ usage: "run [dir]", what: "install and open that app on a phone, an emulator or the simulator" },
			],
		},
		{
			title: "Check",
			entries: [
				{ usage: "check [dir]", what: "check the app, each problem at its .rocx line" },
				{ usage: "check --fix [dir]", what: "rewrite what rocx removed where the new form is certain, then check" },
				{ usage: "check --sql [dir]", what: "check its SQL on its own database engine" },
				{ usage: "test [dir]", what: "run its tests" },
				{ usage: "routes [dir]", what: "list its routes and the middleware around each" },
				{ usage: "fmt [--check] <path>…", what: "format .roc and .rocx files" },
				{ usage: "lsp", what: "a language server for .rocx files, for an editor" },
			],
		},
		{
			title: "More",
			entries: [
				{ usage: "generate [dir]…", what: "write Generated/ (with --client, the browser's copy too), and build nothing" },
				{ usage: "upgrade [version]", what: "move the app to another version of rocx" },
				{ usage: "agents [dir]", what: "rocx's rules for coding agents, in the app's AGENTS.md" },
				{ usage: "render <url>", what: "a video on the page (packages/video's <Player>) as MP4 and WebM" },
				{ usage: "--version", what: "this rocx's version, and the Roc compiler it runs" },
			],
		},
	]

	## An option of a command: how it is written (`--port N`), and what it does.
	Option : { flag : Str, what : Str }

	## A command's page: its name, how it is written (a line each), what it does (paragraphs, code
	## in backticks), and its options, in groups.
	Page : { name : Str, usage : List(Str), about : List(Str), options : List(List(Option)) }

	## Every command's page, in the order the docs site shows them.
	pages : List(Page)
	pages = [
		{
			name: "new",
			usage: ["rocx new [dir] [--db sqlite|postgres|turso]"],
			about: [
				"A new app in `dir`, new or empty (asked for at a terminal when not given), from rocx's template: pages, sign-in, with the app's users kept (packages/auth: an email link; Google and GitHub once their keys are set; any address under `rocx dev`; two-factor for those who turn it on), guard's security headers, other sites' posts refused, sign-in mail rate limited, `AGENTS.md` and `CLAUDE.md` (`rocx agents`), and a `README.md` that says what to change first.",
				"`.rocx-version` names the app's version of rocx (commit it); `.rocx` is the link its header reaches the platform and the packages through (gitignore it). From a clone of the repository, `.rocx` links to the clone and there is no `.rocx-version`.",
			],
			options: [
				[
					{ flag: "--db sqlite", what: "a file beside the server, `data/app.db` (the default; asked for at a terminal)" },
					{ flag: "--db postgres", what: "a Postgres server, at `DATABASE_URL`" },
					{ flag: "--db turso", what: "Turso's engine on a SQLite file (writes at the same time)" },
				],
			],
		},
		{
			name: "dev",
			usage: [
				"rocx dev [dir] [--port 8080] [--opt dev|size|speed] [--lan] [--android]",
				"               [--https | --tls-cert F --tls-key K] [-- server options…]",
			],
			about: [
				"The app in `dir` (here by default: a directory with `routes/`) built and served in development mode at http://localhost:8080. Each save builds it again, restarts the server and reloads open pages; a failing build's errors show at their `.rocx` lines, in the terminal and over each open page, while the last good build keeps running. A change under `static/` reloads the pages with no build, and saving the `.env` starts the server again with it. One `rocx dev` serves an app at a time: a second in the same folder is refused, naming the first (D-240). An app without a `main.roc` gets the smallest one. After each start the app's SQL is checked (`rocx check --sql`).",
				"Development mode adds the stories (`/__rocx/stories`), plugins' development pages (the email package's mailbox) and crashes' messages in 500 answers. At a terminal it opens with the app's address and database, and the places to open under it. A `.env` in the directory it runs in goes to the server and its SQL check (`--env-file .env`); the environment wins, but for an empty variable. Its `PORT` is where it listens too, and when its `ORIGIN` or `PUBLIC_URL` puts the app on this machine at another port, it says so as it starts (D-230). When another server has the port, it asks at a terminal whether to serve on the next free one; off a terminal it stops and names that port (D-234).",
				"`--https` serves it over HTTPS (D-241), with a certificate for this machine (and its network address, with `--lan`) that mkcert makes as it starts. Install mkcert and run `mkcert -install` once: it makes a local certificate authority and has this machine's browsers trust it (Firefox's too when NSS is installed: `brew install mkcert nss`). A phone trusts it once the authority's `rootCA.pem` (in `mkcert -CAROOT`) is installed on it. Plain `http://` to the same port sends a browser to `https://`. `--tls-cert` and `--tls-key` serve with a certificate of your own instead.",
			],
			options: [
				[
					{ flag: "--port N", what: "where it listens (else `PORT`, the environment's or the `.env`'s, else 8080)" },
					{ flag: "--opt L", what: "how hard the compiler works on both programs: dev (seconds, the default), or size or speed, as a release builds them, to try what ships" },
					{ flag: "--android", what: "each build for Android's dev client too, on an emulator or a phone over USB, which reloads on each save (it needs the Android SDK and Java; examples/pomodoro runs this way)" },
					{ flag: "--https", what: "over HTTPS, with mkcert's certificate for this machine (and the network address, with --lan); not with --android yet" },
					{ flag: "--tls-cert F", what: "over HTTPS with your own certificate chain (a PEM file) and --tls-key" },
					{ flag: "--tls-key K", what: "that certificate's key, a PEM file" },
					{ flag: "--lan", what: "the server on this network too, at the address it prints (a phone's browser on the Wi-Fi); with --android, a QR code for the dev client on a phone there" },
					{ flag: "-- …", what: "what follows goes to the app's server (`--database-url postgres://…`, `--debug`…)" },
				],
			],
		},
		{
			name: "build",
			usage: [
				"rocx build [dir] [--out dist] [--target arm64mac|x64mac|arm64musl|x64musl] [--opt L]",
				"rocx build [dir] --image [--out <name>.tar] [--tag name:tag] [--target arm64musl|x64musl]",
				"                 [--opt L]",
				"rocx build [dir] --static [--out dist] [--base /path/] [--route <path>]… [--built <build>]",
				"                 [-- server options…]",
				"rocx build [dir] --android [--origin URL | --no-server] [--out <name>.apk] [--id dev.acme.app]",
				"                 [--label L] [--google P] [--handoff P] [--updates A] [--shrink] [--aab]",
				"                 [--trust F] [--opt L]",
				"rocx build [dir] --android --update [--out static/updates] [--id dev.acme.app] [--opt L]",
				"rocx build [dir] --ios [--origin URL | --no-server] [--out <Name>.app] [--id dev.acme.app]",
				"                 [--label L] [--trust F] [--opt L]",
			],
			about: [
				"The app in `dir` (here by default) built to deploy: its server optimized for speed and its browser's wasm for size, the server with no database engine but SQLite and the one its program names and, for Linux, no debug info, the browser's files with only the engine code its pages reach. The build replaces where it goes only once it is complete, and that must be empty or an earlier build.",
				"With --android or --ios, the app's pages as a phone's own views, with no JavaScript and no WebView: an experiment (D-063, D-158). An Android app needs the Android SDK (its build-tools and platform 36) and Java, which Android Studio brings, and a Kotlin compiler when it has Kotlin of its own in `android/` (`$ANDROID_HOME`, `$JAVA_HOME`, `$KOTLINC` say where, else Android Studio's); a clone of rocx's repository builds the phones' half itself, with the NDK (`$ANDROID_NDK`), Rust and Kotlin too. It is signed with the app's release key when `ROCX_ANDROID_KEYSTORE` (a PKCS12 keystore in base64) and `ROCX_ANDROID_KEYSTORE_PASSWORD` are in the environment or its `.env`, else with Android's debug key. An iOS one needs a clone and Xcode, and runs on the simulator alone.",
				"What a phone's app is told is kept in `mobile.properties`, beside `main.roc`, for both: `name=value` lines, `id`, `label`, `version` (`1.2.0`), `icon` (a square PNG, 512 pixels at least), `origin` (`none` for no server), `updates` and `google`. The flags below win over it for one build.",
			],
			options: [
				[
					{ flag: "(no mode)", what: "`dist/server` and `dist/static` (the app's `static/` and the browser's files, each that compresses with a brotli and a gzip copy the server sends): run `dist/server --static dist/static` behind a proxy that speaks TLS" },
					{ flag: "--image", what: "a container image of it, written by rocx (no Dockerfile, no Docker): one layer, `/app/server` and `/app/static`, a user to run as (65532), `/tmp`, and `/app/data` for a volume (a SQLite app's `data/app.db`); it runs in `/app` on PORT 8080, its settings environment variables. `<name>.tar`, after the app's directory: `docker load -i` takes it" },
					{ flag: "--static", what: "every page as a file, for a host with no server (GitHub Pages, a CDN): `/`, each page whose path has no params and each page they link to, as `<path>/index.html`, each with the answers to its reads; `404.html`, the app's `static/` and `rocx/` beside them. What only a server answers (writes, events, channels, pages behind a directory's middleware) is listed, and left out" },
				],
				[
					{ flag: "--out PATH", what: "where it goes (`dist`, or `<name>.tar` for --image)" },
					{ flag: "--target T", what: "for another machine (a musl one is a static Linux executable); this one's by default (its Linux for --image)" },
					{ flag: "--tag name:tag", what: "the image's name (the directory's, `:latest`, by default)" },
					{ flag: "--opt L", what: "speed, size or dev for all it builds; by default speed for the server, size for an app's wasm" },
					{ flag: "--base /path/", what: "where a static copy is served from, every URL under it (`/` by default)" },
					{ flag: "--route PATH", what: "a path a static copy has though no link reaches it: a page with params (`/blog/hello`), an endpoint's answer as a file (`/feed.xml`); again for more" },
					{ flag: "--built DIR", what: "a static copy of a build already made (its `server` and `client/static`)" },
					{ flag: "-- …", what: "what follows goes to a static copy's server while it answers" },
				],
				[
					{ flag: "--android", what: "an APK for arm64 phones, Android 10 and later: `<name>.apk`, after the app's directory" },
					{ flag: "--ios", what: "a bundle for the iOS simulator, iOS 17 and later: `<Name>.app`" },
					{ flag: "--origin URL", what: "the app's server, http:// or https:// (by default `origin` in `mobile.properties`, else rocx dev's on this machine: `http://10.0.2.2:8080` from Android's emulator, `http://127.0.0.1:8080` from the simulator)" },
					{ flag: "--no-server", what: "none: its pages and its data are on the phone, and a request it makes fails at once" },
					{ flag: "--label L", what: "its name on the phone (the directory's by default)" },
					{ flag: "--trust F", what: "a PEM file of certificate authorities it trusts beside the phone's (a test server's, a company's own)" },
					{ flag: "--id ID", what: "its application id on Android, its bundle id on iOS (`dev.rocx.example.<name>` by default)" },
					{ flag: "--google P", what: "Android: the server's path for signing in with Google, done with Google's account sheet (`/auth/google`; none by default, and `\"\"` for none)" },
					{ flag: "--handoff P", what: "Android: the server's path for signing in through a browser tab (`/auth/app` by default, `\"\"` for none)" },
					{ flag: "--updates A", what: "Android: where it finds its updates over the air: a path of its server (`/updates`), or the http:// or https:// address of a host of files; none by default. They are signed: `ROCX_UPDATES_KEY`, in the environment or the app's `.env`" },
					{ flag: "--update", what: "Android: an update for the installed app instead of an APK, files written into `static/updates` (or `--out`) to serve where `--updates` says; it starts at the app's next start (packages/device's `Updates` offers it sooner)" },
					{ flag: "--aab", what: "Android: an app bundle for Google Play instead of an APK, `<name>.aab`, signed with the app's release key as its upload key" },
					{ flag: "--shrink", what: "Android: its Kotlin as one dex, cut to what is used (R8), for an APK to ship" },
					{ flag: "--stories", what: "for a server built by `rocx generate --dev`: the same stylesheet, with the stories' styles" },
					{ flag: "--host-only", what: "for work on rocx's phone hosts: the app's Roc as last built" },
				],
			],
		},
		{
			name: "run",
			usage: ["rocx run [dir | <name>.apk | <Name>.app] [--android | --ios] [--device ID]", "         [--origin URL] [--path /page] [-- …]"],
			about: [
				"The app `rocx build --android` or `rocx build --ios` made, installed and opened: an APK on an emulator or a phone on USB (adb, the Android SDK's), a bundle on a booted simulator (Xcode's). In `dir` (here by default) it is the `.apk` or the `.app` there. One that is running is ended and opened afresh; what it stored stays. It builds nothing and starts no server: the app asks the one it was built for (`rocx dev`'s, by default).",
			],
			options: [
				[
					{ flag: "--android, --ios", what: "which, for a directory with both" },
					{ flag: "--device ID", what: "the device, by adb's serial (or `$ANDROID_SERIAL`), or the simulator's id or name; the only one running by default" },
					{ flag: "--origin URL", what: "another server than the one it was built for" },
					{ flag: "--path /page", what: "the page it opens at (`/` by default)" },
					{ flag: "-- …", what: "what follows goes to the app's start: `am start`'s words on Android, the app's arguments on iOS" },
				],
			],
		},
		{
			name: "generate",
			usage: ["rocx generate [dir]… [--client <out>] [--dev]"],
			about: [
				"Writes what rocx makes from apps' sources, and builds nothing, as `rocx dev`, `rocx check` and `rocx build` do first: the `.roc` beside each `.rocx` file, its markup as calls to the platform's `Html`; and for an app, `Generated/`: `Routes` (the router), `Paths` (typed links), `Api` and `Handlers` (the endpoints' contract and handlers), `Styles`, `App` (which `main.roc` completes), `Root` for an app with pages, `Content/<Name>` for each folder under `content/`, and packages' components in `Generated/<package>/`. For editors and scripts.",
				"A file is written only when what it says changes, so watchers don't loop; a `.roc` file it wrote whose `.rocx` is gone is deleted. It stops at the first markup problem, with its line and column, and refuses a folder with both a page and an endpoint: a page's endpoints go under `routes/api/`, at its path.",
			],
			options: [
				[
					{ flag: "--client OUT", what: "the browser's copy of the app too, into `OUT` (one app only): its endpoints without their handlers, `<NoHydration>`s without children, its `main.roc` (and `paged.roc`, the browser's program for an app with two or more pages) and `static/rocx/` (start.js, the runtime, the stylesheet)" },
					{ flag: "--dev", what: "the copy for `rocx dev`: the components' stories in it, the runtime not minified" },
				],
			],
		},
		{
			name: "check",
			usage: [
				"rocx check [dir] [--fix]",
				"rocx check --sql [dir] [--engine sqlite|turso] [--verbose] [-- server options…]",
			],
			about: [
				"The app in `dir` (here by default) checked from its sources, never an older build's files: `rocx generate` as `rocx dev` runs it, its hand-written Roc refused where it calls `Html.source_text` (only rocx puts text in a page as markup), then the compiler on the server's program and the browser's, each problem at its `.rocx` line. Code from an API rocx has removed is named at its line with what to write instead. Exit 1 on an error, 2 on warnings alone. Run it in CI.",
				"With --fix, first the moves that are mechanical are made in place, in the app's own `.roc` and `.rocx` files (not `Generated/`, `build/`, `dist/`, `.rocx/`, what rocx wrote, or what git ignores): a renamed import or call (`import device.Local` to `import device.Storage`, `use_submission!(…)` to `use_action!(…)`), a package that moved (the header too: `file_storage:` in place of `storage:`), a string that is a tag now (`method: \"PUT\"` to `method: Put`), `key??={…}` to `key={…}`. Each file and line changed is printed, then the app is checked as above, so what needed judgment is still named with what to write. Run it after `rocx upgrade`; run again, it changes nothing.",
				"With --sql, the app's SQL is checked by its own database engine, and its rows by the compiler: each statement written as a string at a `Db.all!`, `Db.one!`, `Db.maybe!` or `Db.run!` is prepared on a scratch database built from the app's migrations (a temporary file for SQLite and Turso; for Postgres, a database made and then dropped on the server `--database-url` names). SQL the engine refuses, parameters that don't match their statement and rows that don't fit their record are said at their lines; exit 1.",
			],
			options: [
				[
					{ flag: "--fix", what: "rewrite what rocx removed, where the new form is certain, before checking" },
					{ flag: "--sql", what: "the app's SQL, as above" },
					{ flag: "--engine E", what: "ask Turso about a SQLite app, or SQLite about a Turso app" },
					{ flag: "--verbose", what: "list what it can't check too, and why: SQL built at run time, and rows whose type it can't read" },
					{ flag: "-- …", what: "with --sql, what follows goes to the app's server (`--database-url`, `--env-file .env`): it reads no `.env` of its own" },
				],
			],
		},
		{
			name: "test",
			usage: ["rocx test [dir] [--browser]"],
			about: [
				"The app built from its sources as `rocx check` builds it, then its `expect`s run by rocx's compiler (`roc test main.roc`), each failure at its `.rocx` line: an app needs no `roc` of its own.",
				"Then its tests that do things (`Test.define`, D-218) and its stories (D-224: each `<story>`'s page asked for, and its own part of it checked by the story's `test` when it has one), in its server built as `rocx dev` builds it, started with `--dev --test` on a database of its own (a new SQLite file in build/rocx-test/; DATABASE_URL for a Postgres app): each test a request of its own, said as it ends. Exit 1 if one fails.",
			],
			options: [
				[
					{ flag: "--browser", what: "each story's page opened in Chromium's headless shell too, once its test in the server passed (D-258): as it loads and hydrates, and for two frames after, it must hydrate strictly, and nothing may reach `rocx:error` or come to the console as an error or a warning (what the page throws, an error or a warning it logs; what it says later isn't seen). A page that stops answering (a script that never ends) fails after 10 s, and the next story gets a new tab. The browser is `$CHROME`, else the newest Playwright keeps (`npx playwright install --only-shell chromium`); with none, rocx test says so and runs nothing. Chromium alone: not Gecko yet" },
				],
			],
		},
		{
			name: "routes",
			usage: ["rocx routes [dir] [--server] [--client]"],
			about: ["The app's routes: each method and path, and the middleware around it, outermost first."],
			options: [
				[
					{ flag: "--server", what: "only the endpoints" },
					{ flag: "--client", what: "only the pages (the error page too)" },
				],
			],
		},
		{
			name: "fmt",
			usage: ["rocx fmt [--check] <path>…"],
			about: [
				"Formats the Roc in each `.rocx` file, and each `.roc` file rocx didn't write, under the paths, with `roc fmt`: rocx's compiler (an installed version's, a clone's `.tools/roc-active`, else `$ROC`), else the `roc` on the PATH. Markup and the Roc in its holes stay as written: markup moves only with the code around it, and a `<pre>`'s or `<textarea>`'s text never moves.",
			],
			options: [[{ flag: "--check", what: "only say which files aren't formatted; exit 1 if any" }]],
		},
		{
			name: "lsp",
			usage: ["rocx lsp [--log <file>]"],
			about: [
				"A language server for `.rocx` files, on stdin and stdout (the Language Server Protocol), for an editor to start: the VS Code extension in `editors/vscode` does. It lowers each open `.rocx` buffer to the Roc rocx writes from it, as you type, and gives that Roc to the Roc compiler's own language server (`roc experimental-lsp`, rocx's compiler). What that server says comes back at the `.rocx` file's lines and columns: its problems, the type under the pointer, where a name is defined and used, renaming it, completion, a definition's type after its name (inlay hints) and its colours for names (semantic tokens). A buffer that doesn't transpile shows rocx's problem instead, and rocx's warnings show beside the compiler's. When another of the app's files keeps rocx from lowering a buffer (two route files at one path, say), the buffer's first line names that file and what is wrong there, until the editor tells of the fix: a save, or a file made, deleted or moved (`workspace/didChangeWatchedFiles`), in the app or in a package (a change in a package, or in a tree an app mounts, works out again every app with a file open). A file rocx wrote (under `Generated/`) shows nothing. The checks `rocx check` makes across the app's files (its routes, its contract, an API that is gone) aren't made here: the editor's check on save shows them.",
				"On a line with markup, a place is found by its word, the same time on the line: a tag's or an attribute's name, and text between tags, have no type. The app is the nearest folder above the file with `routes/` in it.",
			],
			options: [[{ flag: "--log <file>", what: "the Roc compiler's language server's stderr, to read when it fails" }]],
		},
		{
			name: "agents",
			usage: ["rocx agents [dir] [--force]"],
			about: [
				"Writes rocx's rules for coding agents into the app's `AGENTS.md` (made if missing), as a block between two markers, and a `CLAUDE.md` that imports `AGENTS.md` when the app has none. The block points at `.rocx/agents/guide.md`, the guide for the version of rocx the app builds with. Run it again after an upgrade: it rewrites the block and nothing outside it. `rocx check` says when the block is another version's, or was edited. `rocx new` writes both files.",
			],
			options: [[{ flag: "--force", what: "replace a block that was edited since rocx wrote it" }]],
		},
		{
			name: "render",
			usage: [
				"rocx render <url> [-o out.mp4] [-o out.webm] [-o frames/] [--player n|label]",
				"                  [--scale 2] [--from n] [--to n] [--crf 18]",
			],
			about: [
				"Films the video on the page at `url` (packages/video's `<Player>`) a frame at a time in Chromium's headless shell: each frame is the same however long it took to draw, so two renders are the same. ffmpeg writes `.mp4` (H.264) and `.webm` (VP9); a folder gets PNGs. Chromium is `$CHROME`, else Playwright's headless shell; ffmpeg is `$FFMPEG`, the one on the PATH, or Nix's (nixpkgs#ffmpeg-headless). The stories' catalog copies this command for a story.",
			],
			options: [
				[
					{ flag: "-o PATH", what: "a file to write (again for more): `.mp4`, `.webm`, or a folder ending in `/` for the frames as PNGs; `video.mp4` when none is given" },
					{ flag: "--player N|L", what: "the page's player to film: its index from 0, or its `aria-label` (the first by default)" },
					{ flag: "--scale N", what: "device pixels to a CSS pixel (2 by default: 1280 wide is 2560)" },
					{ flag: "--from N, --to N", what: "the stretch to film, by frame (the whole video by default)" },
					{ flag: "--crf N", what: "H.264's quality (18 by default; lower is better and bigger)" },
				],
			],
		},
		{
			name: "upgrade",
			usage: ["rocx upgrade [version]"],
			about: [
				"Installs a version of rocx (the latest by default) into `~/.rocx` and makes it the default; in an app (a `.rocx-version` here), moves the app onto it: its `.rocx-version` and its `.rocx` link. Every command on an app runs the version the app names, installed first if need be, so a team shares one version through its repository. Moving an app to a newer version, it says where the notes of the releases it moved past are: what each took away, with what to write instead, and the decisions made. Then `rocx check --fix` moves the app's code off what the new version removed, where the move is mechanical, and says the rest. A rocx from Nix leaves upgrading to Nix.",
			],
			options: [],
		},
		{
			name: "help",
			usage: ["rocx help [command]"],
			about: ["The commands by what they are for, or one command's page (`rocx <command> --help` too)."],
			options: [],
		},
		{
			name: "--version",
			usage: ["rocx --version"],
			about: ["Which rocx this is (an installed version's number, or a clone's commit), then the Roc compiler it runs and where it is."],
			options: [],
		},
	]

	## How wide a page's text is, at most, for a terminal.
	width : U64
	width = 96

	## Where an option's text starts, past its flag.
	flag_column : U64
	flag_column = 19

	## Whether `name` is a command the help has a page for.
	knows : Str -> Bool
	knows = |name| Help.pages.any(|each| each.name == name)

	## One command's page as text: its usage lines, what it does, and its options; "" for a name that
	## isn't one.
	page : Str -> Str
	page = |name|
		match Help.pages.find_first(|each| each.name == name) {
			Ok(found) => Help.text(found)
			Err(_) => ""
		}

	## A page as a terminal shows it: its text wrapped, its backticks gone.
	text : Page -> Str
	text = |found| {
		plain = |said| said.replace_each("`", "")
		about = found.about.join_map(|paragraph| [""].concat(Help.wrap(plain(paragraph), Help.width)))
		option = |each| {
			lines = Help.wrap(plain(each.what), Help.width - Help.flag_column)
			flag = "  ${each.flag}"
			first =
				if Text.length(flag) < Help.flag_column {
					"${Term.pad(flag, Help.flag_column)}${lines.first() ?? ""}"
				} else {
					"${flag} ${lines.first() ?? ""}"
				}
			[first].concat(lines.drop_first(1).map(|line| "${Str.repeat(" ", Help.flag_column)}${line}"))
		}
		options = found.options.join_map(|group| [""].concat(group.join_map(option)))
		Str.join_with(found.usage.concat(about).concat(options), "\n")
	}

	## `text`'s words in lines of at most `columns` (a word longer than that, on a line of its own).
	wrap : Str, U64 -> List(Str)
	wrap = |said, columns| {
		var $lines = []
		var $line = ""
		for word in said.split_on(" ").keep_if(|each| !each.is_empty()) {
			if $line.is_empty() {
				$line = word
			} else if Text.length($line) + 1 + Text.length(word) <= columns {
				$line = "${$line} ${word}"
			} else {
				$lines = $lines.append($line)
				$line = word
			}
		}
		if ($line.is_empty()) $lines else $lines.append($line)
	}

	## The overview: what rocx is, the commands by section, and where to read more.
	overview : Bool -> Str
	overview = |styled| {
		widest = Help.sections.join_map(|section| section.entries).map(|entry| Text.length(entry.usage)).fold(0, |most, n| if (n > most) n else most)
		lines = Help.sections.join_map(
			|section|
				[Term.bold(styled, section.title)]
					.concat(section.entries.map(|entry| "  rocx ${Term.pad(entry.usage, widest + 2)}${Term.dim(styled, entry.what)}"))
					.concat([""]),
		)
		Str.join_with(
			["${Term.bold(styled, "rocx")}: Roc Solid's command line", "", "Usage: rocx <command> [options]", ""]
				.concat(lines)
				.concat(["rocx help <command> (or rocx <command> --help) says more of one."]),
			"\n",
		)
	}

	## Writes the overview, or `name`'s page (the overview for a name that isn't a command).
	show! : Str => {}
	show! = |name| {
		styled = Stdout.is_terminal!() and (Env.var!("NO_COLOR") ?? "").is_empty()
		shown = if (Help.knows(name)) Help.page(name) else Help.overview(styled)
		_ = Stdout.line!(shown)
		{}
	}
}

expect Help.knows("build")
expect Help.knows("render")
expect !Help.knows("nope")
expect !Help.knows("lint") and !Help.knows("qr")
expect Help.overview(Bool.False).contains("  rocx build [dir]")
expect Help.wrap("one two three four", 9) == ["one two", "three", "four"]
expect Help.page("routes") == "rocx routes [dir] [--server] [--client]\n\nThe app's routes: each method and path, and the middleware around it, outermost first.\n\n  --server         only the endpoints\n  --client         only the pages (the error page too)"
# Every page fits a terminal of `width` columns, and every command the overview names has one.
expect Help.pages.all(|each| Text.lines(Help.text(each)).all(|line| Text.length(line) <= Help.width))
expect Help.sections.join_map(|section| section.entries).all(|entry| Help.knows(entry.usage.split_on(" ").first() ?? ""))
