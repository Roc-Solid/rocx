# stripe

Payments and subscriptions for Roc Solid apps through [Stripe](https://stripe.com), as a plugin
(D-082): Stripe's hosted Checkout for a one-time payment or a subscription, its hosted Customer
Portal for managing one, a webhook that keeps the app's database in step with Stripe, typed
answers to "what has this user paid for", and what an app's own billing page shows and does (the
card, the invoices, cancelling and keeping: D-129). Cards are typed on Stripe's pages, never the
app's.

The package keeps the parts that are easy to get wrong: the webhook's signature (and its age), each
event handled once however often it comes, events that come out of order, one Stripe customer per
user, idempotency keys, the page Checkout goes back to before the events have come. The app keeps
its prices (made in Stripe's Dashboard), its pages, and what it does when someone pays
(`on_event!`).

The docs site's page, `/ecosystem/stripe`, is the guide; this is the reference. `example/` is an app
that sells a subscription and an e-book, and its tests (`example/test`) run it on SQLite and on
Postgres against a stand-in for Stripe's API (`example/test/stand-in.mjs`), never Stripe itself.

## Installing it

1. Name the package in the app's header (it names the server platform, so only the server's half
   of an app sees it), and list its plugin:

   ```roc
   app [program] { auth: "../packages/auth/main.roc", pf: platform "../server/platform/main.roc", stripe: "../packages/stripe/main.roc" }

   program = App.program({
       init!: |_started| Ok({}),
       plugins: [
           Auth.plugin({}),
           Stripe.plugin({}),
       ],
       database: Sqlite("data/app.db"),
   })
   ```

