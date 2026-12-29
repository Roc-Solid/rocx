# ai

Claude, from a Roc Solid app's server (D-085), through Anthropic's Messages API: a question answered
whole (`Ai.ask!`), an answer streamed to a page as it is written (`Ai.stream!`), an answer read into
a Roc type (`Ai.extract!`), a model that uses the app's own functions as tools until it is done
(`Ai.run!`), and agents: a model with its role and tools, which another agent can use as a tool
(`Agent`, as Strands Agents' agents as tools). A prompt can carry images and PDFs, every reply says
what it cost in US dollars, and a run can be kept after each step and gone on with. Pure Roc on the server platform's
`Http.fetch_chunks!`: no platform change, no SDK.

The docs site's [AI page](https://roc-solid.github.io/ecosystem/ai) is the reference: asking,
streaming to a page, typed answers, images and PDFs, tools, agents, updates, conversations, steps,
what it costs, what can go wrong, what it sends, and the example app (`example/`, a notes assistant
whose tests run against a stand-in for the API).

## Installing it

Name the package in the app's header, with the two it uses (it names the server platform, so only
the server's half of an app sees it), and list its plugin:

```roc
app [program] { ai: "../packages/ai/main.roc", crypto: "../packages/crypto/main.roc", pf: platform "../server/platform/main.roc", tools: "../packages/tools/main.roc" }

import ai.Ai
import Generated/App

program = App.program({
    init!: |_started| Ok({}),
    plugins: [Ai.plugin({})],
})
```

The plugin reads its key and the API's address from the environment as the server starts (or the
file `--env-file` names: `rocx dev` names the `.env` where it runs), unless its options give them
(D-177). The model is the app's code, never a setting (D-193). Outside
`--dev` the server doesn't start without a key (console.anthropic.com); under `--dev` it logs
`AI off: no ANTHROPIC_API_KEY (each call answers NoKey)`, and each call answers `NoKey`.

| Variable | Or the option | What it is |
|---|---|---|
| `ANTHROPIC_API_KEY` | `key! : () => Str` | The API key: a secret, so the option is a function, called once as the server starts (`key!: \|\| Vault.anthropic_key!()`) |
| `ANTHROPIC_BASE_URL` | `base_url : Str` | Where the API is (`""`: the variable's, else `https://api.anthropic.com`; the tests point it at their stand-in) |

A model is named by its family, `Ai.Model`: `Opus`, `Sonnet`, `Haiku` or `Fable`, each the family's
newest, which rocx keeps current (`Ai.model_id`: `claude-opus-5-6`, `claude-sonnet-5-6`,
`claude-haiku-5-5`, `claude-fable-5-2`), so a new version comes with a new rocx; or `Default`. The
plugin's `model` is what a call that names none gets (`Default`: `Opus`, or `Haiku` under `--dev`);
a request's or an agent's `model` is that call's (`Default`: the plugin's).

`Opus` and `Fable` need an account that keeps its data 30 days (Anthropic's condition for Claude Opus
5.6 and Fable 5.2). One with zero data retention gets a 400 from the API: name `Sonnet` or `Haiku`, for
the plugin too, whose `Default` is `Opus`.

```roc
plugins: [Ai.plugin({ model: Sonnet })]
summary = Ai.ask!({ prompt: note.body, model: Haiku })?.text
```

## Traces

Every run and every call to the model is a span of the call's trace (D-199, the server platform's
`Trace`), with nothing for the app to do: `invoke_agent <label>` around a run, `chat <model>` around
each call to the model, `execute_tool <name>` around each tool. A call's span says what
OpenTelemetry's GenAI conventions name: `gen_ai.request.model`, `gen_ai.response.model`, the tokens
(`gen_ai.usage.input_tokens`, `gen_ai.usage.output_tokens`, `gen_ai.usage.cache_read.input_tokens`,
`gen_ai.usage.cache_creation.input_tokens`), `gen_ai.response.finish_reasons`, and what it cost
(`rocx.ai.cost_usd`); a run's, what it all cost and an error if it failed. What was asked and
answered isn't in them. packages/otel sends them to a collector, and packages/posthog sends them as
PostHog's AI observability; who a run was for is the trace's `enduser.id`
(`Trace.baggage!([{ name: "enduser.id", value: Text(member.id) }])`).

## On a phone

The package runs on the server only, and the key never leaves it: a phone app's pages talk to their
server as a browser does, so a chat streamed to a page (`events!`) or a channel's updates reach a
phone the same way. There is nothing for Android or iOS to answer.

## API

| Module | What it is |
|---|---|
| `Ai` | `plugin` and its `Options`, `Model` and `model_id`, `Request` and its `Effort`, `ask!`, `stream!`, `extract!`, `extract_with_cost!`, `extract_with_tools!` and `schema` (a `Schema`), `run!`, `run_with_cost!` and `tool`, `Heard`, `Reply`, `Problem`, `explain`, `without_calls` (a message without its tool calls, as `run!` keeps a turn cut off at `max_tokens`) |
| `Agent` | A model with its role and tools: `ask!`, `chat!`, `as_tool` |
| `Message` | A conversation's message: `user`, `user_with` (its `Part`s: text, images, PDFs), `assistant`, `of_blocks`, `role_of`, `blocks`, `text`, `to_json`, `from_json`, `save`, `load`; `File`, what a request's `files` hold |
| `Price` | What a request costs at the API's list prices: `usd`, `rates`; `Rates` |
| `Turn` | One turn put together from its stream's events: `start`, `step`, `stopped`, `stop_of`, `usage_of`, `model_of`, `billed` (each attempt, by its model, after a fallback), `message`, `calls`; `Heard`, `Stop`, `Usage` |
| `Sse` | Server-sent events read from a stream's bytes as they come: `feed` |

`PROPOSALS.md` says what it waits on.
