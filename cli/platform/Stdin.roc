import Host

Stdin := [].{

	## Everything on stdin, to its end, as text (bytes that aren't UTF-8 replaced).
	read_to_end! : () => Str
	read_to_end! = || Host.stdin!({})

	## One line, without its line ending (`\n`, or `\r\n`): `EndOfInput` when there is no more.
	line! : () => Try(Str, [EndOfInput])
	line! = ||
		match Host.stdin_line!({}) {
			Ok(text) => Ok(text)
			Err(_) => Err(EndOfInput)
		}

	## Reads stdin as messages from now on, each a `Content-Length` header, an empty line and that
	## many bytes (the Language Server Protocol's base protocol): `Events.next!` gives each as
	## `Message(Stdin, text)`, and `Ended(Stdin)` after the last.
	listen! : () => {}
	listen! = || Host.listen!({})

	## Whether stdin is a terminal (someone typing), not a file or a pipe: whether to ask a question.
	is_terminal! : () => Bool
	is_terminal! = || Host.is_terminal!(0)
}