2. Add the webhook's route file (D-116), with the app's own handling of each event (`on_event!`,
   [below](#the-webhook)), in a folder whose middleware lets Stripe's servers through:

   ```roc
   # routes/stripe/webhook/+server.roc: POST /stripe/webhook
   import stripe.Stripe
   import ../../../Billing

   respond! = |{ request, .. }| Stripe.webhook_route!(request, Billing.on_event!)
   ```

3. Give the server its keys: `STRIPE_SECRET_KEY` (`sk_test_…` while you build, `sk_live_…` in
   production) and `STRIPE_WEBHOOK_SECRET` (the webhook endpoint's signing secret, `whsec_…`), or
   the plugin's `secret_key!` and `webhook_secret!` ([its options](#the-plugins-options)). A
   restricted key (`rk_…`) will do. It needs write access to Customers, Checkout Sessions,
   Subscriptions (`cancel!`, `keep!`) and the Customer Portal, and read access to Prices, Invoices
   and PaymentMethods (`price!`, `invoices!`, `card!`). Outside `--dev` the server doesn't start
   without both keys. Under `--dev` it starts with Stripe off: each call to Stripe answers
   `StripeErr`, and the webhook refuses every event with a 503. Once started, it logs the keys' mode
   (`stripe.keys`).

4. Send the browser to Checkout from an endpoint of the app's (a plan's button posts to it). Its
   every success is a redirect, so it answers a `Server.Response` of its own (D-106):

   ```roc
   post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { price : Str } } => Try(Server.Response, Endpoint.Refusal)
   post! = |{ context, body, .. }|
       match Stripe.checkout!({ user: context.user, email: context.email, mode: Subscription, prices: [{ price: body.price, quantity: 1 }], success_url: "/billing/done", cancel_url: "/pricing" }) {
           Ok(url) => Ok(Server.redirect(url))
           Err(StripeErr(why)) => Err(Status(502, why))
           Err(DbErr(why)) => Err(Failed(why))
       }
   ```

   The button's form reads its refusal (`use_submission!`) and shows it beside the button: Stripe's
   words when it refused, or couldn't be reached. The runtime follows the redirect to Checkout.

5. Ask who has paid: `Stripe.subscribed!(user)`, `Stripe.paid_for!(user, "price_…")` (or a
   product), `Stripe.subscription!(user)`, `Stripe.payments!(user)`. And write `on_event!` for what
   the app does itself when Stripe says something happened (below).

## Developing with the Stripe CLI

Stripe's test mode charges nothing: its test cards (`4242 4242 4242 4242`, any future date, any
CVC) pay on Checkout's page. In the Dashboard, in test mode:

1. Make the products and prices you sell (Product catalog); their ids (`price_…`) are what
   `checkout!` takes.
2. Save the Customer Portal's settings once (Settings, Billing, Customer portal): until they are
   saved, Stripe refuses to make a portal session in test mode.

Then forward Stripe's events to the app as you run it, with the [Stripe CLI](https://docs.stripe.com/stripe-cli):

```sh
stripe login
stripe listen --forward-to localhost:8080/stripe/webhook      # prints the webhook secret: whsec_…
export STRIPE_SECRET_KEY=sk_test_… STRIPE_WEBHOOK_SECRET=whsec_…
rocx dev                                                    # in another terminal
stripe trigger checkout.session.completed                   # an event of your own, to see one arrive
```

`stripe listen` signs what it forwards with a secret of its own (it stays the same from one run to
the next), sends every event type, and writes them as your account's API version unless given
`--latest`; the package reads either.

For production, add an endpoint in the Dashboard (Developers, Webhooks): its URL is
`<public URL>/stripe/webhook`, and its signing secret is that endpoint's `STRIPE_WEBHOOK_SECRET`.
Send it at least these events:

| Event | The package | Usually, the app's `on_event!` |
| --- | --- | --- |
| `checkout.session.completed` | the checkout complete, its customer linked to the user | fulfil a one-time payment that is `paid` |
| `checkout.session.async_payment_succeeded`, `…_failed` | its payment paid (or not) | fulfil it now (or say it failed) |
| `checkout.session.expired` | the checkout expired | |
| `customer.subscription.created`, `.updated`, `.deleted` (and `.paused`, `.resumed`, `.trial_will_end`) | the subscription as the event says it | welcome, goodbye |
| `invoice.paid`, `invoice.payment_failed` | | a receipt; ask them to update their card |
| `customer.deleted` | the user's customer forgotten | |
| `charge.refunded`, `charge.dispute.created`, `charge.dispute.closed` | a one-time payment refunded in full is `refunded`, a disputed one `disputed` (and `paid` again when the dispute is won): neither is paid for (`paid_for!`, `payments!`) | take back what it gave |

## The example

`example/` sells two monthly plans (Basic, Pro) and an e-book: a pricing page whose buttons post to
`/api/billing/checkout`, the page Checkout goes back to (`/billing/done`), an account page with the
subscription (cancelled or kept from there), its card (changed in the portal opened at it), the
invoices, the orders and the portal's button, a page for subscribers (`/pro`) and the e-book for
those who bought it (`/ebook`). Each button is a plain form whose refusal shows beside it
(`use_submission!`). `Billing.on_event!` writes an order when an e-book is paid. People sign in with
packages/auth's dev sign-in, so it runs under `rocx dev` only. It sells your test mode's prices, and
doesn't start without them (`Plans.needed!`, in its `init!`):

```sh
cd packages/stripe/example
export STRIPE_SECRET_KEY=sk_test_… STRIPE_WEBHOOK_SECRET=whsec_…   # the second from stripe listen
export STRIPE_PRICE_BASIC=price_… STRIPE_PRICE_PRO=price_… STRIPE_PRICE_EBOOK=price_…
stripe listen --forward-to localhost:8080/stripe/webhook &
rocx dev
```

Its tests need no account: `node --test 'packages/stripe/example/test/*.test.mjs'` builds it and
runs it against the stand-in, with the stand-in's prices, on SQLite, and on Postgres too with
`DATABASE_URL` (`just test-server` runs them); its pages in a browser too, in Chromium and Gecko.

## The plugin's options

The plugin reads its settings from the environment as the server starts, unless its options give
them (D-177). Its two secrets' options are functions, called once then, so a secret never sits in
the code (`Stripe.plugin({ secret_key!: |{}| Vault.stripe_key!({}) })`):

| Variable | Or the option | What it is |
|---|---|---|
| `STRIPE_SECRET_KEY` | `secret_key! : {} => Str` | The API's secret key (`sk_test_…`, `sk_live_…`, or a restricted `rk_…`); needed outside `--dev` |
| `STRIPE_WEBHOOK_SECRET` | `webhook_secret! : {} => Str` | The webhook endpoint's signing secret (`whsec_…`); needed outside `--dev` |
| `STRIPE_API_URL` | | Where Stripe's API is (Stripe's by default; a test's stand-in, or `stripe-mock`) |

The plugin has no routes (D-116): the webhook is where the app's route file is (the folder
`routes/stripe/webhook/`, say), and the endpoint's URL to give Stripe is that route's
(`<public URL>/stripe/webhook`). The plugin can't see the app's routes, so the line it logs once the
server has started doesn't name it (`stripe.keys`: `test mode, Stripe-Version …`), and no option
repeats the route file's path (`webhook_at` went, D-177). What the app does with each event is `webhook_route!`'s argument
(`on_event!`, [below](#the-webhook)).

## Checkout

```roc
Stripe.Checkout := {
    user : Str,                                          # the app's id for whoever pays
    email : Str ?? "",                                   # their address, for a customer made now
    mode : [Payment, Subscription],
    prices : List({ price : Str, quantity : U64 }),       # Stripe's price ids, and how many
    success_url : Str,                                   # a path of this site, or a URL
    cancel_url : Str,
    trial_days : U64 ?? 0,                               # a subscription's free days first
    promotion_codes : Bool ?? Bool.False,                # whether a promotion code may be typed
    metadata : List((Str, Str)) ?? [],                   # more of the app's own, on the session
}

Stripe.checkout! : Stripe.Checkout => Try(Str, [StripeErr(Str), DbErr(Str), ..])
```

`checkout!` makes a Checkout Session and gives its URL, for the endpoint to redirect to. Before it,
the user's Stripe customer: the one kept for them, or one made now (their `email`, and the app's
id in its metadata as `app_user_id`), kept in `stripe_customers`, so every checkout and the portal
of one user is one customer. The session carries the user as `client_reference_id`, and in its
metadata and its subscription's (or its payment's). A path (`/billing/done`) is put after the
server's public URL, and the success URL gets `session_id={CHECKOUT_SESSION_ID}` in its query
unless it names `{CHECKOUT_SESSION_ID}` itself: Stripe fills it in. The session is kept
(`stripe_checkouts`, with the prices it was for) until Stripe says how it ended.

