## What the device answers `Storage` and `StorageList`, as they say it to an app.
Answer := [].{

	## Whether the device did it.
	done : Try(Bool, [Unanswered, BadAnswer(Str)]) -> Try({}, [NotKept, Unanswered])
	done = |answer|
		match answer {
			Ok(kept) => if (kept) Ok({}) else Err(NotKept)
			Err(BadAnswer(_)) => Err(NotKept)
			Err(Unanswered) => Err(Unanswered)
		}

	## The value a kept text is the JSON of ("": nothing is kept).
	value : Try(Str, [Unanswered, BadAnswer(Str)]) -> Try(a, [Missing, Unanswered, BadAnswer(Str)]) where [a.Json.Parseable([InvalidJson(Str)])]
	value = |kept|
		match kept {
			Ok("") => Err(Missing)
			Ok(text) =>
				match Json.parse(text) {
					Ok(read) => Ok(read)
					Err(InvalidJson(why)) => Err(BadAnswer(why))
				}
			Err(Unanswered) => Err(Unanswered)
			Err(BadAnswer(why)) => Err(BadAnswer(why))
		}
}
