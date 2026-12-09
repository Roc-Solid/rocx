import Host

## A file this program holds locked (`File.lock!`), until it ends.
Lock := { id : U64 }.{

	from_id : U64 -> Lock
	from_id = |id| { id: id }

	## The locked file's text replaced, through the locked descriptor: what another process finds
	## when the lock is held (this program's pid and where it serves, say).
	note! : Lock, Str => Try({}, [CantWrite(Str)])
	note! = |lock, text|
		match Host.lock_note!(lock.id, text) {
			Ok({}) => Ok({})
			Err(why) => Err(CantWrite(why))
		}
}
