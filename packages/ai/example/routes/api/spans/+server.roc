import pf.Server
import pf.Endpoint
import pf.Trace

## GET /api/spans: the spans that finished since the last time (D-199), as the tests read them: what
## packages/ai records of a run, each call to the model and each tool.
get! : { request : Server.Request, params : {}, context : c } => Try(List({ trace_id : Str, span_id : Str, parent_id : Str, name : Str, error : Str, attributes : List({ key : Str, value : Str }) }), Endpoint.Refusal)
get! = |_input| {
	taken = Trace.take!("example")
	Ok(taken.spans.map(|span| { trace_id: span.trace_id, span_id: span.span_id, parent_id: span.parent_id, name: span.name, error: span.error, attributes: span.attributes.map(|each| { key: each.name, value: Trace.text(each.value) }) }))
}
