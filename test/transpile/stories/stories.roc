# Stories (D-224): each is a definition in its place, its lines kept, an effect's name, given
# nothing, run where it is rendered; one with a test is a record of what checks its page and its view.
import pf.Html

Counter := [].{
	view! : { start : () => U64 } => Html
	view! = |{ start: start! }| Html.element("p", [], [Html.hole_of(|| Html.hole(start!().to_str())),])

	story_zero! = || Html.join([
		Html.component(|| Counter.view!({ start: || 0, })),
	])

	story_ten_over_lines! = || Html.join([
		Html.component(|| Counter.view!({ 
			start: || 10,
		 })),
	])
}

# rocx: generated from stories.rocx: edit that file, not this one. Line N here is line N there.
