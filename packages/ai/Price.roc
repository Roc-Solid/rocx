import Turn

## What the Messages API charges for a request, in US dollars, at Anthropic's list prices
## (platform.claude.com/docs/en/about-claude/pricing, read 2026-12-27): its tokens read, those of
## them read from the prompt cache and written to it, and its tokens written. `Ai`'s replies give
## it as `cost_usd`; `Price.usd` prices a usage an app kept.
##
## A cache write is priced as the 5-minute cache's (1.25 times the input's price): the package asks
## for that one. A discount the account has, fast mode, US-only inference (1.1 times) and the
## Batch API's half price aren't counted: the package asks for none of them. A model the table
## doesn't know (a newer one, or a proxy's own name) has no price (`NoPrice`).
Price := [].{

	## A web search the API runs (`Ai.Request`'s `web_searches`): 10 dollars a thousand.
	search : Dec
	search = 0.01

	## A model's prices, in US dollars per million tokens: for the tokens read (`input`), read from
	## the prompt cache (`cache_read`), written to it (`cache_write`), and written by the model
	## (`output`, its thinking too).
	Rates : { input : Dec, output : Dec, cache_read : Dec, cache_write : Dec }

	## A model's prices, for a request whose prompt is `prompt` tokens long (Claude Haiku 5.5 costs
	## more over 100,000; no other model's price depends on it). A model is named as the API names
	## it: `claude-opus-5-6`, or with its date (`claude-haiku-4-5-20251001`).
	rates : Str, U64 -> Try(Price.Rates, [NoPrice])
	rates = |model, prompt| {
		at = |input, output, cache_read| Ok({ input: input, output: output, cache_read: cache_read, cache_write: input * 1.25 })
		match undated(model) {
			"claude-fable-5-2" | "claude-mythos-5-2" => at(8.0, 40.0, 0.2)
			"claude-fable-5-1" | "claude-mythos-5-1" => at(10.0, 50.0, 0.25)
			"claude-fable-5" | "claude-mythos-5" => at(10.0, 50.0, 1.0)
			"claude-opus-5-6" | "claude-opus-5-5" => at(4.0, 20.0, 0.2)
			"claude-opus-5" | "claude-opus-4-8" | "claude-opus-4-7" | "claude-opus-4-6" | "claude-opus-4-5" => at(5.0, 25.0, 0.5)
			"claude-opus-4-1" | "claude-opus-4-0" | "claude-opus-4" => at(15.0, 75.0, 1.5)
			"claude-sonnet-5-6" | "claude-sonnet-5-5" => at(2.0, 10.0, 0.1)
			"claude-sonnet-5" => at(2.0, 10.0, 0.2)
			"claude-sonnet-4-6" | "claude-sonnet-4-5" | "claude-sonnet-4-0" | "claude-sonnet-4" => at(3.0, 15.0, 0.3)
			"claude-haiku-5-5" => if (prompt > 100_000) at(0.5, 2.5, 0.05) else at(0.1, 0.5, 0.01)
			"claude-haiku-4-5" => at(1.0, 5.0, 0.1)
			_ => Err(NoPrice)
		}
	}

	## What one request cost on a model, in US dollars: its usage, at the model's prices.
	##
	##     Price.usd("claude-opus-5-6", { input: 1_000, output: 500, cache_read: 20_000, cache_write: 0 })
	##     # Ok(0.018): 1,000 × $4 + 500 × $20 + 20,000 × $0.20, per million
	usd : Str, Turn.Usage -> Try(Dec, [NoPrice])
	usd = |model, usage| {
		prices = Price.rates(model, usage.input + usage.cache_read + usage.cache_write)?
		spent = usage.input.to_dec() * prices.input + usage.output.to_dec() * prices.output + usage.cache_read.to_dec() * prices.cache_read + usage.cache_write.to_dec() * prices.cache_write
		Ok(spent / 1_000_000.0)
	}
}

## A model's name without the date some end with (`claude-haiku-4-5-20251001`).
undated : Str -> Str
undated = |model| {
	parts = model.split_on("-")
	dated =
		match parts.last() {
			Ok(last) => last.to_utf8().len() == 8 and last.to_utf8().all(|byte| byte >= '0' and byte <= '9')
			Err(_) => Bool.False
		}
	if (dated) Str.join_with(parts.drop_last(1), "-") else model
}

expect Price.usd("claude-opus-5-6", { input: 1_000, output: 500, cache_read: 20_000, cache_write: 0 }) == Ok(0.018)

# A cache write is the 5-minute cache's: 1.25 times the input's price.
expect Price.usd("claude-sonnet-5-6", { input: 0, output: 0, cache_read: 0, cache_write: 1_000_000 }) == Ok(2.5)

# Claude Haiku 5.5 over 100,000 tokens of prompt, cache reads and writes counted in.
expect Price.usd("claude-haiku-5-5", { input: 100_000, output: 0, cache_read: 0, cache_write: 0 }) == Ok(0.01)
expect Price.usd("claude-haiku-5-5", { input: 50_000, output: 0, cache_read: 50_001, cache_write: 0 }) == Ok(0.02750005)

expect Price.usd("claude-haiku-4-5-20251001", { input: 1_000_000, output: 1_000_000, cache_read: 0, cache_write: 0 }) == Ok(6.0)

expect Price.usd("claude-fable-5-2", { input: 0, output: 0, cache_read: 1_000_000, cache_write: 0 }) == Ok(0.2)

expect Price.usd("acme-model-1", { input: 1, output: 1, cache_read: 0, cache_write: 0 }) == Err(NoPrice)

expect undated("claude-opus-5-6") == "claude-opus-5-6" and undated("claude-sonnet-4-5-20250929") == "claude-sonnet-4-5"
