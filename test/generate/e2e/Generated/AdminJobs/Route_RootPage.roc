import pf.Html
import pf.Solid exposing [create_effect!, create_memo!, create_signal!, refresh!, set_interval!, set_timeout!, untrack!]
import pf.Endpoint
import pf.Router exposing [navigate!, use_submission!]
import pf.Search
import pf.Title
import pf.Transition
import pf.HttpStatusCode
import ../admin/Empty
import ../admin/Icon
import admin.JobsView
import admin.Look
import ../admin/Moment
import ../admin/NavLink
import ../admin/Panel
import ../admin/Side
import Api
import Paths
Route_RootPage := [].{
## The jobs console (D-167): how many jobs are in each state, with the sidebar's states and kinds;
## on the overview, the last hour, the latest failures, the kinds and the schedules; the jobs the
## address picks (`?state=`, `?kind=`, `?before=`), newest first; and one job in a drawer over them
## (`?id=`). Its data is the tree's endpoints', read again when their stream says a job changed
## (`quiet` isn't read again for), so only what changed is drawn again. Retry, cancel and run now
## are forms to the tree's endpoint: a plain form goes back to the page, and with the runtime the
## page stays and reads its data again. Times count on from the server's clock, a second at a time.
view! = |_| {
	# What the address asks for: the list's filters, and the job in the drawer.
	asked! = create_memo!(|| Router.location!().query)
	filters! = create_memo!(|| JobsView.without(asked!(), "id"))
	opened! = create_memo!(|| I64.from_str(JobsView.param(asked!(), "id")) ?? 0)
	data! : () => JobsView.View
	data! = create_memo!(|| Api.get_api({}).with_query(Search.pairs(filters!())).read!())
	job! = create_memo!(|| if (opened!() == 0) Closed else Opened(Api.get_jobs_id({ id: opened!() }).read!()))
	state! = || JobsView.asked(filters!())
	state_name! = || JobsView.asked_name(state!())
	kind! = || JobsView.param(filters!(), "kind")
	before! = || I64.from_str(JobsView.param(filters!(), "before")) ?? 0
	overview! = || state!() == Any and kind!().is_empty() and before!() == 0
	link = |params| "${Paths.root}${JobsView.query(params)}"
	here! = || link([{ name: "state", value: state_name!() }, { name: "kind", value: kind!() }, { name: "before", value: if (before!() == 0) "" else before!().to_str() }])
	# The server's clock, counted on a second at a time from when its data came.
	(seconds!, set_seconds!) = create_signal!(0.I64)
	create_effect!(
		|| {},
		|{}| {
			_ = set_interval!(1000, || set_seconds!(seconds!() + 1))
			{}
		},
	)
	came! = create_memo!(
		|| {
			_ = data!()
			untrack!(seconds!)
		},
	)
	now! = || data!().now + (seconds!() - came!()) * 1000
	# The stream of changes: open while the page is, opened again a few seconds after it drops.
	(live!, set_live!) = create_signal!(Waiting)
	(round!, set_round!) = create_signal!(0.U64)
	create_effect!(
		|| round!(),
		|_|
			Endpoint.listen!(
				Api.events_api({}),
				|heard|
					match heard {
						Event(said) => {
							set_live!(On)
							if said == "changed" {
								refresh!(data!)
								refresh!(job!)
							}
						}
						Ended | Failed(_) => {
							set_live!(Lost)
							_ = set_timeout!(3000, || set_round!(round!() + 1))
							{}
						}
					},
			),
	)
	act = Api.post_api({})
	acted = use_submission!(act)
	count! = |kind, wanted| JobsView.count_of(data!().counts, kind, wanted)
	titled! = ||
		match state!() {
			Any => "Jobs"
			Only(shown) => "${JobsView.state_label(shown)} jobs"
		}
	title! = ||
		match job!() {
			Opened(detail) => "Job #${detail.row.id.to_str()} · Jobs"
			Closed => if (kind!().is_empty()) titled!() else "${kind!()} · Jobs"
		}
	Html.element("div", [Html.attr_literal("class", "shell"),], [
		Title.view!({ children: [Html.hole_of(|| Html.hole(title!())),], }), Html.text(" "),
		Html.component(|| Side.view!({ brand: || Jobs, name: || "Jobs", note: || data!().note, home: || Paths.root, to_app: || "/", foot: || "Times are UTC. Done jobs are kept for ${JobsView.span(data!().keeps.done_ms.to_i64_wrap())}, failed and canceled ones for ${JobsView.span(data!().keeps.failed_ms.to_i64_wrap())}.", children: [
			Html.branched(|| Ok(if (!data!().back.href.is_empty() ) "0" else "1"), || if (!data!().back.href.is_empty() ) Html.hole_of(|| Html.hole({
				Html.element("a", [Html.attr_literal("class", "back"), Html.attr_of("href", || Html.attr_value(data!().back.href)),], [Icon.view({ name: Back, }), Html.element("span", [Html.attr_literal("class", "label"),], [Html.hole_of(|| Html.hole(data!().back.label)),]),])
			})) else Html.empty()), Html.text(" "),
			Html.component(|| NavLink.view!({ href: || Paths.root, icon: || Icon(Overview), tone: || Accent, count: || "", on: || state!() == Any and kind!().is_empty(), children: [Html.text("Overview"),], })), Html.text(" "),
			Html.element("p", [Html.attr_literal("class", "nav-label"),], [Html.text("States"),]), Html.text(" "),
			Html.list_of(|| JobsView.states.map(|each|
				Html.component(|| NavLink.view!({ href: || link([{ name: "state", value: JobsView.state_name(each) }]), icon: || Dot, tone: || if (each == Failed and count!("", Only(each)) == 0) Neutral else JobsView.tone(each), count: || count!("", Only(each)).to_str(), on: || kind!().is_empty() and state!() == Only(each), children: [Html.shown(JobsView.state_label(each)),], }))
			)), Html.text(" "),
			Html.branched(|| Ok(if (!JobsView.kind_names(data!().kinds, data!().counts).is_empty() ) "0" else "1"), || if (!JobsView.kind_names(data!().kinds, data!().counts).is_empty() ) Html.shown({
				Html.element("p", [Html.attr_literal("class", "nav-label"),], [Html.text("Kinds"),])
			}) else Html.empty()), Html.text(" "),
			Html.rows!(|| JobsView.kind_names(data!().kinds, data!().counts), |name| name, |name!, _| Html.template("Generated/AdminJobs/Route_RootPage:1", 
				Html.component(|| NavLink.view!({ href: || link([{ name: "kind", value: name!() }]), icon: || Icon(Layers), tone: || Neutral, count: || count!(name!(), Any).to_str(), on: || kind!() == name!(), children: [Html.element("code", [], [Html.hole_of(|| Html.hole(name!())),]),], }))
			)),
		], })), Html.text(" "),
		Html.element("main", [], [
			Html.element("header", [Html.attr_literal("class", "top"),], [
				Html.element("div", [Html.attr_literal("class", "top-title"),], [
					Html.element("p", [Html.attr_literal("class", "eyebrow"),], [Html.hole_of(|| Html.hole(
						match state!() {
							Any => if (kind!().is_empty()) "Queue · Overview" else "Kind"
							Only(shown) => if (kind!().is_empty()) "Queue · State" else "Kind · ${JobsView.state_label(shown)}"
						}
					)),]), Html.text(" "),
					Html.branched(|| Ok(if (kind!().is_empty() ) "0" else "1"), || if (kind!().is_empty() ) Html.hole_of(|| Html.hole({
						Html.element("h1", [], [Html.hole_of(|| Html.hole(titled!())),])
					} )) else Html.hole_of(|| Html.hole( {
						Html.element("h1", [], [Html.element("code", [], [Html.hole_of(|| Html.hole(kind!())),]), Html.element("span", [Html.attr_literal("class", "meta"),], [Html.hole_of(|| Html.hole(JobsView.kind_meta(data!().kinds, kind!()))),]),])
					}))),
				]), Html.text(" "),
				Html.element("div", [Html.attr_literal("class", "top-actions"),], [
					Html.element("span", [Html.attr_literal("class", "stamp"),], [Html.text("Updated "), Html.component(|| Moment.view!({ at: || data!().now, now!: now!, })),]), Html.text(" "),
					Html.branched(|| Ok(if (live!() != Waiting ) "0" else "1"), || if (live!() != Waiting ) Html.hole_of(|| Html.hole({
						Html.element("span", [Html.attr_literal("class", "live"), Html.class_of("on", || live!() == On), Html.attr_literal("role", "status"),], [Html.element("i", [], []), Html.element("span", [Html.attr_literal("class", "live-on"),], [Html.text("Live"),]), Html.element("span", [Html.attr_literal("class", "live-off"),], [Html.text("Reconnecting"),]),])
					})) else Html.empty()), Html.text(" "),
					Html.element("a", [Html.attr_literal("class", "icon-btn"), Html.attr_of("href", || Html.attr_value(here!())), Html.attr_literal("title", "Refresh"), Html.attr_literal("aria-label", "Refresh"),], [Icon.view({ name: Refresh, }),]),
				]),
			]), Html.text(" "),
			Html.branched(|| Ok(match  acted.error!()  { Ok(Refused(_, _)) => "0", Ok(HttpErr(_)) => "1", Ok(BadAnswer(_)) => "2", Err(_) => "3" }), || match  acted.error!()  {
				Ok(Refused(_, _)) => (|why!| Html.hole_of(|| Html.hole( Html.element("div", [Html.attr_literal("class", "callout tone-bad notice"), Html.attr_literal("role", "alert"),], [Icon.view({ name: Alert, }), Html.element("div", [], [Html.element("strong", [], [Html.text("That couldn't be done"),]), Html.element("p", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(why!())),]),]),]))))(|| match  acted.error!()  { Ok(Refused(_, why)) => why, _ => Html.unmatched!("why is read after its match arm stopped matching") })
				Ok(HttpErr(_)) => (|why!| Html.hole_of(|| Html.hole( Html.element("div", [Html.attr_literal("class", "callout tone-bad notice"), Html.attr_literal("role", "alert"),], [Icon.view({ name: Alert, }), Html.element("div", [], [Html.element("strong", [], [Html.text("That couldn't be sent"),]), Html.element("p", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(why!())),]),]),]))))(|| match  acted.error!()  { Ok(HttpErr(why)) => why, _ => Html.unmatched!("why is read after its match arm stopped matching") })
				Ok(BadAnswer(_)) => (|why!| Html.hole_of(|| Html.hole( Html.element("div", [Html.attr_literal("class", "callout tone-bad notice"), Html.attr_literal("role", "alert"),], [Icon.view({ name: Alert, }), Html.element("div", [], [Html.element("strong", [], [Html.text("That couldn't be read"),]), Html.element("p", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(why!())),]),]),]))))(|| match  acted.error!()  { Ok(BadAnswer(why)) => why, _ => Html.unmatched!("why is read after its match arm stopped matching") })
				Err(_) => Html.shown( Html.join([])
			) }), Html.text(" "),
			Html.element("nav", [Html.attr_literal("class", "metrics"), Html.attr_literal("aria-label", "States"),], [
				Html.list_of(|| [Any].concat(JobsView.states.map(|each| Only(each))).map(|wanted|
					Html.element("a", [Html.key(JobsView.asked_name(wanted)), Html.attr_of("class", || Html.attr_value("metric${match wanted { Any => "" Only(shown) => " ${Look.tone_class(JobsView.tone(shown))}" }}${if (count!(kind!(), wanted) == 0) " zero" else ""}")), Html.attr_of("href", || Html.attr_value(link([{ name: "state", value: JobsView.asked_name(wanted) }, { name: "kind", value: kind!() }]))), Html.optional_of("aria-current", || if (wanted == state!()) "page" else ""),], [
						Html.element("span", [Html.attr_literal("class", "metric-label"),], [
							(if (wanted != Any ) Html.shown({
								Html.element("i", [Html.attr_literal("class", "dot"),], [])
							}) else Html.empty()), Html.text(" "),
							Html.shown(match wanted {
								Any => "All"
								Only(shown) => JobsView.state_label(shown)
							}),
						]), Html.text(" "),
						Html.element("strong", [], [Html.hole_of(|| Html.hole(count!(kind!(), wanted).to_str())),]),
					])
				)),
			]), Html.text(" "),
			Html.branched(|| Ok(if (overview!() ) "0" else if (state!() == Any and before!() == 0 ) "1" else "2"), || if (overview!() ) Html.hole_of(|| Html.hole({
				Html.element("div", [Html.attr_literal("class", "grid"),], [
					Html.component(|| Hour.view!({ hour: || data!().hour, failed_link: || link([{ name: "state", value: "failed" }, { name: "kind", value: kind!() }]), })), Html.text(" "),
					Html.component(|| Failures.view!({ failures: || data!().failures, count: || count!("", Only(Failed)), all: || link([{ name: "state", value: "failed" }]), link: || |id| link([{ name: "id", value: id.to_str() }]), now!: now!, })),
				])
			} )) else if (state!() == Any and before!() == 0 ) Html.hole_of(|| Html.hole({
				Html.component(|| Hour.view!({ hour: || data!().hour, failed_link: || link([{ name: "state", value: "failed" }, { name: "kind", value: kind!() }]), }))
			})) else Html.empty()), Html.text(" "),
			Html.branched(|| Ok(if (overview!() ) "0" else "1"), || if (overview!() ) Html.hole_of(|| Html.hole({
				Html.element("div", [Html.attr_of("class", || Html.attr_value(if (data!().schedules.is_empty()) "" else "grid")),], [
					Html.component(|| Kinds.view!({ kinds: || data!().kinds, counts: || data!().counts, link: || link, })), Html.text(" "),
					Html.branched(|| Ok(if (!data!().schedules.is_empty() ) "0" else "1"), || if (!data!().schedules.is_empty() ) Html.hole_of(|| Html.hole({
						Html.component(|| Panel.view!({ eyebrow: || "Cron, in UTC", title: || "Schedules", class: || "schedules", children: [
							Html.element("ul", [Html.attr_literal("class", "list"),], [
								Html.rows!(|| data!().schedules, |each| each.name, |each!, _| Html.template_row!("Generated/AdminJobs/Route_RootPage:4", [
									Html.part("li", Html.key(each!().name)), 
										
											Html.part("a", Html.attr_of("href", || Html.attr_value(link([{ name: "kind", value: each!().job }])))), Html.slot(Html.hole_of(|| Html.hole(each!().job))), 
											Html.part("form", Html.attr("action", Endpoint.url_of(act))), 
												
												
												Html.part("input", Html.attr_of("value", || Html.attr_value(each!().name))), 
												Html.slot(Icon.view({ name: Play, })), 
											
										
										
											Html.slot(Html.hole_of(|| Html.hole(each!().schedule))), Html.slot(Html.hole_of(|| Html.hole(JobsView.described(each!().schedule)))), 
											Html.slot(Html.branched(|| Ok(if (each!().next_at == 0 ) "0" else "1"), || if (each!().next_at == 0 ) Html.shown({
												Html.join([Html.text("never again"),])
											} ) else Html.hole_of(|| Html.hole( {
												Html.join([Html.text("next "), Html.component(|| Moment.view!({ at: || each!().next_at, now!: now!, })),])
											})))), 
										
									
								], |rocx_row_parts| Html.element("li", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "schedule"),], [Html.element("div", [], [Html.element("a", [Html.part_at(rocx_row_parts, 1),], [Html.element("code", [], [Html.kept_at(rocx_row_parts, 2),]),]), Html.text(" "),Html.element("form", [Html.attr_literal("class", "act"), Html.attr_literal("method", "post"), Html.part_at(rocx_row_parts, 3),], [Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "action"), Html.attr_literal("value", "run_schedule"),]), Html.text(" "),Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "id"), Html.attr_literal("value", ""),]), Html.text(" "),Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "name"), Html.part_at(rocx_row_parts, 4),]), Html.text(" "),Html.element("button", [], [Html.slot_at(rocx_row_parts, 5), Html.text("Run now"),]),]),]), Html.text(" "),Html.element("div", [], [Html.element("span", [Html.attr_literal("class", "cron"),], [Html.element("code", [], [Html.kept_at(rocx_row_parts, 6),]), Html.kept_at(rocx_row_parts, 7),]), Html.text(" "),Html.element("span", [Html.attr_literal("class", "next"),], [Html.kept_at(rocx_row_parts, 8),]),]),]))),
							]),
						], }))
					})) else Html.empty()),
				])
			})) else Html.empty()), Html.text(" "),
			Html.component(|| Panel.view!({ 
				eyebrow: || "Newest first",
				title: || titled!(),
				class: || "jobs-panel",
				aside: || 
					Html.join([
						Html.branched(|| Ok(match  state!()  { Only(_) => "0", Any => "1" }), || match  state!()  {
							Only(_) => (|shown!| Html.hole_of(|| Html.hole( Html.element("span", [Html.attr_literal("class", "chip"),], [Html.element("span", [Html.attr_of("class", || Html.attr_value("state state-${JobsView.state_name(shown!())}")),], [Html.hole_of(|| Html.hole(JobsView.state_name(shown!()))),]), Html.element("a", [Html.attr_of("href", || Html.attr_value(link([{ name: "kind", value: kind!() }]))), Html.attr_literal("aria-label", "Any state"), Html.attr_literal("title", "Any state"),], [Icon.view({ name: Close, }),]),]))))(|| match  state!()  { Only(shown) => shown, _ => Html.unmatched!("shown is read after its match arm stopped matching") })
							Any => Html.shown( Html.join([])
						) }), Html.text(" "),
						Html.branched(|| Ok(if (!kind!().is_empty() ) "0" else "1"), || if (!kind!().is_empty() ) Html.hole_of(|| Html.hole({
							Html.element("span", [Html.attr_literal("class", "chip"),], [Html.element("code", [], [Html.hole_of(|| Html.hole(kind!())),]), Html.element("a", [Html.attr_of("href", || Html.attr_value(link([{ name: "state", value: state_name!() }]))), Html.attr_literal("aria-label", "Every kind"), Html.attr_literal("title", "Every kind"),], [Icon.view({ name: Close, }),]),])
						})) else Html.empty()),
					])
				,
			children: [
				Html.branched(|| Ok(if (data!().jobs.is_empty() ) "0" else "1"), || if (data!().jobs.is_empty() ) Html.hole_of(|| Html.hole({
					if state!() == Only(Failed) {
						Empty.view({ icon: Check, title: "No failed jobs", line: "Nothing here has failed for good.", })
					} else {
						Empty.view({ icon: Layers, title: "No jobs here", line: "Jobs show here as they are queued.", })
					}
				} )) else Html.hole_of(|| Html.hole( {
					Html.element("div", [Html.attr_literal("class", "table-wrap"),], [
						Html.element("table", [Html.attr_literal("class", "jobs"),], [
							Html.element("thead", [], [Html.element("tr", [], [Html.element("th", [], [Html.text("Job"),]), Html.element("th", [], [Html.text("State"),]), Html.element("th", [Html.attr_literal("class", "n"),], [Html.text("Tried"),]), Html.element("th", [], [Html.text("When"),]), Html.element("th", [], [Html.text("Key"),]), Html.element("th", [], []),]),]), Html.text(" "),
							Html.element("tbody", [], [
								Html.rows!(|| data!().jobs, |row| row.id, |row!, _| Html.template_row!("Generated/AdminJobs/Route_RootPage:5", [
									Html.part("tr", Html.key(row!().id)), Html.part("tr", Html.class_of("selected", || opened!() == row!().id)), 
										
											Html.part("a", Html.attr_of("href", || Html.attr_value(link([{ name: "state", value: state_name!() }, { name: "kind", value: kind!() }, { name: "before", value: if (before!() == 0) "" else before!().to_str() }, { name: "id", value: row!().id.to_str() }])))), Html.slot(Html.hole_of(|| Html.hole(row!().kind))), Html.slot(Html.hole_of(|| Html.hole("#${row!().id.to_str()}"))), 
											Html.slot(Html.branched(|| Ok(if (!row!().last_error.is_empty() ) "0" else "1"), || if (!row!().last_error.is_empty() ) Html.hole_of(|| Html.hole({
												Html.element("span", [Html.attr_literal("class", "err"), Html.attr_of("title", || Html.attr_value(row!().last_error)),], [Html.hole_of(|| Html.hole(JobsView.shortened(row!().last_error))),])
											})) else Html.empty())), 
										
										Html.part("span", Html.attr_of("class", || Html.attr_value("state state-${JobsView.state_name(row!().state)}"))), Html.slot(Html.hole_of(|| Html.hole(JobsView.state_name(row!().state)))), 
										Html.slot(Html.hole_of(|| Html.hole(row!().attempts.to_str()))), Html.slot(Html.hole_of(|| Html.hole(" of ${row!().max_attempts.to_str()}"))), 
										Html.slot(Html.hole_of(|| Html.hole(JobsView.timing(row!(), now!())))), 
										Html.slot(Html.branched(|| Ok(if (row!().key.is_empty()) "0" else "1"), || if (row!().key.is_empty()) Html.shown( Html.element("span", [Html.attr_literal("class", "muted"),], [Html.text("—"),]) ) else Html.hole_of(|| Html.hole( Html.element("code", [Html.attr_literal("class", "key"), Html.attr_of("title", || Html.attr_value(row!().key)),], [Html.hole_of(|| Html.hole(row!().key)),]))))), 
										Html.slot(Html.component(|| Actions.view!({ act: || act, row: || row!(), now!: now!, in_list: || Bool.True, }))), 
									
								], |rocx_row_parts| Html.element("tr", [Html.part_at(rocx_row_parts, 0), Html.part_at(rocx_row_parts, 1),], [Html.element("td", [Html.attr_literal("class", "job"),], [Html.element("a", [Html.attr_literal("class", "row-link"), Html.part_at(rocx_row_parts, 2),], [Html.element("strong", [], [Html.kept_at(rocx_row_parts, 3),]), Html.element("span", [], [Html.kept_at(rocx_row_parts, 4),]),]), Html.text(" "),Html.kept_at(rocx_row_parts, 5),]), Html.text(" "),Html.element("td", [], [Html.element("span", [Html.part_at(rocx_row_parts, 6),], [Html.kept_at(rocx_row_parts, 7),]),]), Html.text(" "),Html.element("td", [Html.attr_literal("class", "n"),], [Html.element("span", [Html.attr_literal("class", "tries"),], [Html.kept_at(rocx_row_parts, 8), Html.element("small", [], [Html.kept_at(rocx_row_parts, 9),]),]),]), Html.text(" "),Html.element("td", [Html.attr_literal("class", "when"),], [Html.kept_at(rocx_row_parts, 10),]), Html.text(" "),Html.element("td", [], [Html.kept_at(rocx_row_parts, 11),]), Html.text(" "),Html.element("td", [Html.attr_literal("class", "actions"),], [Html.kept_at(rocx_row_parts, 12),]),]))),
							]),
						]),
					])
				}))), Html.text(" "),
				Html.branched(|| Ok(if (!data!().jobs.is_empty() or before!() != 0 ) "0" else "1"), || if (!data!().jobs.is_empty() or before!() != 0 ) Html.hole_of(|| Html.hole({
					Html.element("div", [Html.attr_literal("class", "panel-foot"),], [
						Html.element("span", [], [
							Html.hole_of(|| Html.hole(match (data!().jobs.first(), data!().jobs.last()) {
								(Ok(first), Ok(last)) => "${data!().jobs.len().to_str()} shown, #${first.id.to_str()} to #${last.id.to_str()}"
								_ => "0 shown, none"
							})),
						]), Html.text(" "),
						Html.element("span", [Html.attr_literal("class", "pages"),], [
							Html.branched(|| Ok(if (before!() != 0 ) "0" else "1"), || if (before!() != 0 ) Html.hole_of(|| Html.hole({
								Html.element("a", [Html.attr_literal("class", "btn"), Html.attr_of("href", || Html.attr_value(link([{ name: "state", value: state_name!() }, { name: "kind", value: kind!() }]))),], [Icon.view({ name: Back, }), Html.text("Newest"),])
							})) else Html.empty()), Html.text(" "),
							Html.branched(|| Ok(match  data!().jobs.last()  { Ok(_) if  data!().jobs.len().to_u64() == data!().per_page  => "0", _ => "1" }), || match  data!().jobs.last()  {
								Ok(_) if  data!().jobs.len().to_u64() == data!().per_page  => (|last!| Html.hole_of(|| Html.hole( Html.element("a", [Html.attr_literal("class", "btn"), Html.attr_of("href", || Html.attr_value(link([{ name: "state", value: state_name!() }, { name: "kind", value: kind!() }, { name: "before", value: last!().id.to_str() }]))),], [Html.text("Older"), Icon.view({ name: Next, }),]))))(|| match  data!().jobs.last()  { Ok(last) if  data!().jobs.len().to_u64() == data!().per_page  => last, _ => Html.unmatched!("last is read after its match arm stopped matching") })
								_ => Html.shown( Html.join([])
							) }),
						]),
					])
				})) else Html.empty()),
			], })),
		]), Html.text(" "),
		Html.branched(|| Ok(match  job!()  { Opened(_) => "0", Closed => "1" }), || match  job!()  {
			Opened(_) => (|detail!| Html.hole_of(|| Html.hole( Html.component(|| Drawer.view!({ detail: || detail!(), act: || act, close: || here!(), now!: now!, kind_link: || link([{ name: "kind", value: detail!().row.kind }]), })))))(|| match  job!()  { Opened(detail) => detail, _ => Html.unmatched!("detail is read after its match arm stopped matching") })
			Closed => Html.shown( Html.join([])
		) }),
	])
}
}
## The last hour, as twelve bars of five minutes: done, done after a retry, and failed; a link to the
## failed ones.
Hour := [].{
	view! : { hour : () => { problem : Str, columns : List(JobsView.Column) }, failed_link : () => Str } => Html
	view! = |{ hour: hour!, failed_link: failed_link! }| {
		total = |each| each.done + each.retried + each.failed
		tallest! = || hour!().columns.fold(1, |most, each| if (total(each) > most) total(each) else most)
		done! = || hour!().columns.fold(0, |sum, each| sum + each.done)
		retried! = || hour!().columns.fold(0, |sum, each| sum + each.retried)
		failed! = || hour!().columns.fold(0, |sum, each| sum + each.failed)
		all! = || done!() + retried!() + failed!()
		height! = |each| if (total(each) == 0) 0 else if (total(each) * 100 // tallest!() < 3) 3 else total(each) * 100 // tallest!()
		Html.component(|| Panel.view!({ eyebrow: || "Last 60 minutes", title: || "Finished jobs", class: || "hour", aside: || if (all!() == 0) Html.join([]) else Html.element("span", [], [Html.hole_of(|| Html.hole("${all!().to_str()} in all")),]), children: [
			Html.branched(|| Ok(if (!hour!().problem.is_empty() ) "0" else if (all!() == 0 ) "1" else "2"), || if (!hour!().problem.is_empty() ) Html.hole_of(|| Html.hole({
				Html.element("p", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(hour!().problem)),])
			} )) else if (all!() == 0 ) Html.shown({
				Empty.view({ icon: Clock, title: "Nothing finished in the last hour", line: "Jobs show here as the workers finish them.", })
			} ) else Html.hole_of(|| Html.hole( {
				Html.element("div", [Html.attr_literal("class", "chart"),], [
					Html.element("div", [Html.attr_literal("class", "legend"),], [
						Html.element("span", [], [Html.element("i", [Html.attr_literal("class", "dot tone-good"),], []), Html.element("b", [], [Html.hole_of(|| Html.hole(done!().to_str())),]), Html.text(" done"),]), Html.text(" "),
						Html.element("span", [], [Html.element("i", [Html.attr_literal("class", "dot tone-warn"),], []), Html.element("b", [], [Html.hole_of(|| Html.hole(retried!().to_str())),]), Html.text(" done after a retry"),]), Html.text(" "),
						Html.branched(|| Ok(if (failed!() == 0 ) "0" else "1"), || if (failed!() == 0 ) Html.shown({
							Html.element("span", [], [Html.element("i", [Html.attr_literal("class", "dot tone-bad"),], []), Html.element("b", [], [Html.text("0"),]), Html.text(" failed"),])
						} ) else Html.hole_of(|| Html.hole( {
							Html.element("a", [Html.attr_of("href", || Html.attr_value(failed_link!())),], [Html.element("span", [], [Html.element("i", [Html.attr_literal("class", "dot tone-bad"),], []), Html.element("b", [], [Html.hole_of(|| Html.hole(failed!().to_str())),]), Html.text(" failed"),]),])
						}))),
					]), Html.text(" "),
					Html.element("div", [Html.attr_literal("class", "bars"), Html.attr_literal("role", "img"), Html.attr_of("aria-label", || Html.attr_value(Html.token("In the last hour: ${done!().to_str()} done, ${retried!().to_str()} done after a retry, ${failed!().to_str()} failed"))),], [
						Html.rows!(|| hour!().columns, |each| each.bucket, |each!, _| Html.template_row!("Generated/AdminJobs/Route_RootPage:6", [
							Html.part("div", Html.key(each!().bucket)), Html.part("div", Html.style_of("height", || "${height!(each!()).to_str()}%")), Html.part("div", Html.attr_of("title", || Html.attr_value("${((each!().bucket + 1) * 5).to_str()} to ${(each!().bucket * 5).to_str()} min ago: ${each!().done.to_str()} done, ${each!().retried.to_str()} done after a retry, ${each!().failed.to_str()} failed"))), 
								Html.slot(Html.branched(|| Ok(if (each!().done > 0 ) "0" else "1"), || if (each!().done > 0 ) Html.hole_of(|| Html.hole({
									Html.element("i", [Html.attr_literal("class", "tone-good"), Html.style_of("flex-grow", || each!().done.to_str()),], [])
								})) else Html.empty())), 
								Html.slot(Html.branched(|| Ok(if (each!().retried > 0 ) "0" else "1"), || if (each!().retried > 0 ) Html.hole_of(|| Html.hole({
									Html.element("i", [Html.attr_literal("class", "tone-warn"), Html.style_of("flex-grow", || each!().retried.to_str()),], [])
								})) else Html.empty())), 
								Html.slot(Html.branched(|| Ok(if (each!().failed > 0 ) "0" else "1"), || if (each!().failed > 0 ) Html.hole_of(|| Html.hole({
									Html.element("i", [Html.attr_literal("class", "tone-bad"), Html.style_of("flex-grow", || each!().failed.to_str()),], [])
								})) else Html.empty())), 
							
						], |rocx_row_parts| Html.element("div", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "bar"), Html.part_at(rocx_row_parts, 1), Html.part_at(rocx_row_parts, 2),], [Html.kept_at(rocx_row_parts, 3), Html.text(" "),Html.kept_at(rocx_row_parts, 4), Html.text(" "),Html.kept_at(rocx_row_parts, 5),]))),
					]), Html.text(" "),
					Html.element("div", [Html.attr_literal("class", "axis"),], [Html.element("span", [], [Html.text("60 min ago"),]), Html.element("span", [], [Html.text("30 min"),]), Html.element("span", [], [Html.text("now"),]),]),
				])
			}))),
		], }))
	}
}

