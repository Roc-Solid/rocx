import pf.Endpoint
import pf.Env
import pf.Http
import pf.Log
import openapi.OpenApi
import pf.Plugin
import pf.Time
import pf.Trace
import crypto.Base64
import tools.Content
import tools.JsonValue
import tools.Tool
import Message
import Price
import Sse
import Turn

## Claude, from the app's server, through Anthropic's Messages API: one effect for each way an app
## asks.
##
## - `ask!`: a question, its answer whole;
## - `stream!`: the answer passed on as it is written, a piece of text at a time (to a page, by an
##   endpoint's `events!`: when the page goes, the request ends, and the model stops writing);
## - `extract!`: the answer read into a Roc type, its JSON Schema the platform's (as
##   /openapi.json's), the model held to it;
## - `run!`: the model uses the app's tools (packages/tools' `Tool`s: one tool serves the app's MCP
##   server and its own model) until it is done.
##
## Each takes a `Request`: the prompt, or a conversation (`List(Message)`) to go on with, and what
## is left out has its default. Every call streams, so a long answer never times out; each turn is
## logged (`ai.turn`: the model, why it stopped, the tokens read, cached and written, what they cost,
## how long it took). A rate limit, an overloaded API or a passing server error, before anything was
## heard, is tried again, twice, after the time the API asks for.
##
## ```roc
## plugins: [Ai.plugin({})]   # ANTHROPIC_API_KEY; Opus, or Haiku under --dev, unless it names a model
##
## summary = Ai.ask!({ system: "Summarize in one sentence.", prompt: note.body })?.text
## ```
Ai := [].{

	## The API's key, which `key!` finds when the server starts (`ANTHROPIC_API_KEY`, from the
	## environment, unless the app gives a function of its own: a secret it keeps elsewhere); the
	## model a call that names none is given (`model`, an `Ai.Model`; `Default`: `Opus`, or `Haiku`
	## under `--dev`, where answers should come fast and cost little); and where the API is
	## (`base_url`; "" for `ANTHROPIC_BASE_URL`, else `https://api.anthropic.com`).
	Options := { key! : (() => Str) ?? key_from_env!, model : Ai.Model ?? Default, base_url : Str ?? "" }

	## The models a call may ask for, by family, each the family's newest, which this package keeps
	## current (`model_id`): an app names a family, never a version, and a new version comes with a
	## new rocx (D-193). `Default` is the plugin's (for the plugin: `Opus`, or `Haiku` under
	## `--dev`); it is one of the tags, so a model an app keeps (`model : Ai.Model`) goes wherever
	## one is asked for.
	##
	## `Opus` (Claude Opus 5.6) and `Fable` need an account that keeps its data 30 days: one with
	## zero data retention gets a 400 from the API, and names `Sonnet` or `Haiku`.
	Model : [Default, Opus, Sonnet, Haiku, Fable]

	## The name the API knows a model by: the family's newest; "" for `Default`, which the plugin
	## decides.
	model_id : Ai.Model -> Str
	model_id = |model|
		match model {
			Default => ""
			Opus => "claude-opus-5-6"
			Sonnet => "claude-sonnet-5-6"
			Haiku => "claude-haiku-5-5"
			Fable => "claude-fable-5-2"
		}

	## The AI plugin: its options, with the environment's where they leave something out, kept when
	## the server starts, and a look once started (`ai.model`: `default AI model: claude-opus-5-6`,
	## the model a call that names none is given; where the API is, when it isn't Anthropic's).
	## Outside `--dev` the server doesn't start without a key; under it, it starts, and each call
	## answers `NoKey`.
	plugin : Options -> Plugin.Value(context)
	plugin = |options| {
		key! = options.key!
		model = Ai.model_id(options.model)
		base_url = options.base_url
		{
			name: "ai",
			starts: [|_context| keep!({ key: key!(), model: model, base_url: base_url })],
			checks: [{ name: "ai.model", run!: |_context| check!() }],
		}
	}

	## How hard the model thinks before it answers, and how much it writes: `Low` for a quick
	## answer (chat, a label), `Medium` (the default), `High` for work that needs care, then
	## `XHigh` and `Max`. More costs more tokens and takes longer.
	Effort : [Low, Medium, High, XHigh, Max]

	## What to ask:
	##
	## - `prompt`: the user's message, after `messages` (`""`: none, `messages` is the conversation);
	## - `files`: images and PDFs sent with `prompt`, before its text (`Message.File`:
	##   `Image({ data, mime })`, `Pdf(bytes)`; `Message.user_with` makes such a message for
	##   `messages`);
	## - `messages`: the conversation so far (an earlier `Reply`'s `messages`, or `Message.load`ed);
	## - `system`: how the model should go about it: its role, the rules, the app's facts;
	## - `model`: this call's model (`Ai.Model`; `Default`: the plugin's);
	## - `max_tokens`: how much the model may write, its thinking too, at most (64,000);
	## - `effort`: `Medium`;
	## - `cache`: whether what is sent is kept in the API's prompt cache for the next call to read
	##   (yes: a conversation's next turn, or the same system prompt again, costs a tenth or less for
	##   what was kept);
	## - `max_turns`: how many turns `run!` takes at most (10);
	## - `web_searches`: how many times the model may search the web, at most (0, the default: not at
	##   all), in `run!` and `extract_with_tools!`. The API runs the searches itself; each costs
	##   `Price.search`, and what it finds is read as input. What it finds is anyone's words: check
	##   what the model makes of it as you would a stranger's;
	## - `label`: what the call is, on the log (`ai.turn`'s `label`: `"summary"`, an agent's name), so
	##   what each part of the app spends can be told apart;
	## - `updates`: whether `run!` tells its listener what to show while the model works (`Update`):
	##   the progress notes the model writes between tool calls (asked of the models that write them:
	##   every model but Haiku), each of the app's tools as it starts to run, with what
	##   it says it is doing, and the same from every agent it calls as a tool (no, the default: only
	##   text and `Calling`).
	Request := {
		prompt : Str ?? "",
		files : List(Message.File) ?? [],
		messages : List(Message) ?? [],
		system : Str ?? "",
		model : Ai.Model ?? Default,
		max_tokens : U64 ?? 64_000,
		effort : [Low, Medium, High, XHigh, Max] ?? Medium,
		cache : Bool ?? Bool.True,
		max_turns : U64 ?? 10,
		web_searches : U64 ?? 0,
		label : Str ?? "",
		updates : Bool ?? Bool.False,
	}

	## What `run!` tells its listener as the model works: its text as it is written (`Text`), each
	## tool's name as the model is about to use it (`Calling`), when the call asks for `updates`,
	## what a page can show meanwhile (`Update`: packages/tools' `Tool.Update`, a progress note or a
	## tool in use, from this call's model or an agent it called), and, once a turn's tools have
	## run, the conversation so far (`Step`): its `messages` end with the tools' results, so they can
	## be kept and sent again as a request's `messages` to go on (after the server stopped mid-run,
	## say), with what the run has used and cost so far (the agents it used as tools included). Its
	## listener's `Err` ends the run there (`Stopped`): a spending limit, checked each step.
	Heard : [Text(Str), Calling(Str), Update(Tool.Update), Step({ messages : List(Message), usage : Turn.Usage, cost_usd : Dec })]

	## The answer: its text, the conversation with it (to go on with, or to keep), why the model
	## stopped (`MaxTokens`: the text is cut off), what it used (`usage`, in tokens: all of `run!`'s
	## turns) and cost (`cost_usd`, in US dollars at the API's list prices: `Price`; `run!`'s turns
	## and the agents it used as tools), and the model that wrote it. A model `Price` doesn't know
	## costs 0, with a warning on the log (`ai.price`).
	Reply : { text : Str, messages : List(Message), stop : Turn.Stop, usage : Turn.Usage, cost_usd : Dec, model : Str }

	## What went wrong:
	##
	## - `NoKey`: no `ANTHROPIC_API_KEY`;
	## - `Status(code, why)`: the API refused (400: the request; 401: the key; 429: too many, still,
	##   after waiting; 529: overloaded);
	## - `Unreachable(why)`, `TimedOut`, `Broken(why)`: no whole answer came;
	## - `Refused(category)`: the model declined (the API's category, as `"cyber"`; often "");
	## - `Truncated`: `extract!`'s answer reached `max_tokens` before its JSON ended;
	## - `InvalidJson(why)`: `extract!`'s answer didn't fit its type, or the API couldn't hold the
	##   model to its schema (rare; asked again, it can answer);
	## - `TooManyTurns(reply)`: `run!` took `max_turns` turns and the model still wanted its tools:
	##   what it had done (its tools ran, perhaps changing things), as a `Reply` whose `messages`
	##   end with the last tools' results (so it can be kept, or gone on with) and whose `usage` is
	##   every turn's (to bill), `stop` `ToolUse`;
	## - `Stopped(why)`: the function given each piece of text said to stop.
	Problem(err) : [NoKey, Status(U16, Str), Unreachable(Str), TimedOut, Broken(Str), Refused(Str), Truncated, InvalidJson(Str), TooManyTurns(Reply), Stopped(err)]

	## The answer, whole.
	##
	##     reply = Ai.ask!({ system: "Answer in one sentence.", prompt: question })?
	##     reply.text
	ask! : Request => Try(Reply, Problem([]))
	ask! = |request| asked!(request, Err(NoFormat), |_| Ok({}))

	## The answer, each piece of text passed to `heard!` as the model writes it; then the whole.
	## An `Err` from `heard!` ends the request there (the model stops), as `Stopped`. From an
	## endpoint's `events!`, to a page:
	##
	##     Events.stream(|{ send!, .. }|
	##         match Ai.stream!({ prompt: params.question }, |text| send!({ text: text })) {
	##             Ok(_) => send!({ text: "" })
	##             Err(Stopped(Gone)) => Err(Gone)
	##             Err(problem) => send!({ text: Ai.explain(problem) })
	##         })
	stream! : Request, (Str => Try({}, err)) => Try(Reply, Problem(err))
	stream! = |request, heard!|
		asked!(
			request,
			Err(NoFormat),
			|heard|
				match heard {
					Text(said) => heard!(said)
					_ => Ok({})
				},
		)

	## How `extract!` and `tool` write the JSON Schema of a type (`a`; `r` is a tool's answer's): as
	## the platform writes /openapi.json's (`OpenApi`), trying `tags` for the names of its unions'
	## tags (`["Breakfast", "Lunch"]`; `[]` for a type with none).
	Schema(a, r) : { describe : Endpoint({}, a, r), List(Str) -> Str, tags : List(Str) }

	## The platform's schemas, for `extract!` and `tool` (given as a value, so it is made where the
	## type is known: `Ai.schema([])`).
	schema = |tags| { describe: OpenApi.body, tags: tags }

	## A function of the app's as a tool the model can use (packages/tools' `Tool`, so an MCP server
	## can offer it too): its name and what it does, for the model; the function, given the
	## arguments as its type and the context `run!` was given; and how the arguments' schema is
	## written (`Ai.schema([])`). Its `Err` goes back to the model as a tool error.
	##
	##     Ai.tool("add_note", "Adds a note, and answers it with its id", add!, Ai.schema([]))
	tool : Str, Str, (arg, ctx => Try(result, Str)), Schema(arg, result) -> Tool(ctx) where [arg.Json.Parseable([InvalidJson(Str)]), result.Json.Encodable(e)]
	tool = |name, description, handler!, wanted| {
		describe = wanted.describe
		Tool.typed(name, description, describe(tool_witness(handler!), wanted.tags), handler!)
	}

	## The answer, read into a Roc type: the model is held to its JSON Schema (the API's structured
	## outputs), and what it writes is read with `Json`, as an endpoint reads a body. A type that
	## isn't a record is asked for as an object's `result` field.
	##
	##     Meal : { items : List({ food : Str, grams : U32 }) }
	##     meal : Meal
	##     meal = Ai.extract!({ prompt: "two eggs and a slice of toast" }, Ai.schema([]))?
	##
	## The schema is the API's subset: a record's fields are all required, none other allowed, and
	## what the API doesn't hold a model to (a `U8`'s range) is checked as it is read.
	extract! : Request, Schema(a, {}) => Try(a, Problem([])) where [a.Json.Parseable([InvalidJson(Str)])]
	extract! = |request, wanted| Ai.extract_with_cost!(request, wanted).result

	## `extract!`, with what the call cost however it ended: an answer that didn't fit its type, or
	## was cut off at `max_tokens`, was still billed. (A request the API refused, or that never got
	## an answer, cost nothing.) For an app that counts what each call costs, as a judge of answers
	## does.
	##
	##     judged = Ai.extract_with_cost!({ prompt: rubric, model: Sonnet }, Ai.schema([]))
	##     spent = spent + judged.cost_usd
	##     verdict : Verdict
	##     verdict = judged.result?
	extract_with_cost! : Request, Schema(a, {}) => { result : Try(a, Problem([])), cost_usd : Dec } where [a.Json.Parseable([InvalidJson(Str)])]
	extract_with_cost! = |request, wanted| {
		{ format, wrapped } =
			match format_for(wanted) {
				Ok(made) => made
				Err(why) => return { result: Err(Broken(why)), cost_usd: 0.0 }
			}
		match asked!(request, Ok(format), |_| Ok({})) {
			Ok(reply) => { result: read_as(wanted, wrapped, reply), cost_usd: reply.cost_usd }
			Err(problem) => { result: Err(problem), cost_usd: 0.0 }
		}
	}

	## `extract_with_cost!`, once the model has what it needs from the app's tools (`run!`) or the web
	## (`web_searches`): it uses them as it likes, and its last answer is read into the type.
	##
	##     found = Ai.extract_with_tools!({ prompt: said, web_searches: 3 }, [search], context, Ai.schema([]))
	##     order : Order
	##     order = found.result?
	extract_with_tools! : Request, List(Tool(ctx)), ctx, Schema(a, {}) => { result : Try(a, Problem([])), cost_usd : Dec } where [a.Json.Parseable([InvalidJson(Str)])]
	extract_with_tools! = |request, tools, context, wanted| {
		{ format, wrapped } =
			match format_for(wanted) {
				Ok(made) => made
				Err(why) => return { result: Err(Broken(why)), cost_usd: 0.0 }
			}
		ran = traced_run!(request, tools, context, Ok(format), |_| Ok({}))
		match ran.result {
			Ok(reply) => { result: read_as(wanted, wrapped, reply), cost_usd: ran.cost_usd }
			Err(problem) => { result: Err(problem), cost_usd: ran.cost_usd }
		}
	}

	## The model, with the app's tools: each turn that asks for tools has them run (each in turn,
	## given `context`), their answers sent back, and the model goes on, until it stops asking (or
	## `max_turns`). `heard!` is given its text as it is written, and each tool's name as the model
	## is about to use it (`Calling`); with `updates`, what to show meanwhile (`Update`, `Heard`). A
	## tool's refusal (`Err("No note 7")`), arguments that don't
	## fit its type, and a tool it doesn't have go back to the model as a tool error, which it can
	## act on; a failure inside (`Failed`) too, its reason logged (`ai.tool`) and not sent. A turn cut
	## off at `max_tokens` (`stop` `MaxTokens`) ends the run: a tool call it hadn't finished isn't
	## run, and isn't in `messages` (which the API would refuse to go on with: a `tool_use` needs its
	## `tool_result`). After `max_turns`, `TooManyTurns` holds what was done.
	##
	##     tools = [Tool.typed("find_notes", "Finds the notes that mention a word", schema, Notes.find!)]
	##     reply = Ai.run!({ prompt: question }, tools, {}, |_| Ok({}))?
	##
	## A tool that works as a model does (an agent: `Agent.as_tool`) is run with a listener: its
	## updates are passed on when the call asks for `updates`, and what it cost is added to the run's
	## `cost_usd` (and its `Step`s').
	run! : Request, List(Tool(ctx)), ctx, (Heard => Try({}, err)) => Try(Reply, Problem(err))
	run! = |request, tools, context, heard!| Ai.run_with_cost!(request, tools, context, heard!).result

	## `run!`, with what the run cost however it ended: a run that fails part-way (a refusal, the API
	## refusing a later turn, its listener stopping it) has still been billed for its turns before
	## then. An agent used as a tool answers its caller this, so its caller counts what it cost.
	run_with_cost! : Request, List(Tool(ctx)), ctx, (Heard => Try({}, err)) => { result : Try(Reply, Problem(err)), cost_usd : Dec }
	run_with_cost! = |request, tools, context, heard!| traced_run!(request, tools, context, Err(NoFormat), heard!)

	## The run, its last answer held to a schema when there is one (`format`).
	traced_run! : Request, List(Tool(ctx)), ctx, Try(JsonValue, [NoFormat]), (Heard => Try({}, err)) => { result : Try(Reply, Problem(err)), cost_usd : Dec }
	traced_run! = |request, tools, context, format, heard!| {
		# The run is a span (D-199): `invoke_agent <label>`, its turns and tools inside it.
		named = if (request.label.is_empty()) "invoke_agent" else "invoke_agent ${request.label}"
		agent = if (request.label.is_empty()) [] else [{ name: "gen_ai.agent.name", value: Text(request.label) }]
		Trace.span!(
			named,
			[{ name: "gen_ai.operation.name", value: Text("invoke_agent") }, { name: "gen_ai.provider.name", value: Text("anthropic") }].concat(agent),
			|| {
				ran = run_untraced!(request, tools, context, format, heard!)
				Trace.set!([{ name: "rocx.ai.cost_usd", value: Float(ran.cost_usd) }])
				match ran.result {
					Ok(reply) => Trace.set!(usage_attributes(reply.usage).append({ name: "gen_ai.response.model", value: Text(reply.model) }))
					Err(problem) => Trace.failed!(Ai.explain(problem))
				}
				ran
			},
		)
	}

	## `traced_run!` without its span.
	run_untraced! : Request, List(Tool(ctx)), ctx, Try(JsonValue, [NoFormat]), (Heard => Try({}, err)) => { result : Try(Reply, Problem(err)), cost_usd : Dec }
	run_untraced! = |request, tools, context, format, heard!| {
		settings = settings!()
		if settings.key.is_empty() {
			return { result: Err(NoKey), cost_usd: 0.0 }
		}
		model = model_for(settings, request)
		described = tools.map(tool_json).concat(web_search_json(request.web_searches))
		betas = betas_for(model, request)
		# What the turn hears, passed on: with `updates`, its progress notes too.
		relay! = |heard|
			match heard {
				Text(said) => heard!(Text(said))
				Calling(name) => heard!(Calling(name))
				Progress(said) => if (request.updates) heard!(Update(Progress({ agent: request.label, says: said }))) else Ok({})
			}
		var $messages = conversation_of(request)
		var $usage = { input: 0, output: 0, cache_read: 0, cache_write: 0 }
		var $cost = 0.0
		var $turns = 0
		var $text = ""
		var $model = model
		while $turns < request.max_turns {
			turn =
				match turn!(settings, model, betas, request.label, body_of(model, request, $messages, described, format), relay!) {
					Ok(done) => done
					Err(problem) => return { result: Err(problem), cost_usd: $cost }
				}
			message = Turn.message(turn)
			$messages = $messages.append(message)
			$usage = added($usage, Turn.usage_of(turn))
			$cost = $cost + cost_of(turn)
			$turns = $turns + 1
			$text = Message.text(message)
			$model = Turn.model_of(turn)
			match Turn.stop_of(turn) {
				Refusal(category) => return { result: Err(Refused(category)), cost_usd: $cost }
				ToolUse => {
					var $results = []
					for call in Turn.calls(turn) {
						# With `updates`, each tool the app has as it starts to run, with what it says it does.
						if request.updates and tools.any(|each| each.name == call.name) {
							match heard!(Update(Using({ agent: request.label, tool: call.name, says: doing_for(tools, call.name) }))) {
								Ok({}) => {}
								Err(why) => return { result: Err(Stopped(why)), cost_usd: $cost }
							}
						}
						ran = called!(tools, context, call, request.updates, heard!)
						$results = $results.append(ran.result)
						# What an agent used as a tool spent, counted as the run's.
						$cost = $cost + ran.cost_usd
					}
					$messages = $messages.append(Message.of_blocks(User, $results))
					# The conversation as it stands, which can be sent again to go on.
					match heard!(Step({ messages: $messages, usage: $usage, cost_usd: $cost })) {
						Ok({}) => {}
						Err(why) => return { result: Err(Stopped(why)), cost_usd: $cost }
					}
				}
				PauseTurn => {}
				MaxTokens => {
					# Cut off: a tool call it was writing isn't whole, and isn't run; the message
					# without it (none, when nothing else is left), so the conversation can go on.
					cut = Ai.without_calls(message)
					kept = $messages.drop_last(1).concat(if (Message.blocks(cut).is_empty()) [] else [cut])
					return { result: Ok({ text: Message.text(message), messages: kept, stop: MaxTokens, usage: $usage, cost_usd: $cost, model: Turn.model_of(turn) }), cost_usd: $cost }
				}
				stop => return { result: Ok({ text: Message.text(message), messages: $messages, stop: stop, usage: $usage, cost_usd: $cost, model: Turn.model_of(turn) }), cost_usd: $cost }
			}
		}
		{ result: Err(TooManyTurns({ text: $text, messages: $messages, stop: ToolUse, usage: $usage, cost_usd: $cost, model: $model })), cost_usd: $cost }
	}

	## A message without its tool calls (`tool_use` blocks): what is left of a turn cut off at
	## `max_tokens`.
	without_calls : Message -> Message
	without_calls = |message| Message.of_blocks(Message.role_of(message), Message.blocks(message).drop_if(|block| block.get("type") == Ok(String("tool_use"))))

	## What went wrong, in a sentence: for the log, or a page.
	explain : Problem(err) -> Str
	explain = |problem|
		match problem {
			NoKey => "no ANTHROPIC_API_KEY"
			Status(code, why) => "the API answered ${code.to_str()}: ${why}"
			Unreachable(why) => "the API couldn't be reached: ${why}"
			TimedOut => "the API's answer took too long"
			Broken(why) => "the API's answer broke off: ${why}"
			Refused(category) => if (category.is_empty()) "the model declined" else "the model declined (${category})"
			Truncated => "the answer reached max_tokens before it ended"
			InvalidJson(why) => "the answer didn't fit its type: ${why}"
			TooManyTurns(_) => "the model still wanted its tools after max_turns turns"
			Stopped(_) => "stopped"
		}
}

