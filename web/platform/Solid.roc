import Host
import Context

## Solid 2.0's primitives, as Roc names them: `createSignal` is `create_signal!`, and so on. A read
## is an accessor (`count!()`), and it is tracked: a computation that reads it runs again when it
## changes. The browser's timers are here too (`set_interval!`, `set_timeout!`, and
## `set_interval_with!` for one that ticks only while something holds), each stopped by the `clear!`
## it answers, or when what started it goes, and the display's frames (`on_frame!`,
## `on_frame_with!`), which stop when what started them goes.
##
##     import pf.Solid exposing [create_signal!, update!, create_memo!, create_selector!, create_optimistic!, create_optimistic_store!, create_effect!, create_render_effect!, create_effect_with!, on_cleanup!, on_settled!, refresh!, is_pending!, untrack!, use_context!, set_interval!, set_interval_with!]
##
##     (count!, set_count!) = create_signal!(0.U64)
##     doubled! = create_memo!(|| count!() * 2)
##     create_effect!(|| room!(), |room| Api.events_room({ room }).listen!(heard!))
Solid := [].{

	## A value that changes: its accessor and its setter (a tuple: Roc's list patterns may not
	## match). Writes apply when the handler making them is done, as in Solid 2.0, so a read in that
	## handler still gives the value before them: `set_count!(count!() + 1)` twice in one handler
	## adds one. `update!` writes from the value the handler's writes leave, and composes.
	##
	## Given a value `==` the one it has, the setter writes nothing and tells no one (Solid's
	## `createSignal`, which compares by default; a memo does the same, D-109): `set_open!(Bool.True)`
	## on an open panel runs nothing. It compares with the value the handler's writes so far leave,
	## as `update!` reads it. So its value compares: it is data (records, tags, lists, text, numbers;
	## a type of one's own needs its `is_eq`). For a value that doesn't (a timer's `clear!`), see
	## `create_signal_with!`.
	create_signal! : a => ((() => a), (a => {})) where [a.is_eq : a, a -> Bool]
	create_signal! = |value| Solid.create_signal_with!(value, { equals: |a, b| a == b })

	## A signal with its options (Solid's `createSignal(value, { equals })`): `equals` says whether
	## the value given to the setter is the one it has (the handler's writes so far applied), and
	## then the setter writes nothing. `|_, _| Bool.False` writes whatever it is given, as Solid's
	## `equals: false` does: for a value that doesn't compare, a function in it (a timer's `clear!`)
	## or a type of one's own without `is_eq`.
	##
	##     (timer!, set_timer!) = create_signal_with!(Stopped, { equals: |_, _| Bool.False })
	##     start! = || set_timer!(Running(set_interval!(1000, tick!)))
	create_signal_with! : a, { equals : a, a -> Bool } => ((() => a), (a => {}))
	create_signal_with! = |value, options| {
		equals = options.equals
		id = Host.signal_new!(Box.box(|| value))
		read! = || {
			current = Box.unbox(Host.signal_get!(id))
			current()
		}
		write! = |next| {
			latest = Box.unbox(Host.signal_latest!(id))
			if !equals(latest(), next) {
				Host.signal_set!(id, Box.box(|| next))
			}
		}
		(read!, write!)
	}

	## Writes what `change` makes of the value (Solid 2.0's function form of a setter,
	## `setCount((c) => c + 1)`), from a handler, given the accessor and its setter: a signal's
	## (`create_signal!`) or an optimistic value's (`create_optimistic!`). `change` is given the
	## value as the handler's writes so far leave it, not yet applied, so two updates in one handler
	## compose: the second is given what the first made. Only `update!` sees a write before it
	## applies, as only Solid's function form does: a plain read in the handler (`count!()`) still
	## gives the value before the handler's writes.
	##
	##     (count!, set_count!) = create_signal!(0)
	##     add! = |n| update!(count!, set_count!, |c| c + n)
	##     <button on:click={|| {
	##         add!(1)
	##         add!(1)
	##     }}>Two more</button>
	##
	## Anything else `read!` reads is as it is: a memo isn't computed again from the handler's
	## writes. Anywhere but in a handler, the setter fails, as it does on its own.
	update! : (() => a), (a => {}), (a -> a) => {}
	update! = |read!, write!, change| {
		Host.own_writes!(Bool.True)
		latest = read!()
		Host.own_writes!(Bool.False)
		write!(change(latest))
	}

	## A value computed from others, computed again when they change: its accessor. It is async when
	## it calls the server: until the answer is in, reading it makes the reader wait (it runs again
	## once the answer is in); a failure shows the nearest <Errored>.
	##
	## Computed again to a value `==` the one it had, it tells no one (Solid's `createMemo`, D-109):
	## what reads it runs again only when it changed. So a memo of a part of what changes often (a
	## page's answer read again, a clock) is where a part of the page that shows only that part is
	## kept. Its value compares, so it is data (records, tags, lists, text, numbers; a type of one's
	## own needs its `is_eq`); what doesn't (a function, markup) is computed in a function instead.
	create_memo! : (() => a) => (() => a) where [a.is_eq : a, a -> Bool]
	create_memo! = |compute| {
		run! = || {
			value = compute()
			boxed = Box.box(|| value)
			last = Box.unbox(Host.memo_last!(boxed))
			Host.memo_done!(boxed, last() == value)
			""
		}
		id = Host.memo_new!(Box.box(run!))
		|| {
			value = Box.unbox(Host.memo_get!(id))
			value()
		}
	}

	## Whether a key is the source's value now (Solid's `createSelector`), for many readers at once:
	## a list's rows. Each reader is told only when the answer for its own key changes, so a
	## selection moving from one row to another runs those two rows' readers again, not every row's.
	## Keys are compared as `Str.inspect` writes them (the source's value, and each key asked about).
	##
	##     (selected!, set_selected!) = create_signal!(0.U64)
	##     is_selected! = create_selector!(selected!)
	##
	##     {...rows!().map(|row| <tr key={row.id} class:danger={is_selected!(row.id)}>…</tr>)}
	create_selector! : (() => a) => (a => Bool)
	create_selector! = |source| {
		id = Host.selector_new!(Box.box(|| Str.inspect(source())))
		|key| Host.selector_is!(id, Str.inspect(key))
	}

	## A value the page shows ahead of the server (Solid 2.0's `createOptimistic`): its accessor and
	## its setter. It is `compute`'s, a memo (the server's data, say: `|| board.read!()`),
	## until a handler writes it: the write shows once the handler is done, and is held until the
	## submissions that handler sent are done (an action's, `Router.use_action!`; or the form its
	## `submit` sends), the page's reads read again by then, so the server's data takes its place
	## with no frame of the old. A refusal ends it too: the value is the server's again, the refusal
	## the submission's `error`. With nothing sent, the write is undone at once, as Solid 2.0
	## undoes one outside a transition. Writes from several handlers whose submissions are on their
	## way at once are one guess, as Solid 2.0 entangles writes to one value: the latest shows until
	## the last of those submissions is done, then the server's (a refusal among them shows only
	## then).
	##
	##     (cards!, set_cards!) = create_optimistic!(|| board.read!())
	##     move! = use_action!(Api.post_move({}))
	##     on_drop! = |day| {
	##         set_cards!(moved(cards!(), dragged!(), day))
	##         move!({ card: dragged!(), day })
	##     }
	##
	## Two writes in one handler compose through `update!`: `update!(cards!, set_cards!, |cards| …)`
	## is given what the first wrote. On the server there are no handlers: it is `compute`'s. So it is
	## for a value one handler knows (a name, a count). Where several submissions may be on their way
	## and each should come and go on its own, applied to the server's latest data (cards dragged
	## quickly), use `create_optimistic_store!`.
	create_optimistic! : (() => a) => ((() => a), (a => {})) where [a.is_eq : a, a -> Bool]
	create_optimistic! = |compute| {
		source! = Solid.create_memo!(compute)
		held : [Held(a), Unheld]
		held = Unheld
		id = Host.signal_new!(Box.box(|| held))
		read! = || {
			current = Box.unbox(Host.signal_get!(id))
			match current() {
				Held(value) => value
				Unheld => source!()
			}
		}
		write! = |next| {
			written : [Held(a), Unheld]
			written = Held(next)
			Host.optimistic_set!(id, Box.box(|| written))
		}
		(read!, write!)
	}

	## A value the page shows ahead of the server, each write a guess of its own (Solid 2.0's
	## `createOptimisticStore`): its accessor and its setter. It is `compute`'s, a memo (the server's
	## data: `|| board.read!()`), with the guesses held now applied to it. A write is a function from
	## the value to what it will be once the server has the change (Solid's store setter is a function
	## too, given a draft to change; Roc changes nothing in place, so it answers the new value). It
	## shows once the handler is done, and is held until the submissions that handler sent are done
	## (an action's, `Router.use_action!`; or the form its `submit` sends), the page's reads read again
	## by then, so the server's data takes its place with no frame of the old. A refusal lets go of it
	## at once, the refusal the submission's `error`. With nothing sent, it is let go of at once.
	##
	##     (cards!, set_cards!) = create_optimistic_store!(|| board.read!())
	##     move! = use_action!(Api.post_move({}))
	##     on_drop! = |day| {
	##         card = dragged!()
	##         set_cards!(|cards| cards.map(|c| if (c.id == card) { ..c, day } else c))
	##         move!({ card, day })
	##     }
	##
	## Each guess comes and goes on its own: with two cards on their way and one refused, that one
	## goes back at once and the other stays. A read applies the guesses held, oldest first, to the
	## source as it is then, so what nobody guesses is the server's, and what the server's data brings
	## meanwhile (read again after another submission, a channel's news) shows at once, under the
	## guesses. So write what a row becomes (`day: "wed"`), not a step (`count + 1`), and add a row
	## only if it isn't there: the server's data may have the change before its submission is done.
	## An insert or a delete is a guess like any other (`|cards| cards.append(card)`,
	## `|cards| cards.drop_if(|c| c.id == id)`). Rows are kept by their `key` where they are shown
	## (`.map`, D-071), so a guessed row that moves glides. On the server there are no handlers: it is
	## `compute`'s.
	create_optimistic_store! : (() => a) => ((() => a), ((a -> a) => {})) where [a.is_eq : a, a -> Bool]
	create_optimistic_store! = |compute| {
		source! = Solid.create_memo!(compute)
		past : [Guess(a -> a), Past]
		past = Past
		# The store's own signal: the engine holds its guesses under it, and lets go of them with it.
		id = Host.signal_new!(Box.box(|| past))
		read! = || {
			var $shown = source!()
			var $at = 0.U64
			var $more = Bool.True
			while $more {
				next = Box.unbox(Host.guess_at!(id, $at, Box.box(|| past)))
				match next() {
					Guess(change) => {
						$shown = change($shown)
						$at = $at + 1
					}
					Past => {
						$more = Bool.False
					}
				}
			}
			$shown
		}
		write! = |change| {
			guess : [Guess(a -> a), Past]
			guess = Guess(change)
			Host.guess!(id, Box.box(|| guess))
		}
		(read!, write!)
	}

	## Computes again, asking the server again, every memo the accessor reads: `refresh!(user!)`.
	## Functions can't be compared, so the runtime finds them by running it once, noting what it reads.
	refresh! : (() => a) => {}
	refresh! = |read!| {
		probe! = || {
			_ = read!()
			""
		}
		Host.refresh!(Box.box(probe!))
	}

	## Whether what the accessor reads is being computed again while it shows its last value
	## (Solid 2.0's `isPending`): true while a memo it reads (or a memo that one reads, all the way
	## up) has a value and waits for a new one, after a `refresh!` or after what it reads changed.
	## False while there is no value yet, the first load, which `<Loading>` covers; and false for a
	## memo that failed, which `<Errored>` covers. Calling it never waits or fails, and doesn't make
	## the caller depend on the values the accessor reads: a hole, a memo or an effect that calls it
	## runs again when the answer changes. On the server it is false: the server renders final values.
	##
	##     <p class:stale={is_pending!(user!)}>{user!().name}</p>
	##     {if is_pending!(|| (user!(), posts!())) { <p>Refreshing…</p> }}
	is_pending! : (() => a) => Bool
	is_pending! = |read!| {
		probe! = || {
			_ = read!()
			""
		}
		Host.is_pending!(Box.box(probe!))
	}

	## Runs `read!` without tracking what it reads (Solid's `untrack`): its answer, and what it read
	## doesn't make the hole, memo or effect running it run again. A computation made inside it
	## (`create_memo!`) tracks its own reads. A read that waits still waits.
	##
	##     create_effect!(|| room!(), |room| log!(room, untrack!(|| user!().name)))
	##
	## In a component's body, a read is made once, as the component runs, so what shows doesn't
	## follow it; a dev build (`rocx dev`, `rocx generate --dev`) says so in the browser's console,
	## once for each place (Solid 2.0's dev warning). `untrack!` says the one read is meant, a start
	## value:
	##
	##     (drawn!, set_drawn!) = create_signal!(untrack!(|| goal))
	untrack! : (() => a) => a
	untrack! = |read!| {
		Host.untrack!(Bool.True)
		value = read!()
		Host.untrack!(Bool.False)
		value
	}

	## The value of a context (`useContext`): what the nearest provider above gives, or its default.
	## In a component, or a computation; a handler is above nothing.
	use_context! : Context(a) => a
	use_context! = |context| Context.use!(context)

	## An effect, Solid 2.0's split one (`createEffect(compute, apply)`): `compute` runs now, its
	## reads tracked; `apply` runs once the markup is on the page (after the flush), untracked, given
	## what `compute` answered, as a handler does (it may write signals, applied when it is done).
	## When what `compute` read changes, it runs again, then the last `apply`'s cleanups
	## (`on_cleanup!`), then `apply`; values aren't compared. It belongs to the component or
	## computation that made it, and goes with it, its cleanups run. On the server neither half runs.
	##
	##     create_effect!(|| room!(), |room| Api.events_room({ room }).listen!(heard!))
	##
	## Solid's `apply` returns its cleanup: here it calls `on_cleanup!`, since Roc has no "nothing" a
	## function may return. Neither half is given the previous value. A listen or a timer started in
	## `apply` stops before the next `apply`, and when the effect goes.
	create_effect! : (() => a), (a => {}) => {}
	create_effect! = |compute, apply| {
		run! = || {
			value = compute()
			applied! = || {
				apply(value)
				""
			}
			Host.keep!(Box.box(applied!)).to_str()
		}
		Host.effect_new!(Box.box(run!))
	}

	## A render effect (Solid 2.0's `createRenderEffect`): as `create_effect!`, but its `apply` runs
	## at once, as soon as `compute` has: during the render, before the page is settled, where an
	## effect's waits until the flush is done and the markup is on the page. Made in a component, it
	## runs before the component's markup is built (nothing of it is on the page yet); run again in
	## a flush, its `apply` comes before the effects' and before what the flush moves glides. As
	## Solid's, it is for what must be in step with the render (a value derived into a signal the
	## same flush reads, with no frame between); what reads the page wants `create_effect!`. On the
	## server neither half runs (Solid's server runs both), so what its first `apply` writes is
	## patched in as the page hydrates: keep what a page shows from the server's render.
	##
	##     create_render_effect!(|| query!(), |_| set_page!(1))
	create_render_effect! : (() => a), (a => {}) => {}
	create_render_effect! = |compute, apply| effect_with!(compute, apply, Bool.True, 0)

	## An effect whose `compute` may fail (Solid 2.0's `createEffect(compute, { effect, error })`):
	## as `create_effect!`, with `apply` and `error` in a record. A `compute` that fails (a read that
	## failed, a context nothing provides) calls `error` with why, instead of showing the nearest
	## <Errored>: after the flush, as `apply` runs (a handler: it may write signals; its
	## `on_cleanup!`s run before the next `apply` or `error`), and only if it is still failed then.
	## When `compute` answers again, `apply` runs as before. `error` answers `Ok({})` when it has
	## dealt with it, or `Err(why)` to pass it on to the nearest <Errored> after all (Solid's rethrow:
	## a handler that logs, or notes, and still shows the boundary); what else fails in it is passed on
	## too. What fails in `apply` is its own, as a handler's is.
	##
	##     create_effect_with!(|| Api.get_room({ room: room!() }).read!(), { apply: |room| set_topic!(room.topic), error: |why| { set_problem!(why); Ok({}) } })
	create_effect_with! : (() => a), { apply : a => {}, error : Str => Try({}, Str) } => {}
	create_effect_with! = |compute, handlers| {
		error = handlers.error
		failed! = || handled!(
			|| match error(Host.event_value!({})) {
				Ok({}) => {}
				Err(why) => Host.fail!(why)
			},
		)
		effect_with!(compute, handlers.apply, Bool.False, Host.keep!(Box.box(failed!)))
	}

	## Runs `cleanup` when what is running now is done with (Solid's `onCleanup`): a component, when
	## it goes; a computation (a hole, a memo, an effect's `compute`), before it runs again and when
	## it goes; an effect's `apply`, before the next and when the effect goes. What it owns goes
	## first, then its cleanups, the last first. As a handler: it may write signals. In an event
	## handler it fails: nothing would ever run it. On the server it never runs.
	on_cleanup! : (() => {}) => {}
	on_cleanup! = |cleanup| {
		run! = || {
			cleanup()
			""
		}
		Host.cleanup!(Box.box(run!))
	}

	## Runs `settled` once, in the browser, once the markup of what is running now (a component, say)
	## is on the page: Solid 2.0's `onSettled` (`onMount`, before it). It is an effect whose `compute`
	## reads nothing, so it never runs again. It runs as a handler (it may write signals, call the
	## browser, start a timer), and an `on_cleanup!` in it runs when the component goes. The server
	## never runs it, so it is where what only makes sense in a browser goes: reading what the page
	## kept, focusing a field, measuring.
	##
	##     on_settled!(|| set_awake!(Bool.True))
	on_settled! : (() => {}) => {}
	on_settled! = |settled| Solid.create_effect!(|| {}, |_| settled())

	## Runs `tick!` every `ms` milliseconds, as a handler runs (its writes applied together when it
	## is done): its `clear!`, which stops it. Solid leaves timers to the browser, with
	## `onCleanup(() => clearInterval(id))` to stop one; here that is built in: an interval stops
	## with the cleanups of what started it. Started in a component, it stops when the component
	## goes (the part an `if` hides); in a computation (an effect's `compute` too), before it runs
	## again; in an effect's `apply`, before the next `apply`; in an event handler, when the element
	## whose handler started it goes. Only the browser runs one: while the server renders, it never
	## ticks.
	##
	##     (seconds!, set_seconds!) = create_signal!(0)
	##     stop! = set_interval!(1000, || set_seconds!(seconds!() + 1))
	##
	## An interval only while something holds is `set_interval_with!`.
	set_interval! : U64, (() => {}) => (() => {})
	set_interval! = |ms, tick!| {
		id = Host.interval!(ms, Box.box(|| handled!(tick!)))
		|| Host.clear_timer!(id)
	}

	## Runs `tick!` every `ms` milliseconds while `running` (an accessor: a signal's or a memo's, or a
	## function of them) says so (D-192), as `on_frame_with!` runs frames: the interval starts when it
	## turns true and stops when it turns false, starting again, from a whole `ms`, when it turns true
	## again, and stops with what started it, as `set_interval!`'s does. `running` is compared, so the
	## interval isn't restarted while it stays true, whatever it reads changes. Between, nothing ticks.
	## A poll while a job runs:
	##
	##     set_interval_with!(2_500, || refresh!(job!), { running: || job!().running })
	set_interval_with! : U64, (() => {}), { running : () => Bool } => {}
	set_interval_with! = |ms, tick!, options| {
		running! = Solid.create_memo!(options.running)
		Solid.create_effect!(
			|| running!(),
			|on| if on {
				_ = Solid.set_interval!(ms, tick!)
			},
		)
	}

	## Runs `done!` once, `ms` milliseconds from now, as a handler runs: its `clear!`, which calls
	## it off if it hasn't run yet. Like an interval, it is called off with the cleanups of what
	## started it, and only the browser runs one.
	##
	##     cancel! = set_timeout!(400, || set_query!(draft!()))
	set_timeout! : U64, (() => {}) => (() => {})
	set_timeout! = |ms, done!| {
		id = Host.timeout!(ms, Box.box(|| handled!(done!)))
		|| Host.clear_timer!(id)
	}

	## Runs `tick!` every animation frame, as a handler runs (its writes applied together when it is
	## done), given the milliseconds since the last frame (at most 100: a tab that comes back resumes,
	## rather than jumps; 16.7 the first time). It is a hook: called in a component's body, it runs
	## from the first frame the component's markup is on the page for as long as the component
	## lives; in a computation, until it runs again; in an effect's `apply`, until the next `apply`.
	## In an event handler it fails, since nothing would stop it. Only the browser and the phones run
	## frames: while the server renders, none comes. The page is told which ran by the component's
	## first element (web/README.md, "Frames").
	##
	##     (angle!, set_angle!) = create_signal!(0.0)
	##     on_frame!(|ms| set_angle!(angle!() + ms * 0.36))
	##
	## Solid has no frame primitive; this is Solid Primitives' `createRAF`, started at once, with its
	## cleanup built in.
	on_frame! : (F64 => {}) => {}
	on_frame! = |tick!| Host.frames!(Box.box(|| handled!(|| tick!(frame_ms(Host.event_value!({}))))))

	## Frames only while `running` (an accessor: a signal's or a memo's, passed as it is) says so:
	## `on_frame!` from when it turns true, stopped when it turns false, so a page where nothing moves
	## asks for no frames. Each run begins again: its first `ms` is 16.7. `running` is compared, so
	## frames don't start again while it stays true.
	##
	##     moving! = create_memo!(|| drawn!() != goal!())
	##     on_frame_with!(|ms| set_drawn!(glide(drawn!(), goal!(), ms)), { running: moving! })
	on_frame_with! : (F64 => {}), { running : () => Bool } => {}
	on_frame_with! = |tick!, options| {
		running! = Solid.create_memo!(options.running)
		Solid.create_effect!(
			|| running!(),
			|on|
				if on {
					Solid.on_frame!(tick!)
				} else {
					{}
				},
		)
	}
}

handled! : (() => {}) => Str
handled! = |handler| {
	handler()
	""
}

## A frame's milliseconds, from the whole microseconds the runtime sends (Roc reads an integer with
## far less code than a float), at most 100.
frame_ms : Str -> F64
frame_ms = |micros| F64.min((U64.from_str(micros) ?? 0).to_f64() / 1000.0, 100.0)

expect frame_ms("16667") > 16.6 and frame_ms("16667") < 16.7 and frame_ms("500000") == 100.0

## An effect with options (`create_render_effect!`, `create_effect_with!`): its `compute` tells the
## runtime them first, each time it runs.
effect_with! : (() => a), (a => {}), Bool, U64 => {}
effect_with! = |compute, apply, render, error| {
	run! = || {
		Host.effect_options!(render, error)
		value = compute()
		applied! = || {
			apply(value)
			""
		}
		Host.keep!(Box.box(applied!)).to_str()
	}
	Host.effect_new!(Box.box(run!))
}
