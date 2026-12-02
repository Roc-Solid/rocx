## An app that runs programs and uses files (`Cmd`, `File`), for `server/test/cmd.test.mjs`: each
## path runs one case and answers what came of it as text, a `name: value` a line. The directory
## it may use is its context (`--context-file`).
app [program] { pf: platform "../../platform/main.roc" }

import pf.Cmd
import pf.File
import pf.Server

program = {
	init!: |started| Ok(started),
	respond!,
	database: Sqlite("data/cmd-test.db"),
	migrations: [],
	actors: [],
	plugins: [],
	routes: [],
}

respond! : Server.Request, Str => Server.Response
respond! = |request, dir| {
	text = match request.path {
		"/output" => ran(Cmd.new("sh").args(["-c", "echo \"$0 $GREETING\"; pwd; echo oops >&2; exit 3", "hi"]).cwd(dir).env("GREETING", "there").output!())
		"/merged" =>
			match Cmd.new("sh").args(["-c", "echo one; echo two >&2; echo three"]).merged!() {
				Ok(done) => "code: ${done.code.to_str()}\noutput: ${done.output}"
				Err(CantStart(why)) => "cant start: ${why}"
			}
		"/status" =>
			match Cmd.new("sh").args(["-c", "echo dropped; exit 7"]).status!() {
				Ok(code) => "code: ${code.to_str()}"
				Err(CantStart(why)) => "cant start: ${why}"
			}
		"/clear" => ran(Cmd.new("env").env("BEFORE", "dropped").clear_env().env("ONLY", "kept").output!())
		"/stdin" => ran(Cmd.new("cat").stdin("fed to it").output!())
		"/timeout" => ran(Cmd.new("sh").args(["-c", "sleep 30 & echo started; sleep 30"]).timeout_ms(300).output!())
		"/cap" => ran(Cmd.new("sh").args(["-c", "yes | head -c 100000"]).max_output(1000).output!())
		"/missing" => ran(Cmd.new("no-such-program-anywhere").output!())
		"/sleep" => ran(Cmd.new("sleep").args(["1"]).output!())
		"/ping" => "pong"
		"/files" => files!(dir)
		_ => "no such case"
	}
	Server.response({ body: Text(text) })
}

ran : Try({ code : I32, stdout : Str, stderr : Str }, [CantStart(Str)]) -> Str
ran = |result|
	match result {
		Ok(done) => "code: ${done.code.to_str()}\nstdout: ${done.stdout}\nstderr: ${done.stderr}"
		Err(CantStart(why)) => "cant start: ${why}"
	}

## Every `File` function once, in order; each line what it came to.
files! : Str => Str
files! = |dir| {
	base = "${dir}/files"
	said = |name, result|
		match result {
			Ok(_) => "${name}: ok"
			Err(_) => "${name}: err"
		}
	var $lines = []
	$lines = $lines.append(said("make_dirs", File.make_dirs!("${base}/a/b")))
	$lines = $lines.append(said("write", File.write!("${base}/a/b/x.txt", "hello")))
	$lines = $lines.append("read: ${File.read!("${base}/a/b/x.txt") ?? "?"}")
	$lines = $lines.append(said("write_bytes", File.write_bytes!("${base}/a/y.bin", [1, 2, 3])))
	$lines = $lines.append("read_bytes: ${(File.read_bytes!("${base}/a/y.bin") ?? []).len().to_str()}")
	$lines = $lines.append("list: ${Str.join_with(File.list!("${base}/a") ?? [], ",")}")
	$lines = $lines.append("exists: ${Str.inspect(File.exists!("${base}/a/b/x.txt"))}")
	$lines = $lines.append("is_dir: ${Str.inspect(File.is_dir!("${base}/a/b"))}")
	$lines = $lines.append("modified: ${Str.inspect(File.modified!("${base}/a/b/x.txt") > 0)}")
	$lines = $lines.append(said("copy", File.copy!("${base}/a", "${base}/c")))
	$lines = $lines.append("copied: ${File.read!("${base}/c/b/x.txt") ?? "?"}")
	$lines = $lines.append(said("rename", File.rename!("${base}/c", "${base}/d")))
	$lines = $lines.append(
		match File.create_new!("${base}/lock", "1") {
			Ok({}) => "create_new: made"
			Err(Exists) => "create_new: exists"
			Err(CantWrite(_)) => "create_new: err"
		},
	)
	$lines = $lines.append(
		match File.create_new!("${base}/lock", "2") {
			Ok({}) => "create_new again: made"
			Err(Exists) => "create_new again: exists"
			Err(CantWrite(_)) => "create_new again: err"
		},
	)
	$lines = $lines.append(said("symlink", File.symlink!("a/b/x.txt", "${base}/link")))
	$lines = $lines.append("through link: ${File.read!("${base}/link") ?? "?"}")
	$lines = $lines.append("real_path ends: ${Str.inspect((File.real_path!("${base}/link") ?? "").ends_with("/a/b/x.txt"))}")
	$lines = $lines.append(said("delete", File.delete!("${base}/a")))
	$lines = $lines.append("exists after delete: ${Str.inspect(File.exists!("${base}/a"))}")
	$lines = $lines.append(said("delete nothing", File.delete!("${base}/nothing-here")))
	$lines = $lines.append(
		match File.read!("${base}/a/b/x.txt") {
			Ok(_) => "read missing: ok"
			Err(CantRead(why)) => "read missing: ${if (why.contains("x.txt")) "names the path" else why}"
		},
	)
	Str.join_with($lines, "\n")
}
