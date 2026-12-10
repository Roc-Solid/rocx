import pf.Log
import auth.Auth
import oauth.OAuth

## Who gets in, and whom an agent may act for. The users are packages/auth's (D-134).
Accounts := [].{

	## The sign-in steps (packages/auth's `Steps`): the dev sign-in alone, which routes/auth/dev/
	## calls.
	steps : Auth.Steps
	steps = Auth.steps({ providers: [], admit!: Accounts.admit! })

	## Who gets in: anyone, as one of the package's users (`Auth.user_for!`).
	admit! : Auth.Identity => Try(Str, Str)
	admit! = |identity|
		match Auth.user_for!(identity) {
			Ok(user) => Ok(user)
			Err(NoAddress) => Err("That sign-in gave no address.")
			Err(AddressTaken) => Err("${identity.email} is another account's here.")
			Err(DbErr(why)) | Err(BadRow(why)) => {
				Log.error!("accounts: a user couldn't be made", { error: why })
				Err("Signing in failed just now. Try again in a minute.")
			}
		}

	## The spaces a person may let an agent work in: what an app's tenants are (its organizations,
	## its projects), here two for everyone.
	spaces : List(Str)
	spaces = ["Personal", "Team"]

	## Whether an agent may still act for whoever approved it, in the space they chose: while they
	## have an account, and the space is one of theirs. The token endpoint asks it before it issues
	## tokens (`OAuth.token_route!`), and `Middlewares.agent` at each request.
	may_connect! : OAuth.Approval => Try([Allowed, Refused(Str)], [Failed(Str)])
	may_connect! = |approval|
		if !Accounts.spaces.contains(approval.tenant) {
			Ok(Refused("That space is gone."))
		} else {
			match Auth.user!(approval.user) {
				Ok(_) => Ok(Allowed)
				Err(NotFound) => Ok(Refused("The person's account is gone."))
				Err(DbErr(why)) | Err(BadRow(why)) => Err(Failed(why))
			}
		}
}
