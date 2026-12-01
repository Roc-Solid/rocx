import tools.JsonValue
import tools.Tool
import Ai
import Message

## An agent: a model with a role (its system prompt), the tools it may use, and how hard it thinks,
## made once and asked as often as needed (`ask!`, `chat!`). An agent is also a tool (`as_tool`):
## another agent can hand it a task, as it would call any tool, and gets its answer back. So a team
## is built of plain values: specialists, each with its own prompt and tools, and an agent that
## knows when to ask which.
##
##     keeper : Agent({})
##     keeper = { name: "notes_keeper", description: "Keeps the user's notes: give it a task in words", system: "You keep notes…", tools: Notes.tools }
##
##     assistant : Agent({})
##     assistant = { name: "assistant", description: "The user's assistant", system: "Hand note keeping to notes_keeper…", tools: [keeper.as_tool(), nutritionist.as_tool()] }
##
##     reply = Agent.chat!(assistant, conversation, {}, heard!)?
##
## Each agent's turns are on the log with its name (`ai.turn`'s `label`), so what each spends can
## be told apart. The context (`ctx`) is the caller's: every agent in a team gives its tools the one
## it was given. An agent with `updates` tells its listener what to show while it works
## (`Ai.Heard`'s `Update`), and the updates of every agent it calls as a tool, each by its name; an
## agent's `doing` is what a page shows while another agent has it at work.
Agent(ctx) := {
	name : Str,
	description : Str,
	system : Str,
	tools : List(Tool(ctx)) ?? [],
	model : Ai.Model ?? Default,
	effort : [Low, Medium, High, XHigh, Max] ?? Medium,
	max_turns : U64 ?? 10,
	max_tokens : U64 ?? 64_000,
	updates : Bool ?? Bool.False,
	doing : Str ?? "",
}.{

	## The agent's answer to `prompt`, a conversation of one message: its tools run until it is
	## done (`Ai.run!`), `heard!` given its text as it is written, each tool's name as it is about to
	## use it, and, with `updates`, what to show meanwhile.
	ask! : Agent(ctx), Str, ctx, (Ai.Heard => Try({}, err)) => Try(Ai.Reply, Ai.Problem(err))
	ask! = |agent, prompt, context, heard!| Agent.chat!(agent, [Message.user(prompt)], context, heard!)

	## The agent's next turn in a conversation (`messages`, the user's last): a chat's, or an
	## earlier reply's `messages` with a new `Message.user` after them.
	chat! : Agent(ctx), List(Message), ctx, (Ai.Heard => Try({}, err)) => Try(Ai.Reply, Ai.Problem(err))
	chat! = |agent, messages, context, heard!| asked!(agent, messages, context, agent.updates, heard!).result

	## The agent as a tool, for another agent (or an MCP server): its name and description are the
	## tool's, and it takes one argument, `task`, the work it is handed, in words. The task is a
	## conversation of its own (the agent sees nothing of the one it was called from); its answer's
	## text is the tool's result, and what went wrong (`Ai.explain`) a tool error the calling model
	## can act on. Its text isn't streamed to the caller; when the caller asks for `updates`, the
	## agent asks its model for them too, and its updates (its progress notes, its tools) are passed
	## on to the caller's listener, each by the agent's name. What its calls cost (its own agents'
	## included, and a failed run's turns) is answered with its result, and counted in the caller's
	## `cost_usd`. The tool's `doing` is the agent's.
	as_tool : Agent(ctx) -> Tool(ctx)
	as_tool = |agent| {
		# Without a listener (an MCP server's call): the agent as it is, its cost on its log lines.
		tool = Tool.new(agent.name, agent.description, task_schema, |arguments, context| handed!(agent, arguments, context, agent.updates, |_| Ok({})).outcome)
		tool
			.doing(agent.doing)
			.with_listener(
				|arguments, context, listener| {
					tell! = listener.tell!
					handed!(
						agent,
						arguments,
						context,
						listener.updates,
						|heard|
							match heard {
								Update(update) => tell!(update)
								_ => Ok({})
							},
					)
				},
			)
	}
}

## The agent's run, with `updates` as given, and what it cost however it ended.
asked! : Agent(ctx), List(Message), ctx, Bool, (Ai.Heard => Try({}, err)) => { result : Try(Ai.Reply, Ai.Problem(err)), cost_usd : Dec }
asked! = |agent, messages, context, updates, heard!| {
	request : Ai.Request
	request = { messages: messages, system: agent.system, model: agent.model, effort: agent.effort, max_turns: agent.max_turns, max_tokens: agent.max_tokens, label: agent.name, updates: updates }
	Ai.run_with_cost!(request, agent.tools, context, heard!)
}

## A task handed to the agent as a tool: its answer, or a tool error, with what its calls cost
## (a run that failed part-way was billed for its turns too).
handed! : Agent(ctx), JsonValue, ctx, Bool, (Ai.Heard => Try({}, err)) => Tool.Ran
handed! = |agent, arguments, context, updates, heard!|
	match arguments.get("task") {
		Ok(String(task)) if !task.trim().is_empty() => {
			ran = asked!(agent, [Message.user(task)], context, updates, heard!)
			outcome =
				match ran.result {
					Ok(reply) => Tool.text(reply.text)
					Err(problem) => Refused("${agent.name} couldn't do it: ${Ai.explain(problem)}")
				}
			{ outcome: outcome, cost_usd: ran.cost_usd }
		}
		_ => { outcome: Refused("${agent.name} needs a task: what to do, in words."), cost_usd: 0.0 }
	}

## What an agent takes as a tool: its task, in words.
task_schema : Str
task_schema = "{\"type\":\"object\",\"properties\":{\"task\":{\"type\":\"string\",\"description\":\"The work to hand over, in words: what to do, with everything needed to do it, as the agent sees nothing else of the conversation.\"}},\"required\":[\"task\"]}"

expect {
	helper : Agent({})
	helper = { name: "helper", description: "Helps", system: "Help." }
	listed = Tool.to_json(helper.as_tool())
	listed.get("name") == Ok(String("helper")) and listed.get("inputSchema").map_ok(JsonValue.to_str) == Ok(task_schema)
}