## The API's version: what the request's shape is.
api_version : Str
api_version = "2026-10-21"

## The model when none is named, and under `--dev`.
default_model : Str
default_model = Ai.model_id(Opus)

dev_model : Str
dev_model = Ai.model_id(Haiku)

## The models that take `"fallbacks": "default"`: when one declines, the API runs the request
## again on the model it names for that refusal's category. All but Haiku.
falls_back : Str -> Bool
falls_back = |model| [Opus, Sonnet, Fable].map(Ai.model_id).contains(model)

## The beta that `fallbacks` needs.
fallback_beta : Str
fallback_beta = "server-side-fallback-2026-07-01"

## The models that write progress notes between tool calls, sent as text with `display: "updates"`
## and its beta: all but Haiku, whose notes come as text.
writes_updates : Str -> Bool
writes_updates = |model| [Opus, Sonnet, Fable].map(Ai.model_id).contains(model)

## The beta that `display: "updates"` needs.
updates_beta : Str
updates_beta = "thinking-display-updates-2026-08-18"

## The betas a request needs, as `anthropic-beta` lists them: the fallback's, and the progress
## notes'.
betas_for : Str, Ai.Request -> Str
betas_for = |model, request| {
	fallback = if (falls_back(model)) [fallback_beta] else []
	updates = if (request.updates and writes_updates(model)) [updates_beta] else []
	Str.join_with(fallback.concat(updates), ",")
}