## The latest jobs that failed for good, with why, each a link to its drawer.
Failures := [].{
	view! : { failures : () => { problem : Str, rows : List(JobsView.Row) }, count : () => U64, all : () => Str, link : () => (I64 -> Str), now! : () => I64 } => Html
	view! = |{ failures: failures!, count: count!, all: all!, link: link!, now! }|
		Html.component(|| Panel.view!({ eyebrow: || "Latest", title: || "Failures", class: || "failures", aside: || if (count!() == 0) Html.join([]) else Html.element("a", [Html.attr_literal("class", "btn"), Html.attr_of("href", || Html.attr_value(all!())),], [Html.hole_of(|| Html.hole("All ${count!().to_str()}")), Icon.view({ name: Next, }),]), children: [
			Html.branched(|| Ok(if (!failures!().problem.is_empty() ) "0" else if (failures!().rows.is_empty() ) "1" else "2"), || if (!failures!().problem.is_empty() ) Html.hole_of(|| Html.hole({
				Html.element("p", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(failures!().problem)),])
			} )) else if (failures!().rows.is_empty() ) Html.shown({
				Empty.view({ icon: Check, title: "No failed jobs", line: "Each job that fails for good shows here, with why.", })
			} ) else Html.hole_of(|| Html.hole( {
				Html.element("ul", [Html.attr_literal("class", "list"),], [
					Html.rows!(|| failures!().rows, |row| row.id, |row!, _| Html.template_row!("Generated/AdminJobs/Route_RootPage:7", [
						Html.part("li", Html.key(row!().id)), 
							Html.part("a", Html.attr_of("href", || Html.attr_value(link!()(row!().id)))), 
								Html.slot(Icon.view({ name: Alert, })), 
								
									Html.slot(Html.hole_of(|| Html.hole(row!().kind))), 
									
										Html.slot(Html.hole_of(|| Html.hole("#${row!().id.to_str()} · tried ${row!().attempts.to_str()} of ${row!().max_attempts.to_str()}"))), 
										Html.slot(Html.branched(|| Ok(if (row!().finished_at != 0 ) "0" else "1"), || if (row!().finished_at != 0 ) Html.hole_of(|| Html.hole({
											Html.join([Html.shown(" · "), Html.component(|| Moment.view!({ at: || row!().finished_at, now!: now!, })),])
										})) else Html.empty())), 
									
									Html.slot(Html.branched(|| Ok(if (!row!().last_error.is_empty() ) "0" else "1"), || if (!row!().last_error.is_empty() ) Html.hole_of(|| Html.hole({
										Html.element("code", [Html.attr_literal("class", "err"), Html.attr_of("title", || Html.attr_value(row!().last_error)),], [Html.hole_of(|| Html.hole(JobsView.shortened(row!().last_error))),])
									})) else Html.empty())), 
								
							
						
					], |rocx_row_parts| Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.element("a", [Html.attr_literal("class", "failure"), Html.part_at(rocx_row_parts, 1),], [Html.element("span", [Html.attr_literal("class", "badge"),], [Html.slot_at(rocx_row_parts, 2),]), Html.text(" "),Html.element("div", [], [Html.element("strong", [], [Html.kept_at(rocx_row_parts, 3),]), Html.text(" "),Html.element("span", [], [Html.kept_at(rocx_row_parts, 4), Html.text(" "),Html.kept_at(rocx_row_parts, 5),]), Html.text(" "),Html.kept_at(rocx_row_parts, 6),]),]),]))),
				])
			}))),
		], }))
}

