## What the Rust host does for Roc (`server/host/src/hosted.rs`): general effects, which the
## platform's modules build on (`Db`, `Live`, `Log`, `Time`, `Tcp`, `Http`, `Random`, `AesGcm`,
## `P256`, `Env`, `Plugin`; and, in Roc, `Actor`, the migrations; and the packages' plugins: jobs
## and cron, email). An error here is the host's message.
Host := [].{

	## An event on the server's log (stderr, `Log`): its level (0 debug, 1 info, 2 warn, 3 error),
	## its message, and its fields as JSON (an object), or "" with none. The host formats it, as
	## it does its own lines, pretty or as JSON (as `ROCX_LOG` says, or else pretty on a terminal
	## and JSON elsewhere), on a thread of its own.
	log! : U8, Str, Str => {}

	## Under `--dev`, the places a person may want to open, as the platform gathers them from the
	## plugins as it starts (D-111): a line each, its label, a tab, then its path (or a whole URL).
	## The server lists them under its address.
	dev_links! : Str => {}

	## Writes to the response of the stream this thread is sending; whether its client is still
	## there to read it.
	send! : Str => Bool

	## Waits so many milliseconds, or less if the client of the stream this thread is sending goes.
	sleep! : U64 => {}

	## Milliseconds since the Unix epoch.
	now_millis! : {} => U64

	## The offset from UTC, in seconds, of the IANA time zone named (`Europe/Warsaw`) at a moment
	## (milliseconds since the epoch), summer time counted; an `Err` for a name it doesn't know.
	zone_offset! : Str, I64 => Try(I64, Str)

	## Nanoseconds since the Unix epoch, on a clock that doesn't go back while the server runs: the
	## system clock's when the server started, plus a steady clock's time since.
	now_nanos! : {} => U64

	## A setting the server was started with: `database_url` (`--database-url`), `dev` ("yes" with
	## `--dev`), `debug` ("yes" with `--debug`), `test` ("yes" with `--test`), `public_url`
	## (`--public-url`, or else where it listens), `listening_url` (where it listens). Empty when it
	## wasn't given.
	setting! : Str => Str

	## Whether the server is stopping: a background loop's cue to end.
	stopping! : {} => Bool

	## The inline `expect`s that failed in this call so far, taken: a JSON array of what the
	## compiler reported for each (a test's, `Test`, D-218).
	expects_failed! : {} => Str

	## Runs `run` every `ms` milliseconds once the server has started, each run a call of its own
	## (D-151), `ms` after the last one ended, until `clear_interval!` names it or the server stops:
	## its number. The host keeps `run`. Only while the server starts (the app's `init!`, the
	## plugins' starts): anywhere else it crashes the call, as one that crashed would free `run`.
	set_interval! : U64, Box(() => Str) => U64

	## Stops interval `id` (`set_interval!`'s number), after its run under way; one that isn't there
	## any more is left as it is.
	clear_interval! : U64 => {}

	## Runs `run` once as the server stops, after its intervals' last runs have ended, a call of its
	## own, in the order these were given (D-151). Only while the server starts, as
	## `set_interval!`.
	on_stop! : Box(() => Str) => {}

	## Runs a part of the app (a plugin's call, `<plugin>.<name>`) in a call of its own, as
	## `isolated_for_host!`, within
	## `limit_ms` milliseconds (0: no limit): its answer (status 0), why it failed (1), the crash
	## that ended it (2), or "timed out after …" (3: the first effect that waited past the limit cut
	## it off). The call has its own context (its transaction, its rooms), and what it allocated is
	## freed if it crashes or is cut off.
	isolated! : Str, Str, U64 => { status : U8, out : Str }

	## The app's actors' methods (`program.actors`), given as the platform starts: a line each, its
	## kind, its name and its lane (`normal` or `urgent`: `Actor.Lane`), between tabs. A message to a
	## kind none of them is of is refused; an urgent method's go to its actor's urgent mailbox.
	actor_methods! : Str => {}

	## A plugin's file (`Plugin.File`), given as the platform starts: the host answers `GET` and
	## `HEAD` at `url` (`/rocx/plugins/push/push.js`, `/push-sw.js`) with `body`, or its brotli or
	## gzip copy (made now, where its type compresses, D-245) for a request that takes it, its
	## `content_type` and an ETag of what it sends, before the app (and its middleware) sees the
	## request; any other method, 405.
	plugin_file! : Str, Str, List(U8) => {}

	## The plugins' scripts, a URL a line (`/rocx/plugins/audio/audio.js`), given as the platform
	## starts: every page the host renders loads each, a `<script type="module">` before start.js.
	page_scripts! : Str => {}

	## Asks the actor of kind `kind` called `key`, its message as JSON: its reply (JSON), once it has
	## handled the messages before it (`actor_for_host!` runs its turn); or why there is none: the
	## message isn't one it takes, it crashed, it is waiting on this call's actor (refused at once),
	## or it hasn't answered in 30 s.
	actor_ask! : Str, Str, Str => Try(Str, Str)

	## Sends the actor of kind `kind` called `key` a message (JSON), answered by no one: one it
	## doesn't take is logged as an error.
	actor_tell! : Str, Str, Str => {}

	## Sends the actor of kind `kind` called `key` a message (JSON) in `ms` milliseconds, as the timer
	## numbered `timer` (`actor_cancel!`). The host keeps it in memory; with a database, the platform
	## keeps its row (`ActorTimers`), which the host deletes once its turn has ended.
	actor_after! : Str, Str, U64, Str, U64 => {}

	## Stops a timer whose message hasn't been handled: waiting, or fired with its turn still to come.
	actor_cancel! : U64 => {}

	## A value the server keeps in its memory, by name (an `Err` when it has none): what the
	## platform's start keeps (`Registry`). Set a handful of times: each value set stays.
	store_get! : Str => Try(Str, Str)

	store_set! : Str, Str => {}

	## The text under a key in the server's key-value store (`Kv`), a list as a JSON array; an `Err`
	## when there is none, or it has expired.
	kv_get! : Str => Try(Str, Str)

	## Keeps text under a key for so many milliseconds (0: until the server stops).
	kv_set! : Str, Str, U64 => {}

	## Forgets a key.
	kv_delete! : Str => {}

	## The text under a key, forgotten as it is read: one caller gets it.
	kv_take! : Str => Try(Str, Str)

	## Keeps text under a key only if nothing is there: whether it did.
	kv_add! : Str, Str, U64 => Bool

	## Replaces the text under a key with another, for so many milliseconds, only if it is still
	## the text given: whether it did (D-043).
	kv_swap! : Str, Str, Str, U64 => Bool

	## Adds to the integer under a key (0 if none, its time to live starting then): the new value,
	## as text, or why it can't (what is there isn't an integer).
	kv_increment! : Str, I64, U64 => Try(Str, Str)

	## Puts text at the front of the list under a key, keeping so many of the newest.
	kv_push! : Str, Str, U64, U64 => {}

	## A random number from the operating system.
	random_u64! : {} => U64

	## So many random bytes from the operating system.
	random_bytes! : U64 => List(U8)

	## AES-256-GCM under a 32-byte key (`AesGcm`): the nonce (fresh, random), the ciphertext and the
	## tag. An `Err`'s `code` (D-207) is 1 for a key of the wrong size; 0 for anything else, which
	## `why` says.
	aes_gcm_seal! : List(U8), List(U8) => Try(List(U8), { code : U8, why : Str })

	## What `aes_gcm_seal!` sealed; `Err` code 1 for a bad key, 2 when it wasn't sealed under this
	## key or was changed.
	aes_gcm_open! : List(U8), List(U8) => Try(List(U8), { code : U8, why : Str })

	## AES-GCM with the caller's 12-byte nonce (`AesGcm.seal_with_nonce!`): AES-128 under a 16-byte
	## key, AES-256 under a 32-byte one; the ciphertext, then the tag; `Err` code 1 for a bad key, 3
	## for a bad nonce.
	aes_gcm_seal_with_nonce! : List(U8), List(U8), List(U8) => Try(List(U8), { code : U8, why : Str })

	## ECDH on P-256 with a key pair made for this call alone (`P256.ecdh!`): its public key (65
	## bytes, uncompressed), then the 32-byte secret it shares with the peer's; or "bad key" when
	## the peer's isn't an uncompressed point on the curve.
	p256_ecdh! : List(U8) => Try(List(U8), Str)

	## A new P-256 key pair from the system's random bytes (`P256.generate!`): its public key (65
	## bytes, uncompressed), then its private key (the 32-byte scalar). It crashes the call only
	## when the operating system gives no random bytes, as `random_bytes!` does.
	p256_generate! : {} => List(U8)

	## ES256 (`P256.sign!`): the signature of the message (the third) by the private key (the first,
	## 32 bytes) whose public key is the second (65 bytes), 64 bytes, `r` then `s`; or "bad key"
	## when the keys aren't a pair.
	p256_sign! : List(U8), List(U8), List(U8) => Try(List(U8), Str)

	## A new hash of a password (`Password.hash!`, the first) with the memory in KiB (the second) and
	## passes (the third) it gives, which the host keeps in bounds (OWASP's least memory for the
	## passes, at most 10 passes and 1 GiB, said once when it had to): Argon2id, version 19, one
	## lane, a 16-byte random salt, as a PHC string (`$argon2id$v=19$m=19456,t=2,p=1$…`); an `Err`
	## only when the host failed (no random bytes, no runtime), which says why.
	password_hash! : Str, U32, U32 => Try(Str, Str)

	## Whether a password (the first) is the one a stored hash (the second) was made from
	## (`Password.check!`), against the memory and passes `password_hash!` is given now (the third
	## and fourth): 1 when it is and the hash is what `password_hash!` makes with them, 2 when it is
	## but the hash is older (bcrypt, or Argon2 with other settings), 0 when it isn't, the hash can't
	## be read (or costs more than the bounds), or the host failed. An unreadable hash takes as long
	## as a real one.
	password_check! : Str, Str, U32, U32 => U8

	## The process's environment variable `name` (an `Err` when it has none).
	env_var! : Str => Try(Str, Str)

	## A request to another server (`Http`): its method, URL, headers (`name: value` a line) and
	## body; given up after `timeout_ms` (0: never), refused past `max_bytes` of body (0: any size),
	## redirects followed if `follow`, through the proxy `via` says (`env`: the environment's,
	## `direct`: none, `via <url>`: that one). Any status is an answer, its headers a `name: value` a
	## line; an `Err` means there was none, its `code` saying why (D-207): 1, no whole answer in time;
	## 2, a body over `max_bytes`; 0, anything else, which `why` says.
	http_send! : Str, Str, Str, List(U8), U64, U64, Bool, Str => Try({ status : U16, headers : Str, body : List(U8) }, { code : U8, why : Str })

	## Another app's server half answers a request (`Wasm`, server/host's wasm.rs): its module (a
	## path), its data directory, the URLs it may fetch (prefixes, a line each), then the request's
	## method, target, headers (a `name: value` a line) and body. Its status, headers (a line each)
	## and body; an `Err` says why it gave none: `migrated` false when the directory hasn't had the
	## module's migrations (`why` names them, a line each); `busy` when the space's one instance
	## stayed busy with other requests for as long as a request waits (ten seconds); else no such
	## module, its start failed, it stopped, or this host was built without the `wasm` feature.
	wasm_respond! : Str, Str, Str, Str, Str, Str, List(U8) => Try({ status : U16, headers : Str, body : List(U8) }, { busy : Bool, migrated : Bool, why : Str })

	## Runs a program (`Cmd`, no shell) to its end: in a directory ("" for the server's), with
	## environment variables added (`NAME=value`), `stdin` as its input. `mode` 0: its stdout and
	## stderr kept apart (`out`, `err`); 1: both in one pipe, in the order it wrote them (`out`); 2:
	## neither kept. Killed with what it started after `limit_ms` (0: never), its code then 137;
	## each output kept to `cap` bytes (0: all), a line saying where it was cut. Its exit code is
	## 128 plus the signal's number when a signal ended it; an `Err` says why it couldn't start.
	cmd_run! : Str, List(Str), Str, List(Str), Str, U8, U64, U64 => Try({ code : I32, out : Str, err : Str }, Str)

	## Whether something is at the path (`File`; a symbolic link is followed).
	file_exists! : Str => Bool

	## Whether the path is a directory.
	file_is_dir! : Str => Bool

	## The file's modification time in nanoseconds since the epoch; 0 when there is none.
	file_modified! : Str => U64

	## The file's text.
	file_read! : Str => Try(Str, Str)

	## The file's bytes.
	file_read_bytes! : Str => Try(List(U8), Str)

	## Writes the file, its directory made first.
	file_write_file! : Str, Str => Try({}, Str)

	## Writes the file's bytes, its directory made first.
	file_write_bytes! : Str, List(U8) => Try({}, Str)

	## Makes the file with this text, only if nothing is there (`O_EXCL`): `True` when it made it,
	## `False` when something was there already.
	file_create_new! : Str, Str => Try(Bool, Str)

	## Renames a file or directory (atomically, on one file system).
	file_rename! : Str, Str => Try({}, Str)

	## The path with every symbolic link resolved, absolute.
	file_real_path! : Str => Try(Str, Str)

	## The directory and every one above it that is missing.
	file_make_dirs! : Str => Try({}, Str)

	## A directory's entries, their names alone, sorted by their bytes.
	file_list! : Str => Try(List(Str), Str)

	## Deletes a file, or a directory and everything in it; nothing when there is nothing there.
	file_delete! : Str => Try({}, Str)

	## Copies a file, or a directory and everything in it, to `to` (made, with what it is in).
	file_copy! : Str, Str => Try({}, Str)

	## Makes `link` a symbolic link to `target` (as given), in place of a link or a file there
	## (never a directory): made beside it and renamed into place.
	file_symlink! : Str, Str => Try({}, Str)

	## Migrates a data directory for a module (`Wasm.migrate!`): its module, its directory, the URLs
	## it may fetch. `Err` says why it couldn't.
	wasm_migrate! : Str, Str, Str => Try({}, Str)

	## The same request, its answer's body kept for this call to read in chunks (`http_read!`): `<id>
	## <status>`, a line break, then its headers, a `name: value` a line. The time limit runs to the
	## body's last byte, and `max_bytes` counts every chunk. Its `Err` is `http_send!`'s.
	http_open! : Str, Str, Str, List(U8), U64, U64, Bool, Str => Try(Str, { code : U8, why : Str })

	## The next chunk of an answer's body this call keeps (`http_open!`), as it comes: `[]` at its
	## end; or why it broke off, as `http_send!` says it. After either, the host has let it go.
	http_read! : U64 => Try(List(U8), { code : U8, why : Str })

	## Lets go of an answer's body this call keeps before its end: its connection is closed (unless
	## the rest of it has come already). The host lets go of what a call keeps when the call ends.
	http_close! : U64 => {}

	## Opens the app's database at a URL (`postgres://…`, `sqlite:<path>` or `turso:<path>`). The
	## platform's start calls it once, before anything reads.
	db_open! : Str => Try({}, Str)

	## The database the server opened, as a code `Db.engine!` makes a tag: 1 Postgres, 2 SQLite, 3
	## Turso, 0 for none.
	db_flavor! : {} => U8

	## The rows a statement reads, as a JSON array of objects (a column's name, its value), for
	## the parameters in `params`, a JSON array of text, integers, booleans, nulls and decimals
	## (`{"dec":"12.5"}`; Postgres is sent each as text, which it reads as the type its place wants;
	## SQLite and Turso bind each as it is, a decimal as a `real`).
	db_query! : Str, Str => Try(Str, Str)

	## How many rows a statement changed.
	db_execute! : Str, Str => Try(U64, Str)

	## Runs statements, one after another, with no parameters (a migration).
	db_script! : Str => Try({}, Str)

	## Begins a transaction on a connection this call keeps (every statement goes to it) until it
	## commits or rolls back. A call that ends with one open rolls it back. Inside the one the call
	## has open, it begins a level of it instead (D-076): a savepoint, which `db_commit!` releases
	## and `db_rollback!` rolls back to, the transaction around it going on.
	db_begin! : {} => Try({}, Str)

	db_commit! : {} => Try({}, Str)

	db_rollback! : {} => {}

	## Whether the call's last transaction, rolled back, lost to another's write to the same row,
	## or needed to be exclusive (it changed the schema): on Turso's MVCC (D-049), where
	## transactions write at once. `Db.transaction!` runs its body again. Never for a level inside
	## a transaction still open (D-076): the whole transaction runs again, from its outermost level.
	db_conflicted! : {} => Bool

	## From now until this call ends, it hears what is notified on `channel` (`db_notify!`, or
	## Postgres's `pg_notify`) as messages on the topic `db:<channel>` (`live_next!`).
	db_listen! : Str => Try({}, Str)

	## Tells `channel`'s listeners a payload: when this call's transaction commits (never, if it
	## rolls back), or at once outside one.
	db_notify! : Str, Str => Try({}, Str)

	## Keeps bytes at a key under a root (`file:<dir>`, `memory:<name>`), with their content type,
	## in place of what was there (`Blobs`, D-047).
	blob_put! : Str, Str, List(U8), Str => Try({}, Str)

	## The bytes at a key, whole. An `Err`'s `code` is 1 when nothing is there (D-207); 0 for
	## anything else, which `why` says.
	blob_get! : Str, Str => Try(List(U8), { code : U8, why : Str })

	## So many bytes at a key from an offset (fewer at its end), and its size; `Err` as `blob_get!`'s.
	blob_range! : Str, Str, U64, U64 => Try({ bytes : List(U8), size : U64 }, { code : U8, why : Str })

	## A key's size, content type and ETag; `Err` as `blob_get!`'s.
	blob_head! : Str, Str => Try({ size : U64, content_type : Str, etag : Str }, { code : U8, why : Str })

	## The bytes at a key gone (none is no problem).
	blob_delete! : Str, Str => Try({}, Str)

	## The keys' bytes joined in order, kept at another key with a content type; `Err` as
	## `blob_get!`'s, its code 1 when one of them isn't there.
	blob_compose! : Str, List(Str), Str, Str => Try({}, { code : U8, why : Str })

	## The keys under a root that start with a prefix, in order.
	blob_keys! : Str, Str => Try(List(Str), Str)

	## Whether a root can be written (a directory made when missing).
	blob_check! : Str => Try({}, Str)

	## A root's secret for signed URLs when its URL gives none: drawn once, kept while the server
	## runs.
	blob_secret! : Str => Str

	## Sends `message` to every call listening to `topic`.
	live_publish! : Str, Str => {}

	## From now until this call ends, it hears what is published on `topic`.
	live_listen! : Str => {}

	## This call is in `room` until it ends; joining and leaving are published on `room`.
	live_join! : Str => {}

	## How many calls are in `room`.
	live_count! : Str => U64

	## The next message on a topic this call listens to (`status` 0), or nothing within `ms`
	## milliseconds (1), or the stream's client has gone, or the server is stopping and this is a
	## background loop (2).
	live_next! : U64 => { status : U8, topic : Str, message : Str }

	## A connection to `host` at `port`, over TLS if `tls` (the server's name checked against the
	## web's certificate authorities): its id, which the call that made it owns; it is closed when
	## that call ends, if not before.
	tcp_connect! : Str, U16, Bool => Try(U64, Str)

	## Goes on over TLS (SMTP's STARTTLS), checking that the server is `host`.
	tcp_start_tls! : U64, Str => Try({}, Str)

	tcp_write! : U64, List(U8) => Try({}, Str)

	## The running call's trace (D-199, `Trace`): opens a span, named, with attributes (a JSON
	## object), the child of the current one, or the first of a trace of its own.
	trace_open! : Str, Str => {}

	## Opens a span that begins a trace of its own, or continues the one carried (what
	## `trace_current!` gave another call; "" for none), named, with attributes.
	trace_start! : Str, Str, Str => {}

	## Closes the innermost span: it goes to every subscriber.
	trace_close! : {} => {}

	## Adds attributes (a JSON object) to the innermost span.
	trace_set! : Str => {}

	## Adds attributes (a JSON object) to the trace's baggage: every span of it carries them.
	trace_baggage! : Str => {}

	## Marks the innermost span as an error, saying why.
	trace_fail! : Str => {}

	## The current span, as text another call continues its trace from; "" outside a trace.
	trace_current! : {} => Str

	## From now on, the spans that finish are kept for this subscriber too (an exporter).
	trace_subscribe! : Str => {}

	## The spans finished since the subscriber last took them: `{"spans":[…],"dropped":n}`.
	trace_take! : Str => Str

	## Exactly so many bytes. An `Err`'s `code` (D-207) is 1 when the connection ends first; 0 for
	## anything else, which `why` says.
	tcp_read_exactly! : U64, U64 => Try(List(U8), { code : U8, why : Str })

	## What has come, up to so many bytes, waiting for some; none once the connection has ended.
	tcp_read_up_to! : U64, U64 => Try(List(U8), Str)

	## Up to and including the next `byte`; `Err` as `tcp_read_exactly!`'s.
	tcp_read_until! : U64, U8 => Try(List(U8), { code : U8, why : Str })

	## What has come, up to so many bytes, as soon as any comes, waiting so many milliseconds at
	## most: `Err` code 2 when none came in that time (the connection still open, nothing lost);
	## none once the connection has ended.
	tcp_read_within! : U64, U64, U64 => Try(List(U8), { code : U8, why : Str })

	tcp_close! : U64 => {}

	# ---- Signals: what the signals modules (Html, Solid, Show, For, Context, Server, Call, copied
	# from web/platform) ask of a host. Here the host renders a page of components on the server
	# with the one engine (rocx-engine's server mode, `engine/src/server.rs`, whose `hosted.rs`
	# defines these, D-158): each hole run once, nothing tracked, nothing waiting. Each declared
	# as web/platform/Host.roc declares it (server/test/host-entries.test.mjs checks). ----

	## The id of something the engine keeps values of type `a` for, as web/platform/Host.roc says.
	Kept(a) := [Kept(U64)]

	## Keeps a computation, handler or fallback; its id goes in the markup's JSON.
	keep! : Box(() => Str) => U64
	signal_new! : Box(() -> a) => Kept(a)
	signal_get! : Kept(a) => Box(() -> a)

	## On the server a signal isn't written: a handler never runs.
	signal_set! : Kept(a), Box(() -> a) => {}

	## Makes a memo from its computation, and runs it.
	memo_new! : Box(() => Str) => U64

	## The running memo's value; `same` (a store's selection, equal to the value it had) means
	## nothing here: the server computes a memo once.
	memo_done! : Box(() -> a), Bool => {}

	## The memo's value, or the failure it failed with.
	memo_get! : Kept(a) => Box(() -> a)

	## A selector (`Solid.create_selector!`): its computation, run once (the server renders final
	## values), answers its source's key; its id.
	selector_new! : Box(() => Str) => U64

	## Whether `key` is the selector's key.
	selector_is! : U64, Str => Bool

	## A template's state (`Html.template`, D-084): always 0 here, the markup itself (the server
	## renders a page's HTML once; templates are for the browser).
	template! : Str => U32

	refresh! : Box(() => Str) => {}

	## False: the server renders final values, so nothing it renders is computed again.
	is_pending! : Box(() => Str) => Bool

	## Fails the caller, with why: the nearest <Errored> shows it.
	fail! : Str => {}
	event_value! : {} => Str

	## The event a handler runs for, as a value the engine reads from what the runtime said
	## (D-233), so that no app's Roc parses numbers or JSON for it: what shows of an element
	## (`on:viewport`), how far it has gone through the screen (`on:passing`), where the pointer is
	## (`on:point`), a turn of the wheel (`on:wheel.turn`), what a drag carries (`.data`) and the
	## files dropped, pasted or chosen (`.files`). Outside an event, each is 0s or empty.
	event_viewport! : {} => { top : U64, left : U64, width : U64, height : U64 }
	event_passing! : {} => { through : Dec, within : Dec }
	event_point! : {} => { x : Dec, y : Dec }
	event_turn! : {} => { x : Dec, y : Dec, dx : Dec, dy : Dec }
	event_drag_items! : {} => List({ type : Str, value : Str })
	event_files! : {} => List({ name : Str, type : Str, size : U64, url : Str })

	## In an <Errored> fallback: the boundary, and what failed.
	boundary! : {} => U64
	problem! : {} => Str
	retry! : U64 => {}

	## A `.map`'s rows (`Html.rows!`, D-071): its id; a row's index; and a row's item, by its key
	## (`same`, the item equal to what it was, means nothing here: a list is read once; every row is
	## new, so it answers false); the row's item, or `fallback` for a new row.
	for_new! : {} => U64
	row_index! : U64, Str => U64
	row_set! : U64, Str, Box(() -> a), Bool => Bool
	row_get! : Kept(a), Str => Box(() -> a)
	row_last! : U64, Str, Box(() -> a) => Box(() -> a)

	## A `.map`'s keys as its rows take them (D-232): each once, the second of two equal keys
	## `<key>#1`, the third `<key>#2`, and so on.
	row_keys! : List(Str) => List(Str)

	## A context's value, given by a provider, by its id.
	context_value! : Box(() -> a) => U64

	## The id of the value the nearest provider of the named context gives, or 0 with none.
	context_find! : Str => U64
	context_get! : Kept(a) => Box(() -> a)

	## The request being answered, as HTTP writes it: `METHOD target`, a header a line
	## (`name: value`), a blank line, then its body.
	request! : {} => Str

	## The request's path, and its query after a `?`, a trailing slash dropped: `Router.location!`.
	location! : {} => Str

	## The browser's (`Router.page!`, D-226): which of the app's pages the document on screen is. On
	## the server, a number past any list's end: its root has the route table.
	page! : {} => U64

	## The number of the page being rendered, among the app's pages (`Router.set_page!`, D-226):
	## noted for the document's bootstrap (`data-page`), where the browser's paged root reads it.
	set_page! : U64 => {}

	## The app, as its root renders (`Generated/Root.roc`, D-040): the build's id, which the page's
	## bootstrap carries (`data-build`), whether rocx built it with `--dev`, and its route table (the
	## browser's; the server keeps only the build).
	app! : Str, Bool, Str => {}

	## Navigating is the browser's (`Router.navigate!`): on the server no handler runs, and it does nothing.
	navigate! : Str, Bool, Bool => {}

	## A `<Navigate href>` rendered (D-040): the page answers with a 303 to `href` instead of itself,
	## as a redirect a read met while it rendered does (the first one).
	redirect_page! : Str => {}

	## Bool.False: on the server no navigation is on its way.
	is_routing! : {} => Bool

	## A `Router.use_before_leave!` listener: on the server no navigation happens, so it is let go of.
	before_leave! : Box(() => Str) => {}

	## Leaving is the browser's (`Leave.prevent!`, `Leave.retry!`): on the server, nothing.
	leave_prevent! : U64 => {}
	leave_retry! : U64, Bool => {}

	## The status the page being rendered is answered with (`<HttpStatusCode>`).
	status! : U16 => {}

	## A `<Lazy>` part rendered (`Html.lazy`, D-254), by its name: noted for the document's
	## bootstrap, which names the chunks of the app's wasm the part loads with the page's.
	part! : Str => {}

	## A component's request, or its listening to events: the browser's, from a handler; never run
	## while the server renders.
	fetch! : Str, Str, Str, Str => Str
	listen! : Str, Box(() => Str) => {}

	## A channel's subscription, what is said on it, a resync: the browser's (`Endpoint.subscribe!`,
	## `say!`, `resync!`); on the server, nothing (its box is let go of).
	subscribe! : Str, Box(() => Str) => {}
	say! : Str, Str => {}
	resync! : Str => {}

	## A component's timers: the browser's. Rendering, the server starts none (the id is 0), and
	## clearing one does nothing.
	timeout! : U64, Box(() => Str) => U64
	interval! : U64, Box(() => Str) => U64
	clear_timer! : U64 => {}

	## A component's frames (`on_frame!`, D-183): the browser's and the phones'. Rendering, the server
	## runs none (its box is let go of).
	frames! : Box(() => Str) => {}

	## A mistake in the app's code that the platform works around (`ErrorLog.unwritten!`), said once
	## for each key at warn on the server's log, as the browser says it on the console.
	warn! : Str, Str => {}

	## A call of the page's own function (`Browser.call!`): a handler's, in the browser. The server
	## renders without it, so it fails here.
	browser_call! : Str, Str => {}

	## A question for the page's own function (`Browser.ask!`, D-159). The server renders without a
	## page, so nothing answers: "".
	browser_ask! : Str, Str => Str

	## Effects and cleanups are the browser's: on the server none runs (their boxes are let go of),
	## since nothing they would undo started.
	effect_new! : Box(() => Str) => {}
	cleanup! : Box(() => Str) => {}

	## The flash a plain form's post came back with (`Server.flash!`), which Roc took from the store
	## (`FlashStore`): noted for the page (a script the browser reads), and given back. Given "", the
	## flash this render noted already, or "": a page may read it in several places, and the store
	## gives it once.
	flash! : Str => Str

	## The runtime's form submissions are the browser's: none on the server.
	action! : Str => {}

	## An `Action.on_submit!` function: on the server nothing is sent, so it is let go of.
	on_submit! : Str, Box(() => Str) => {}
	submission! : Str => Str
	submission_clear! : Str => {}
	submissions! : Str => Str
	submit! : Str, Str, Str, Str, Str => {}
	submission_drop! : Str, U64 => {}

	## The document's title, as a `<Title>` says it while the server renders: noted for the page,
	## whose `<head>` gets it, the last one rendered's (`<title data-rocx>`).
	title! : Str => {}

	## A `<Meta>`, `<Link>` or `<Style>` while the server renders: its key (a later one with the same
	## key takes its place; "" for none) and its markup, noted for the page's `<head>`, before
	## `</head>`, in the order they ran.
	head! : Str, Str => {}

	## While a request is answered: the reads its submission has read again in the browser, as JSON
	## (`["/board"]`), said in the answer (`x-rocx-revalidate`). Elsewhere, nothing.
	revalidate! : Str => {}

	## Submissions and optimistic writes are the browser's: nothing on the server.
	submission_retry! : Str, U64 => {}
	optimistic_set! : Kept(a), Box(() -> a) => {}
	guess! : Kept(a), Box(() -> a) => {}

	## An optimistic store's guesses: the browser's, so on the server `fallback`, as there are none.
	guess_at! : Kept(a), U64, Box(() -> a) => Box(() -> a)

	## `Solid.untrack!`: the running computation's reads aren't tracked from `Bool.True` on, until
	## `Bool.False`. The server tracks nothing, but a hole whose reads were all untracked is static.
	untrack! : Bool => {}

	## A dev build's `Html.read_at!`: in the browser, where the read a component's body is making is.
	## The server warns of none: it answers "".
	read_at! : Str => Str

	## An effect's options (`create_render_effect!`, `create_effect_with!`): the browser's; no effect
	## runs on the server.
	effect_options! : Bool, U64 => {}

	## The running memo's value, or `fallback` when it has none yet: on the server, `fallback`, as a
	## memo is computed once there.
	memo_last! : Box(() -> a) => Box(() -> a)

	## A signal's value: on the server no handler writes one.
	signal_latest! : Kept(a) => Box(() -> a)

	## `Solid.update!`'s reads of a handler's own writes (D-094): no handler runs on the server, so
	## it does nothing.
	own_writes! : Bool => {}
}