## What a tool says it is doing while it runs ("" when it says nothing, or there is no such tool).
doing_for : List(Tool(ctx)), Str -> Str
doing_for = |tools, name|
	match tools.find_first(|tool| tool.name == name) {
		Ok(tool) => Tool.doing_of(tool)
		Err(_) => ""
	}

## Where the plugin keeps its settings.
settings_key : Str
settings_key = "ai:settings"

## The key, the default model (a call's own wins: `model_for`), and where the API is.
Settings : { key : Str, model : Str, base_url : Str }

## `ANTHROPIC_API_KEY`, from the environment; "" when it isn't set.
key_from_env! : () => Str
key_from_env! = || Env.var!("ANTHROPIC_API_KEY") ?? ""

## The options (the key as `key!` found it), with the environment's where they leave something out.
resolved! : Settings => Settings
resolved! = |given| {
	key = given.key.trim()
	model = if (!given.model.is_empty()) given.model else if (Env.dev!()) dev_model else default_model
	base = (if (given.base_url.is_empty()) (Env.var!("ANTHROPIC_BASE_URL") ?? "") else given.base_url).trim()
	{ key: key, model: model, base_url: if (base.is_empty()) anthropic else base.drop_suffix("/") }
}

## The plugin's start: its settings kept; outside `--dev`, none without a key.
keep! : Settings => Try({}, Str)
keep! = |given| {
	found = resolved!(given)
	if found.key.is_empty() and !Env.dev!() {
		Err("no ANTHROPIC_API_KEY: the AI plugin needs an Anthropic API key (console.anthropic.com), in the environment or from its key!")
	} else {
		Plugin.keep!(settings_key, Json.to_str(found))
		Ok({})
	}
}