## Each kind (the app's, and any other in the queue), its attempts and time limit, and how many of
## its jobs are in each state.
Kinds := [].{
	view! : { kinds : () => List(JobsView.Kind), counts : () => List(JobsView.Count), link : () => (List({ name : Str, value : Str }) -> Str) } => Html
	view! = |{ kinds: kinds!, counts: counts!, link: link! }| {
		names! = || JobsView.kind_names(kinds!(), counts!())
		Html.join([Html.branched(|| Ok(if (!names!().is_empty() ) "0" else "1"), || if (!names!().is_empty() ) Html.hole_of(|| Html.hole({
			Html.component(|| Panel.view!({ eyebrow: || "What the workers run", title: || "Kinds", aside: || Html.element("span", [], [Html.hole_of(|| Html.hole("${names!().len().to_str()} kinds")),]), children: [
				Html.element("div", [Html.attr_literal("class", "table-wrap"),], [
					Html.element("table", [Html.attr_literal("class", "kinds"),], [
						Html.element("thead", [], [
							Html.element("tr", [], [
								Html.element("th", [], [Html.text("Kind"),]), Html.text(" "),
								Html.element("th", [], [Html.text("Jobs"),]), Html.text(" "),
								Html.join(JobsView.states.map(|state| Html.element("th", [Html.key(JobsView.state_name(state)), Html.attr_literal("class", "n"),], [Html.shown(JobsView.state_name(state)),]))),
							]),
						]), Html.text(" "),
						Html.element("tbody", [], [
							Html.rows!(|| names!(), |name| name, |name!, _| Html.template_row!("Generated/AdminJobs/Route_RootPage:9", [
								Html.part("tr", Html.key(name!())), 
									Html.part("a", Html.attr_of("href", || Html.attr_value(link!()([{ name: "kind", value: name!() }])))), Html.slot(Html.hole_of(|| Html.hole(name!()))), Html.slot(Html.hole_of(|| Html.hole(JobsView.kind_meta(kinds!(), name!())))), 
									
										Html.part("div", Html.attr_of("title", || Html.attr_value("${JobsView.count_of(counts!(), name!(), Any).to_str()} jobs"))), 
											Html.slot(Html.rows!(|| JobsView.states.keep_if((|counts, name| |state| JobsView.count_of(counts, name, Only(state)) > 0)(counts!(), name!())), |state| JobsView.state_name(state), |state!, _| Html.template_row!("Generated/AdminJobs/Route_RootPage:10", [
												Html.part("i", Html.key(JobsView.state_name(state!()))), Html.part("i", Html.attr_of("class", || Html.attr_value(Look.tone_class(JobsView.tone(state!()))))), Html.part("i", Html.style_of("flex-grow", || JobsView.count_of(counts!(), name!(), Only(state!())).to_str())), 
											], |rocx_row_parts| Html.element("i", [Html.part_at(rocx_row_parts, 0), Html.part_at(rocx_row_parts, 1), Html.part_at(rocx_row_parts, 2),], [])))), 
										
									
									Html.slot(Html.list_of(|| JobsView.states.map((|counts, name| |state|
										if JobsView.count_of(counts, name, Only(state)) == 0 {
											Html.element("td", [Html.key(JobsView.state_name(state)), Html.attr_literal("class", "n count zero"),], [Html.text("0"),])
										} else {
											Html.element("td", [Html.key(JobsView.state_name(state)), Html.attr("class", "n count ${Look.tone_class(JobsView.tone(state))}"),], [Html.element("a", [Html.attr_of("href", || Html.attr_value(link!()([{ name: "state", value: JobsView.state_name(state) }, { name: "kind", value: name!() }]))),], [Html.hole_of(|| Html.hole(JobsView.count_of(counts!(), name!(), Only(state)).to_str())),]),])
										})(counts!(), name!())
									))), 
								
							], |rocx_row_parts| Html.element("tr", [Html.part_at(rocx_row_parts, 0),], [Html.element("td", [], [Html.element("a", [Html.attr_literal("class", "kind-name"), Html.part_at(rocx_row_parts, 1),], [Html.element("code", [], [Html.kept_at(rocx_row_parts, 2),]),]), Html.element("span", [Html.attr_literal("class", "kind-meta"),], [Html.kept_at(rocx_row_parts, 3),]),]), Html.text(" "),Html.element("td", [Html.attr_literal("class", "spread"),], [Html.element("div", [Html.attr_literal("class", "dist"), Html.part_at(rocx_row_parts, 4),], [Html.kept_at(rocx_row_parts, 5),]),]), Html.text(" "),Html.kept_at(rocx_row_parts, 6),]))),
						]),
					]),
				]),
			], }))
		})) else Html.empty()),])
	}
}

