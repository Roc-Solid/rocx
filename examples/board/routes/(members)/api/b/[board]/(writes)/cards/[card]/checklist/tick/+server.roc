import pf.Server
import pf.Endpoint
import ../../../../../../../../../../Board
import ../../../../../../../../../../Lease
import ../../../../../../../../../../Middlewares
import ../../../../../../../../../../News
import ../../../../../../../../../../Store

## POST /api/b/<board>/cards/<card>/checklist/tick (`item`; `done`, yes or no): a line of the card's
## checklist ticked, or not.
post! : { request : Server.Request, params : { board : Str, card : I64 }, context : Middlewares.Member, body : Board.Tick } => Try(Str, Endpoint.Refusal)
post! = |{ params, context, body, .. }| {
	Lease.editable!(params.card.to_str(), context.me)?
	match Store.tick_item!(params.board, params.card, body.item, body.done) {
		Ok({}) => {
			News.tell!(params.board, context.me, "")
			Ok("ticked")
		}
		Err(problem) => Err(Store.refused(problem))
	}
}