## The settings the plugin's start kept; the environment's, without the plugin.
settings! : () => Settings
settings! = || {
	none : Settings
	none = { key: key_from_env!(), model: "", base_url: "" }
	match Plugin.kept!(settings_key) {
		Ok(text) => {
			parsed : Try(Settings, [InvalidJson(Str)])
			parsed = Json.parse(text)
			parsed ?? resolved!(none)
		}
		Err(NotFound) => resolved!(none)
	}
}

## Said on the log once the server has started: the model a call that names none is given (each
## call may name its own), and where the API is when it isn't Anthropic's.
check! : () => Try(Str, Str)
check! = || {
	found = settings!()
	if found.key.is_empty() {
		Ok("AI off: no ANTHROPIC_API_KEY (each call answers NoKey)")
	} else {
		Ok("default AI model: ${found.model}${if (found.base_url == anthropic) "" else ", at ${found.base_url}"}")
	}
}

## Anthropic's API, where a call goes unless `ANTHROPIC_BASE_URL` or the plugin's `base_url` says.
anthropic : Str
anthropic = "https://api.anthropic.com"

## The request's model, or the plugin's.
model_for : Settings, Ai.Request -> Str
model_for = |settings, request| {
	named = Ai.model_id(request.model)
	if (named.is_empty()) settings.model else named
}

