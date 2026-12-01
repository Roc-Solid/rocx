import Host

## A command the server runs: a program (no shell: its arguments go to it as they are), the
## directory it runs in, environment variables added to the server's, and its input. Made with
## `Cmd.new`, then run to its end (`output!`, `merged!`, `status!`). The same as rocx's command-line
## platform's `Cmd` (cli/platform), so a module written against one compiles on the other; a server
## has no `spawn!` or `exec!` (a command doesn't outlive its call, nor replace the server), and has a
## time limit and a cap on what it keeps of the command's output.
##
## A command runs beside the server's other calls, never blocking them: the call that runs it waits
## for it. It gets the server's environment (its secrets too) plus the variables given, and no input
## but what `stdin` gives it. It and whatever it starts are killed when its time is up.
##
## ```roc
## checked = Cmd.new("roc").args(["check", "main.roc"]).cwd("workspaces/ada").timeout_ms(120_000).output!()?
## if checked.code != 0 { Log.warn!("doesn't compile", [("errors", checked.stderr)]) }
## ```
Cmd := { program : Str, arguments : List(Str), dir : Str, vars : List(Str), input : Str, limit_ms : U64, cap : U64 }.{
	new : Str -> Cmd
	new = |program| { program: program, arguments: [], dir: "", vars: [], input: "", limit_ms: 60_000, cap: 16_777_216 }

	args : Cmd, List(Str) -> Cmd
	args = |cmd, more| { ..cmd, arguments: cmd.arguments.concat(more) }

	arg : Cmd, Str -> Cmd
	arg = |cmd, one| { ..cmd, arguments: cmd.arguments.append(one) }

	## The directory it runs in ("" for the server's own).
	cwd : Cmd, Str -> Cmd
	cwd = |cmd, path| { ..cmd, dir: path }

	## An environment variable it gets, besides the server's.
	env : Cmd, Str, Str -> Cmd
	env = |cmd, name, value| { ..cmd, vars: cmd.vars.append("${name}=${value}") }

	## Starts it with no environment at all, not even the server's: only the variables given after this
	## (`env`) reach it, so its secrets don't. A program is still found on the server's `PATH`.
	clear_env : Cmd -> Cmd
	clear_env = |cmd| { ..cmd, vars: cmd.vars.append("") }

	## Its input (to its end; nothing by default).
	stdin : Cmd, Str -> Cmd
	stdin = |cmd, text| { ..cmd, input: text }

	## How long it may run (a minute by default; 0: no limit). When the time is up it is killed with
	## everything it started, and its answer is a signal's (`code` 137) with why at the end of its
	## stderr. The server's only: the command-line platform's commands run to their end.
	timeout_ms : Cmd, U64 -> Cmd
	timeout_ms = |cmd, ms| { ..cmd, limit_ms: ms }

	## How much of each of its outputs is kept (16 MiB by default; 0: no limit): what it writes past
	## that is read and dropped, and a line at the end says where it was cut. The server's only.
	max_output : Cmd, U64 -> Cmd
	max_output = |cmd, bytes| { ..cmd, cap: bytes }

	## Run to its end: its exit code (128 plus the signal's number when a signal ended it), and what
	## it wrote to stdout and to stderr. `CantStart` when it couldn't be started at all.
	output! : Cmd => Try({ code : I32, stdout : Str, stderr : Str }, [CantStart(Str)])
	output! = |cmd|
		match Host.cmd_run!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.input, 0, cmd.limit_ms, cmd.cap) {
			Ok(ran) => Ok({ code: ran.code, stdout: ran.out, stderr: ran.err })
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}

	## Run to its end: its exit code, and its stdout and stderr as one text, in the order it wrote them.
	merged! : Cmd => Try({ code : I32, output : Str }, [CantStart(Str)])
	merged! = |cmd|
		match Host.cmd_run!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.input, 1, cmd.limit_ms, cmd.cap) {
			Ok(ran) => Ok({ code: ran.code, output: ran.out })
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}

	## Run to its end: its exit code alone. What it writes is dropped (on the command line it goes to
	## the program's own output; a server's is its log, which a command's output would garble).
	status! : Cmd => Try(I32, [CantStart(Str)])
	status! = |cmd|
		match Host.cmd_run!(cmd.program, cmd.arguments, cmd.dir, cmd.vars, cmd.input, 2, cmd.limit_ms, cmd.cap) {
			Ok(ran) => Ok(ran.code)
			Err(why) => Err(CantStart("${cmd.program}: ${why}"))
		}
}
