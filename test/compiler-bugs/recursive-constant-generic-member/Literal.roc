holder = { run: |input| again(input, 0) }

again = |input, extra| {
	_ = holder
	_ = extra + extra
	input
}

expect (holder.run)(5.U64) == 5