## The conversation the request sends: its messages, then its prompt, its files before its text.
conversation_of : Ai.Request -> List(Message)
conversation_of = |request|
	if request.prompt.is_empty() and request.files.is_empty() {
		request.messages
	} else {
		parts : List(Message.Part)
		parts = request.files.map(
			|file|
				match file {
					Image(image) => Image(image)
					Pdf(bytes) => Pdf(bytes)
				},
		)
		request.messages.append(Message.user_with(parts.append(Text(request.prompt))))
	}

## One turn, for `ask!`, `stream!` and `extract!`: the reply, or the model's refusal.
asked! : Ai.Request, Try(JsonValue, [NoFormat]), (Turn.Heard => Try({}, err)) => Try(Ai.Reply, Ai.Problem(err))
asked! = |request, format, heard!| {
	settings = settings!()
	if settings.key.is_empty() {
		return Err(NoKey)
	}
	model = model_for(settings, request)
	messages = conversation_of(request)
	turn = turn!(settings, model, betas_for(model, request), request.label, body_of(model, request, messages, [], format), heard!)?
	message = Turn.message(turn)
	match Turn.stop_of(turn) {
		Refusal(category) => Err(Refused(category))
		stop => Ok({ text: Message.text(message), messages: messages.append(message), stop: stop, usage: Turn.usage_of(turn), cost_usd: cost_of(turn), model: Turn.model_of(turn) })
	}
}

## The last text block of the conversation's last message ("" for none): `extract!`'s JSON. One before
## it can hold JSON the model began and left.
last_text : List(Message) -> Str
last_text = |messages|
	match messages.last().map_ok(|message| Message.blocks(message).keep_if(|block| block.get("type") == Ok(String("text")))) {
		Ok([.., block]) =>
			match block.get("text") {
				Ok(String(text)) => text
				_ => ""
			}
		_ => ""
	}

## The request's JSON: the model, the conversation, the tools, how hard to think, the answer's
## schema, the cache and fallback the model takes, and, for `updates`, the model's progress notes
## as text (`display: "updates"`; its reasoning stays hidden).
body_of : Str, Ai.Request, List(Message), List(JsonValue), Try(JsonValue, [NoFormat]) -> Str
body_of = |model, request, messages, tools, format| {
	output = JsonValue.object_of([{ name: "effort", value: Ok(String(effort_name(request.effort))) }, { name: "format", value: format.map_err(|NoFormat| Absent) }])
	JsonValue.to_str(
		JsonValue.object_of([
			{ name: "model", value: Ok(String(model)) },
			{ name: "max_tokens", value: Ok(JsonValue.uint(request.max_tokens)) },
			{ name: "stream", value: Ok(Boolean(Bool.True)) },
			{ name: "system", value: JsonValue.text_unless_empty(request.system) },
			{ name: "messages", value: Ok(Array(messages.map(Message.to_json))) },
			{ name: "tools", value: if (tools.is_empty()) Err(Absent) else Ok(Array(tools)) },
			{ name: "output_config", value: Ok(output) },
			{ name: "cache_control", value: if (request.cache) Ok(Object([{ name: "type", value: String("ephemeral") }])) else Err(Absent) },
			{ name: "fallbacks", value: if (falls_back(model)) Ok(String("default")) else Err(Absent) },
			{ name: "thinking", value: if (request.updates and writes_updates(model)) Ok(Object([{ name: "type", value: String("adaptive") }, { name: "display", value: String("updates") }])) else Err(Absent) },
		]),
	)
}

effort_name : Ai.Effort -> Str
effort_name = |effort|
	match effort {
		Low => "low"
		Medium => "medium"
		High => "high"
		XHigh => "xhigh"
		Max => "max"
	}

## A tool as the API takes it: its name, what it does, its arguments' schema; its input streamed
## as the model writes it (`eager_input_streaming`), read whole and checked against its type
## before it runs.
tool_json : Tool(ctx) -> JsonValue
tool_json = |tool| {
	listed = Tool.to_json(tool)
	JsonValue.object_of([
		{ name: "name", value: listed.get("name").map_err(|_| Absent) },
		{ name: "description", value: listed.get("description").map_err(|_| Absent) },
		{ name: "input_schema", value: Ok(listed.get("inputSchema") ?? Object([{ name: "type", value: String("object") }])) },
		{ name: "eager_input_streaming", value: Ok(Boolean(Bool.True)) },
	])
}

## The API's own web search, when the call may use it: its results straight to the model
## (`direct`), not through code it writes to filter them, which is slower and for longer research.
web_search_json : U64 -> List(JsonValue)
web_search_json = |most|
	if most == 0 {
		[]
	} else {
		[Object([{ name: "type", value: String("web_search_20260318") }, { name: "name", value: String("web_search") }, { name: "max_uses", value: JsonValue.uint(most) }, { name: "allowed_callers", value: Array([String("direct")]) }])]
	}

## A tool the model asked for, run: its result, as the next turn sends it back, and what running
## it cost (an agent's calls; 0 for any other tool).
called! : List(Tool(ctx)), ctx, { id : Str, name : Str, input : Try(JsonValue, [InvalidJson(Str)]) }, Bool, (Ai.Heard => Try({}, err)) => { result : JsonValue, cost_usd : Dec }
called! = |tools, context, call, updates, heard!|
	# A tool's run is a span (D-199): `execute_tool <name>`.
	Trace.span!(
		"execute_tool ${call.name}",
		[{ name: "gen_ai.operation.name", value: Text("execute_tool") }, { name: "gen_ai.tool.name", value: Text(call.name) }, { name: "gen_ai.tool.call.id", value: Text(call.id) }],
		|| {
			ran = called_untraced!(tools, context, call, updates, heard!)
			if (ran.cost_usd > 0) Trace.set!([{ name: "rocx.ai.cost_usd", value: Float(ran.cost_usd) }]) else {}
			ran
		},
	)

