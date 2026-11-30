## packages/stripe's example: an app that sells a subscription (Basic or Pro, monthly) and an e-book
## (once), through Stripe's hosted Checkout. The plugin brings its tables (D-082). The webhook is a
## route of the app's (routes/stripe/webhook/, D-116) calling the package's handler, which keeps the
## tables in step with Stripe. `Billing.on_event!` is the app's own part of each event: an e-book
## bought becomes an order. People sign in with packages/auth's dev sign-in (`rocx dev`: any
## address at once); `Accounts.admit!` keeps a row for each.
##
## Its pages: the pricing page (`/`), Checkout's way back (`/billing/done`), the account (`/account`:
## the subscription, cancelled or kept from there, its card and invoices, the orders, a button to
## the portal), a page for subscribers (`/pro`) and the e-book, for those who bought it (`/ebook`).
app [program] { auth: "../../auth/main.roc", crypto: "../../crypto/main.roc", intl: "../../intl/main.roc", pf: platform "../../../server/platform/main.roc", stripe: "../main.roc", time: "../../time/main.roc" }

import auth.Auth
import stripe.Stripe
import Generated/App
import Plans

program = App.program({
	# STRIPE_PRICE_BASIC, STRIPE_PRICE_PRO and STRIPE_PRICE_EBOOK, your prices: the server doesn't start
	# without them.
	init!: |_started| Plans.needed!({}),
	plugins: [
		Auth.plugin({}),
		# STRIPE_SECRET_KEY and STRIPE_WEBHOOK_SECRET, from the environment (the Stripe CLI's
		# `stripe listen` gives the second: the docs site's Stripe page, "Developing with the
		# Stripe CLI").
		Stripe.plugin({}),
	],
	database: Sqlite("data/stripe.db"),
})
