import pf.Db

## packages/stripe's statements, the same on SQLite and on Postgres (its tables keep times as
## milliseconds, given here, so no statement needs `now()`): the app's users' customers, the Checkout
## Sessions, the subscriptions as Stripe's events last said, and the events handled. Each is a
## statement, so inside `Db.transaction!` it is part of the transaction (the webhook's). Errors are
## open unions, so a body can `?` them beside the app's own.
StripeStore := [].{

	## A Checkout Session as its row has it: its prices as JSON (`[{"price":…,"quantity":…}]`).
	CheckoutRow : { id : Str, user_id : Str, customer_id : Str, mode : Str, prices : Str, status : Str, payment_status : Str, amount_total : I64, currency : Str, subscription_id : Str, created_at : I64, updated_at : I64 }

	## A subscription as its row has it: its items as JSON (`[{"price":…,"product":…,"quantity":…}]`),
	## its times in milliseconds (0 for none).
	SubscriptionRow : { id : Str, user_id : Str, customer_id : Str, status : Str, items : Str, current_period_end : I64, cancel_at_period_end : Bool, cancel_at : I64, trial_end : I64, version : I64, updated_at : I64 }

	## The Stripe customer of the app's `user`, if it has one.
	customer_of! : Str => Try([Found(Str), Missing], [DbErr(Str), BadRow(Str), ..others])
	customer_of! = |user| {
		row : Try({ customer_id : Str }, [NotFound, DbErr(Str), BadRow(Str)])
		row = Db.one!("select customer_id from stripe_customers where user_id = $1", [Text(user)])
		found(row.map_ok(|customer| customer.customer_id))
	}

	## The app's user a Stripe customer is, if the package knows.
	user_of! : Str => Try([Found(Str), Missing], [DbErr(Str), BadRow(Str), ..others])
	user_of! = |customer| {
		row : Try({ user_id : Str }, [NotFound, DbErr(Str), BadRow(Str)])
		row = Db.one!("select user_id from stripe_customers where customer_id = $1", [Text(customer)])
		found(row.map_ok(|linked| linked.user_id))
	}

	## Records that `customer` is `user`'s, unless the user has one already (or the customer is
	## someone's): the first kept stays.
	link! : { user : Str, customer : Str, now : I64 } => Try({}, [DbErr(Str), ..others])
	link! = |linked| {
		_ = Db.run!("insert into stripe_customers (user_id, customer_id, created_at) values ($1, $2, $3) on conflict do nothing", [Text(linked.user), Text(linked.customer), Int(linked.now)])?
		Ok({})
	}

	## Whether `customer` is one whose user the app deleted (`Stripe.forget!`).
	forgotten! : Str => Try(Bool, [DbErr(Str), BadRow(Str), ..others])
	forgotten! = |customer| {
		rows : List({ customer_id : Str })
		rows = Db.all!("select customer_id from stripe_forgotten where customer_id = $1", [Text(customer)])?
		Ok(!rows.is_empty())
	}

	## Forgets `user` (the app deleted them): `customer` (theirs, "" for none) kept as forgotten,
	## and their customer's, checkouts' and subscriptions' rows deleted. Run it in a transaction, so
	## it goes all at once (`Stripe.forget!` does).
	forget_user! : { user : Str, customer : Str, now : I64 } => Try({}, [DbErr(Str), ..others])
	forget_user! = |gone| {
		if !gone.customer.is_empty() {
			_ = Db.run!("insert into stripe_forgotten (customer_id, forgotten_at) values ($1, $2) on conflict do nothing", [Text(gone.customer), Int(gone.now)])?
		}
		_ = Db.run!("delete from stripe_subscriptions where user_id = $1", [Text(gone.user)])?
		_ = Db.run!("delete from stripe_checkouts where user_id = $1", [Text(gone.user)])?
		_ = Db.run!("delete from stripe_customers where user_id = $1", [Text(gone.user)])?
		Ok({})
	}

	## Forgets `customer` (Stripe deleted it): the next checkout of its user makes another.
	forget! : Str => Try(U64, [DbErr(Str), ..others])
	forget! = |customer| Db.run!("delete from stripe_customers where customer_id = $1", [Text(customer)])

	## Records a Checkout Session the app has just made, open.
	made! : { id : Str, user : Str, customer : Str, mode : Str, prices : Str, now : I64 } => Try({}, [DbErr(Str), ..others])
	made! = |session| {
		_ = Db.run!(
			"insert into stripe_checkouts (id, user_id, customer_id, mode, prices, status, payment_status, amount_total, currency, subscription_id, created_at, updated_at) values ($1, $2, $3, $4, $5, 'open', 'unpaid', 0, '', '', $6, $6) on conflict do nothing",
			[Text(session.id), Text(session.user), Text(session.customer), Text(session.mode), Text(session.prices), Int(session.now)],
		)?
		Ok({})
	}

	## Records what Stripe says of a Checkout Session (an event's, or its answer's), made here or
	## not. Its status only leaves `open`, its payment stays `paid` (or `refunded`, `disputed`:
	## `charged!`), and its user, customer, subscription and PaymentIntent, once known, stay: an
	## event that comes late takes nothing back, nor gives back a payment taken back.
	seen! : { id : Str, user : Str, customer : Str, mode : Str, status : Str, payment_status : Str, amount_total : I64, currency : Str, subscription : Str, payment_intent : Str, now : I64 } => Try({}, [DbErr(Str), ..others])
	seen! = |session| {
		_ = Db.run!(
			"insert into stripe_checkouts (id, user_id, customer_id, mode, prices, status, payment_status, amount_total, currency, subscription_id, payment_intent, created_at, updated_at) values ($1, $2, $3, $4, '[]', $5, $6, $7, $8, $9, $11, $10, $10) on conflict (id) do update set user_id = case when stripe_checkouts.user_id = '' then excluded.user_id else stripe_checkouts.user_id end, customer_id = case when excluded.customer_id = '' then stripe_checkouts.customer_id else excluded.customer_id end, status = case when stripe_checkouts.status = 'open' then excluded.status else stripe_checkouts.status end, payment_status = case when stripe_checkouts.payment_status in ('paid', 'refunded', 'disputed') then stripe_checkouts.payment_status else excluded.payment_status end, amount_total = excluded.amount_total, currency = excluded.currency, subscription_id = case when excluded.subscription_id = '' then stripe_checkouts.subscription_id else excluded.subscription_id end, payment_intent = case when excluded.payment_intent = '' then stripe_checkouts.payment_intent else excluded.payment_intent end, updated_at = excluded.updated_at",
			[Text(session.id), Text(session.user), Text(session.customer), Text(session.mode), Text(session.status), Text(session.payment_status), Int(session.amount_total), Text(session.currency), Text(session.subscription), Int(session.now), Text(session.payment_intent)],
		)?
		Ok({})
	}

	## A one-time payment's charge changed (`StripeRules.charge_change`): the checkout paid by
	## `intent` refunded (from `paid` or `disputed`), disputed (from `paid`), or paid again once its
	## dispute is won (from `disputed`): the app's user it was for ("" when no checkout has
	## `intent`, or it was in none of those).
	charged! : Str, [Refunded, Disputed, Settled], I64 => Try(Str, [DbErr(Str), ..others])
	charged! = |intent, to, now| {
		(status, from) =
			match to {
				Refunded => ("refunded", "('paid', 'disputed')")
				Disputed => ("disputed", "('paid')")
				Settled => ("paid", "('disputed')")
			}
		read : Try({ user_id : Str }, [NotFound, DbErr(Str), BadRow(Str)])
		read = Db.one!("update stripe_checkouts set payment_status = $2, updated_at = $3 where payment_intent = $1 and payment_intent <> '' and payment_status in ${from} returning user_id", [Text(intent), Text(status), Int(now)])
		match read {
			Ok(row) => Ok(row.user_id)
			Err(NotFound) => Ok("")
			Err(DbErr(why)) | Err(BadRow(why)) => Err(DbErr(why))
		}
	}

	## The Checkout Session `id`, as kept.
	checkout! : Str => Try([Found(StripeStore.CheckoutRow), Missing], [DbErr(Str), BadRow(Str), ..others])
	checkout! = |id| found(Db.one!("select id, user_id, customer_id, mode, prices, status, payment_status, amount_total, currency, subscription_id, created_at, updated_at from stripe_checkouts where id = $1", [Text(id)]))

	## `user`'s one-time payments that have been paid, the newest first.
	paid_of! : Str => Try(List(StripeStore.CheckoutRow), [DbErr(Str), BadRow(Str), ..others])
	paid_of! = |user| Db.all!("select id, user_id, customer_id, mode, prices, status, payment_status, amount_total, currency, subscription_id, created_at, updated_at from stripe_checkouts where user_id = $1 and mode = 'payment' and payment_status in ('paid', 'no_payment_required') order by updated_at desc, id", [Text(user)])

	## Records a subscription as an event says it, if the event stands as high as the one that last
	## changed it or higher (`row.version`), and the subscription hasn't ended: so an event that
	## comes late never puts an older state back. Its user, once known, stays.
	seen_subscription! : StripeStore.SubscriptionRow => Try({}, [DbErr(Str), ..others])
	seen_subscription! = |row| {
		_ = Db.run!(
			"insert into stripe_subscriptions (id, user_id, customer_id, status, items, current_period_end, cancel_at_period_end, cancel_at, trial_end, version, updated_at) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) on conflict (id) do update set user_id = case when excluded.user_id = '' then stripe_subscriptions.user_id else excluded.user_id end, customer_id = excluded.customer_id, status = excluded.status, items = excluded.items, current_period_end = excluded.current_period_end, cancel_at_period_end = excluded.cancel_at_period_end, cancel_at = excluded.cancel_at, trial_end = excluded.trial_end, version = excluded.version, updated_at = excluded.updated_at where stripe_subscriptions.version <= excluded.version and stripe_subscriptions.status not in ('canceled', 'incomplete_expired')",
			values(row),
		)?
		Ok({})
	}

	## Records a subscription as Stripe's API says it now (a page asked, ahead of the events): its
	## state, but not a version, so any event that comes after it still counts. A new row stands
	## lowest (version 0); a subscription that has ended stays ended.
	fetched_subscription! : StripeStore.SubscriptionRow => Try({}, [DbErr(Str), ..others])
	fetched_subscription! = |row| {
		_ = Db.run!(
			"insert into stripe_subscriptions (id, user_id, customer_id, status, items, current_period_end, cancel_at_period_end, cancel_at, trial_end, version, updated_at) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) on conflict (id) do update set user_id = case when excluded.user_id = '' then stripe_subscriptions.user_id else excluded.user_id end, customer_id = excluded.customer_id, status = excluded.status, items = excluded.items, current_period_end = excluded.current_period_end, cancel_at_period_end = excluded.cancel_at_period_end, cancel_at = excluded.cancel_at, trial_end = excluded.trial_end, updated_at = excluded.updated_at where stripe_subscriptions.status not in ('canceled', 'incomplete_expired')",
			values({ ..row, version: 0 }),
		)?
		Ok({})
	}

	## The version of the event that last changed subscription `id`, if it is kept.
	version_of! : Str => Try([Found(I64), Missing], [DbErr(Str), BadRow(Str), ..others])
	version_of! = |id| {
		row : Try({ version : I64 }, [NotFound, DbErr(Str), BadRow(Str)])
		row = Db.one!("select version from stripe_subscriptions where id = $1", [Text(id)])
		found(row.map_ok(|subscription| subscription.version))
	}

	## `user`'s subscriptions, the one changed last first.
	subscriptions_of! : Str => Try(List(StripeStore.SubscriptionRow), [DbErr(Str), BadRow(Str), ..others])
	subscriptions_of! = |user| Db.all!("select id, user_id, customer_id, status, items, current_period_end, cancel_at_period_end, cancel_at, trial_end, version, updated_at from stripe_subscriptions where user_id = $1 order by updated_at desc, id", [Text(user)])

	## Records that event `id` is being handled: `Bool.True` the first time, `Bool.False` when it was
	## handled before (Stripe sent it again). Inside the webhook's transaction, so an event whose
	## handling fails isn't recorded, and one sent twice at once waits for the first to end. Sweeps
	## out the events handled more than 30 days before `now`.
	first_time! : { id : Str, type : Str, created : I64, now : I64 } => Try(Bool, [DbErr(Str), ..others])
	first_time! = |event| {
		_ = Db.run!("delete from stripe_events where handled_at < $1", [Int(event.now - 30 * 86_400_000)])?
		added = Db.run!("insert into stripe_events (id, event_type, created_at, handled_at) values ($1, $2, $3, $4) on conflict do nothing", [Text(event.id), Text(event.type), Int(event.created), Int(event.now)])?
		Ok(added == 1)
	}
}

## The row a statement read (`Db.one!`) as `Found`, or `Missing` when it read none.
found : Try(row, [NotFound, DbErr(Str), BadRow(Str)]) -> Try([Found(row), Missing], [DbErr(Str), BadRow(Str), ..others])
found = |read|
	match read {
		Ok(row) => Ok(Found(row))
		Err(NotFound) => Ok(Missing)
		Err(DbErr(why)) => Err(DbErr(why))
		Err(BadRow(why)) => Err(BadRow(why))
	}

## A subscription's row as a statement's parameters, in its columns' order.
values : StripeStore.SubscriptionRow -> List(Db.Value)
values = |row| [Text(row.id), Text(row.user_id), Text(row.customer_id), Text(row.status), Text(row.items), Int(row.current_period_end), Bool(row.cancel_at_period_end), Int(row.cancel_at), Int(row.trial_end), Int(row.version), Int(row.updated_at)]