`StripeErr` carries Stripe's own words (`No such price: 'price_x'`), or why it couldn't be reached.
A customer Stripe no longer has (deleted in the Dashboard, or test data cleared) is forgotten and
made again, and the session made with the new one.

Choose the mode from your own plan, never from the form: a price is Stripe's, but whether a button
subscribes or buys once is the app's. A user subscribed already changes plan in the portal; the
example's endpoint sends them to their account instead of to Checkout again.

### Prices by their lookup key

```roc
Stripe.price! : Str => Try(Str, [NoPrice, StripeErr(Str), ..])
```

`price!(key)` is the id of the active price whose lookup key is `key`, for `checkout!`'s prices. A
lookup key is a name you set on a price in the Dashboard (`pro_monthly`). It is the same in test and
live mode, where the ids differ, so the app needs no setting for each mode; and when the price
changes, you make a new price and move the key to it (`transfer_lookup_key`), with no change to the
app. `NoPrice` when no active price has it. It asks Stripe each time, which a checkout can afford.

A price changed that way leaves the subscriptions on the old one on its id: ask whether someone pays
for the product (`paid_for!(user, "prod_…")`), or for anything (`subscribed!`), rather than for a
price id. What a subscriber pays is their subscription's, not the key's: each of its items says
its price's amount, currency, interval and lookup key as Stripe sent them (`Stripe.Item`), so a page
can say "$4.99 a month" to someone who kept an older price, or tell a yearly plan from a monthly
one by its lookup key, without asking Stripe. A row kept before the package read these has 0 and ""
until Stripe's next event about the subscription.

## The page Checkout goes back to

```roc
Stripe.checkout_session! : Str, Str => Try(Stripe.Session, [NotYours, StripeErr(Str), DbErr(Str), ..])
```

