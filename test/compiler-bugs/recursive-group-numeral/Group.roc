wrap = |input| again(input, 0)

again = |input, extra| {
	_ = wrap
	_ = extra + extra
	input
}

main! = |_args| {
	echo!(Str.inspect(wrap(5.U64)))
	Ok({})
}
