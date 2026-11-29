Question := [].{
	save : (I64 -> Try({}, [DbErr(Str), ..others])) -> Try({}, [NotFound, DbErr(Str), ..others])
	save = |step| {
		step(1)?
		Err(NotFound)
	}
}