Checkout goes back to the success URL as soon as it is paid, often before Stripe's events have come.
`checkout_session!(user, id)`, with the page's `?session_id=`, asks Stripe for the session (and its
subscription) and keeps both, so the page, and `subscribed!` after it, already say what was bought.
`NotYours` for a session of another user, or an id that isn't one. The events still count when
they come (their state is newer); `on_event!` runs for the events alone, so fulfil there.

## The Customer Portal

```roc
Stripe.portal! : Str, Str => Try(Str, [NoCustomer, StripeErr(Str), DbErr(Str), ..])
```

`portal!(user, return_url)` gives the URL of Stripe's portal for the user's customer: their plan,
their card, their invoices, cancelling. What they change there comes back as events. `NoCustomer`
when they have never checked out. What the portal offers is set in the Dashboard.

## An app's own billing page

The portal does everything a subscriber may change. An app that would rather show billing on a page
of its own (beside the account's other settings, in its own words) has these, D-129:

```roc
Stripe.card! : Str => Try(Stripe.Card, [NoCard, StripeErr(Str), DbErr(Str), ..])
Stripe.invoices! : Str => Try(List(Stripe.Invoice), [StripeErr(Str), DbErr(Str), ..])
Stripe.cancel! : Str => Try(Stripe.Subscription, [NotSubscribed, StripeErr(Str), DbErr(Str), ..])
Stripe.keep! : Str => Try(Stripe.Subscription, [NotSubscribed, StripeErr(Str), DbErr(Str), ..])
Stripe.card_portal! : Str, Str => Try(Str, [NoCustomer, StripeErr(Str), DbErr(Str), ..])

Stripe.Card : { brand : Str, last4 : Str, exp_month : U64, exp_year : U64 }
```

- `card!(user)` is the card their subscription is charged to: the subscription that hasn't ended,
  asked of Stripe with its `default_payment_method` (Checkout sets it to the card typed there),
  else their customer's default (`invoice_settings.default_payment_method`, set in the portal).
  `brand` as Stripe writes it (`visa`, `mastercard`, `amex`). `NoCard` when they have never checked
  out, or neither is a card (a bank account, Link).
- `invoices!(user)` is their invoices, the newest first, the last 24: a subscription's first (of
  nothing, for a trial) and each month's, drafts too (`status`). Each has its `number`, `created_ms`,
  what was paid, the page where it can be seen and paid (`hosted_url`) and its PDF (`pdf_url`). None
  when they have never checked out.
- `cancel!(user)` sets their subscription that hasn't ended to end at its period's end
  (`cancel_at_period_end`), as the portal's Cancel does: paid for until then, nothing more charged;
  during a trial that is the trial's end, before the first charge. `keep!(user)` undoes it (or an
  end set in the Dashboard, a `cancel_at`), so it goes on, charged as before. Each keeps Stripe's
  answer at once, so `subscription!` (and so the page) says it before the event comes; the
  `customer.subscription.updated` event still counts when it does. `NotSubscribed` when they have
  no subscription that hasn't ended: one that has can't be taken back, it is a new checkout.
- `card_portal!(user, return_url)` is the portal opened at changing the card
  (`flow_data[type]=payment_method_update`), coming back to `return_url` once it is changed: the
  one thing such a page can't do itself, since cards are typed on Stripe's pages.

`card!` and `invoices!` ask Stripe each time (the package keeps no cards or invoices): read them on
the billing page, not on every page. The example's account page has all of them
(`/api/billing`, `/api/billing/cancel`, `/api/billing/keep`, `/api/billing/card`).

## Who has paid

All of these read the package's tables, never Stripe:

