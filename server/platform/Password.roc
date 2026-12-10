import Host

## Passwords kept as hashes, by the host (RustCrypto's `argon2` and `bcrypt` crates). `hash!` makes
## a new one: Argon2id (RFC 9106) with the `Settings` it is given (`default` is OWASP's: 19 MiB of
## memory, two passes) and a random salt, as a PHC string that names its own settings. `check!`
## says whether a password is the one a stored hash was made from: Argon2 of any settings, and
## bcrypt (`$2a$`, `$2b$`, `$2y$`) from a system an app's users come from. Both run on a thread of
## their own, as many at once as the machine has cores, so a call waits for its turn without
## holding Roc's.
Password := [].{

	## What a hash costs: `memory_kib` of memory and `passes` over it, on one lane. More of either
	## makes each guess dearer for whoever steals the hashes, and each sign-in slower and hungrier
	## for the server (19 MiB and two passes take some 20 ms of a core). The host keeps them in
	## bounds: at least OWASP's memory for the passes (47104 KiB for 1, 19456 for 2, 12288 for 3,
	## 9216 for 4, 7168 for 5 and more), at most 10 passes and 1 GiB, and says once when it had to.
	Settings : { memory_kib : U32, passes : U32 }

	## OWASP's settings for Argon2id: 19 MiB of memory (19456 KiB), two passes.
	default : Settings
	default = { memory_kib: 19456, passes: 2 }

	## A new hash of `password` with `settings`, to store in place of it:
	## `$argon2id$v=19$m=19456,t=2,p=1$…`, about 100 characters. Each call draws a new salt, so the
	## same password never hashes the same twice. It crashes the call only when the host can't (the
	## operating system gives no random bytes).
	hash! : Str, Settings => Str
	hash! = |password, settings|
		match Host.password_hash!(password, settings.memory_kib, settings.passes) {
			Ok(hash) => hash
			Err(why) => crash "Password.hash!: ${why}"
		}

	## Whether `password` is the one `hash` was made from. `Right`: it is. `Rehash`: it is, but the
	## hash isn't what `hash!(password, settings)` makes (bcrypt, or other Argon2 settings), so
	## store that in its place while you have the password. `Wrong`: it isn't, or `hash` is no hash
	## at all. That last takes as long as a real check with `settings`, so check a sign-in for an
	## address nobody has against `""` and the answer's time doesn't tell which addresses exist.
	## Give it the settings you give `hash!`, or every sign-in rehashes.
	check! : Str, Str, Settings => [Right, Rehash, Wrong]
	check! = |password, hash, settings|
		match Host.password_check!(password, hash, settings.memory_kib, settings.passes) {
			1 => Right
			2 => Rehash
			_ => Wrong
		}
}
