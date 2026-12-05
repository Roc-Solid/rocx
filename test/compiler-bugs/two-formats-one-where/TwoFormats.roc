TwoFormats := [T].{
	Left := [L].{
		a.Readable : where [a.read : Left -> a]
	}

	Right := [R].{
		a.Readable : where [a.read : Right -> a]
	}

	both : {} -> a where [a.Left.Readable, a.Right.Readable]
	both = |{}| crash "never called"

	read : TwoFormats.Left -> TwoFormats
	read = |_| T

	thing : TwoFormats
	thing = TwoFormats.both({})
}