## What may be done to a job in its state: retry one that failed or was canceled; run now (when it
## isn't due yet) or cancel one that is queued. Each is a form to the tree's endpoint. In the list
## (`in_list`) they are small; in the drawer they are the callout's.
Actions := [].{
	view! : { act : () => Endpoint(c, JobsView.Action, Str), row : () => JobsView.Row, now! : () => I64, in_list : () => Bool } => Html
	view! = |{ act: act!, row: row!, now!, in_list: in_list! }| {
		form = |class, icon, action, label|
			Html.element("form", [Html.attr("class", if (class.is_empty()) "act" else "act ${class}"), Html.attr_literal("method", "post"), Html.attr_of("action", || Html.attr_value(Endpoint.url_of(act!()))),], [
				Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "action"), Html.attr("value", action),]), Html.text(" "),
				Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "id"), Html.attr_of("value", || Html.attr_value(row!().id.to_str())),]), Html.text(" "),
				Html.void("input", [Html.attr_literal("type", "hidden"), Html.attr_literal("name", "name"), Html.attr_literal("value", ""),]), Html.text(" "),
				Html.element("button", [], [Html.branched(|| Ok(if (in_list!()) "0" else "1"), || if (in_list!()) Html.shown( Html.join([]) ) else Html.shown( Icon.view({ name: icon, }))), Html.shown(label),]),
			])
			Html.join([Html.branched(|| Ok(match  row!().state  { Failed | Canceled => "0", Queued => "1", Running | Done => "2" }), || match  row!().state  {
				Failed | Canceled => Html.hole_of(|| Html.hole( form(if (in_list!()) "" else "act-primary", Retry, "retry", "Retry")))
				Queued => Html.hole_of(|| Html.hole( Html.join([Html.branched(|| Ok(if (row!().run_at > now!() ) "0" else "1"), || if (row!().run_at > now!() ) Html.hole_of(|| Html.hole({ form(if (in_list!()) "" else "act-primary", Play, "run_now", "Run now") })) else Html.empty()), Html.shown(form("act-danger", Stop, "cancel", "Cancel")),])))
				Running | Done => Html.shown( Html.join([])
			) }),])
	}
}

