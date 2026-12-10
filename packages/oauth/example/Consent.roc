## The consent page's data (routes/(signed-in)/api/oauth/authorize/), in a module of its own so
## Generated/Api, the app's contract, can name it.
Consent := [].{

	## What the consent page shows: the agent's name and how it is known (by its metadata
	## document's host, or registered: its name its own word), whom it would act as, where approving
	## sends the person and whether that is on this computer, the spaces they may choose, and the
	## request (`params`, the page's query), which its forms post back; or why it can't go ahead
	## (`problem`).
	Page : { problem : Str, email : Str, agent : { name : Str, known : [Document(Str), Registered] }, redirect_host : Str, loopback : Bool, spaces : List(Str), params : Str }
}
