import pf.Server
import pf.Endpoint
import auth.Auth
import ../../../Middlewares

## GET /two-factor: whether the user's two-factor sign-in is on: `Off`; `Pending`, waiting for its
## first code, with the secret again, for a page shown again; or `On`, with how many unused recovery
## codes they have. A tag, as JSON: `"Off"`, `{"Pending":{"secret":…}}`, `{"On":{"recovery_codes":10}}`.
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try([Off, Pending({ secret : Str }), On({ recovery_codes : U64 })], Endpoint.Refusal)
get! = |{ context, .. }|
	match Auth.two_factor!(context.user)? {
		Off => Ok(Off)
		Pending =>
			match Auth.two_factor_pending!(context.user, context.email)? {
				Pending(pending) => Ok(Pending({ secret: pending.secret }))
				NotPending => Ok(Off)
			}
		On({ recovery_codes, .. }) => Ok(On({ recovery_codes: recovery_codes }))
	}

## POST /two-factor: starts turning it on: a new secret, for the authenticator app (the
## `otpauth://` URI, as a QR code, or the secret typed in), which `/two-factor/confirm` turns on
## with its first code.
##
## The person's own requests only: while an admin impersonates someone, this and the other
## two-factor endpoints that change it (`confirm`, `disable`, `recovery-codes`) refuse (403), as
## only the person may change how they sign in.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : {} } => Try({ secret : Str, uri : Str }, Endpoint.Refusal)
post! = |{ context, .. }|
	if context.user != context.real_user {
		Err(Forbidden)
	} else {
		match Auth.two_factor_start!(context.user, context.email)? {
			Started(started) => Ok(started)
			AlreadyOn => Err(Conflict("Two-factor sign-in is on already."))
			NotOffered => Err(NotFound)
		}
	}
