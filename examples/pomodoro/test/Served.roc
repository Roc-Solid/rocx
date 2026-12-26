## The pomodoro over HTTP (`rocx test examples/pomodoro`): the page rendered on the server at a whole
## focus session, today's count read and a session recorded through the app's contract, a session
## no one could have refused, and the files a browser loads besides (the chime, the plugins'
## scripts).
import pf.Test
import testing.Dom
import ../Generated/Api

Served := [].{

	the_page = Test.define(
		"the page: the timer at 25:00, focus chosen, Start, and today's count, all rendered on the server",
		|| {
			page = Test.fetch!("/", {})?
			expect page.status == 200
			text = page.text()
			expect text.contains("<title>Pomodoro</title>")
			dom = Dom.parse(text)
			expect dom.contains(Named("heading", "Pomodoro"))
			focus = dom.get(Named("button", "Focus"))?
			expect focus.attr("aria-pressed") == Ok("true")
			rest = dom.get(Named("button", "Break"))?
			expect rest.attr("aria-pressed") == Ok("false")
			timer = dom.get(Role("timer"))?
			expect timer.attr("aria-label") == Ok("25:00 left")
			expect dom.contains(Named("button", "Start"))
			expect dom.contains(Text("0 of 8 focus sessions today"))
			# The ring is whole.
			expect text.contains("stroke-dasharray=\"1000 1000\"")
			expect text.contains("src=\"/rocx/plugins/audio/audio.js\"")
			expect text.contains("src=\"/rocx/plugins/vibrate/vibrate.js\"")
			Ok({})
		},
	)

	a_session_recorded = Test.define(
		"a focus session recorded: today's count after it, and GET /api/today agrees",
		|| {
			before = Api.get_today({}).send!({})?
			expect before == { done: 0, goal: 8 }
			first = Api.post_sessions({}).send!({ minutes: 25 })?
			expect first == { done: 1, goal: 8 }
			_ = Api.post_sessions({}).send!({ minutes: 25 })?
			after = Api.get_today({}).send!({})?
			expect after == { done: 2, goal: 8 }
			page = Test.fetch!("/", {})?
			expect Dom.parse(page.text()).contains(Text("2 of 8 focus sessions today"))
			Ok({})
		},
	)

	a_session_refused = Test.define(
		"a session of no minutes, or longer than a day, is refused",
		|| {
			for minutes in [0, 24 * 60 + 1] {
				refused = Api.post_sessions({}).send!({ minutes: minutes })
				expect refused == Err(Refused(400, "a session is 1 to 1,440 minutes long"))
			}
			Ok({})
		},
	)

	the_files = Test.define(
		"the chime and the plugins' scripts are served",
		|| {
			chime = Test.fetch!("/sounds/done.wav", {})?
			expect chime.status == 200
			kind = chime.header("content-type") ?? ""
			expect kind.contains("audio/wav") or kind.contains("audio/x-wav")
			script = Test.fetch!("/rocx/plugins/vibrate/vibrate.js", {})?
			expect script.status == 200
			expect script.text().contains("\"vibrate.pattern\": vibrate")
			Ok({})
		},
	)
}
