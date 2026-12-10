# A channel's route file (channel! and its hooks, plain Roc) is left as it is, in both copies (its
# middleware is its directory's, D-103).
import pf.Server
import pf.Endpoint
import pf.Channel

## An org's news.
channel! : { request : Server.Request, params : { org : Str }, context : { org : Str, name : Str } } => Try(Channel(Str, { title : Str }, []), Endpoint.Refusal)
channel! = |{ params, context, .. }| if context.org == params.org Ok(Channel.allow(context.name)) else Err(Forbidden)

on_open! = |{ who, .. }| [{ title: "welcome, ${who}" }]

# rocx: generated from channel.rocx: edit that file, not this one. Line N here is line N there.
