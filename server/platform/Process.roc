import Host

## The server's process, for what runs beside its requests (D-151): a function run every so many
## milliseconds while the server runs (`set_interval!`), and one run once as it stops (`on_stop!`).
## Both are set while the server starts, in the app's `init!` or a plugin's start (which is given the
## app's context), and the host keeps them; nothing polls. A buffer kept in memory and written now
## and then, with a last write as the server stops:
##
## ```roc
## init! = |started| {
##     _ = Process.set_interval!(10_000, flush!)
##     Process.on_stop!(flush!)
##     Ok(started)
## }
## ```
##
## In memory, for this process: what must run on a schedule however often the server restarts (a
## daily report) is a job's schedule (packages/jobs' `crons`), kept in the database.
Process := [].{

	## Runs `tick!` every `ms` milliseconds once the server has started, until the function it
	## returns is called (`clear!()`) or the server stops. Each run is a call of its own, as a
	## background loop is (it may use the database, `Kv`, `Http`), and starts `ms` after the last one
	## ended, so runs never overlap. A run that crashes is logged, and the next one runs as set. A run
	## under way as the server stops finishes; none starts after (`on_stop!` is for a last one).
	## `clear!()` may be called from anywhere: the run under way, if any, finishes, and none follows.
	##
	## Set only while the server starts (the app's `init!`, a plugin's start): anywhere else it
	## crashes the call, as the host would otherwise keep a function a crash could free.
	set_interval! : U64, (() => {}) => (() => {})
	set_interval! = |ms, tick!| {
		id = Host.set_interval!(ms, Box.box(|| ran!(tick!)))
		|| Host.clear_interval!(id)
	}

	## Runs `last!` once as the server stops (SIGTERM, ^C), after its intervals' last runs have
	## ended: a call of its own, in the order these were set, within the server's grace for what is
	## still running (10 seconds). What was kept for a later run (a buffer an interval writes) is
	## written now. Its waits (the database, a request to another server) don't end because the
	## server is stopping. Set only while the server starts, as `set_interval!`.
	on_stop! : (() => {}) => {}
	on_stop! = |last!| Host.on_stop!(Box.box(|| ran!(last!)))
}

## `run!` run, for the host's runner of kept functions (which answers with text).
ran! : (() => {}) => Str
ran! = |run!| {
	run!()
	""
}
