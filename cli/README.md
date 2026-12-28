# The command-line platform

The Roc platform rocx itself is built on: `rocx-cli/*.roc`, compiled against it, is `bin/rocx`. You
need this README only to work on rocx. Apps never use this platform: they run on the server
platform (`server/`) and the browser platform (`web/`).

It is a platform for programs that work on files and run other programs, and that may watch a
directory tree while a server they started runs beside them, which is what `rocx dev` does (D-062),
or ask that server for its pages, which is what `rocx build --static` does (D-073), or cut an app's
wasm by page, which is what `rocx build` does (D-226), or drive a browser over a WebSocket, which is
what packages/headless does for `rocx render` (D-128). `cli/platform` is its Roc; `cli/host` is its
host, in Rust, using the C library, a brotli encoder and the splitter (`split/`).

| Module | What |
|---|---|
| `Stdout`, `Stderr`, `Stdin` | `line!` and `write!`, each a `Try`, so a caller's `?` reads as on other platforms; `Stdin.read_to_end!`, all of stdin; `Stdin.line!`, one line (`EndOfInput` after the last); `Stdin.listen!` and `Stdout.message!`, messages (below); `is_terminal!` on each, whether someone is typing or reading (not a file or a pipe) |
| `Env` | `cwd!`, `var!`, `exe_path!`, `pid!`, `alive!` (whether a process is running) |
| `File` | `exists!`, `is_dir!`, `modified!` (nanoseconds), `read!` (text), `read_bytes!` (an image, a wasm module), `write!` (its directory made first), `write_bytes!`, `create_new!` (only if nothing is there), `lock!(path)` (an exclusive `flock`, held until the program ends however it ends, so none is left behind: `rocx dev`'s, D-240; `Held` with what the holder wrote), `rename!`, `real_path!`, `make_dirs!`, `list!` (sorted), `delete!` and `copy!` (a file or a tree), `symlink!(target, link)` (in place of a link or a file there, never a directory), `brotli!(from, to)` (a file's copy compressed at brotli's best: a release's, D-229) |
| `Cmd` | a command built up (`arg`, `args`, `cwd`, `env`, `clear_env`, `stdin`, `log`), run without a shell: to its end with stdout and stderr apart (`output!`), in one pipe in the order written (`merged!`) or on this program's own output (`status!`); started beside this program (`spawn!`, its output in the `log` file if it has one), or beside it and talking (`talk!`, messages below); or run in its place (`exec!`) |
| `Lock` | `note!(lock, text)`: the locked file's text replaced through its locked descriptor, for whoever finds it held |
| `Http` | `get!(url, headers)`: a GET over plain HTTP/1.1 of a server on this machine (`rocx build --static` asks the app's server for its pages, D-073): its status, `Content-Type` and body (a chunked one put together); `post!(url, headers, body)`, a POST answered the same way (`rocx test` runs each test with one, D-218); `free_port!`, a port nothing listens on; `port_taken!(port, on)`, whether a server on this machine has one, where it would listen (`Loopback`, or `Everywhere` for `--lan`; `rocx dev` asks before it serves there, D-234) |
| `WebSocket` | `connect!(url)` to a server on this machine (plain `ws://`); `request!(socket, object, ms)` sends a JSON object with an `id` the socket numbers (1, 2, 3…) and waits for the message whose top-level `id` answers it (the DevTools protocol's, WebDriver BiDi's and JSON-RPC's way); `receive!(socket, ms)`, the oldest message still waiting (a protocol's events); `send!`, `close!` |
| `Wasm` | an app's wasm (D-279), made of what `roc build` and the linker write: `object!`, the app's object ready to link; `app!`, `app.wasm`, cut by page into chunks where it is asked (D-226); `engine!`, the engine's wasm named by its bytes; `layout!`, where an app's wasm is in the memory it is given |
| `Child` | a command started beside: `terminate!` (SIGTERM), `kill!` (SIGKILL), `say!` (a message, to one `talk!` started), `id` |
| `Watch` | `dir!(dir, skip)`: watches a tree, but for hidden entries and the directories named in `skip` |
| `Events` | `next!(ms)`: the next event, `Changed(paths)`, `Exited(child, code)` (128 plus the signal's number when a signal ended it), `Signal(Hangup / Interrupt / Terminate)`, `Message(Stdin / Child(id), text)` and `Ended(Stdin / Child(id))`, or `Timeout` after `ms` (0 waits for as long as it takes) |
| `Time` | `now_ms!` (a steady clock), `now_ns!` (the system's clock, as file times are), `sleep!` |

**One wait.** The host's threads each put what they see on one queue: a waiter for each child, the
watcher, and a reader of the signal pipe. `Events.next!` is the only effect that waits on that
queue, so a program that watches is one plain loop over it, with its state in `var`s
(`rocx-cli/Dev.roc`). Roc runs on the main thread alone, and only that thread touches Roc's memory.

**Messages.** `rocx lsp` (D-219) talks to an editor on its stdin and stdout and to the Roc
compiler's language server on that one's, in messages framed as the Language Server Protocol frames
them: a `Content-Length` header, an empty line, then that many bytes. `Cmd.talk!` starts a child so,
`Child.say!` and `Stdout.message!` send one, and `Stdin.listen!` starts reading this program's
stdin. A thread for each stream reads its messages onto the one queue, so they come through
`Events.next!` in the order they came, among the other events, and the program is one loop. The
host doesn't read the JSON inside: `Value` (rocx-cli) does.

**A socket keeps what comes.** A thread of each WebSocket's reads its frames (answering pings) and
keeps each message until it is taken, so a request's answer is found by its `id` wherever it is
among those waiting, and the events that came first stay for `receive!`, in order: a program asks
and waits with no loop, counter or queue of its own. Past 10,000 waiting events the oldest goes.

**Changes, not noise.** The host knows each file in a watched tree by its size and modification
time. When the system names a path, the host looks at it again, and reports the file only when it
differs, appeared or went. A change of its permissions alone, an event delivered late, or an
editor's temporary file that came and went is no change; a `touch` is one, as it sets the time.
Changes that come back to back are reported as one event.

**Watching on macOS** uses FSEvents, loaded when watching starts (`dlopen`): Roc links a program
against the C library alone, so CoreServices can't be linked in. A write is seen within a few
milliseconds. Elsewhere, or with `ROCX_WATCH=poll`, the trees are walked again every 250 ms.

**Signals are events.** A handler writes SIGINT, SIGTERM and SIGHUP to a pipe, and a thread reads
them; the program decides what to do. A child still running when the program ends (or when Roc
crashes) is sent SIGTERM. `Cmd.exec!` first sends its children SIGTERM and waits up to ten seconds
for them to end, so a port a server held is free for the program that takes its place.

**Building.** `rocx self-build` (`rocx-cli/Hosts.roc`'s `cli_host!`; `--host cli` builds it alone,
for another target too) and `just rocx-bootstrap`, which needs no rocx yet, build the host with
cargo when its Rust is newer than the library Roc links (`cli/platform/targets/<target>/libhost.a`). After changing `Host.roc`, run
`just glue` to regenerate `cli/host/src/roc_platform_abi.rs`. The glue names result types after the
first hosted function that returns each, so `lib.rs` gives them aliases in one place.

## Not yet

- Linux: CI builds and runs rocx on Linux arm64 (`arm64musl`, D-069), and the release workflow builds
  it for `x64musl` too. Watching there polls (inotify is the next step).
- A command's output is text: its bytes that aren't UTF-8 are replaced.
- `Http` is for a server on this machine: no TLS, no redirects followed, one connection a request.
- `WebSocket` too: plain `ws://`, no extensions; a binary message is read as text.
