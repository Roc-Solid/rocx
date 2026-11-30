import pf.Env
import time.Date

## What the example sells: two plans to subscribe to and an e-book bought once, each one of your
## Stripe account's prices (made in the Dashboard's product catalog): `STRIPE_PRICE_BASIC` and
## `STRIPE_PRICE_PRO`, recurring monthly, and `STRIPE_PRICE_EBOOK`, one-time. The server doesn't
## start without them (`Plans.needed!`, in main.roc's `init!`).
Plans := [].{

	## Something to buy: its name, its price at Stripe, whether it is a subscription, what it costs
	## and what it gives, as the pricing page says them.
	Plan : { name : Str, price : Str, subscription : Bool, cost : Str, blurb : Str }

	## Everything the pricing page offers.
	all! : {} => List(Plans.Plan)
	all! = |{}| [
		{ name: "Basic", price: price!("STRIPE_PRICE_BASIC"), subscription: Bool.True, cost: "$5 a month", blurb: "The pro pages, for one." },
		{ name: "Pro", price: price!("STRIPE_PRICE_PRO"), subscription: Bool.True, cost: "$15 a month", blurb: "The pro pages, and our thanks." },
		{ name: "The e-book", price: Plans.ebook!({}), subscription: Bool.False, cost: "$9, once", blurb: "Ours to keep: a book about Roc." },
	]

	## The plan whose price is `price`; `NotFound` for one the page doesn't offer.
	of! : Str => Try(Plans.Plan, [NotFound])
	of! = |price| Plans.all!({}).find_first(|plan| plan.price == price).map_err(|_| NotFound)

	## The e-book's price.
	ebook! : {} => Str
	ebook! = |{}| price!("STRIPE_PRICE_EBOOK")

	## The names of the plans these prices are (a price the page doesn't offer as itself).
	named! : List(Str) => Str
	named! = |prices| {
		plans = Plans.all!({})
		Str.join_with(prices.map(|price| plans.find_first(|plan| plan.price == price).map_ok(|plan| plan.name) ?? price), ", ")
	}

	## Whether the server has every price the example sells, for main.roc's `init!`, whose `Err`
	## stops the server: without them the pricing page would offer prices that aren't yours.
	needed! : {} => Try({}, Str)
	needed! = |{}| {
		var $missing = []
		for name in ["STRIPE_PRICE_BASIC", "STRIPE_PRICE_PRO", "STRIPE_PRICE_EBOOK"] {
			if price!(name).is_empty() {
				$missing = $missing.append(name)
			}
		}
		if $missing.is_empty() {
			Ok({})
		} else {
			Err("${Str.join_with($missing, ", ")} not set: your Stripe prices' ids (price_…), from the Dashboard's product catalog")
		}
	}

	## A day as people read it, from milliseconds since 1970 (UTC): `2026-12-25` (packages/time's
	## `Date`).
	day : I64 -> Str
	day = |ms| Date.from_millis_since_epoch(ms).to_iso_str()
}

## The price in the environment variable `name` (`price_…`); "" when it isn't set, which only
## `needed!` sees, as the server doesn't start then.
price! : Str => Str
price! = |name| (Env.var!(name) ?? "").trim()

expect Plans.day(0) == "1970-01-01"
expect Plans.day(951_782_400_000) == "2000-02-29"
expect Plans.day(4_102_444_799_999) == "2099-12-31"