called_untraced! : List(Tool(ctx)), ctx, { id : Str, name : Str, input : Try(JsonValue, [InvalidJson(Str)]) }, Bool, (Ai.Heard => Try({}, err)) => { result : JsonValue, cost_usd : Dec }
called_untraced! = |tools, context, call, updates, heard!| {
	answered = |content, error|
		JsonValue.object_of([
			{ name: "type", value: Ok(String("tool_result")) },
			{ name: "tool_use_id", value: Ok(String(call.id)) },
			{ name: "content", value: Ok(Array(content)) },
			{ name: "is_error", value: if (error) Ok(Boolean(Bool.True)) else Err(Absent) },
		])
	refused = |why| answered([text_block(why)], Bool.True)
	free = |result| { result: result, cost_usd: 0.0 }
	match tools.find_first(|tool| tool.name == call.name) {
		Err(_) => free(refused("There is no tool named ${call.name}."))
		Ok(tool) =>
			match call.input {
				Err(InvalidJson(raw)) => free(refused("The input for ${call.name} wasn't JSON: ${raw}"))
				Ok(input) => {
					ran : Tool.Ran
					ran =
						match Tool.listener_of(tool) {
							# A tool that works as a model does (an agent): its updates passed on when
							# the call asks for them, and what it cost answered.
							Ok(listening!) => {
								tell! = |update|
									match heard!(Update(update)) {
										Ok({}) => Ok({})
										Err(_) => Err(Stopped)
									}
								listener : Tool.Listener
								listener = { updates: updates, tell!: |update| if (updates) tell!(update) else Ok({}) }
								listening!(input, context, listener)
							}
							Err(Plain) => {
								prepare = tool.prepare
								outcome =
									match prepare(input) {
										Err(why) => Refused(why)
										Ok(run_tool!) => run_tool!(context)
									}
								{ outcome: outcome, cost_usd: 0.0 }
							}
						}
					result =
						match ran.outcome {
							Answered(done) => answered(done.content.map(content_json), Bool.False)
							Refused(why) => refused(why)
							Failed(why) => {
								Log.error!("ai.tool", { tool: call.name, failure: why })
								refused("${call.name} failed.")
							}
						}
					{ result: result, cost_usd: ran.cost_usd }
				}
			}
	}
}

## A tool's content, as a tool result holds it: text, an image; anything else as MCP writes it.
content_json : Content -> JsonValue
content_json = |content|
	match content {
		Text(said) => text_block(said)
		Image({ data, mime }) => Object([{ name: "type", value: String("image") }, { name: "source", value: Object([{ name: "type", value: String("base64") }, { name: "media_type", value: String(mime) }, { name: "data", value: String(Base64.encode(data)) }]) }])
		_ => text_block(JsonValue.to_str(Content.to_json(content)))
	}

text_block : Str -> JsonValue
text_block = |said| Object([{ name: "type", value: String("text") }, { name: "text", value: String(said) }])

## One turn: the request sent, its stream read into the turn (`heard!` given what it says as it
## comes), and logged. A 408, 409, 429, 500, 502, 503, 504 or 529, or an overloaded stream, before
## anything was heard, is tried again, twice, after what the API's `retry-after` says (a minute at
## most; else half a second, then a second).
turn! : Settings, Str, Str, Str, Str, (Turn.Heard => Try({}, err)) => Try(Turn, Ai.Problem(err))
turn! = |settings, model, betas, label, body, heard!|
	# A call to the model is a span (D-199): `chat <model>`, with what it used and cost.
	Trace.span!(
		"chat ${model}",
		[{ name: "gen_ai.operation.name", value: Text("chat") }, { name: "gen_ai.provider.name", value: Text("anthropic") }, { name: "gen_ai.request.model", value: Text(model) }].concat(if (label.is_empty()) [] else [{ name: "rocx.ai.label", value: Text(label) }]),
		|| {
			done = attempts!(settings, model, betas, label, body, heard!)
			match done {
				Ok(turn) =>
					Trace.set!(
						usage_attributes(Turn.usage_of(turn)).concat([
							{ name: "gen_ai.response.model", value: Text(Turn.model_of(turn)) },
							{ name: "gen_ai.response.finish_reasons", value: Json(Json.to_str([stop_word(Turn.stop_of(turn))])) },
							{ name: "rocx.ai.cost_usd", value: Float(cost_of(turn)) },
						]),
					)
				Err(problem) => Trace.failed!(Ai.explain(problem))
			}
			done
		},
	)

## A turn's tokens as OpenTelemetry's GenAI attributes: those read from the prompt's cache and
## written to it apart from the rest of the input, as Anthropic counts them.
usage_attributes : Turn.Usage -> List({ name : Str, value : Trace.Value })
usage_attributes = |usage| [
	{ name: "gen_ai.usage.input_tokens", value: Int(usage.input.to_i64_wrap()) },
	{ name: "gen_ai.usage.output_tokens", value: Int(usage.output.to_i64_wrap()) },
	{ name: "gen_ai.usage.cache_read.input_tokens", value: Int(usage.cache_read.to_i64_wrap()) },
	{ name: "gen_ai.usage.cache_creation.input_tokens", value: Int(usage.cache_write.to_i64_wrap()) },
]

## Why a turn stopped, as the API says it.
stop_word : Turn.Stop -> Str
stop_word = |stop|
	match stop {
		EndTurn => "end_turn"
		MaxTokens => "max_tokens"
		StopSequence => "stop_sequence"
		ToolUse => "tool_use"
		PauseTurn => "pause_turn"
		SchemaUnmet => "schema_enforcement_failed"
		Refusal(_) => "refusal"
		Other(reason) => reason
	}

## `turn!` without its span: the attempts.
attempts! : Settings, Str, Str, Str, Str, (Turn.Heard => Try({}, err)) => Try(Turn, Ai.Problem(err))
attempts! = |settings, model, betas, label, body, heard!| {
	var $attempt = 0
	var $last = Err(Broken("no attempt"))
	while $attempt <= 2 {
		began = Time.now_millis!()
		match attempt!(settings, betas, body, heard!) {
			Ok(turn) => {
				logged!(turn, label, Time.now_millis!() - began)
				return Ok(turn)
			}
			Err(Final(problem)) => return Err(problem)
			Err(Again(code, why, hinted)) => {
				$last = Err(Status(code, why))
				if $attempt < 2 {
					waited = hinted ?? (500 * ($attempt + 1))
					Log.warn!("ai.retry", { model: model, status: code, why: why, wait_ms: waited })
					Time.sleep!(waited)
				}
				$attempt = $attempt + 1
			}
		}
	}
	$last
}

## A turn on the log: what the call is (its label, when it has one), its model, why it stopped, its
## tokens, how long it took.
logged! : Turn, Str, I64 => {}
logged! = |turn, label, ms| {
	usage = Turn.usage_of(turn)
	stop =
		match Turn.stop_of(turn) {
			EndTurn => "end_turn"
			MaxTokens => "max_tokens"
			StopSequence => "stop_sequence"
			ToolUse => "tool_use"
			PauseTurn => "pause_turn"
			SchemaUnmet => "schema_enforcement_failed"
			Refusal(category) => "refusal ${category}"
			Other(reason) => reason
		}
	if label.is_empty() {
		Log.info!("ai.turn", { model: Turn.model_of(turn), stop: stop, input: usage.input, output: usage.output, cache_read: usage.cache_read, cache_write: usage.cache_write, cost_usd: cost_of(turn), ms: ms })
	} else {
		Log.info!("ai.turn", { label: label, model: Turn.model_of(turn), stop: stop, input: usage.input, output: usage.output, cache_read: usage.cache_read, cache_write: usage.cache_write, cost_usd: cost_of(turn), ms: ms })
	}
	for model in unpriced(turn) {
		Log.warn!("ai.price", { model: model, why: "no price known for this model: its tokens count 0 in cost_usd" })
	}
}

