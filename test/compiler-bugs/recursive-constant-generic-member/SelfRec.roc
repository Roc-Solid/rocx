# a constant whose own closure reads it back
walker = { run: |input, more| if more (walker.run)(input, Bool.False) else input }

expect (walker.run)(5.U64, Bool.True) == 5
expect (walker.run)("b", Bool.True) == "b"
