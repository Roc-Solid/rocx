# stripe

Payments and subscriptions for Roc Solid apps through [Stripe](https://stripe.com), as a plugin
(D-082): Stripe's hosted Checkout for a one-time payment or a subscription, its hosted Customer
Portal for managing one, a webhook that keeps the app's database in step with Stripe, typed answers
to "what has this user paid for", and what an app's own billing page shows and does (D-129). Cards
are typed on Stripe's pages, never the app's. The package keeps the parts that are easy to get
wrong: the webhook's signature, each event handled once and in any order, one Stripe customer per
user, idempotency keys, and the page Checkout goes back to before the events have come. The app
keeps its prices, its pages, and what it does when someone pays (`on_event!`).

The docs site's [Stripe page](https://roc-solid.github.io/ecosystem/stripe) is the reference: the
example app file by file, the Stripe CLI, the webhook and its events, who has paid, a billing page
of your own, the API and its types, the tables, and testing without Stripe.

## Installing it

Name the package in the app's header (it names the server platform, so only the server's half of
an app sees it), and list its plugin:

```roc
app [program] { auth: "../packages/auth/main.roc", pf: platform "../server/platform/main.roc", stripe: "../packages/stripe/main.roc" }

import auth.Auth
import stripe.Stripe
import Generated/App

program = App.program({
    init!: |_started| Ok({}),
    plugins: [Auth.plugin({}), Stripe.plugin({})],
    database: Sqlite("data/app.db"),
})
```

The plugin adds its tables (`stripe/0001_stripe` to `stripe/0003_forgotten`) and, once the server
has started, a log line with the keys' mode (`stripe.keys`). It has no routes (D-116). The app
writes one route file, in a folder whose middleware lets Stripe's servers through:

- `routes/stripe/webhook/+server.roc`: `respond! = |{ request, .. }| Stripe.webhook_route!(request, Billing.on_event!)`

The plugin reads these as the server starts, unless its options give them (D-177):

| Variable | Or the option | What it is |
|---|---|---|
| `STRIPE_SECRET_KEY` | `secret_key! : () => Str` | The API's secret key (`sk_test_…`, `sk_live_…`, or a restricted `rk_…`) |
| `STRIPE_WEBHOOK_SECRET` | `webhook_secret! : () => Str` | The webhook endpoint's signing secret (`whsec_…`) |
| `STRIPE_API_URL` | | Where Stripe's API is (Stripe's by default; a test's stand-in) |

Outside `--dev` the server doesn't start without both secrets; under it, it starts with Stripe off.

## API

Who has paid, read from the package's tables, never Stripe:

| Function | Is |
| --- | --- |
| `subscribed! : Str => Bool` | whether the user has a subscription that is `paying` |
| `paid_for! : Str, Str => Bool` | whether they pay for a price or a product (`price_…`, `prod_…`): a `paying` subscription with it among its items, or a one-time payment for the price that was paid (and not refunded in full, nor disputed) |
| `subscription! : Str => Try(Stripe.Subscription, [NotSubscribed, DbErr(Str), ..])` | their subscription: the one that hasn't ended (the one changed last, if several), else the one that ended last |
| `subscriptions! : Str => Try(List(Stripe.Subscription), [DbErr(Str), ..])` | all of them, the one changed last first |
| `payments! : Str => Try(List(Stripe.Payment), [DbErr(Str), ..])` | their one-time payments that were paid (and not refunded in full, nor disputed), the newest first |
| `customer! : Str => Try(Str, [NoCustomer, DbErr(Str), ..])` | their Stripe customer (`cus_…`) |
| `forget! : Str => Try({}, [StripeErr(Str), DbErr(Str), ..])` | the user forgotten: their customer deleted at Stripe (their subscription ends), their rows gone |

The rest, with their types, are in the page's
[Its API](https://roc-solid.github.io/ecosystem/stripe#api): `checkout!`, `checkout_session!`,
`portal!`, `price!`, `card!`, `invoices!`, `cancel!`, `keep!`, `card_portal!`, `webhook_route!`,
`post!`, `get!` and `post_with!`.

## On a phone

The package runs on the server, so an Android app of the same pages needs nothing more. What a person
sees differs from a browser in one place, Checkout:

- A plan's button sends its form from the app, and the redirect to Stripe's Checkout opens in the
  phone's browser, outside the app. The app stays on the page it was on.
- Once it is paid, or turned back from, Checkout goes to `success_url` or `cancel_url` in that browser, which
  isn't signed in as the app is: a page for signed-in people, as the example's `/billing/done`, shows
  the sign-in page there. The person goes back to the app themselves.
- The webhook tells the server of the payment, so the app shows it the next time a page reads it
  (`/account` opened, or back to the pricing page). A page that stayed open doesn't change by itself.

So let `success_url` be a page anyone can open, which says that the payment went through and to go
back to the app. Tried on Android with the tests' stand-in for Stripe, not with Stripe itself.

`PROPOSALS.md` says what it waits on.