## What a turn cost, in US dollars: the web searches in it, and each attempt it is billed for, at its model's prices; 0 for a
## model `Price` doesn't know.
cost_of : Turn -> Dec
cost_of = |turn| Turn.billed(turn).fold(Price.search * Turn.searches_of(turn).to_dec(), |sum, attempt| sum + (Price.usd(attempt.model, attempt.usage) ?? 0.0))

## The models a turn ran on that `Price` doesn't know.
unpriced : Turn -> List(Str)
unpriced = |turn| Turn.billed(turn).keep_if(|attempt| Price.usd(attempt.model, attempt.usage).is_err()).map(|attempt| attempt.model)

## What a stream says as it is read: the turn so far, the bytes of an event not yet whole, and
## the answer's status (and its body, when it isn't a stream but an error).
Reading : { status : U16, retry_after : Str, failure : List(U8), rest : List(U8), turn : Turn, heard : Bool }

## One request, its stream read; `Again` for a failure worth trying again.
attempt! : Settings, Str, Str, (Turn.Heard => Try({}, err)) => Try(Turn, [Final(Ai.Problem(err)), Again(U16, Str, Try(U64, [Unsaid]))])
attempt! = |settings, beta_list, body, heard!| {
	betas = if (beta_list.is_empty()) [] else [{ name: "anthropic-beta", value: beta_list }]
	init : Http.Init
	init = {
		method: Post,
		headers: [{ name: "x-api-key", value: settings.key }, { name: "anthropic-version", value: api_version }, { name: "content-type", value: "application/json" }].concat(betas),
		body: Http.bytes(body.to_utf8()),
		timeout_ms: 1_800_000,
		max_bytes: 0,
	}
	start : Reading
	start = { status: 0, retry_after: "", failure: [], rest: [], turn: Turn.start, heard: Bool.False }
	step! = |reading, received|
		match received {
			Head(res) => Ok({ ..reading, status: res.status, retry_after: res.header("retry-after") ?? "" })
			Chunk(bytes) =>
				if reading.status < 200 or reading.status >= 300 {
					Ok({ ..reading, failure: if (reading.failure.len() > 65_536) reading.failure else reading.failure.concat(bytes) })
				} else {
					fed = Sse.feed(reading.rest, bytes)
					var $turn = reading.turn
					var $heard = reading.heard
					for data in fed.events {
						match Turn.step($turn, data) {
							Ok(next) => {
								$turn = next.turn
								for each in next.heard {
									match heard!(each) {
										Ok({}) => {
											$heard = Bool.True
										}
										Err(why) => return Err(Listener(why))
									}
								}
							}
							Err(Failed(kind, message)) => return Err(EventFailed(kind, message, $heard))
							Err(InvalidJson(why)) => return Err(BadEvent(why))
						}
					}
					Ok({ ..reading, rest: fed.rest, turn: $turn, heard: $heard })
				}
		}
	match Http.fetch_chunks!("${settings.base_url}/v1/messages", init, start, step!) {
		Ok(reading) =>
			if reading.status < 200 or reading.status >= 300 {
				why = error_message(reading.failure)
				if (retried(reading.status)) Err(Again(reading.status, why, wait_of(reading.retry_after))) else Err(Final(Status(reading.status, why)))
			} else if !Turn.stopped(reading.turn) {
				Err(Final(Broken("the stream ended before the turn did")))
			} else {
				Ok(reading.turn)
			}
		Err(Stopped(Listener(why))) => Err(Final(Stopped(why)))
		Err(Stopped(EventFailed(kind, message, heard))) => {
			code = status_of(kind)
			if (!heard and retried(code)) Err(Again(code, message, Err(Unsaid))) else Err(Final(Status(code, "${kind}: ${message}")))
		}
		Err(Stopped(BadEvent(why))) => Err(Final(Broken("an event that isn't JSON: ${why}")))
		Err(HttpErr(why)) => Err(Final(Unreachable(why)))
		Err(TimedOut) => Err(Final(TimedOut))
		Err(TooLarge) => Err(Final(Broken("too large")))
	}
}

## Whether a status is worth trying again.
retried : U16 -> Bool
retried = |code| [408, 409, 429, 500, 502, 503, 504, 529].contains(code)

## How long `retry-after` says to wait (seconds), in milliseconds: a minute at most; `Unsaid`
## when it says nothing.
wait_of : Str -> Try(U64, [Unsaid])
wait_of = |written|
	match U64.from_str(written.trim()) {
		Ok(seconds) => Ok(U64.min(seconds, 60) * 1000)
		Err(_) => Err(Unsaid)
	}

## The status an error event stands for.
status_of : Str -> U16
status_of = |kind|
	match kind {
		"overloaded_error" => 529
		"rate_limit_error" => 429
		"invalid_request_error" => 400
		"authentication_error" => 401
		"permission_error" => 403
		"not_found_error" => 404
		"request_too_large" => 413
		"timeout_error" => 504
		_ => 500
	}

## An error answer's message (`{"type":"error","error":{"type":…,"message":…}}`), or its text.
error_message : List(U8) -> Str
error_message = |bytes| {
	text = Str.from_utf8_lossy(bytes)
	match JsonValue.parse(text) {
		Ok(answer) =>
			match answer.get("error") {
				Ok(error) =>
					match (error.get("type"), error.get("message")) {
						(Ok(String(kind)), Ok(String(message))) => "${kind}: ${message}"
						_ => text
					}
				Err(_) => text
			}
		Err(_) => text
	}
}

## Two turns' usage, added.
added : Turn.Usage, Turn.Usage -> Turn.Usage
added = |a, b| { input: a.input + b.input, output: a.output + b.output, cache_read: a.cache_read + b.cache_read, cache_write: a.cache_write + b.cache_write }

## An endpoint of the answer's type, for `OpenApi` to write its schema: never run.
witness_for : Ai.Schema(a, {}) -> Endpoint({}, a, {})
witness_for = |_| Endpoint.local_json(Post, "/", |_, _, _| crash "Ai: a witness of an answer's type, never run")

## An endpoint of a tool's types, for `OpenApi` to write its arguments' schema: never run.
tool_witness : (arg, ctx => Try(result, Str)) -> Endpoint({}, arg, result)
tool_witness = |_| Endpoint.local_json(Post, "/", |_, _, _| crash "Ai: a witness of a tool's types, never run")

