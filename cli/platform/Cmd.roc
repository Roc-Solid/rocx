import Child
import Host

## A command: a program (no shell: its arguments go to it as they are), the directory it runs in,
## environment variables added to this program's, its input, and (started beside) where its output
## goes. Made with `Cmd.new`, then run to
## its end (`output!`, `merged!`, `status!`) or started beside this program (`spawn!`).
##
## ```roc
## ran = Cmd.new("roc").args(["fmt", "--stdin"]).stdin(code).output!()?
## code = Cmd.new("cargo").args(["build", "--release"]).cwd("server/host").status!()?
## ```
Cmd := { program : Str, arguments : List(Str), dir : Str, vars : List(Str), input : Str, log : Str }.{
	new : Str -> Cmd
	new = |program| { program: program, arguments: [], dir: "", vars: [], input: "", log: "" }

	args : Cmd, List(Str) -> Cmd
	args = |cmd, more| { ..cmd, arguments: cmd.arguments.concat(more) }

	arg : Cmd, Str -> Cmd
	arg = |cmd, one| { ..cmd, arguments: cmd.arguments.append(one) }

	## The directory it runs in ("" for this program's).
	cwd : Cmd, Str -> Cmd
	cwd = |cmd, path| { ..cmd, dir: path }

	## An environment variable it gets, besides this program's.
	env : Cmd, Str, Str -> Cmd
	env = |cmd, name, value| { ..cmd, vars: cmd.vars.append("${name}=${value}") }

	## Starts it with no environment at all, not even this program's: only the variables given after this
	## (`env`) reach it, so its secrets don't. A program is still found on this program's `PATH`.
	clear_env : Cmd -> Cmd
	clear_env = |cmd| { ..cmd, vars: cmd.vars.append("") }

	## Its input (to its end; nothing by default). Not for `spawn!`, whose input is this program's.
	stdin : Cmd, Str -> Cmd
	stdin = |cmd, text| { ..cmd, input: text }

	## For `spawn!`: its stdout and stderr written to this file (made, or emptied, first) instead of
	## this program's, to read if it fails (a server started for a while, say).
	log : Cmd, Str -> Cmd
	log = |cmd, path| { ..cmd, log: path }

	## Run to its end: its exit code (128 plus the signal's number when a signal ended it), and what
	## it wrote to stdout and to stderr. `CantStart` when it couldn't be started at all.
	output! : Cmd => Try({ code : I32, stdout : Str, stderr : Str }, [CantStart(Str)])
	output! = |cmd|
		match Host.run!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.input, 0) {
			Ok(ran) => Ok({ code: ran.code, stdout: ran.out, stderr: ran.err })
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}

	## Run to its end: its exit code, and its stdout and stderr as one text, in the order it wrote them.
	merged! : Cmd => Try({ code : I32, output : Str }, [CantStart(Str)])
	merged! = |cmd|
		match Host.run!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.input, 1) {
			Ok(ran) => Ok({ code: ran.code, output: ran.out })
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}

	## Run to its end with this program's stdout and stderr: its exit code.
	status! : Cmd => Try(I32, [CantStart(Str)])
	status! = |cmd|
		match Host.run!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.input, 2) {
			Ok(ran) => Ok(ran.code)
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}

	## Started beside this program, with its stdin, stdout and stderr (its output in the `log` file,
	## if it has one): `Events.next!` says when it ends (`Exited`).
	spawn! : Cmd => Try(Child, [CantStart(Str)])
	spawn! = |cmd|
		match Host.spawn!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.log) {
			Ok(n) => {
				child : Child
				child = { id: n }
				Ok(child)
			}
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}

	## Started beside this program, talking: its stdin and stdout carry messages, each a
	## `Content-Length` header, an empty line and that many bytes (the Language Server Protocol's base
	## protocol). `Child.say!` sends one; `Events.next!` gives each it sends (`Message(Child(id), text)`)
	## and says when it ends (`Exited`). Its stderr goes to the `log` file, or nowhere.
	##
	## ```roc
	## server = Cmd.new("roc").arg("experimental-lsp").talk!()?
	## server.say!(initialize)?
	## ```
	talk! : Cmd => Try(Child, [CantStart(Str)])
	talk! = |cmd|
		match Host.talk!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.log) {
			Ok(n) => {
				child : Child
				child = { id: n }
				Ok(child)
			}
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}

	## This program replaced by the command (its arguments, directory and environment): children
	## still running are sent SIGTERM and waited for (up to ten seconds) first. Returns only when it
	## couldn't be started.
	exec! : Cmd => Try({}, [CantStart(Str)])
	exec! = |cmd| Err(CantStart("${cmd.program}: ${Host.exec!(cmd.program, cmd.arguments, cmd.dir, cmd.vars)}"))
}
