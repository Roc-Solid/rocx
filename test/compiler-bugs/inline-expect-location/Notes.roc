## A failed inline expect, on Roc's built-in Echo platform (no header): the
## host is told it failed, and, with the fix, where it is and what it says.
main! = |_args| {
	count = 2
	expect count == 3
	echo!("after")
	Ok({})
}
