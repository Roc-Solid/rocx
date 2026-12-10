import pf.Db
import Pomodoro

## The sessions done, in SQLite (`migrations/0001_sessions.sql`). Only the endpoints use it: it
## imports `pf.Db`, which only the server has. A day is the server's (`date('now', 'localtime')`):
## the page and the phone ask the same server, so they agree on when today began.
Store := [].{

	## A focus session done, today: the day's count after it.
	record! : U64 => Try(Pomodoro.Today, Db.Problem)
	record! = |minutes| {
		_ = Db.run!("insert into sessions (day, minutes) values (date('now', 'localtime'), $1)", [Int(minutes.to_i64_wrap())])?
		Store.today!()
	}

	## Today's count.
	today! : () => Try(Pomodoro.Today, Db.Problem)
	today! = || {
		row : { done : I64 }
		row = Db.one!("select count(*) as done from sessions where day = date('now', 'localtime')", [])?
		Ok({ done: row.done.to_u64_wrap(), goal: Pomodoro.daily_goal })
	}
}
