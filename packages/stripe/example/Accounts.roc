import pf.Db
import pf.Log
import pf.Random
import pf.Time
import crypto.Base64
import auth.Auth

## The app's people, and who gets in (`admit!`, which the auth routes ask at every sign-in).
Accounts := [].{

	## Someone who has signed in.
	User : { id : Str, email : Str }

	## The dev sign-in (packages/auth's `Steps`), which routes/auth/dev/ calls, asking `admit!`.
	steps : Auth.Steps
	steps = Auth.steps({ providers: [], admit!: Accounts.admit! })

	## Who gets in: anyone with an address. An identity that signed in before is its user again; a
	## new one is the user with its address, or a new user.
	admit! : Auth.Identity => Try(Str, Str)
	admit! = |identity|
		match identity.user {
			Known(user) => Ok(user)
			New =>
				if identity.email.is_empty() {
					Err("${identity.provider} didn't give a verified address.")
				} else {
					match made!(identity.email) {
						Ok(user) => Ok(user)
						Err(DbErr(why)) | Err(BadRow(why)) => {
							# Why goes on the log: the sign-in page shows what this says.
							Log.error!("accounts: a user couldn't be made", { error: why })
							Err("Signing in failed just now. Try again in a minute.")
						}
					}
				}
		}

	## The user with id `id`.
	user! : Str => Try([Found(Accounts.User), Missing], [DbErr(Str), BadRow(Str)])
	user! = |id| {
		found : Try(Accounts.User, [NotFound, DbErr(Str), BadRow(Str)])
		found = Db.one!("select id, email from users where id = $1", [Text(id)])
		match found {
			Ok(row) => Ok(Found(row))
			Err(NotFound) => Ok(Missing)
			Err(DbErr(why)) => Err(DbErr(why))
			Err(BadRow(why)) => Err(BadRow(why))
		}
	}
}

## The user with address `email`, made if there is none.
made! : Str => Try(Str, [DbErr(Str), BadRow(Str)])
made! = |email| {
	found : Try({ id : Str }, [NotFound, DbErr(Str), BadRow(Str)])
	found = Db.one!("select id from users where email = $1", [Text(email)])
	match found {
		Ok(user) => Ok(user.id)
		Err(NotFound) => {
			id = Base64.url_encode(Random.bytes!(12))
			_ = Db.run!("insert into users (id, email, created_at) values ($1, $2, $3)", [Text(id), Text(email), Int(Time.now_millis!({}).to_i64_wrap())])?
			Ok(id)
		}
		Err(DbErr(why)) => Err(DbErr(why))
		Err(BadRow(why)) => Err(BadRow(why))
	}
}
