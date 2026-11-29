holder = { run: |input| again(input) }

again = |input| {
	_ = holder
	input
}

expect (holder.run)(5.U64) == 5
