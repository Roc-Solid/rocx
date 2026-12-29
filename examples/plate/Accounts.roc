import pf.Env
import pf.Log
import auth.Auth
import Store

## Whose diary a request is about, and who gets in. On your own machine there is no sign-in, and one
## diary, `me`'s. With `GOOGLE_CLIENT_ID` set, people sign in with Google, anyone who likes, and each
## has a diary of their own. The users and their sessions are packages/auth's.
Accounts := [].{

	## Who is asking, as the diary's middleware hands them to its endpoints (`Middlewares.gate`): the
	## owner of what they read and write, and the address they signed in with ("" with no sign-in).
	Person : { id : Str, email : Str }

	## The one person of a diary with no sign-in.
	me : Accounts.Person
	me = { id: "me", email: "" }

	## Whether there is no sign-in: `GOOGLE_CLIENT_ID` isn't set, or is empty.
	open! : () => Bool
	open! = || (Env.var!("GOOGLE_CLIENT_ID") ?? "").trim().is_empty()

	## Where one signs in: the plugin's list (main.roc), and routes/auth/[provider]/'s.
	providers : List(Auth.Provider)
	providers = [Auth.google]

	## The sign-in's steps, which routes/auth/'s files call, each asking `admit!`.
	steps : Auth.Steps
	steps = Auth.steps({ providers: Accounts.providers, admit!: Accounts.admit! })

	## Who gets in: anyone with an address Google has verified, their diary begun if it is their first
	## time. Why not is a word the sign-in page says in the reader's language (`sign_in.unverified`,
	## `sign_in.failed`).
	admit! : Auth.Identity => Try(Str, Str)
	admit! = |identity|
		match Auth.user_for!(identity) {
			Ok(id) =>
				match Store.welcome!(id) {
					Ok({}) => Ok(id)
					Err(DbErr(why)) => failed!(why)
				}
			Err(NoAddress) => Err("unverified")
			Err(AddressTaken) => failed!("the address is another user's")
			Err(DbErr(why)) | Err(BadRow(why)) => failed!(why)
		}
}

## A sign-in the database couldn't take: why goes on the log.
failed! : Str => Try(Str, Str)
failed! = |why| {
	Log.error!("a sign-in failed", { error: why })
	Err("failed")
}
