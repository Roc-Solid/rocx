import pf.Log
import auth.Auth

## Who may sign in, and where. The users themselves are packages/auth's (`Auth.user!` reads one).
Accounts := [].{

	## Where else one may sign in (packages/auth): the plugin offers each once its environment
	## variables are set, and routes/auth/[provider]/ goes there and back.
	providers : List(Auth.Provider)
	providers = [Auth.google, Auth.github]

	## The sign-in steps that let someone in (packages/auth's `Steps`), which routes/auth/'s files
	## call: a mailed link, a provider and back, and the dev sign-in, each asking `admit!`.
	steps : Auth.Steps
	steps = Auth.steps({ providers: Accounts.providers, admit!: Accounts.admit! })

	## Who gets in: packages/auth asks at every sign-in. Anyone does, as one of the package's users
	## (`Auth.user_for!`): someone who signed in before is their user again, someone new the user with
	## their address, or a new user. One it can keep no user for is refused, with the words the
	## sign-in page shows. To let in only some, refuse the others here (`Err("…")`). It runs inside
	## the sign-in's transaction.
	admit! : Auth.Identity => Try(Str, Str)
	admit! = |identity|
		match Auth.user_for!(identity) {
			Ok(user) => Ok(user)
			Err(NoAddress) => Err("${identity.provider} didn't give us a verified email address.")
			Err(AddressTaken) => Err("${identity.email} is another account's here: sign in the way you did with it.")
			Err(DbErr(why)) | Err(BadRow(why)) => {
				Log.error!("accounts: a user couldn't be read or made", { error: why })
				Err("Signing in failed just now. Try again in a minute.")
			}
		}

	## How long ago `then_ms` was at `now_ms`, in days, as a person says it.
	ago : I64, I64 -> Str
	ago = |now_ms, then_ms| {
		days = (now_ms - then_ms) // 86_400_000
		if days <= 0 {
			"today"
		} else if days == 1 {
			"yesterday"
		} else {
			"${days.to_str()} days ago"
		}
	}
}

expect Accounts.ago(86_400_000 * 10, 86_400_000 * 10 - 5_000) == "today"
expect Accounts.ago(86_400_000 * 10, 86_400_000 * 9) == "yesterday"
expect Accounts.ago(86_400_000 * 10, 86_400_000 * 6 - 1) == "4 days ago"
