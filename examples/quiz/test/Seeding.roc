## The seed migration (`rocx test examples/quiz`), run again on the database the server opened: it
## changes nothing the second time.
import pf.Db
import pf.Test
import "../migrations/0002_seed.sql" as seed : Str

Seeding := [].{

	idempotent = Test.define(
		"seeding is idempotent: the seed run again adds nothing",
		|| {
			before = seeded!()?
			expect before == { sets: 3, questions: 18 }
			# The seed is several statements: `Db.script!` runs them all.
			Db.script!(seed)?
			after = seeded!()?
			expect after == before
			Ok({})
		},
	)
}

## How many seeded sets there are (those with a slug), and seeded questions.
seeded! : () => Try({ sets : I64, questions : I64 }, [NotFound, DbErr(Str), BadRow(Str)])
seeded! = || Db.one!("select (select count(*) from quiz_sets where slug is not null) as sets, (select count(*) from quiz_questions q join quiz_sets s on s.id = q.set_id where s.slug is not null) as questions", [])