## What an answer of this type is held to, as the API takes it; `wrapped` when the type isn't a
## record, so the answer is an object's `result`.
format_for : Ai.Schema(a, {}) -> Try({ format : JsonValue, wrapped : Bool }, Str)
format_for = |wanted| {
	describe = wanted.describe
	described = JsonValue.parse(describe(witness_for(wanted), wanted.tags)).map_err(|InvalidJson(why)| "the answer's schema isn't JSON: ${why}").map_ok(strict)?
	wrapped = described.get("type") != Ok(String("object"))
	outer = if (wrapped) Object([{ name: "type", value: String("object") }, { name: "properties", value: Object([{ name: "result", value: described }]) }, { name: "required", value: Array([String("result")]) }, { name: "additionalProperties", value: Boolean(Bool.False) }]) else described
	Ok({ format: Object([{ name: "type", value: String("json_schema") }, { name: "schema", value: outer }]), wrapped })
}

## A reply held to a type's schema, read into the type.
read_as : Ai.Schema(a, {}), Bool, Ai.Reply -> Try(a, Ai.Problem([])) where [a.Json.Parseable([InvalidJson(Str)])]
read_as = |wanted, wrapped, reply|
	match reply.stop {
		MaxTokens => Err(Truncated)
		# Not to be read, even where what there is of it is JSON.
		SchemaUnmet => Err(InvalidJson("the API couldn't hold the answer to its schema"))
		_ =>
			match JsonValue.parse(last_text(reply.messages)) {
				Ok(answered) => decode_for(wanted, if (wrapped) (answered.get("result") ?? Null) else answered)
				Err(InvalidJson(why)) => Err(InvalidJson("the answer isn't JSON: ${why}"))
			}
	}

## The answer read into its type.
decode_for : Ai.Schema(a, {}), JsonValue -> Try(a, Ai.Problem([])) where [a.Json.Parseable([InvalidJson(Str)])]
decode_for = |_, value|
	match JsonValue.decode(value) {
		Ok(decoded) => Ok(decoded)
		Err(InvalidJson(why)) => Err(InvalidJson(why))
	}

## A schema as the API's structured outputs take it: every object closed
## (`additionalProperties: false`), `oneOf` as `anyOf`, and what it doesn't hold a model to (a
## number's range, a string's length, an integer's `format`) left out, for `Json` to check as the
## answer is read.
strict : JsonValue -> JsonValue
strict = |schema|
	match schema {
		Object(fields) => {
			kept = fields.keep_if(|field| kept_keyword(field.name, field.value)).map(|field| strict_field(field.name, field.value))
			closed = fields.any(|field| field.name == "type" and field.value == String("object")) and !kept.any(|field| field.name == "additionalProperties")
			Object(if (closed) kept.append({ name: "additionalProperties", value: Boolean(Bool.False) }) else kept)
		}
		_ => schema
	}

## Whether a keyword stays in a structured output's schema.
kept_keyword : Str, JsonValue -> Bool
kept_keyword = |key, value|
	if ["minimum", "maximum", "exclusiveMinimum", "exclusiveMaximum", "multipleOf", "minLength", "maxLength", "minItems", "maxItems"].contains(key) {
		Bool.False
	} else if key == "format" {
		match value {
			String(format) => ["date-time", "time", "date", "duration", "email", "hostname", "uri", "ipv4", "ipv6", "uuid"].contains(format)
			_ => Bool.False
		}
	} else {
		Bool.True
	}

## A keyword with the schemas in it made strict too.
strict_field : Str, JsonValue -> { name : Str, value : JsonValue }
strict_field = |key, value|
	match key {
		"properties" | "$defs" | "definitions" =>
			match value {
				Object(named) => { name: key, value: Object(named.map(|inner| { name: inner.name, value: strict(inner.value) })) }
				_ => { name: key, value: value }
			}
		"items" | "additionalProperties" | "not" => { name: key, value: strict(value) }
		"oneOf" => { name: "anyOf", value: strict_each(value) }
		"anyOf" | "allOf" | "prefixItems" => { name: key, value: strict_each(value) }
		_ => { name: key, value: value }
	}

strict_each : JsonValue -> JsonValue
strict_each = |value|
	match value {
		Array(items) => Array(items.map(strict))
		_ => value
	}

expect {
	given = JsonValue.parse("{\"type\":\"object\",\"properties\":{\"minimum\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":255},\"when\":{\"type\":\"string\",\"format\":\"date\"},\"kind\":{\"oneOf\":[{\"type\":\"string\",\"enum\":[\"A\"]},{\"type\":\"object\",\"properties\":{\"B\":{\"type\":\"integer\",\"format\":\"int64\"}},\"required\":[\"B\"],\"additionalProperties\":false}]}},\"required\":[\"minimum\",\"when\",\"kind\"]}") ?? Null
	JsonValue.to_str(strict(given)) == "{\"type\":\"object\",\"properties\":{\"minimum\":{\"type\":\"integer\"},\"when\":{\"type\":\"string\",\"format\":\"date\"},\"kind\":{\"anyOf\":[{\"type\":\"string\",\"enum\":[\"A\"]},{\"type\":\"object\",\"properties\":{\"B\":{\"type\":\"integer\"}},\"required\":[\"B\"],\"additionalProperties\":false}]}},\"required\":[\"minimum\",\"when\",\"kind\"],\"additionalProperties\":false}"
}

expect wait_of("2") == Ok(2000) and wait_of("0") == Ok(0) and wait_of("") == Err(Unsaid) and wait_of("600") == Ok(60_000)

expect error_message("{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"max_tokens: too large\"}}".to_utf8()) == "invalid_request_error: max_tokens: too large"

expect {
	cut = Message.of_blocks(Assistant, [Object([{ name: "type", value: String("text") }, { name: "text", value: String("Let me add ") }]), Object([{ name: "type", value: String("tool_use") }, { name: "id", value: String("toolu_1") }, { name: "name", value: String("add_note") }, { name: "input", value: Object([]) }])])
	Message.blocks(Ai.without_calls(cut)) == [Object([{ name: "type", value: String("text") }, { name: "text", value: String("Let me add ") }])] and Message.role_of(Ai.without_calls(cut)) == Assistant
}
expect Message.blocks(Ai.without_calls(Message.of_blocks(Assistant, [Object([{ name: "type", value: String("tool_use") }, { name: "id", value: String("toolu_1") }, { name: "name", value: String("x") }, { name: "input", value: Object([]) }])]))).is_empty()

# Every model a call may name has a price, so what it costs counts (`cost_usd`), and a budget kept by
# it stops it.
expect [Opus, Sonnet, Haiku, Fable].all(|model| Price.rates(Ai.model_id(model), 0).is_ok())
expect Ai.model_id(Default) == "" and Ai.model_id(Sonnet) == "claude-sonnet-5-6"
# A model an app keeps, annotated, goes where a request asks for one.
expect {
	kept : Ai.Model
	kept = Sonnet
	request : Ai.Request
	request = { prompt: "", model: kept }
	Ai.model_id(request.model) == "claude-sonnet-5-6"
}
expect falls_back(Ai.model_id(Fable)) and !falls_back(Ai.model_id(Haiku)) and !writes_updates(Ai.model_id(Haiku))
