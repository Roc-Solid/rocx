Rematch := [].{
	save : (I64 -> Try({}, [DbErr(Str), ..others])) -> Try({}, [NotFound, DbErr(Str), ..others])
	save = |step|
		match step(1) {
			Ok({}) => Err(NotFound)
			Err(e) => Err(e)
		}
}