| Function | Is |
| --- | --- |
| `subscribed! : Str => Bool` | whether the user has a subscription that is `paying` |
| `paid_for! : Str, Str => Bool` | whether they pay for a price or a product (`price_…`, `prod_…`): a `paying` subscription with it among its items, or a one-time payment for the price that was paid (and not refunded in full, nor disputed) |
| `subscription! : Str => Try(Stripe.Subscription, [NotSubscribed, DbErr(Str), ..])` | their subscription: the one that hasn't ended (the one changed last, if several), else the one that ended last |
| `subscriptions! : Str => Try(List(Stripe.Subscription), [DbErr(Str), ..])` | all of them, the one changed last first |
| `payments! : Str => Try(List(Stripe.Payment), [DbErr(Str), ..])` | their one-time payments that were paid (and not refunded in full, nor disputed), the newest first |
| `customer! : Str => Try(Str, [NoCustomer, DbErr(Str), ..])` | their Stripe customer (`cus_…`) |
| `forget! : Str => Try({}, [StripeErr(Str), DbErr(Str), ..])` | the user forgotten: their customer deleted at Stripe (their subscription ends), their rows gone ([Deleting a user](#deleting-a-user)) |

`subscribed!` and `paid_for!` are a no when the database can't be read (and an error on the log),
so a page they guard stays shut.

```roc
Stripe.Subscription : {
    id : Str, user : Str, customer : Str,
    status : Stripe.Status,
    items : List(Stripe.Item),
    current_period_end_ms : I64,      # when it renews, or ends
    cancel_at_period_end : Bool,      # cancelled in the portal: it ends then
    cancel_at_ms : I64,               # when it is set to end (0: it isn't)
    trial_end_ms : I64,               # 0: no trial
}

Stripe.Item : {
    price : Str, product : Str, quantity : U64,
    unit_amount : I64,                # what one costs, in the currency's smallest unit (499: $4.99)
    currency : Str,                   # "usd"
    interval : Str,                   # "day", "week", "month" or "year"; "" for a one-time price
    interval_count : U64,             # every how many of them (1)
    lookup_key : Str,                 # "" for none
}

Stripe.Status : [Incomplete, IncompleteExpired, Trialing, Active, PastDue, Canceled, Unpaid, Paused, Other(Str)]
Stripe.Payment : { session : Str, prices : List({ price : Str, quantity : U64 }), amount_total : I64, currency : Str, paid_ms : I64 }
```

`Stripe.paying(status)` is `Active`, `Trialing` or `PastDue`: a payment that failed keeps access
while Stripe tries the card again, as the account's settings say (Billing, Revenue recovery); then
the subscription is `Unpaid` or `Canceled`. An app stricter than that reads `status` itself.
`Stripe.ended(status)` is `Canceled` or `IncompleteExpired`. `status_of` and `status_name` turn
Stripe's words (`past_due`) into a status and back. Amounts are in the currency's smallest unit
(1500 for $15.00), times in milliseconds since 1970.

A gate is middleware: the example's `subscribers` is `Auth.required_with` with
`Stripe.subscribed!` in its step, answering anyone else with a redirect to the pricing page. It
guards the `(subscribers)` group (its `+middleware.roc`): the Pro page and its endpoint, whose paths
the group doesn't change.

## The webhook

```roc
Stripe.webhook_route! : Server.Request, (Stripe.Event => Try({}, Str)) => Server.Response
```

`POST /stripe/webhook`, the app's route file (`routes/stripe/webhook/+server.roc`, D-116) calling
`Stripe.webhook_route!(request, on_event!)`; 405 for a method but POST. The middleware of the
folders it is in is around it, `routes/+middleware.roc` included. Stripe's servers call it, signed
in as nobody: a request without an `Origin`, as Stripe's is, passes the platform's cross-site
check, but a middleware there that wants every request signed in would refuse it, so keep the
file out of a group that guards. An app with nothing of its own to do gives `|_| Ok({})`.

1. **Its signature.** `Stripe-Signature` is `t=<seconds>,v1=<signature>[,v1=…]`. One `v1` must be
   the HMAC-SHA256, under `STRIPE_WEBHOOK_SECRET`, of `<t>.` followed by the request's body as it
   came (the bytes: never parsed and written again), compared in constant time; and `t` at most five
   minutes old, so a request someone kept can't be sent again later. Anything else is a 400, and a
   warning on the log.
2. **Once.** The event's id is recorded (`stripe_events`) in the transaction that handles it: one
   that comes again is answered 200 and not handled again, and two copies at once wait for each
   other.
3. **Kept.** In the same transaction: a Checkout Session's state (`stripe_checkouts`) and its
   customer linked to its user; a subscription's state (`stripe_subscriptions`); a deleted customer
   forgotten.
4. **The app's `on_event!`**, still in the transaction, with the event read (`Stripe.Event`). Its
   `Err`, or a database error, rolls all of it back and answers 500: Stripe sends the event again
   later, for up to three days. Otherwise a 200, `{"received":true}`.

```roc
Stripe.Event : { id : Str, type : Str, created_ms : I64, livemode : Bool, user : Str, about : Stripe.About, object : Str }
Stripe.About : [Session(Stripe.Session), Subscription(Stripe.Subscription), Invoice(Stripe.Invoice), Other]
Stripe.Session : { id : Str, user : Str, customer : Str, mode : [Payment, Subscription, Setup], status : [Open, Complete, Expired], paid : Bool, amount_total : I64, currency : Str, subscription : Str, prices : List({ price : Str, quantity : U64 }), metadata : List((Str, Str)) }
Stripe.Invoice : { id : Str, customer : Str, subscription : Str, status : Str, amount_due : I64, amount_paid : I64, currency : Str, hosted_url : Str, attempt_count : U64, billing_reason : Str, created_ms : I64, number : Str, pdf_url : Str }
```

`user` is the app's user the event is about: the session's `client_reference_id`, or the user whose
customer it names ("" when the package knows none: a customer made in the Dashboard). A session's
`prices` are those it was made with (none for one made elsewhere, a Payment Link's); `paid` is
`paid` or `no_payment_required`. `object` is the event's `data.object`, as Stripe sent it:
`StripeRules.text(event.object, ["field", "inside"])` reads anything else.

```roc
on_event! : Stripe.Event => Try({}, Str)
on_event! = |event|
    match event.about {
        Session(session) if session.mode == Payment and session.paid and event.type == "checkout.session.completed" =>
            Orders.fulfil!(event.user, session).map_err(|DbErr(why)| why)
        Invoice(invoice) if event.type == "invoice.payment_failed" =>
            Job.enqueue!(Jobs.card_failed, { user: event.user, pay_at: invoice.hosted_url }, {}).map_err(|JobErr(why)| why)
        _ => Ok({})
    }
```

Keep slow work (a fetch, sending mail) out of `on_event!`: queue a job, which commits with the
event. On Turso, a transaction that loses to another's write runs again, and `on_event!` with it.

**Events out of order.** Stripe doesn't promise any order, and sends an event again until it is
answered. A subscription's row keeps a version: the event's time in seconds, four times over, plus
its kind (`created` 0, any other 1, `deleted` 2). An event changes the row only if its version is as
high or higher, so one that comes late never puts an older state back; a subscription that has
ended stays ended. Two changes in the same second stand level: the package then asks Stripe for the
subscription as it is now, and keeps that. A Checkout Session only goes from `open` to `complete`
or `expired`, and stays `paid` once it is. What `checkout_session!` kept counts as older than any
event.

**API versions.** The package asks for `Stripe-Version: 2025-03-31.basil` (`Stripe.api_version`).
Events come in the webhook endpoint's own version; the package reads a subscription's period end and
an invoice's subscription from where either version keeps them (since basil, on the items and on
the invoice's `parent`).

## Anything else of Stripe's API

`Stripe.post!(path, fields)` and `Stripe.get!(path, query)` ask Stripe's API as the package does
(the secret key, `Stripe-Version`, an `Idempotency-Key` on a POST, tried again on a network error,
a 409, a 429 or a 5xx, unless Stripe says not to): Stripe's JSON, or `StripeErr`.
`StripeRules.text`, `int`, `bool`, `id_at`, `at` and `elements` read it.

`post!`'s idempotency key is new each call, so it guards against a retry of that call, not against
the app asking again (a job run again after a crash, a form sent twice). For a create the app may ask
twice, `Stripe.post_with!` takes a key of the app's own, the same each time the same thing is asked:
Stripe answers a key it has seen (for 24 hours) as it did the first time, and makes nothing more.

```roc
refund = Stripe.post_with!({ path: "/v1/refunds", fields: [("payment_intent", intent)], idempotency_key: "refund-order-${order.id}" })?
```

## Deleting a user

`Stripe.forget!(user) : Try({}, [StripeErr(Str), DbErr(Str), ..])`, for an app deleting someone
(with packages/auth's `Auth.forget!` and its own rows): their customer deleted at Stripe, which ends
any subscription of theirs there at once (no refund is made: refund first, with `post_with!`, if one
is owed), then their customer's, checkouts' and subscriptions' rows, in one transaction. Their
invoices stay at Stripe, which keeps them as tax law wants. A customer Stripe doesn't have any more
is forgotten all the same; someone who never checked out has nothing to delete there. Ask it before
deleting the app's own rows: if Stripe can't be reached, nothing is deleted, and it can be asked
again.

The customer's id is kept as forgotten (`stripe_forgotten`), so the events Stripe sends after (the
subscription's end, the customer's deletion, whose metadata still names the user) are taken (a 200)
and kept nowhere: they can't bring the user's rows back. `on_event!` is given them with no user.

## The tables

`stripe/0001_stripe`, `stripe/0002_refunds` and `stripe/0003_forgotten`, the same on SQLite and on
Postgres (times are milliseconds, given by the package):

- `stripe_customers`: `user_id`, `customer_id`, `created_at`;
- `stripe_checkouts`: `id`, `user_id`, `customer_id`, `mode`, `prices` (JSON), `status`,
  `payment_status` (`paid`, or `refunded` and `disputed` once a charge's event says so),
  `amount_total`, `currency`, `subscription_id`, `payment_intent`, `created_at`, `updated_at`;
- `stripe_subscriptions`: `id`, `user_id`, `customer_id`, `status`, `items` (JSON),
  `current_period_end`, `cancel_at_period_end`, `cancel_at`, `trial_end`, `version`, `updated_at`;
- `stripe_events`: `id`, `event_type`, `created_at`, `handled_at`; swept after 30 days;
- `stripe_forgotten`: `customer_id`, `forgotten_at`: customers whose users were forgotten.

## Safety

- **No card ever reaches the app**: Checkout and the portal are Stripe's pages.
- **The webhook takes Stripe's word only**: a signature of the very bytes it was sent, under the
  endpoint's secret, compared in constant time, at most five minutes old. Without
  `STRIPE_WEBHOOK_SECRET` nothing is accepted: outside `--dev` the server doesn't start, and under
  `--dev` the webhook answers every event 503 (a signature under an empty key is anyone's to make).
- **What the app reads is its own database**, kept by signed events, so a page that checks
  `subscribed!` doesn't wait on Stripe, and nothing the browser sends decides who has paid.
- **A checkout belongs to its user**: `checkout_session!` refuses another user's session.
- **Idempotency keys** on every create: a request tried again after a network error makes one
  customer, one session. A customer's key is the same for the same user and address, so two
  checkouts at once make one customer.
- **Test and live keys** are told apart at start; live keys under `--dev` are a warning on the log.

## Testing an app

`STRIPE_API_URL` points the package at a stand-in. `example/test/stand-in.mjs` is one: Node, no
dependencies, the endpoints the package calls answering with Stripe's objects, a `complete(id)` that
does what paying on Checkout's page does (a subscription charged to a Visa ending 4242, `CARD`, with
its first invoice), `update`, `deleteCustomer`, `bill(subscription)` (a month's invoice),
`giveCard(customer)` (a default card of the customer's own), `failedInvoice(subscription)` (an
invoice whose payment failed), `event(type, object)` and `sign(body)` (a `Stripe-Signature` as
Stripe makes it). Every request it was sent is in `requests` (`{ method, path, form, query,
headers }`), and `since(n)` lists those after the `n`th as `METHOD /path`. Copy it into an app's
tests, or import it from where rocx is. `stripe-mock` (Stripe's own) answers every endpoint with
fixed objects, but keeps no state.

## Status

Built and tested (D-082): Checkout (payments and subscriptions, trials, promotion codes), the
Customer Portal, the webhook (signatures, once, out of order), the tables on SQLite and Postgres, the
checks for who has paid, a one-time payment refunded in full or disputed no longer paid for, the
app's own idempotency keys (`post_with!`), prices by their lookup key (`price!`), an app's own
billing page (D-129: the card, the invoices, cancelling and keeping, the portal at the card), and
each item's price terms (D-131). Not yet: Stripe Tax, metered billing, Connect, embedded Checkout,
changing a plan from the app, refunds beyond `post!`. PROPOSALS.md has them.
