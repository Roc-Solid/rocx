import pf.Server
import pf.Submissions
import presence.Room
import presence.Wire
import ../Board

## What the parts of a board's page share (`routes/(members)/b/[board]/+page.rocx` makes it): the board as it
## shows, the card being dragged and where it would land, the card that is open, who is here, and the
## new cards sent. Each is an accessor, a setter or the page's submissions, so a part that reads one
## is patched when it changes.
Shared := [].{

	## Where a dragged card would land: before the card `before` in `column` (`""`: at its end).
	Over : { column : Str, before : Str }

	## Nowhere: no drag is over the board.
	nowhere : Shared.Over
	nowhere = { column: "", before: "" }

	## A new card sent to the server: shown (dimmed) at the end of its column while it is on its way,
	## or why the server refused it, beside the column's form.
	Adding : { column : Str, title : Str }

	State : {
		board : Str,
		board! : () => Board.Data,
		dragging! : () => Str,
		set_dragging! : Str => {},
		over! : () => Shared.Over,
		set_over! : Shared.Over => {},
		move! : Board.Move => {},
		open! : () => Str,
		set_open! : Str => {},
		others! : () => List(Room.Here(Wire.Meta(Board.Viewing))),
		adds : Submissions(Shared.Adding, Str),
		add! : Shared.Adding => {},
	}

	## A change the server refused, as `Refusals` shows it: its submission's id, which forgets it
	## (`clear!`), and why.
	Refused : { id : U64, why : Str }

	## The refused ones among a form's or a control's submissions (`use_submissions!(…).all!()`).
	refused : List(Submissions.Sent(arg, result)) -> List(Shared.Refused)
	refused = |sent| sent.keep_oks(|each| each.error.map_ok(|problem| { id: each.id, why: Shared.why(problem) }))

	## Why the server refused a change, as the board says it: in its own words ("Ada is editing this
	## card."), but past the rate limit (429) and for what has gone meanwhile (404).
	why : Server.Problem -> Str
	why = |problem|
		match problem {
			Refused(429, _) => "Too many changes at once. Wait a moment, then try again."
			Refused(404, _) => "That isn't on the board any more."
			_ => Server.explain(problem)
		}

	## Who else has card `card` open, from their presence (`Board.Viewing`): the faces its tile
	## shows, among `others` (everyone on the board but you).
	viewers : List(Room.Here(Wire.Meta(Board.Viewing))), Str -> List(Room.Here(Wire.Meta(Board.Viewing)))
	viewers = |others, card| others.keep_if(|each| each.meta.data.card == card)
}
