import Host

## Passwords kept as hashes, by the host (RustCrypto's `argon2` and `bcrypt` crates). `hash!` makes
## a new one: Argon2id (RFC 9106) with OWASP's settings (19 MiB of memory, two passes, one lane) and
## a random salt, as a PHC string that names its own settings. `check!` says whether a password is
## the one a stored hash was made from: Argon2 of any settings, and bcrypt (`$2a$`, `$2b$`, `$2y$`)
## from a system an app's users come from. Both run on a thread of their own, as many at once as
## the machine has cores, so a call waits for its turn without holding Roc's.
Password := [].{

	## A new hash of `password`, to store in place of it: `$argon2id$v=19$m=19456,t=2,p=1$…`, about
	## 100 characters. Each call draws a new salt, so the same password never hashes the same twice.
	## It crashes the call only when the host can't (the operating system gives no random bytes).
	hash! : Str => Str
	hash! = |password|
		match Host.password_hash!(password) {
			Ok(hash) => hash
			Err(why) => crash "Password.hash!: ${why}"
		}

	## Whether `password` is the one `hash` was made from. `Right`: it is. `Rehash`: it is, but the
	## hash is older than what `hash!` makes now (bcrypt, or other Argon2 settings), so store
	## `hash!(password)` in its place while you have the password. `Wrong`: it isn't, or `hash` is
	## no hash at all. That last takes as long as a real check, so check a sign-in for an address
	## nobody has against `""` and the answer's time doesn't tell which addresses exist.
	check! : Str, Str => [Right, Rehash, Wrong]
	check! = |password, hash|
		match Host.password_check!(password, hash) {
			1 => Right
			2 => Rehash
			_ => Wrong
		}
}
