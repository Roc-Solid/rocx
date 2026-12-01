import Host

## Files and directories on the server's machine, by path (relative to the directory the server
## started in, or absolute), as the server's user may reach them: the same as rocx's command-line
## platform's `File` (cli/platform), so a module written against one compiles on the other. Nothing
## confines the paths: an app that writes where a request says must check the path itself.

File := [].{

	## Whether something is at the path (a symbolic link is followed).
	exists! : Str => Bool
	exists! = |path| Host.file_exists!(path)

	## Whether the path is a directory.
	is_dir! : Str => Bool
	is_dir! = |path| Host.file_is_dir!(path)

	## Nanoseconds since the epoch; 0 when the file isn't there.
	modified! : Str => U64
	modified! = |path| Host.file_modified!(path)

	## The file's text.
	read! : Str => Try(Str, [CantRead(Str)])
	read! = |path|
		match Host.file_read!(path) {
			Ok(text) => Ok(text)
			Err(why) => Err(CantRead("${path}: ${why}"))
		}

	## The file's bytes (an image, a wasm module): `read!` is for text.
	read_bytes! : Str => Try(List(U8), [CantRead(Str)])
	read_bytes! = |path|
		match Host.file_read_bytes!(path) {
			Ok(bytes) => Ok(bytes)
			Err(why) => Err(CantRead("${path}: ${why}"))
		}

	## Writes the text to the file, its directory made first.
	write! : Str, Str => Try({}, [CantWrite(Str)])
	write! = |path, text|
		match Host.file_write_file!(path, text) {
			Ok({}) => Ok({})
			Err(why) => Err(CantWrite("${path}: ${why}"))
		}

	## Writes bytes (an image, a wasm module), its directory made first.
	write_bytes! : Str, List(U8) => Try({}, [CantWrite(Str)])
	write_bytes! = |path, bytes|
		match Host.file_write_bytes!(path, bytes) {
			Ok({}) => Ok({})
			Err(why) => Err(CantWrite("${path}: ${why}"))
		}

	## Renames a file or a directory (atomically, on one file system).
	rename! : Str, Str => Try({}, [CantRename(Str)])
	rename! = |from, to|
		match Host.file_rename!(from, to) {
			Ok({}) => Ok({})
			Err(why) => Err(CantRename("${from} → ${to}: ${why}"))
		}

	## The path with every symbolic link resolved, absolute.
	real_path! : Str => Try(Str, [NotFound(Str)])
	real_path! = |path|
		match Host.file_real_path!(path) {
			Ok(real) => Ok(real)
			Err(why) => Err(NotFound("${path}: ${why}"))
		}

	## Makes the directory and every one above it that is missing.
	make_dirs! : Str => Try({}, [CantWrite(Str)])
	make_dirs! = |path|
		match Host.file_make_dirs!(path) {
			Ok({}) => Ok({})
			Err(why) => Err(CantWrite("${path}: ${why}"))
		}

	## A directory's entries: their names alone, sorted.
	list! : Str => Try(List(Str), [CantRead(Str)])
	list! = |path|
		match Host.file_list!(path) {
			Ok(names) => Ok(names)
			Err(why) => Err(CantRead("${path}: ${why}"))
		}

	## Deletes a file, or a directory and everything in it; nothing when there is nothing there.
	delete! : Str => Try({}, [CantDelete(Str)])
	delete! = |path|
		match Host.file_delete!(path) {
			Ok({}) => Ok({})
			Err(why) => Err(CantDelete("${path}: ${why}"))
		}

	## Copies a file, or a directory and everything in it, to `to`.
	copy! : Str, Str => Try({}, [CantCopy(Str)])
	copy! = |from, to|
		match Host.file_copy!(from, to) {
			Ok({}) => Ok({})
			Err(why) => Err(CantCopy("${from} → ${to}: ${why}"))
		}

	## Makes `link` a symbolic link to `target` (absolute, or from the link's directory), in place of
	## a link or a file already there, never a directory (a link that points elsewhere, or at nothing,
	## is mended this way): there is always something at `link` while it does.
	symlink! : Str, Str => Try({}, [CantLink(Str)])
	symlink! = |target, link|
		match Host.file_symlink!(target, link) {
			Ok({}) => Ok({})
			Err(why) => Err(CantLink("${link} → ${target}: ${why}"))
		}

	## Makes the file with this text, only if nothing is there yet, in one step no other process can
	## come between (a lock): `Exists` when something was.
	create_new! : Str, Str => Try({}, [Exists, CantWrite(Str)])
	create_new! = |path, text|
		match Host.file_create_new!(path, text) {
			Ok(Bool.True) => Ok({})
			Ok(Bool.False) => Err(Exists)
			Err(why) => Err(CantWrite("${path}: ${why}"))
		}
}
