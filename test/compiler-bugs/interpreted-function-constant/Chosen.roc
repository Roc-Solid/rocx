# A constant the evaluator has to run (an `if`) whose value is a function. A
# host that interprets compile-time evaluation gave the const store writer
# no function table, so storing it stopped at "a function value reached a
# program that stores none".
Chosen := [].{
	chosen = if 1.I64 + 1 == 2 { |x| x + 1.I64 } else { |x| x }
}