## One job, in a drawer over the list (`close` is the list's address; Escape goes there too):
## everything the queue knows of it, and what may be done to it.
Drawer := [].{
	view! : { detail : () => JobsView.Detail, act : () => Endpoint(c, JobsView.Action, Str), close : () => Str, now! : () => I64, kind_link : () => Str } => Html
	view! = |{ detail: detail!, act: act!, close: close!, now!, kind_link: kind_link! }| {
		row! = || detail!().row
		Html.join([
			Html.on_document([Html.on_named_key("keydown", "Escape", || navigate!(close!())),]), Html.text(" "),
			Html.element("a", [Html.attr_literal("class", "scrim"), Html.attr_of("href", || Html.attr_value(close!())), Html.attr_literal("tabindex", "-1"), Html.attr_literal("aria-hidden", "true"), Html.transition(Both, Transition.fade.ms(180)),], []), Html.text(" "),
			Html.element("aside", [Html.attr_literal("class", "drawer"), Html.attr_literal("role", "dialog"), Html.attr_literal("aria-labelledby", "job-title"), Html.transition(In, Transition.style([{ name: "transform", value: "translateX(100%)" }]).ms(260).easing("cubic-bezier(.2,0,0,1)")), Html.transition(Out, Transition.style([{ name: "transform", value: "translateX(100%)" }]).ms(180).easing("cubic-bezier(.4,0,1,1)")),], [
				Html.element("header", [Html.attr_literal("class", "drawer-head"),], [
					Html.element("div", [], [
						Html.element("p", [Html.attr_literal("class", "eyebrow"),], [Html.hole_of(|| Html.hole("Job #${row!().id.to_str()}")),]), Html.text(" "),
						Html.element("h2", [Html.attr_literal("id", "job-title"),], [Html.branched(|| Ok(if (detail!().found) "0" else "1"), || if (detail!().found) Html.hole_of(|| Html.hole( Html.element("code", [], [Html.hole_of(|| Html.hole(row!().kind)),]) )) else Html.hole_of(|| Html.hole( Html.join([Html.hole_of(|| Html.hole("No job #${row!().id.to_str()}")),])))),]),
					]), Html.text(" "),
					Html.element("a", [Html.attr_literal("class", "icon-btn"), Html.attr_of("href", || Html.attr_value(close!())), Html.attr_literal("aria-label", "Close"), Html.attr_literal("title", "Close (Esc)"),], [Icon.view({ name: Close, }),]),
				]), Html.text(" "),
				Html.branched(|| Ok(if (!detail!().found ) "0" else "1"), || if (!detail!().found ) Html.hole_of(|| Html.hole({
					Html.join([
						HttpStatusCode.view!({ code: 404, }), Html.text(" "),
						Html.html_of(|| Empty.view({ icon: Layers, title: "No job #${row!().id.to_str()}", line: "It may have been swept: a done job goes ${JobsView.span(detail!().keeps.done_ms.to_i64_wrap())} after it finished, a failed or canceled one ${JobsView.span(detail!().keeps.failed_ms.to_i64_wrap())} after.", })),
					])
				} )) else Html.hole_of(|| Html.hole( {
					Html.join([
						Html.element("div", [Html.attr_literal("class", "drawer-status"),], [Html.element("span", [Html.attr_of("class", || Html.attr_value("state state-${JobsView.state_name(row!().state)}")),], [Html.hole_of(|| Html.hole(JobsView.state_name(row!().state))),]), Html.element("span", [], [Html.hole_of(|| Html.hole(JobsView.timing(row!(), now!()))),]), Html.element("span", [], [Html.hole_of(|| Html.hole("tried ${row!().attempts.to_str()} of ${row!().max_attempts.to_str()}")),]),]), Html.text(" "),
						Html.branched(|| Ok(match  row!().state  { Failed => "0", Canceled => "1", Queued => "2", Running => "3", Done => "4" }), || match  row!().state  {
							Failed => Html.hole_of(|| Html.hole( Html.component(|| Callout.view!({ tone: || Bad, icon: || Retry, title: || "Retry this job", line: || "It is queued again now, its attempts counted from the start.", children: [Html.component(|| Actions.view!({ act: || act!(), row: || row!(), now!: now!, in_list: || Bool.False, })),], }))))
							Canceled => Html.hole_of(|| Html.hole( Html.component(|| Callout.view!({ tone: || Neutral, icon: || Retry, title: || "Queue it again", line: || "A canceled job runs if it is retried, its attempts counted from the start.", children: [Html.component(|| Actions.view!({ act: || act!(), row: || row!(), now!: now!, in_list: || Bool.False, })),], }))))
							Queued => Html.hole_of(|| Html.hole(
								if row!().run_at > now!() {
									Html.component(|| Callout.view!({ tone: || Warn, icon: || Clock, title: || "Waiting until it is due", line: || "It runs ${JobsView.relative(row!().run_at, now!())}. Run it now, or cancel it.", children: [Html.component(|| Actions.view!({ act: || act!(), row: || row!(), now!: now!, in_list: || Bool.False, })),], }))
								} else {
									Html.component(|| Callout.view!({ tone: || Warn, icon: || Clock, title: || "Waiting for a worker", line: || "It is due: the next free worker takes it. It can still be canceled.", children: [Html.component(|| Actions.view!({ act: || act!(), row: || row!(), now!: now!, in_list: || Bool.False, })),], }))
								}))
							Running => Html.hole_of(|| Html.hole( Html.component(|| Callout.view!({ tone: || Active, icon: || Play, title: || "Running", line: || "A running job isn't stopped from here: it ends when it is done, fails, or reaches its time limit.", }))))
							Done => Html.shown( Html.join([])
						) }), Html.text(" "),
						Html.branched(|| Ok(if (!row!().last_error.is_empty() ) "0" else "1"), || if (!row!().last_error.is_empty() ) Html.hole_of(|| Html.hole({
							Html.element("section", [Html.attr_literal("class", "section"),], [Html.element("h3", [], [Html.text("Last error"),]), Html.element("pre", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(row!().last_error)),]),])
						})) else Html.empty()), Html.text(" "),
						Html.element("section", [Html.attr_literal("class", "section"),], [
							Html.element("h3", [], [Html.text("Input "), Html.element("small", [], [Html.text("JSON"),]),]), Html.text(" "),
							Html.element("pre", [Html.attr_literal("class", "json"),], [Html.rows_at!(|| JobsView.json_pieces(row!().input), |piece!, i| Html.template_row!("Generated/AdminJobs/Route_RootPage:12", [Html.part("span", Html.key(i)), Html.part("span", Html.attr_of("class", || Html.attr_value(JobsView.piece_class(piece!().kind)))), Html.slot(Html.hole_of(|| Html.hole(piece!().text))), ], |rocx_row_parts|  Html.element("span", [Html.part_at(rocx_row_parts, 0), Html.part_at(rocx_row_parts, 1),], [Html.kept_at(rocx_row_parts, 2),]))),]),
						]), Html.text(" "),
						Html.element("section", [Html.attr_literal("class", "section"),], [
							Html.element("h3", [], [Html.text("Details"),]), Html.text(" "),
							Html.element("dl", [Html.attr_literal("class", "facts"),], [
								Html.element("div", [], [Html.element("dt", [], [Html.text("Kind"),]), Html.element("dd", [], [Html.element("a", [Html.attr_of("href", || Html.attr_value(kind_link!())),], [Html.element("code", [], [Html.hole_of(|| Html.hole(row!().kind)),]),]),]),]), Html.text(" "),
								Html.element("div", [], [Html.element("dt", [], [Html.text("Tried"),]), Html.element("dd", [], [Html.hole_of(|| Html.hole("${row!().attempts.to_str()} of ${row!().max_attempts.to_str()} times")),]),]), Html.text(" "),
								Html.element("div", [], [Html.element("dt", [], [Html.text("Time limit"),]), Html.element("dd", [], [Html.branched(|| Ok(if (!detail!().kind.own) "0" else if (detail!().kind.timeout_ms == 0) "1" else "2"), || if (!detail!().kind.own) Html.shown( Html.element("span", [Html.attr_literal("class", "muted"),], [Html.text("not this app's kind"),]) ) else if (detail!().kind.timeout_ms == 0) Html.shown( Html.join([Html.text("none"),]) ) else Html.hole_of(|| Html.hole( Html.join([Html.hole_of(|| Html.hole(JobsView.span(detail!().kind.timeout_ms.to_i64_wrap()))),])))),]),]), Html.text(" "),
								Html.element("div", [], [Html.element("dt", [], [Html.text("Key"),]), Html.element("dd", [], [Html.branched(|| Ok(if (row!().key.is_empty()) "0" else "1"), || if (row!().key.is_empty()) Html.shown( Html.element("span", [Html.attr_literal("class", "muted"),], [Html.text("none"),]) ) else Html.hole_of(|| Html.hole( Html.element("code", [], [Html.hole_of(|| Html.hole(row!().key)),])))),]),]),
							]),
						]), Html.text(" "),
						Html.element("section", [Html.attr_literal("class", "section"),], [
							Html.element("h3", [], [Html.text("Timeline"),]), Html.text(" "),
							Html.element("ol", [Html.attr_literal("class", "timeline"),], [
								Html.rows!(|| JobsView.timeline(row!(), now!()), |step| step.label, |step!, _| Html.template_row!("Generated/AdminJobs/Route_RootPage:13", [
									Html.part("li", Html.key(step!().label)), Html.part("li", Html.attr_of("class", || Html.attr_value(Look.tone_class(step!().tone)))), Html.slot(Html.hole_of(|| Html.hole(step!().label))), Html.slot(Html.component(|| Moment.view!({ at: || step!().at, now!: now!, }))), Html.slot(Html.hole_of(|| Html.hole(" · ${JobsView.moment(step!().at)}"))), 
								], |rocx_row_parts| Html.element("li", [Html.part_at(rocx_row_parts, 0), Html.part_at(rocx_row_parts, 1),], [Html.element("i", [Html.attr_literal("class", "dot"),], []), Html.element("div", [], [Html.element("strong", [], [Html.kept_at(rocx_row_parts, 2),]), Html.element("span", [], [Html.kept_at(rocx_row_parts, 3), Html.kept_at(rocx_row_parts, 4),]),]),]))),
							]),
						]),
					])
				}))),
			]),
		])
	}
}

## What may be done to the job in the drawer, said: its tone, icon, title and line, and its forms
## (the children).
Callout := [].{
	Props := { tone : () => Look.Tone, icon : () => Look.Icon, title : () => Str, line : () => Str, children : List(Html) ?? [] }

	view! : Callout.Props => Html
	view! = |{ tone: tone!, icon: icon!, title: title!, line: line!, children }|
		Html.element("div", [Html.attr_of("class", || Html.attr_value("callout ${Look.tone_class(tone!())}")),], [
			Html.html_of(|| Icon.view({ name: icon!(), })), Html.text(" "),
			Html.element("div", [], [Html.element("strong", [], [Html.hole_of(|| Html.hole(title!())),]), Html.element("span", [], [Html.hole_of(|| Html.hole(line!())),]),]), Html.text(" "),
			Html.element("div", [Html.attr_literal("class", "acts"),], [Html.join(children),]),
		])
}

# rocx: generated from ../../../../../packages/admin/Jobs/routes/+page.rocx: edit that file, not this one. Line N here is line N there.
